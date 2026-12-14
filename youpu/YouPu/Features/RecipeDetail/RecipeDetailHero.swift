/**
 * [INPUT]: 依赖食谱媒体绑定、本地图像管线和选盘合成器。
 * [OUTPUT]: 提供详情菜盘舞台、账号合成图缓存与滚动度量。
 * [POS]: 优先显示当前合成图，其次显示本机展示图。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct RecipePlatedArtwork: Equatable {
    let recipeID: UUID
    let selection: PlateSelection
    let foodPath: String?
    let foodAsset: MealSyncImage?

    init?(recipe: Recipe) {
        guard let vesselID = recipe.vesselID, let placement = recipe.platePlacement,
              let vessel = PlateTemplate.options.first(where: { $0.id == vesselID }),
              recipe.foodImagePath != nil || recipe.hasMediaBinding(.edible) else { return nil }
        recipeID = recipe.id
        selection = PlateSelection(template: vessel, placement: placement)
        foodPath = recipe.foodImagePath
        foodAsset = recipe.syncedImages.first { $0.role == MediaPurpose.edible.rawValue }
    }

    func compose(food: Data) async throws -> Data {
        var photo = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        photo.editableFoodImage = food
        return try await PlateImageComposer().compose(photo, selection: selection)
    }
}

/// 每个账号持有一个实例。每道食谱只保留最近写入的合成结果。
@MainActor
final class RecipePlatedArtworkCache {
    fileprivate final class Entry {
        let request: RecipePlatedArtwork
        var image: UIImage?

        init(request: RecipePlatedArtwork) { self.request = request }
    }

    private let entries = NSCache<NSUUID, Entry>()
    private var closed = false

    init() {
        entries.countLimit = 12
        entries.totalCostLimit = 32 * 1024 * 1024
    }

    func image(for request: RecipePlatedArtwork?) -> UIImage? {
        guard let request, let entry = entries.object(forKey: request.recipeID as NSUUID),
              entry.request == request else { return nil }
        return entry.image
    }

    func store(_ image: UIImage, for request: RecipePlatedArtwork) {
        guard let entry = begin(request) else { return }
        finish(entry, with: image)
    }

    fileprivate func begin(_ request: RecipePlatedArtwork) -> Entry? {
        guard !closed else { return nil }
        let entry = Entry(request: request)
        entries.setObject(entry, forKey: request.recipeID as NSUUID)
        return entry
    }

    fileprivate func finish(_ entry: Entry, with image: UIImage) {
        let key = entry.request.recipeID as NSUUID
        guard entries.object(forKey: key) === entry else { return }
        entry.image = image
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        entries.setObject(entry, forKey: key, cost: cost)
    }

    func invalidate(recipeID: UUID) {
        entries.removeObject(forKey: recipeID as NSUUID)
    }

    func retainCurrent(_ request: RecipePlatedArtwork?, for recipeID: UUID) {
        let key = recipeID as NSUUID
        if let entry = entries.object(forKey: key), entry.request != request {
            entries.removeObject(forKey: key)
        }
    }

    func close() {
        closed = true
        entries.removeAllObjects()
    }
}

extension Recipe {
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
            switch role {
            case .foreground, .platingForeground: return foregroundImagePath == nil
            default: return paths[role] == nil
            }
        }
    }

    var canEditPlating: Bool {
        guard !platingDisabled else { return false }
        return platableAnalysis?.isPlatable == true || RecipePlatedArtwork(recipe: self) != nil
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
    let mediaLoadFailed: Bool
    let retryMedia: () -> Void
    let onStartPlating: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let artworkCache: RecipePlatedArtworkCache

    @State private var preparedArtwork: PreparedArtwork?
    @State private var preparedDisplay: PreparedDisplay?

    private struct PreparedArtwork {
        let request: RecipePlatedArtwork
        let image: UIImage?
    }

    private struct PreparedDisplay {
        let url: URL
        let image: DecodedLocalImage?
        let layer: ArtworkLayer
    }

    private enum ArtworkLayer: Hashable {
        case placeholder, preview, display, plated
    }

    private var artworkRequest: RecipePlatedArtwork? { RecipePlatedArtwork(recipe: recipe) }

    private var platedImage: UIImage? {
        if let cached = artworkCache.image(for: artworkRequest) { return cached }
        return preparedArtwork?.request == artworkRequest ? preparedArtwork?.image : nil
    }

    private var displayRequest: URL? { platedImage == nil ? recipe.displayImageURL : nil }

    private var displayArtwork: (image: DecodedLocalImage?, layer: ArtworkLayer) {
        guard let url = recipe.displayImageURL else { return (nil, .placeholder) }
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
        guard photoLanding == nil, platedImage == nil, displayArtwork.image == nil else { return false }
        if let artworkRequest {
            return artworkRequest.foodPath == nil || preparedArtwork?.request != artworkRequest
        }
        if let url = recipe.displayImageURL { return preparedDisplay?.url != url }
        return recipe.hasMediaBinding(.display)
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

            if isArtworkLoading {
                Group {
                    if mediaLoadFailed {
                        Button("recipeDetail.error.retry", action: retryMedia)
                    } else {
                        ProgressView().accessibilityLabel("common.loading")
                    }
                }
                .padding(QiShiSpacing.small)
                .background(.regularMaterial, in: Capsule())
                .offset(y: dishOffsetY + imageSize * 0.62)
                .accessibilityIdentifier("recipe-detail-media-loading")
            }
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
            platedImage != nil || displayArtwork.image != nil ? "recipe-detail-saved-photo" : "recipe-detail-hero"
        )
        .task(id: artworkRequest) {
            guard let request = artworkRequest else { return }
            if let image = artworkCache.image(for: request) {
                preparedArtwork = PreparedArtwork(request: request, image: image)
                return
            }
            guard let path = request.foodPath, let entry = artworkCache.begin(request) else { return }
            let image: UIImage?
            do {
                let food = try await imageStore.read(path)
                let data = try await request.compose(food: food)
                image = await UIImage(data: data)?.byPreparingForDisplay()
            } catch {
                image = nil
            }
            guard !Task.isCancelled else { return }
            if let image { artworkCache.finish(entry, with: image) }
            preparedArtwork = PreparedArtwork(request: request, image: image)
        }
        .task(id: displayRequest) {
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
        if let photoLanding {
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
        } else {
            let display = displayArtwork
            let plated = platedImage
            let layer: ArtworkLayer = plated == nil ? display.layer : .plated
            Group {
                if let plated {
                    Image(uiImage: plated).resizable().scaledToFit()
                } else if let decoded = display.image {
                    Image(uiImage: decoded.image)
                        .resizable()
                        .aspectRatio(contentMode: decoded.hasAlpha ? .fit : .fill)
                        .frame(width: imageSize, height: imageSize)
                        .clipped()
                } else {
                    RecipeEmptyPlateArtworkView(recipeID: recipe.effectivePlateID, showsAwaitingTag: false)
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
