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
