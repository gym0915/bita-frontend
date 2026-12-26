/**
 * [INPUT]: 依赖食谱媒体绑定、本地图像管线、选盘合成器和派生成品缓存。
 * [OUTPUT]: 提供详情菜盘舞台、原图与盘图请求和滚动度量。
 * [POS]: 原图与盘图使用同一个成品显示门控。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

extension PlatedArtworkRequest {
    init?(recipe: Recipe) {
        let path = recipe.foodImagePath
        let descriptor = recipe.syncedImages.first { $0.role == "edible" }.flatMap { image in
            MediaMimeType(rawValue: image.mimeType).map {
                MediaDownloadDescriptor(assetId: image.assetId, role: .edible, expectedSha256: image.sha256,
                    expectedByteSize: image.byteSize, mimeType: $0,
                    preferredFileName: path.flatMap(RecipeImageReference.sharedMediaFileName))
            }
        }
        self.init(id: recipe.id, vesselID: recipe.vesselID, placement: recipe.platePlacement,
            foodPath: path, localURL: path.map { RecipeImageReference.url(for: $0) }, descriptor: descriptor)
    }
}

extension Recipe {
    var originalStickerRequest: OriginalStickerRequest? {
        guard ServerRecipeMapper.displaySource(for: self) == .original else { return nil }
        let path = originalImagePath ?? imagePath
        let binding = syncedImages.first { $0.role == MediaPurpose.original.rawValue }
        let descriptor = binding.flatMap { image in
            MediaMimeType(rawValue: image.mimeType).map {
                MediaDownloadDescriptor(assetId: image.assetId, role: .original, expectedSha256: image.sha256,
                    expectedByteSize: image.byteSize, mimeType: $0,
                    preferredFileName: path.flatMap(RecipeImageReference.sharedMediaFileName))
            }
        }
        return OriginalStickerRequest(localURL: path.map { RecipeImageReference.url(for: $0) },
                                      assetID: binding?.assetId, descriptor: descriptor)
    }

    var derivedArtworkRequest: (any DerivedArtworkRequest)? {
        if let plated = PlatedArtworkRequest(recipe: self) { return plated }
        return originalStickerRequest
    }

    var displayImageURL: URL? {
        guard let path = imagePath?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return nil }
        return RecipeImageReference.url(for: path)
    }
}

extension Recipe {
    func hasMediaBinding(_ role: MediaPurpose) -> Bool {
        syncedImages.contains { $0.role == role.rawValue }
    }

    var hasUncachedMedia: Bool {
        let paths = ServerRecipeMapper.imagePaths(self)
        return syncedImages.contains { image in
            guard let role = MediaPurpose(rawValue: image.role) else { return false }
            return paths[role].map {
                !FileManager.default.fileExists(atPath: RecipeImageReference.url(for: $0).path)
            } ?? true
        }
    }

    var canEditPlating: Bool {
        guard !platingDisabled else { return false }
        return PlatedArtworkRequest(recipe: self) != nil
            || (platableAnalysis?.isPlatable == true
                && (foregroundImagePath != nil || hasMediaBinding(.foreground) || hasMediaBinding(.platingForeground)))
    }

    var needsFoodExtraction: Bool {
        canEditPlating && foodImagePath == nil && !hasMediaBinding(.edible)
    }
}

enum RecipeDetailHeroMetrics {
    static let pullScaleDivisor: CGFloat = 900
    static let maxPullScaleDelta: CGFloat = 0.10
    static let pullRotationPerPoint: Double = 0.035
    static let maxPullRotationDegrees: Double = 4.5
    static let maxRetreatScaleDelta: CGFloat = 0.08
    static let maxRetreatOpacityDelta: Double = 0.65
    static let maxRetreatBlurRadius: CGFloat = 10
    static let navRevealStartY: CGFloat = 28
    static let navRevealEndY: CGFloat = -12

    static func heroHeight(viewportSize: CGSize, safeAreaInsets: EdgeInsets, pageTopInset: CGFloat) -> CGFloat {
        let fullHeight = viewportSize.height + safeAreaInsets.top + safeAreaInsets.bottom
        let imageSize = FoodImageSize.xLarge.dimensions(
            in: CGSize(width: viewportSize.width, height: fullHeight)
        ).width
        return pageTopInset + QiShiDetailHeroLayout.imageNavigationGap
            + imageSize * QiShiDetailHeroLayout.imageVisibleRatio + QiShiDetailHeroLayout.overlap
    }

    static func pullScale(overscroll: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion, overscroll > 0 else { return 1 }
        return 1 + min(overscroll / pullScaleDivisor, maxPullScaleDelta)
    }

    static func pullRotationDegrees(overscroll: CGFloat, reduceMotion: Bool) -> Double {
        guard !reduceMotion, overscroll > 0 else { return 0 }
        return -min(Double(overscroll) * pullRotationPerPoint, maxPullRotationDegrees)
    }

    static func retreatProgress(scrollDown: CGFloat, heroHeight: CGFloat) -> CGFloat {
        min(max(scrollDown / max(heroHeight, 1), 0), 1)
    }

    static func navigationRevealProgress(titleMinY: CGFloat) -> CGFloat {
        let span = max(1, navRevealStartY - navRevealEndY)
        return min(max((navRevealStartY - titleMinY) / span, 0), 1)
    }

    static func hexColor(_ hex: String?) -> Color? {
        guard let hex else { return nil }
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

struct RecipeDetailHeroStage: View {
    let recipe: Recipe
    let vesselTheme: VesselTemplate.ThemeColor?
    let viewportSize: CGSize
    let safeAreaInsets: EdgeInsets
    let pageTopInset: CGFloat
    let rawScrollOffset: CGFloat
    let photoLanding: PhotoLanding?
    @ObservedObject var imageHandoff: PhotoImageHandoff
    let imageStore: any RecipeImageStoring
    let mediaRetry: Int
    let onDisplayLoadFailure: () -> Void
    let onStartPlating: () -> Void
    let onOpenCamera: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(MediaDownloadCoordinator.self) private var mediaDownload: MediaDownloadCoordinator?
    let artworkCache: DerivedDisplayCache

    @State private var preparedDisplay: PreparedDisplay?

    private struct PreparedDisplay {
        let url: URL
        let image: DecodedLocalImage?
        let layer: ArtworkLayer
    }

    private enum ArtworkLayer: Hashable {
        case placeholder, preview, display
    }

    private var artworkRequest: (any DerivedArtworkRequest)? { recipe.derivedArtworkRequest }
    private var displayRequest: URL? {
        guard artworkRequest == nil, ServerRecipeMapper.displaySource(for: recipe) != .original else { return nil }
        return recipe.displayImageURL
    }

    private var displayArtwork: (image: DecodedLocalImage?, layer: ArtworkLayer) {
        guard let url = displayRequest else { return (nil, .placeholder) }
        if preparedDisplay?.url == url, let image = preparedDisplay?.image {
            return (image, preparedDisplay?.layer ?? .display)
        }
        let pipeline = QiShiImagePipeline.shared
        if let image = pipeline.cachedImage(for: url, maxPixelDimension: RecipeArtworkVariant.hero.maxPixelDimension) {
            return (image, .display)
        }
        if let image = pipeline.cachedImage(for: url, maxPixelDimension: RecipeArtworkVariant.card.maxPixelDimension) {
            return (image, .preview)
        }
        return (nil, .placeholder)
    }

    private var isArtworkLoading: Bool {
        guard photoLanding == nil, displayArtwork.image == nil else { return false }
        if let url = displayRequest { return preparedDisplay?.url != url }
        guard let assetID = recipe.syncedImages.first(where: { $0.role == ServerRecipeMapper.displaySource(for: recipe)?.rawValue })?.assetId else {
            return false
        }
        return mediaDownload?.downloadState(for: assetID) == .loading
    }

    private struct DisplayRequest: Equatable {
        let url: URL?
        let retry: Int
    }

    var body: some View {
        let fullHeight = viewportSize.height + safeAreaInsets.top + safeAreaInsets.bottom
        let availableSize = CGSize(width: viewportSize.width, height: fullHeight)
        let imageSize = FoodImageSize.xLarge.dimensions(in: availableSize).width
        let imageTop = pageTopInset + QiShiDetailHeroLayout.imageNavigationGap
        let height = RecipeDetailHeroMetrics.heroHeight(
            viewportSize: viewportSize,
            safeAreaInsets: safeAreaInsets,
            pageTopInset: pageTopInset
        )

        let scrollDown = max(0, rawScrollOffset)
        let pullDown = max(0, -rawScrollOffset)
        let motionOffset = reduceMotion ? 0 : min(scrollDown, fullHeight * QiShiDetailHeroLayout.viewportRatio)
        let retreat = RecipeDetailHeroMetrics.retreatProgress(scrollDown: scrollDown, heroHeight: height)
        let pullScale = RecipeDetailHeroMetrics.pullScale(overscroll: pullDown, reduceMotion: reduceMotion)
        let pullRotation = RecipeDetailHeroMetrics.pullRotationDegrees(overscroll: pullDown, reduceMotion: reduceMotion)
        let retreatScale: CGFloat = reduceMotion ? 1 : (1 - retreat * RecipeDetailHeroMetrics.maxRetreatScaleDelta)
        let dishScale = pullScale * retreatScale
        let dishRotation = Double(motionOffset * QiShiDetailHeroLayout.rotationPerPoint) + pullRotation
        let dishOffsetY = imageTop
            + motionOffset * QiShiDetailHeroLayout.parallaxRatio
            - (reduceMotion ? 0 : pullDown * 0.12)
        let glowColor = RecipeDetailHeroMetrics.hexColor(vesselTheme?.light) ?? QiShiColor.surfaceSubtle
        let platingVisibility = max(0, 1 - Double(retreat) * 1.8)

        ZStack(alignment: .top) {
            ambientVesselGlow(
                color: glowColor,
                imageSize: imageSize,
                height: height,
                pullScale: pullScale,
                retreat: retreat
            )

            // 盘底柔影将漂浮的瓷盘锚定在暖纸舞台上，下拉放大时阴影轻微扩散。
            Ellipse()
                .fill(QiShiColor.shadowPrimary.opacity(0.14 * (1 - Double(retreat) * 0.7)))
                .frame(width: imageSize * 0.48 * pullScale, height: imageSize * 0.065)
                .blur(radius: imageSize * 0.045 * pullScale)
                .offset(y: dishOffsetY + imageSize * 0.90)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            FoodImageView(size: .xLarge, available: availableSize) {
                dishArtwork(imageSize: imageSize)
            }
            .opacity(imageHandoff.isActive ? 0 : (1 - Double(retreat) * RecipeDetailHeroMetrics.maxRetreatOpacityDelta))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                imageHandoff.destination = $0
            }
            .scaleEffect(dishScale)
            .rotationEffect(.degrees(dishRotation))
            .offset(y: dishOffsetY)
        }
        .frame(width: viewportSize.width, height: height)
        .blur(radius: reduceMotion ? 0 : retreat * RecipeDetailHeroMetrics.maxRetreatBlurRadius)
        .overlay(alignment: .bottomTrailing) {
            if recipe.canEditPlating {
                QiShiIconButton(icon: .palette, role: .navigation, action: onStartPlating)
                    .accessibilityLabel("recipeDetail.platable.result")
                    .accessibilityIdentifier("recipe-detail-platable-button")
                    .padding(.trailing, QiShiDetailHeroLayout.platingButtonTrailingInset)
                    .padding(.bottom, QiShiDetailHeroLayout.overlap + QiShiSpacing.small)
                    .offset(y: motionOffset * QiShiDetailHeroLayout.parallaxRatio)
                    .opacity(platingVisibility)
                    .allowsHitTesting(platingVisibility > 0.25)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(
            artworkRequest != nil || displayArtwork.image != nil ? "recipe-detail-saved-photo" : "recipe-detail-hero"
        )
        .task(id: DisplayRequest(url: displayRequest, retry: mediaRetry)) {
            guard let url = displayRequest else { return }
            let preview = displayArtwork
            if let image = preview.image {
                preparedDisplay = PreparedDisplay(url: url, image: image, layer: preview.layer)
                if preview.layer == .display { return }
            }
            let image = await QiShiImagePipeline.shared.load(
                url: url, maxPixelDimension: RecipeArtworkVariant.hero.maxPixelDimension
            )
            guard !Task.isCancelled else { return }
            if let image {
                preparedDisplay = PreparedDisplay(url: url, image: image, layer: .display)
            } else if preparedDisplay?.url != url {
                preparedDisplay = PreparedDisplay(url: url, image: nil, layer: .placeholder)
                if ServerRecipeMapper.displaySource(for: recipe).map(recipe.hasMediaBinding) == true { onDisplayLoadFailure() }
            }
        }
    }

    private func ambientVesselGlow(
        color: Color,
        imageSize: CGFloat,
        height: CGFloat,
        pullScale: CGFloat,
        retreat: CGFloat
    ) -> some View {
        let radius = imageSize * QiShiDetailHeroLayout.glowRadiusFraction * pullScale
        return RadialGradient(
            stops: [
                .init(color: color.opacity(0.62), location: 0),
                .init(color: color.opacity(0.28), location: 0.52),
                .init(color: color.opacity(0), location: 1)
            ],
            center: UnitPoint(
                x: QiShiDetailHeroLayout.glowCenterX,
                y: QiShiDetailHeroLayout.glowCenterY
            ),
            startRadius: 8,
            endRadius: max(1, radius)
        )
        .frame(width: viewportSize.width, height: height + QiShiSpacing.screen)
        .opacity(max(0, 1 - Double(retreat) * 0.85))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func dishArtwork(imageSize: CGFloat) -> some View {
        if let photoLanding, photoLanding.usesOriginal,
           let request = recipe.originalStickerRequest ?? photoLanding.originalStickerRequest {
            DerivedArtworkImage(request: request, retry: mediaRetry, onLoadFailure: onDisplayLoadFailure)
                .environment(artworkCache)
                .frame(width: imageSize, height: imageSize)
                .accessibilityIdentifier("recipe-detail-sticker-styled")
        } else if let photoLanding {
            ZStack {
                Image(uiImage: photoLanding.subject)
                    .resizable()
                    .scaledToFit()
                    .opacity(photoLanding.styled ? 0 : 1)
                if let sticker = photoLanding.sticker {
                    Image(uiImage: sticker)
                        .resizable()
                        .scaledToFit()
                        .opacity(photoLanding.styled ? 1 : 0)
                }
            }
            .frame(width: imageSize, height: imageSize)
            .accessibilityIdentifier(photoLanding.styled
                ? "recipe-detail-sticker-styled" : "recipe-detail-subject-landing")
        } else if let artworkRequest {
            DerivedArtworkImage(request: artworkRequest, retry: mediaRetry, onLoadFailure: onDisplayLoadFailure)
                .environment(artworkCache)
                .frame(width: imageSize, height: imageSize)
        } else {
            let display = displayArtwork
            let layer = display.layer
            Group {
                if let decoded = display.image {
                    Image(uiImage: decoded.image)
                        .resizable()
                        .aspectRatio(contentMode: decoded.hasAlpha ? .fit : .fill)
                        .frame(width: imageSize, height: imageSize)
                        .clipped()
                } else if isArtworkLoading {
                    QiShiImageLoadingSkeleton(isRound: true)
                        .accessibilityIdentifier("recipe-detail-media-loading")
                } else {
                    Button(action: onOpenCamera) {
                        RecipeEmptyPlateArtworkView(
                            recipeID: recipe.effectivePlateID,
                            showsAwaitingTag: true,
                            tagLocalizationKey: "recipeDetail.plate.tapToPlate",
                            tagDefaultValue: "点击装盘",
                            tagScaleMultiplier: 0.52
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("recipeDetail.plate.tapToPlate")
                    .accessibilityIdentifier("recipe-detail-empty-plate-capture")
                }
            }
            .frame(width: imageSize, height: imageSize)
            .id(layer)
            .transition(.opacity)
            .animation(
                reduceMotion ? nil : .easeOut(duration: QiShiMotion.transitionDuration),
                value: layer
            )
        }
    }
}
