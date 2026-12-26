/**
 * [INPUT]: 依赖食谱展示图、派生成品缓存、盘面资源和媒体下载状态。
 * [OUTPUT]: 提供正式卡、缩略图和盘图解码尺寸。
 * [POS]: 原图与盘图使用同一个成品显示门控。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum RecipeArtworkVariant: Equatable {
    case card
    case hero
    case thumbnail

    var maxPixelDimension: CGFloat {
        switch self {
        case .thumbnail: 320
        case .card: 640
        case .hero: 1200
        }
    }
}

struct RecipeArtworkView: View {
    let recipeID: UUID
    let variant: RecipeArtworkVariant
    var imagePath: String? = nil
    var layoutAspectRatio: CGFloat? = nil
    var displayAssetID: UUID? = nil
    var artwork: (any DerivedArtworkRequest)?
    var retryLoad = 0
    var onDisplayLoadFailure: () -> Void = {}

    @Environment(MediaDownloadCoordinator.self) private var mediaDownload: MediaDownloadCoordinator?

    init(
        recipeID: UUID, variant: RecipeArtworkVariant, imagePath: String? = nil,
        layoutAspectRatio: CGFloat? = nil, displayAssetID: UUID? = nil
    ) {
        self.recipeID = recipeID
        self.variant = variant
        self.imagePath = imagePath
        self.layoutAspectRatio = layoutAspectRatio
        self.displayAssetID = displayAssetID
    }

    init(recipe: Recipe, variant: RecipeArtworkVariant, layoutAspectRatio: CGFloat? = nil,
         retryLoad: Int = 0, onDisplayLoadFailure: @escaping () -> Void = {}) {
        self.init(recipeID: recipe.effectivePlateID, variant: variant, imagePath: recipe.imagePath,
                  layoutAspectRatio: layoutAspectRatio,
                  displayAssetID: recipe.syncedImages.first { $0.role == ServerRecipeMapper.displaySource(for: recipe)?.rawValue }?.assetId)
        self.artwork = recipe.derivedArtworkRequest
        self.showsOriginalSticker = ServerRecipeMapper.displaySource(for: recipe) == .original
        self.retryLoad = retryLoad
        self.onDisplayLoadFailure = onDisplayLoadFailure
    }

    private(set) var showsOriginalSticker = false

    var body: some View {
        Group {
            if let artwork {
                DerivedArtworkImage(request: artwork, retry: retryLoad, onLoadFailure: onDisplayLoadFailure)
                    .aspectRatio(layoutAspectRatio ?? 1, contentMode: .fit)
            } else if !showsOriginalSticker, imagePath?.isEmpty == false {
                LocalImageView(
                    imagePath: imagePath,
                    placeholderImageName: RecipeOrganizingPlateCatalog.assetName(for: recipeID),
                    enableZoomEffect: variant == .hero,
                    showsPlaceholderBackground: false,
                    fitsTransparentImage: true,
                    preservesImageAspectRatio: variant == .card || variant == .hero,
                    layoutAspectRatio: layoutAspectRatio,
                    showsTransparentImageShadow: false,
                    opaqueImageCornerRadius: variant == .thumbnail ? QiShiRadius.controlSmall : 0,
                    maxPixelDimension: variant.maxPixelDimension,
                    showsLoadingSkeleton: displayAssetID != nil, retryLoad: retryLoad,
                    onLoadFailure: onDisplayLoadFailure
                )
            } else if let displayAssetID, mediaDownload?.downloadState(for: displayAssetID) == .loading {
                QiShiImageLoadingSkeleton(isRound: true)
            } else {
                RecipeEmptyPlateArtworkView(recipeID: recipeID, showsAwaitingTag: variant == .card && displayAssetID == nil)
            }
        }
        .accessibilityHidden(true)
    }
}

struct RecipeEmptyPlateArtworkView: View {
    let recipeID: UUID
    var showsAwaitingTag = true
    var tagLocalizationKey: StaticString = "recipeLibrary.plate.awaitingCooking"
    var tagDefaultValue: String.LocalizationValue = "待掌勺"
    var tagScaleMultiplier: CGFloat = 1

    var body: some View {
        let asset = RecipeOrganizingPlateCatalog.plate(for: recipeID).compositeAssetName
        if showsAwaitingTag {
            RecipeOrganizingPlateArtwork(assetName: asset, appearance: .foodDieCut.withoutRim)
                .overlay {
                    RecipeAwaitingCookingTag(
                        localizationKey: tagLocalizationKey,
                        defaultValue: tagDefaultValue,
                        scaleMultiplier: tagScaleMultiplier
                    )
                }
                .combinedStickerContour()
        } else {
            RecipeOrganizingPlateArtwork(assetName: asset)
        }
    }
}

struct RecipeOrganizingPlateArtwork: View {
    let assetName: String
    var appearance: StickerAppearance = .foodDieCut

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let subjectSide = side / (1 + 2 * StickerStyle.paddingFraction)
            StickerView(
                size: CGSize(width: side, height: side),
                appearance: appearance,
                cacheKey: "recipe-organizing-plate-\(assetName)"
            ) {
                Image(assetName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: subjectSide, height: subjectSide)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct RecipeAwaitingCookingTag: View {
    @Environment(\.locale) private var locale
    var localizationKey: StaticString = "recipeLibrary.plate.awaitingCooking"
    var defaultValue: String.LocalizationValue = "待掌勺"
    var scaleMultiplier: CGFloat = 1

    var body: some View {
        let label = String(localized: localizationKey, defaultValue: defaultValue, locale: locale)
        let glyphs = Array(label)
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            let scale = side / 136
            let textScale = scale * scaleMultiplier
            let plateRadius = (side / (1 + 2 * StickerStyle.paddingFraction)) / 2
            let radius = plateRadius - 1 * textScale
            let baseStep = min(12.5 / 54, (.pi / 3.2) / Double(max(glyphs.count - 1, 1)))
            let step = baseStep * Double(scaleMultiplier)
            let centerAngle = Double.pi / 4
            let startAngle = centerAngle + step * Double(max(glyphs.count - 1, 0)) / 2
            let fontSize = min(11, CGFloat(baseStep) * 54 * 0.90) * textScale

            StickerView(
                size: CGSize(width: side, height: side),
                ringWidth: 4.0 * textScale,
                appearance: .labelDieCut.withoutRim,
                cacheKey: "recipe-awaiting-cooking-arc-\(label)-\(Int((scaleMultiplier * 100).rounded()))"
            ) {
                ZStack {
                    ForEach(Array(glyphs.enumerated()), id: \.offset) { index, glyph in
                        if glyph != " " {
                            let angle = startAngle - step * Double(index)
                            Text(verbatim: String(glyph))
                                .font(QiShiTypography.font(.caption, locale: locale, scaledSize: fontSize))
                                .fontWeight(.semibold)
                                .foregroundStyle(QiShiColor.brandPrimary)
                                .fixedSize()
                                .rotationEffect(.radians(angle - .pi / 2))
                                .position(
                                    x: side / 2 + radius * CGFloat(cos(angle)),
                                    y: side / 2 + radius * CGFloat(sin(angle))
                                )
                        }
                    }
                }
                .frame(width: side, height: side)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
    }
}
