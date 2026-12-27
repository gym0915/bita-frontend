/**
 * [INPUT]: 依赖本地图片缓存、已解析的文件 URL、食谱图片引用。
 * [OUTPUT]: 提供本地图像、食物图片尺寸布局和加载骨架。
 * [POS]: 组件直接读取已解析的文件 URL。食谱路径引用按账号目录解析。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

/// 加载本地图片，并按透明或不透明图片的规则显示。
struct LocalImageView: View {
    /// 图片路径。为空或加载失败时显示占位图。
    let imagePath: String?
    /// 图片路径为空或加载失败时使用的资源名称。
    let placeholderImageName: String
    /// 已解析的本地文件地址。直接用此地址读取图片。
    var fileURL: URL? = nil
    /// 是否在视图向下拉伸时放大图片。开启减少动态效果时不生效。
    var enableZoomEffect = false
    /// 是否在占位图后显示背景色。
    var showsPlaceholderBackground = true
    /// 是否对带 alpha 通道的图片使用等比适配。关闭时使用填充裁切。
    var fitsTransparentImage = false
    /// 是否让视图布局保持图片的宽高比。
    var preservesImageAspectRatio = false
    /// 指定布局宽高比（宽 ÷ 高）。为空时使用图片或占位图的比例。
    var layoutAspectRatio: CGFloat? = nil
    /// 透明图片在容器内的对齐方式。
    var transparentImageAlignment: Alignment = .center
    /// 是否为等比适配的透明图片添加阴影。
    var showsTransparentImageShadow = true
    /// 填充裁切图片的圆角半径，单位为 pt。
    var opaqueImageCornerRadius: CGFloat = 0
    /// 解码时的最大像素边长上限；传 nil 时按原图分辨率解码。
    var maxPixelDimension: CGFloat? = nil

    var showsLoadingSkeleton = false
    var retryLoad = 0
    var onLoadFailure: () -> Void = {}

    @State private var loadedImage: DecodedLocalImage?
    @State private var loadedPath: String?
    @State private var failedPath: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var requestedImageURL: URL? {
        fileURL ?? requestedImagePath.map { RecipeImageReference.url(for: $0) }
    }

    /// 优先返回已加载状态或同步命中的内存缓存，消除列表复用时的空白闪烁。
    private var resolvedImage: DecodedLocalImage? {
        guard let path = requestedImagePath else { return nil }
        if loadedPath == path, let loadedImage {
            return loadedImage
        }
        guard let url = requestedImageURL else { return nil }
        return AppImagePipeline.shared.cachedImage(for: url, maxPixelDimension: maxPixelDimension)
    }

    private var loadTaskKey: String {
        let bucket = AppImagePipeline.bucketedPixelDimension(for: maxPixelDimension)
        return "\(requestedImagePath ?? "")|\(bucket)|\(retryLoad)"
    }

    var body: some View {
        Group {
            if preservesImageAspectRatio {
                displayedImage.aspectRatio(imageAspectRatio, contentMode: .fit)
            } else {
                displayedImage
            }
        }
        .task(id: loadTaskKey) {
            guard let imagePath = requestedImagePath, let url = requestedImageURL else {
                loadedImage = nil
                loadedPath = nil
                failedPath = nil
                return
            }

            if let cached = AppImagePipeline.shared.cachedImage(for: url, maxPixelDimension: maxPixelDimension) {
                loadedImage = cached
                loadedPath = imagePath
                failedPath = nil
                return
            }

            loadedImage = nil
            loadedPath = nil
            failedPath = nil

            let decoded = await AppImagePipeline.shared.load(url: url, maxPixelDimension: maxPixelDimension)
            guard !Task.isCancelled else { return }
            loadedImage = decoded
            if decoded == nil {
                failedPath = imagePath
                onLoadFailure()
            } else {
                loadedPath = imagePath
            }
        }
        .accessibilityHidden(true)
    }

    private var displayedImage: some View {
        Group {
            if enableZoomEffect && !reduceMotion {
                imageContent.modifier(StretchyImageModifier())
            } else {
                imageContent
            }
        }
    }

    private var imageAspectRatio: CGFloat {
        if let layoutAspectRatio { return layoutAspectRatio }
        if let decoded = resolvedImage, decoded.originalPixelSize.height > 0 {
            return decoded.originalPixelSize.width / decoded.originalPixelSize.height
        }
        guard let image = UIImage(named: placeholderImageName), image.size.height > 0 else { return 1 }
        return image.size.width / image.size.height
    }

    private var requestedImagePath: String? {
        if let fileURL { return fileURL.path }
        guard let path = imagePath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return nil }
        return path
    }

    /// 返回图片的宽高比。图片无效时使用占位图；占位图也无效时返回 1。
    /// - Parameters:
    ///   - imageData: 图片文件数据。
    ///   - placeholderImageName: 备用图片资源名称。
    static func aspectRatio(imageData: Data?, placeholderImageName: String) -> CGFloat {
        // 布局必须跟随实际显示的图片，读不到照片时使用占位资源的比例。
        guard let image = imageData.flatMap({ UIImage(data: $0) }) ?? UIImage(named: placeholderImageName),
              image.size.height > 0 else { return 1 }
        return image.size.width / image.size.height
    }

    /// 计算透明图片的等比适配显示尺寸。
    static func transparentImageSize(image: UIImage, imageData: Data = Data(), fitting size: CGSize) -> CGSize {
        guard image.size.width > 0, image.size.height > 0 else { return .zero }
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    /// 基于降采样产物计算透明图片显示尺寸，无需在内存中常驻原始 PNG Data。
    static func transparentImageSize(decoded: DecodedLocalImage, fitting size: CGSize) -> CGSize {
        let imageSize = decoded.image.size
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    private var imageContent: some View {
        GeometryReader { geometry in
            Group {
                if let decoded = resolvedImage {
                    let image = decoded.image
                    if fitsTransparentImage, decoded.hasAlpha {
                        let size = Self.transparentImageSize(decoded: decoded, fitting: geometry.size)
                        let subject = Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(width: size.width, height: size.height)
                            .frame(
                                width: geometry.size.width,
                                height: geometry.size.height,
                                alignment: transparentImageAlignment
                            )
                        if showsTransparentImageShadow {
                            subject.appShadow(.imageSoft)
                        } else {
                            subject
                        }
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: opaqueImageCornerRadius, style: .continuous))
                    }
                } else if showsLoadingSkeleton && requestedImagePath != nil && failedPath != requestedImagePath {
                    AppImageLoadingSkeleton(isRound: fitsTransparentImage)
                } else if requestedImagePath == nil || failedPath == requestedImagePath {
                    ZStack {
                        if showsPlaceholderBackground {
                            AppColor.surfaceSubtle
                        }
                        Image(placeholderImageName)
                            .resizable()
                            .scaledToFit()
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                } else {
                    Color.clear
                }
            }
            // 透明主体的阴影须允许越过图片画布，避免矩形裁切产生硬边。
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

private struct StretchyImageModifier: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { geometry in
            let offset = geometry.frame(in: .global).minY
            let stretch = max(offset, 0)

            content
                .frame(width: geometry.size.width, height: geometry.size.height + stretch)
                .clipped()
                .offset(y: -stretch)
        }
    }
}
/// 食物图片档位的尺寸参数。比例基于调用方传入的可用空间。
enum FoodImageSizeConfiguration {
    /// M 档边长占可用宽度的比例。
    static let mediumWidthRatio: CGFloat = 0.60
    /// M 档边长上限，单位为 pt。
    static let mediumMaximum: CGFloat = 240
    /// L 档宽度占可用宽度的比例上限。
    static let largeWidthRatio: CGFloat = 0.62
    /// L 档宽度占可用高度的比例上限。
    static let largeHeightRatio: CGFloat = 0.285
    /// L 档宽度上限，单位为 pt。
    static let largeMaximumWidth: CGFloat = 255
    /// L 档画布的宽高比（宽 ÷ 高）。
    static let largeAspectRatio: CGFloat = 0.75
    /// XL 档边长占可用宽度的比例上限。
    static let xLargeWidthRatio: CGFloat = 0.90
    /// XL 档边长占可用高度的比例上限。
    static let xLargeHeightRatio: CGFloat = 0.51
}

/// 食物图片的四个显示档位。调用方提供页面或列的可用尺寸。
enum FoodImageSize {
    /// S：列表图片。宽度跟随列宽，高度跟随图片比例。
    case small
    /// M：食记详情的正方形容器。
    case medium
    /// L：拍照确认页的 3:4 画布。
    case large
    /// 食记详情的正方形画布，宽度与 L 档相同。
    case largeSquare
    /// XL：食谱详情的正方形容器。
    case xLarge

    /// 根据档位计算容器尺寸，单位为 pt。
    /// - Parameters:
    ///   - available: 页面或列的可用尺寸。S 档在 height > 0 时按可用盒等比限高，height == 0 时仅按宽度展开；L 和 XL 档同时使用宽高。
    ///   - aspectRatio: 图片宽高比（宽 ÷ 高），仅 S 档使用。无效值按 1 处理。
    func dimensions(in available: CGSize, aspectRatio: CGFloat = 1) -> CGSize {
        let width = max(0, available.width)
        let height = max(0, available.height)
        switch self {
        case .small:
            let ratio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 1
            let rawHeight = width / ratio
            if height > 0, rawHeight > height {
                return CGSize(width: height * ratio, height: height)
            }
            return CGSize(width: width, height: rawHeight)
        case .medium:
            let side = min(width * FoodImageSizeConfiguration.mediumWidthRatio, FoodImageSizeConfiguration.mediumMaximum)
            return CGSize(width: side, height: side)
        case .large:
            let width = min(width * FoodImageSizeConfiguration.largeWidthRatio,
                            height * FoodImageSizeConfiguration.largeHeightRatio,
                            FoodImageSizeConfiguration.largeMaximumWidth)
            return CGSize(width: width, height: width / FoodImageSizeConfiguration.largeAspectRatio)
        case .largeSquare:
            let width = min(width * FoodImageSizeConfiguration.largeWidthRatio,
                            height * FoodImageSizeConfiguration.largeHeightRatio,
                            FoodImageSizeConfiguration.largeMaximumWidth)
            return CGSize(width: width, height: width)
        case .xLarge:
            let side = min(width * FoodImageSizeConfiguration.xLargeWidthRatio,
                           height * FoodImageSizeConfiguration.xLargeHeightRatio)
            return CGSize(width: side, height: side)
        }
    }
}

/// 按所选档位设置图片容器。图片绘制和页面特效由调用方负责。
struct FoodImageView<Content: View>: View {
    /// 图片容器使用的尺寸档位。
    let size: FoodImageSize
    /// 页面或列的可用尺寸，单位为 pt。
    let available: CGSize
    /// 图片宽高比（宽 ÷ 高），仅 S 档使用。
    var aspectRatio: CGFloat = 1
    /// 容器内的图片视图。调用方负责选择适配方式。
    @ViewBuilder var content: () -> Content

    var body: some View {
        let dimensions = size.dimensions(in: available, aspectRatio: aspectRatio)
        content().frame(width: dimensions.width, height: dimensions.height)
    }
}


struct AppSkeletonSweep<Content: View>: View {
    @ViewBuilder var content: (CGFloat?) -> Content
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()

    private var isAnimating: Bool { !reduceMotion && scenePhase == .active }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isAnimating)) { context in
            content(sweepProgress(at: context.date))
        }
    }

    private func sweepProgress(at date: Date) -> CGFloat? {
        guard isAnimating else { return nil }
        let elapsed = max(0, date.timeIntervalSince(startedAt))
        let phase = elapsed.truncatingRemainder(dividingBy: 1.85)
        guard phase <= 1.35 else { return nil }
        let t = phase / 1.35
        return CGFloat(t * t * t * (t * (t * 6 - 15) + 10))
    }
}

struct AppImageLoadingSkeleton: View {
    var isRound = false

    var body: some View {
        AppSkeletonSweep { progress in
            Group {
                if isRound {
                    Circle().fill(AppColor.surfaceSubtle)
                } else {
                    RoundedRectangle(cornerRadius: AppRadius.card).fill(AppColor.surfaceSubtle)
                }
            }
            .appSkeletonShimmer(progress: progress)
        }
        .accessibilityLabel("common.loading")
    }
}

extension View {
    func appSkeletonShimmer(progress: CGFloat?) -> some View {
        modifier(VelvetSkeletonShimmer(progress: progress))
    }
}

/// 仅对骨架条自身生效的 45° 暖象牙丝绒扫光，纯白卡片背景保持绝对洁净。
private struct VelvetSkeletonShimmer: ViewModifier {
    let progress: CGFloat?

    func body(content: Content) -> some View {
        content.overlay {
            if let progress {
                GeometryReader { geometry in
                    let span = geometry.size.width + geometry.size.height
                    let bandWidth = max(120, geometry.size.width * 0.52)
                    let offset = -bandWidth + (span + bandWidth * 2) * progress

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: AppColor.brandPrimary.opacity(0.055), location: 0.25),
                            .init(color: AppColor.skeletonShimmerHighlight, location: 0.50),
                            .init(color: AppColor.brandPrimary.opacity(0.045), location: 0.75),
                            .init(color: .clear, location: 1)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: bandWidth, height: span)
                    .rotationEffect(.degrees(22))
                    .offset(x: offset - geometry.size.height * 0.25, y: -geometry.size.height * 0.25)
                }
                .mask { content }
                .allowsHitTesting(false)
            }
        }
    }
}
