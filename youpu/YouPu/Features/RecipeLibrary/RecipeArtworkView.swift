/**
 * [INPUT]: 依赖食谱展示图、本机盘面资源和媒体下载状态。
 * [OUTPUT]: 提供正式卡、缩略图和盘图解码尺寸。
 * [POS]: 展示图下载时显示食谱绑定的空盘与进度。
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

    init(recipe: Recipe, variant: RecipeArtworkVariant, layoutAspectRatio: CGFloat? = nil) {
        self.init(recipeID: recipe.effectivePlateID, variant: variant, imagePath: recipe.imagePath,
                  layoutAspectRatio: layoutAspectRatio,
                  displayAssetID: recipe.syncedImages.first { $0.role == MediaPurpose.display.rawValue }?.assetId)
    }

    var body: some View {
        Group {
            if imagePath?.isEmpty == false {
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
                    maxPixelDimension: variant.maxPixelDimension
                )
            } else {
                RecipeEmptyPlateArtworkView(recipeID: recipeID, showsAwaitingTag: variant == .card && displayAssetID == nil)
                    .overlay {
                        if let displayAssetID, mediaDownload?.downloadState(for: displayAssetID) == .loading {
                            ProgressView()
                                .padding(QiShiSpacing.small)
                                .background(.regularMaterial, in: Capsule())
                        }
                    }
            }
        }
        .accessibilityHidden(true)
    }
}
