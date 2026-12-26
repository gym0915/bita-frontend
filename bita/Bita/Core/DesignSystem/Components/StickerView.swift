/**
 * [INPUT]: 依赖 SwiftUI、combinedStickerContour 着色器、贴纸渲染器、前景边界和圆角令牌。
 * [OUTPUT]: 提供实时贴纸视图、图文整体模切、底纸缓存和主体裁切几何。
 * [POS]: 实时预览调用模切渲染器。缓存按调用方提供的键合并在途底纸。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
import SwiftUI
import UIKit

extension StickerAppearance {
    // 各层保留模切白底，组合后统一描边。
    var withoutRim: Self {
        var style = self
        style.paper.rimOpacity = 0
        return style
    }
}

extension View {
    func combinedStickerContour() -> some View {
        padding(3)
            .drawingGroup()
            .layerEffect(ShaderLibrary.combinedStickerContour(), maxSampleOffset: CGSize(width: 2, height: 2))
            .padding(-3)
    }
}

// MARK: - SwiftUI 贴纸底纸缓存与视图

/// SwiftUI 贴纸底图缓存：同步快路径命中缓存，未命中时将 EDT 模切计算卸载到后台线程并合并同键并发请求。
@MainActor
final class StickerBackingCache {
    static let shared = StickerBackingCache()

    private let cache: NSCache<NSString, UIImage>
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    init(totalCostLimit: Int = 16 * 1024 * 1024, countLimit: Int = 128) {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimit
        self.cache = cache

        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.removeAll()
            }
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 同步读取内存缓存；命中时视图首帧直接出图，避免闪烁。
    func cachedBacking(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    /// 写入内存缓存并计入精确位图字节开销。
    func store(_ image: UIImage, forKey key: String) {
        let cost: Int
        if let cgImage = image.cgImage {
            cost = max(1, cgImage.bytesPerRow * cgImage.height)
        } else {
            let width = Int(ceil(image.size.width * image.scale))
            let height = Int(ceil(image.size.height * image.scale))
            cost = max(1, width * height * 4)
        }
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    /// 异步生成并缓存底图：主线程仅执行轻量源图光栅化，EDT 与阴影合成在后台线程运行。
    func backing(
        forKey key: String?,
        scale: CGFloat,
        appearance: StickerAppearance,
        makeSource: @MainActor () -> CGImage?,
        render: @escaping @Sendable (CGImage, CGFloat, StickerAppearance) throws -> CGImage = DieCutStickerRenderer.renderBacking
    ) async -> UIImage? {
        if let key, let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        if let key, let existing = inFlight[key] {
            return await existing.value
        }
        guard !Task.isCancelled, let source = makeSource() else {
            return nil
        }
        guard !Task.isCancelled else { return nil }

        let task = Task<UIImage?, Never> {
            let rendered: CGImage? = await Task.detached(priority: .userInitiated) {
                try? render(source, scale, appearance)
            }.value
            guard !Task.isCancelled, let backing = rendered else { return nil }
            let image = UIImage(cgImage: backing, scale: scale, orientation: .up)
            if let key {
                let cost = max(1, backing.bytesPerRow * backing.height)
                self.cache.setObject(image, forKey: key as NSString, cost: cost)
            }
            return image
        }

        if let key {
            inFlight[key] = task
            let image = await task.value
            if inFlight[key] == task {
                inFlight.removeValue(forKey: key)
            }
            return image
        }

        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// 清空底图缓存。退出账号时取消在途渲染。
    func removeAll(cancelInFlight: Bool = false) {
        if cancelInFlight {
            for task in inFlight.values { task.cancel() }
            inFlight.removeAll()
        }
        cache.removeAllObjects()
    }
}

/// 沿前景的透明轮廓模切底纸。前景保留原生清晰度与无障碍语义。
struct StickerView<Content: View>: View {
    let size: CGSize
    let content: Content
    let appearance: StickerAppearance
    let cacheKey: String?

    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @State private var asyncBacking: UIImage?
    @State private var asyncBackingKey: String?

    init(
        size: CGSize,
        ringWidth: CGFloat? = nil,
        appearance: StickerAppearance = .foodDieCut,
        cacheKey: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.size = size
        if let ringWidth, case .dieCut(var options) = appearance.contour {
            options.fixedBorderWidth = ringWidth
            var updated = appearance
            updated.contour = .dieCut(options)
            self.appearance = updated
        } else {
            self.appearance = appearance
        }
        self.cacheKey = cacheKey
        self.content = content()
    }

    private var resolvedScale: CGFloat {
        max(1, min(3, displayScale))
    }

    private var backingCacheKey: String? {
        guard size.width > 0, size.height > 0, let cacheKey else { return nil }
        let scale = resolvedScale
        return "\(cacheKey)|\(Int((size.width * scale).rounded()))x\(Int((size.height * scale).rounded()))|\(dynamicTypeSize)|\(locale.identifier)|\(appearance.hashValue)"
    }

    private var renderTaskID: String {
        if let backingCacheKey { return backingCacheKey }
        let scale = resolvedScale
        return "uncached|\(Int((size.width * scale).rounded()))x\(Int((size.height * scale).rounded()))|\(dynamicTypeSize)|\(locale.identifier)|\(appearance.hashValue)"
    }

    var body: some View {
        let cached = backingCacheKey.flatMap { StickerBackingCache.shared.cachedBacking(forKey: $0) }
        let displayedBacking = cached ?? (asyncBackingKey == renderTaskID ? asyncBacking : nil)

        content
            .frame(width: size.width, height: size.height)
            .background {
                if let backing = displayedBacking {
                    Image(uiImage: backing)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: renderTaskID) {
                guard size.width > 0, size.height > 0 else { return }
                let taskID = renderTaskID
                let key = backingCacheKey
                if let key, let hit = StickerBackingCache.shared.cachedBacking(forKey: key) {
                    if asyncBackingKey != taskID || asyncBacking !== hit {
                        asyncBacking = hit
                        asyncBackingKey = taskID
                    }
                    return
                }
                let scale = resolvedScale
                let width = size.width
                let height = size.height
                let snapshotContent = content
                let typeSize = dynamicTypeSize
                let currentLocale = locale
                let currentAppearance = appearance
                let image = await StickerBackingCache.shared.backing(
                    forKey: key,
                    scale: scale,
                    appearance: currentAppearance,
                    makeSource: {
                        let renderer = ImageRenderer(
                            content: snapshotContent
                                .frame(width: width, height: height)
                                .environment(\.dynamicTypeSize, typeSize)
                                .environment(\.locale, currentLocale)
                        )
                        renderer.scale = scale
                        return renderer.cgImage
                    }
                )
                guard !Task.isCancelled else { return }
                if let image {
                    asyncBacking = image
                    asyncBackingKey = taskID
                }
            }
    }
}

extension StickerView where Content == Image {
    static func photo(_ image: UIImage, cacheKey: String? = nil) -> some View {
        let photo = Image(uiImage: image).resizable().scaledToFit()

        return photo
            .hidden()
            .overlay {
                GeometryReader { geometry in
                    let size = geometry.size
                    let reference = min(size.width, size.height * StickerStyle.maxAspectRatioForRing)
                    let padding = reference * StickerStyle.paddingFraction
                    StickerView<_>(
                        size: size,
                        cacheKey: cacheKey
                    ) {
                        photo
                            .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous))
                            .frame(width: size.width - 2 * padding, height: size.height - 2 * padding)
                    }
                }
            }
            .id(image)
    }
}

/// 预览和成品使用相同的主体裁切范围。
struct StickerSubjectLayout {
    let crop: CGRect
    let canvas: CGSize

    init?(imageSize: CGSize, bounds: CGRect) {
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let imageRect = CGRect(origin: .zero, size: imageSize)
        let crop = CGRect(x: bounds.minX * imageSize.width, y: bounds.minY * imageSize.height,
                          width: bounds.width * imageSize.width, height: bounds.height * imageSize.height)
            .insetBy(dx: -2, dy: -2).integral.intersection(imageRect)
        guard !crop.isEmpty, !crop.isNull else { return nil }
        let padding = ceil(max(crop.width, crop.height) * StickerStyle.paddingFraction)
        self.crop = crop
        canvas = CGSize(width: crop.width + padding * 2, height: crop.height + padding * 2)
    }
}

/// 屏幕预览按成品的画布几何绘制；模切底纸在后台线程异步生成，不阻塞首帧与粒子消散动画。
struct StickerSubjectPreview: View {
    let image: UIImage
    let bounds: CGRect
    var appearance: StickerAppearance = .foodDieCut
    var cacheKey: String? = nil

    @Environment(\.displayScale) private var displayScale
    @State private var asyncRendered: (request: RenderRequest, image: UIImage)?

    private struct RenderRequest: Equatable {
        let source: UIImage
        let bounds: CGRect
        let size: CGSize
        let pixelScale: CGFloat
        let appearance: StickerAppearance
        let key: String?
    }

    var body: some View {
        GeometryReader { geometry in
            if let cgImage = image.cgImage,
               let layout = StickerSubjectLayout(imageSize: CGSize(width: cgImage.width, height: cgImage.height), bounds: bounds) {
                let scale = min(geometry.size.width / layout.canvas.width, geometry.size.height / layout.canvas.height)
                let size = CGSize(width: layout.canvas.width * scale, height: layout.canvas.height * scale)
                let offsetX = (layout.canvas.width - layout.crop.width) / 2 - layout.crop.minX
                let offsetY = (layout.canvas.height - layout.crop.height) / 2 - layout.crop.minY
                let pixelScale = max(1, min(3, displayScale))
                let fullKey = cacheKey.map {
                    "\($0)|\(bounds)|\(Int((size.width * pixelScale).rounded()))x\(Int((size.height * pixelScale).rounded()))|\(appearance.hashValue)"
                }
                let request = RenderRequest(source: image, bounds: bounds, size: size, pixelScale: pixelScale,
                                            appearance: appearance, key: fullKey)
                let cached = fullKey.flatMap { StickerBackingCache.shared.cachedBacking(forKey: $0) }
                let ready = cached ?? (asyncRendered?.request == request ? asyncRendered?.image : nil)

                ZStack {
                    if let ready {
                        Image(uiImage: ready)
                            .resizable()
                            .frame(width: size.width, height: size.height)
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: CGFloat(cgImage.width) * scale, height: CGFloat(cgImage.height) * scale)
                            .position(x: (offsetX + CGFloat(cgImage.width) / 2) * scale,
                                      y: (offsetY + CGFloat(cgImage.height) / 2) * scale)
                            .frame(width: size.width, height: size.height)
                            .clipped()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: request) {
                    if let cached {
                        asyncRendered = (request, cached)
                        return
                    }
                    guard size.width > 0, size.height > 0 else { return }
                    let rendered = await Task.detached(priority: .userInitiated) {
                        try? DieCutStickerRenderer.renderCroppedSubject(
                            from: cgImage,
                            bounds: bounds,
                            targetSize: size,
                            pixelScale: pixelScale,
                            appearance: appearance
                        )
                    }.value
                    guard !Task.isCancelled, let rendered else { return }
                    let uiImage = UIImage(cgImage: rendered, scale: pixelScale, orientation: .up)
                    if let fullKey { StickerBackingCache.shared.store(uiImage, forKey: fullKey) }
                    asyncRendered = (request, uiImage)
                }
            }
        }
    }
}

enum StickerImageGeometry {
    /// 扫描四边 Alpha 通道返回非透明内容最小外接像素矩形（含 2px 保守外扩），消除旋转画布多余透明留白。
    nonisolated static func contentBounds(in source: CGImage, alphaThreshold: UInt8 = 2) -> CGRect? {
        guard source.width > 0, source.height > 0 else { return nil }
        switch source.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return CGRect(x: 0, y: 0, width: source.width, height: source.height)
        default: break
        }

        let scale = min(1, 512 / CGFloat(max(source.width, source.height)))
        let width = max(1, Int(ceil(CGFloat(source.width) * scale)))
        let height = max(1, Int(ceil(CGFloat(source.height) * scale)))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1
        for y in 0..<height {
            let rowBase = y * width
            for x in 0..<width where pixels[(rowBase + x) * 4 + 3] > alphaThreshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        let scaleX = CGFloat(source.width) / CGFloat(width)
        let scaleY = CGFloat(source.height) / CGFloat(height)
        let rawRect = CGRect(
            x: floor(CGFloat(minX) * scaleX),
            y: floor(CGFloat(minY) * scaleY),
            width: ceil(CGFloat(maxX + 1) * scaleX) - floor(CGFloat(minX) * scaleX),
            height: ceil(CGFloat(maxY + 1) * scaleY) - floor(CGFloat(minY) * scaleY)
        )
        let sourceRect = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let expanded = rawRect.insetBy(dx: -2, dy: -2).integral.intersection(sourceRect)
        return expanded.isEmpty ? nil : expanded
    }

    nonisolated static func trimmingVerticalTransparency(_ source: CGImage) -> CGImage {
        guard source.width > 0, source.height > 0 else { return source }
        switch source.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return source
        default: break
        }

        let scale = min(1, 512 / CGFloat(max(source.width, source.height)))
        let width = max(1, Int(ceil(CGFloat(source.width) * scale)))
        let height = max(1, Int(ceil(CGFloat(source.height) * scale)))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return source }
        var first = height
        var last = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 1 {
                first = min(first, y)
                last = max(last, y)
                break
            }
        }
        guard last >= first else { return source }
        let padding = max(2, Int(ceil(CGFloat(width) * 0.02)))
        let top = max(0, Int(floor(CGFloat(max(0, first - padding)) / CGFloat(height) * CGFloat(source.height))))
        let bottom = min(source.height, Int(ceil(CGFloat(min(height, last + 1 + padding)) / CGFloat(height) * CGFloat(source.height))))
        guard bottom > top, top > 0 || bottom < source.height,
              let cropped = source.cropping(to: CGRect(x: 0, y: top, width: source.width, height: bottom - top)) else { return source }
        return cropped
    }
}
