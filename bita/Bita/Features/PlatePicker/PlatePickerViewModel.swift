/**
 * [INPUT]: 依赖 Observation/UIKit、PlateSelection 器皿目录、PlatingAssetImageLoader 双源加载器、PlateImageComposing 离线合成器与 DieCutStickerRenderer 纯纸片轮廓渲染器。
 * [OUTPUT]: 提供 PlatePickerViewModel，仅从在架目录选盘和换盘、器皿权限判定、旋转/缩放/偏移、零延迟盘子 .dieCut 纸片轮廓缓存预热与确认提交。 权限优先读取 isPro，缺失时按基础盘 ID 判定。
 * [POS]: 选盘页状态中心，食谱详情与食记详情共用，确认产物统一为 .dieCut 盘子贴纸 PNG。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import UIKit

/// 全局缓存器皿的 0° 模切白纸轮廓（不含阴影），旋转时随盘子同步转动，阴影由外层保持垂直朝下。
private enum PlatePaperSilhouetteStore {
    private static let stageSide: CGFloat = 512
    // NSCache 官方保证线程安全，允许后台预热与主线程同步读取共享缓存。
    private nonisolated(unsafe) static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 48
        return cache
    }()

    nonisolated static func cached(for cacheKey: String) -> UIImage? {
        cache.object(forKey: cacheKey as NSString)
    }

    nonisolated static func renderIfNeeded(for assetName: String, cacheKey: String) -> UIImage? {
        if let hit = cached(for: cacheKey) { return hit }
        guard let plateImage = UIImage(named: assetName) else { return nil }
        return renderIfNeeded(cacheKey: cacheKey, image: plateImage)
    }

    nonisolated static func renderIfNeeded(cacheKey: String, image plateImage: UIImage) -> UIImage? {
        if let hit = cached(for: cacheKey) { return hit }
        return autoreleasepool {
            guard let plateCG = plateImage.cgImage else { return nil }
            let side = Int(stageSide)
            guard let context = CGContext(
                data: nil,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return nil }
            let plateSide = stageSide / (1 + 2 * StickerStyle.paddingFraction)
            let plateRect = CGRect(
                x: (stageSide - plateSide) / 2,
                y: (stageSide - plateSide) / 2,
                width: plateSide,
                height: plateSide
            )
            context.interpolationQuality = .high
            context.draw(plateCG, in: plateRect)
            guard let sourceCG = context.makeImage(),
                  let paperCG = try? DieCutStickerRenderer.renderPaperOnly(sourceCG, pixelScale: 1, appearance: .foodDieCut) else {
                return nil
            }
            let image = UIImage(cgImage: paperCG, scale: 1, orientation: .up)
            cache.setObject(image, forKey: cacheKey as NSString)
            return image
        }
    }
}

@MainActor @Observable
final class PlatePickerViewModel {
    let photo: PhotoCaptureResult
    let foodImage: UIImage?
    private(set) var selection: PlateSelection
    private var selectedVessels: [String: PlateTemplate] = [:]
    private(set) var isConfirming = false
    private(set) var didConfirm = false
    private(set) var confirmationFailed = false
    private(set) var previewImage: UIImage?
    private(set) var platePaperSilhouettes: [String: UIImage] = [:]
    private(set) var loadedPlateImages: [String: UIImage] = [:]
    private var previewData: Data?
    private var previewSelection: PlateSelection?
    private let composer: any PlateImageComposing
    private let imageLoader: PlatingAssetImageLoader

    init(photo: PhotoCaptureResult, foodImage: UIImage? = nil, initialSelection: PlateSelection = PlateSelection(),
         composer: any PlateImageComposing = PlateImageComposer(),
         imageLoader: PlatingAssetImageLoader = .shared) {
        self.photo = photo
        self.composer = composer
        self.imageLoader = imageLoader
        selection = initialSelection
        // 跨页时复用已解码主体，避免飞行动画开始时再次裁切大图。
        self.foodImage = foodImage ?? photo.editableFoodImage.flatMap(UIImage.init(data:))
            ?? photo.subject.flatMap { PlateImageComposer.croppedFood($0) }
        reconcileCatalogUpdate()
        selectedVessels[PlatePickerCategory.forTemplate(selection.template).id] = selection.template
        // 首帧同步确保当前选中盘子立即可见白边，其余已缓存盘子直接注入，未缓存盘子后台预热。
        for option in PlateTemplate.options {
            if let cached = PlatePaperSilhouetteStore.cached(for: option.fullImageCacheKey) {
                platePaperSilhouettes[option.id] = cached
            }
        }
        if platePaperSilhouettes[selection.template.id] == nil {
            if let asset = selection.template.assetName,
               let rendered = PlatePaperSilhouetteStore.renderIfNeeded(for: asset, cacheKey: selection.template.fullImageCacheKey) {
                platePaperSilhouettes[selection.template.id] = rendered
            } else if let cachedPlate = imageLoader.cachedImage(for: selection.template, variant: .full) {
                loadedPlateImages[selection.template.fullImageCacheKey] = cachedPlate
                if let rendered = PlatePaperSilhouetteStore.renderIfNeeded(
                    cacheKey: selection.template.fullImageCacheKey,
                    image: cachedPlate
                ) {
                    platePaperSilhouettes[selection.template.id] = rendered
                }
            }
        }
    }

    /// 纯只读返回指定盘子的完整展示图；严禁在 View.body 求值期间写 @Observable 状态。
    func plateImage(for template: PlateTemplate) -> UIImage? {
        if let ready = loadedPlateImages[template.fullImageCacheKey] { return ready }
        return imageLoader.cachedImage(for: template, variant: .full)
    }

    /// 按需异步加载完整盘面图并补齐其 0° 模切白纸轮廓（云端盘与已下架盘共用）。
    func ensurePlateImageLoaded(for template: PlateTemplate) async {
        let cacheKey = template.fullImageCacheKey
        let plateImage: UIImage?
        if let ready = loadedPlateImages[cacheKey] {
            plateImage = ready
        } else if let cached = imageLoader.cachedImage(for: template, variant: .full) {
            loadedPlateImages[cacheKey] = cached
            plateImage = cached
        } else {
            let fetched = await imageLoader.loadFullImage(for: template)
            guard !Task.isCancelled else { return }
            if let fetched {
                loadedPlateImages[cacheKey] = fetched
            }
            plateImage = fetched
        }
        guard let plateImage, platePaperSilhouettes[template.id] == nil else { return }
        let silhouette = await Task.detached(priority: .userInitiated) {
            PlatePaperSilhouetteStore.renderIfNeeded(cacheKey: cacheKey, image: plateImage)
        }.value
        guard !Task.isCancelled else { return }
        if let silhouette {
            platePaperSilhouettes[template.id] = silhouette
        }
    }

    /// 纯只读返回指定盘子的 0° 模切白纸轮廓；严禁在 View.body 求值期间写 @Observable 状态或同步执行 EDT。
    func paperSilhouette(for template: PlateTemplate) -> UIImage? {
        if let ready = platePaperSilhouettes[template.id] { return ready }
        return PlatePaperSilhouetteStore.cached(for: template.fullImageCacheKey)
    }

    /// 进入选盘页后在后台逐个预热未缓存器皿白纸轮廓，控制峰值内存并在每张就绪后安全回写主线程。
    func warmUpPlatePaperSilhouettes() async {
        await ensurePlateImageLoaded(for: selection.template)
        let candidates = PlatePickerCategory.options.flatMap(\.templates)
        for option in candidates {
            guard !Task.isCancelled else { return }
            guard platePaperSilhouettes[option.id] == nil else { continue }
            let cacheKey = option.fullImageCacheKey
            if let asset = option.assetName {
                let image = await Task.detached(priority: .userInitiated) {
                    PlatePaperSilhouetteStore.renderIfNeeded(for: asset, cacheKey: cacheKey)
                }.value
                guard !Task.isCancelled else { return }
                if let image {
                    platePaperSilhouettes[option.id] = image
                }
            } else if let cachedPlate = imageLoader.cachedImage(for: option, variant: .full) {
                loadedPlateImages[cacheKey] = cachedPlate
                let image = await Task.detached(priority: .userInitiated) {
                    PlatePaperSilhouetteStore.renderIfNeeded(cacheKey: cacheKey, image: cachedPlate)
                }.value
                guard !Task.isCancelled else { return }
                if let image {
                    platePaperSilhouettes[option.id] = image
                }
            }
        }
    }

    /// 选盘只读取在架目录。当前盘下架时保留食物的位置、角度和缩放。
    func reconcileCatalogUpdate(options: [PlateTemplate] = PlateTemplate.options) {
        let current = options.first { $0.id == selection.template.id }
        let refreshed = current ?? options.first ?? PlateTemplate.defaultArtwork
        guard refreshed != selection.template else { return }
        selection.template = refreshed
        selectedVessels[PlatePickerCategory.forTemplate(refreshed).id] = refreshed
        clearPreviewCache()
    }

    private static let basicPlateIDs: Set<String> = [
        "vessel_builtin_000001", "vessel_builtin_000002", "vessel_builtin_000003"
    ]

    static func isPremiumTemplate(_ template: PlateTemplate) -> Bool {
        if let isPro = template.isPro {
            return isPro
        }
        return !basicPlateIDs.contains(template.id)
    }

    var isSelectedPlatePremium: Bool {
        Self.isPremiumTemplate(selection.template)
    }

    var canConfirm: Bool {
        photo.isPlatable && foodImage != nil && !isConfirming && !didConfirm
            && PlateTemplate.options.contains(selection.template)
    }
    var canRotate: Bool { canConfirm }

    var category: PlatePickerCategory { .forTemplate(selection.template) }

    func selectCategory(_ category: PlatePickerCategory) {
        guard photo.isPlatable else { return }
        guard category != self.category else { return }
        let templates = category.templates
        let remembered = selectedVessels[category.id].flatMap { candidate in
            templates.first(where: { $0.id == candidate.id })
        }
        guard let template = remembered ?? templates.first else { return }
        select(template)
    }

    func select(_ template: PlateTemplate) {
        guard !isConfirming, !didConfirm else { return }
        guard photo.isPlatable else { return }
        guard selection.template != template else { return }
        selection.template = template
        selectedVessels[PlatePickerCategory.forTemplate(template).id] = template
        clearPreviewCache()
        confirmationFailed = false
    }

    /// 计算当前分类内按步进循环切换的相邻器皿（供舞台左右轻扫切盘使用）。
    func adjacentTemplate(step: Int) -> PlateTemplate? {
        guard !isConfirming, !didConfirm, photo.isPlatable, step != 0 else { return nil }
        let templates = category.templates
        guard !templates.isEmpty else { return nil }
        guard let currentIndex = templates.firstIndex(where: { $0.id == selection.template.id }) else {
            return step > 0 ? templates.first : templates.last
        }
        guard templates.count > 1 else { return nil }
        let nextIndex = ((currentIndex + step) % templates.count + templates.count) % templates.count
        let target = templates[nextIndex]
        return target == selection.template ? nil : target
    }

    /// 按步进循环切换相邻器皿，返回实际生效方向（+1 向右/下一只，-1 向左/上一只，0 未切换）。
    @discardableResult
    func selectAdjacentTemplate(step: Int) -> Int {
        guard let target = adjacentTemplate(step: step) else { return 0 }
        select(target)
        return step > 0 ? 1 : -1
    }

    /// 根据同分类内索引差计算切盘滑入方向（+1 从右侧滑入，-1 从左侧滑入）。
    func swapDirection(to target: PlateTemplate) -> Int {
        let templates = category.templates
        guard let currentIndex = templates.firstIndex(where: { $0.id == selection.template.id }),
              let targetIndex = templates.firstIndex(where: { $0.id == target.id }),
              currentIndex != targetIndex else {
            return 1
        }
        return targetIndex > currentIndex ? 1 : -1
    }

    func rotate() {
        guard canRotate else { return }
        selection.angle += 45
        clearPreviewCache()
        confirmationFailed = false
    }

    func setFoodScale(_ scale: CGFloat) {
        guard canConfirm else { return }
        selection.foodScale = min(max(scale, PlateCompositionLayout.minimumFoodScale), PlateCompositionLayout.maximumFoodScale)
        if let foodImage {
            let baseSize = PlateCompositionLayout.subjectSize(source: foodImage.size, plateSide: 1)
            let size = CGSize(width: baseSize.width * selection.foodScale, height: baseSize.height * selection.foodScale)
            selection.foodOffset = PlateCompositionLayout.foodOffset(selection.foodOffset, foodSize: size, plateSide: 1)
        }
        clearPreviewCache()
        confirmationFailed = false
    }

    func setFoodOffset(_ offset: CGSize) {
        guard canConfirm, let foodImage else { return }
        let baseSize = PlateCompositionLayout.subjectSize(source: foodImage.size, plateSide: 1)
        let size = CGSize(width: baseSize.width * selection.foodScale, height: baseSize.height * selection.foodScale)
        selection.foodOffset = PlateCompositionLayout.foodOffset(offset, foodSize: size, plateSide: 1)
        clearPreviewCache()
        confirmationFailed = false
    }

    private func clearPreviewCache() {
        previewImage = nil
        previewData = nil
        previewSelection = nil
    }

    /// 直接预览最终合成产物，保存复用相同字节，避免两套几何产生偏差。
    func preparePreview() async {
        let requested = selection
        if previewSelection == requested, let previewData {
            previewImage = UIImage(data: previewData)
            return
        }
        previewImage = nil
        do {
            let data = try await composer.compose(photo, selection: requested)
            try Task.checkCancellation()
            guard requested == selection else { return }
            guard let image = UIImage(data: data) else { throw PlateCompositionError.invalidImage }
            previewData = data
            previewSelection = requested
            previewImage = image
            confirmationFailed = false
        } catch {
            guard requested == selection, !Task.isCancelled else { return }
            AppLogger.error(.plating, "准备选盘预览失败 错误=\(AppLogger.describe(error))")
            confirmationFailed = true
        }
    }

    func confirm(save: (PhotoCaptureResult) async throws -> Void) async -> Bool {
        guard canConfirm else { return false }
        isConfirming = true
        confirmationFailed = false
        defer { isConfirming = false }
        do {
            var result = photo
            if previewSelection == selection, let previewData {
                result.compositedImage = previewData
            } else {
                result.compositedImage = try await composer.compose(result, selection: selection)
            }
            try Task.checkCancellation()
            result.vesselID = selection.template.id
            result.platePlacement = selection.placement
            try await save(result)
            // 保存回调返回即表示已经提交；此后不因取消而误报保存失败。
            didConfirm = true
            return true
        } catch {
            if !Task.isCancelled { confirmationFailed = true }
            return false
        }
    }
}
