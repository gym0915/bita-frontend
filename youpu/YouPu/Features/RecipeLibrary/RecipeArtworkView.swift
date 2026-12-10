/**
 * [INPUT]: 依赖食谱有效盘面 ID、LocalImageView 和盘面目录。
 * [OUTPUT]: 提供正式卡、缩略图和详情备用盘面。
 * [POS]: 实拍图缺失时显示任务绑定的盘面，旧食谱与灶单快照仍可按原 ID 选盘。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum RecipeArtworkVariant: Equatable {
    case card
    case hero
    case thumbnail
}

struct RecipeArtworkView: View {
    let recipeID: UUID
    let variant: RecipeArtworkVariant
    var imagePath: String? = nil
    var layoutAspectRatio: CGFloat? = nil

    init(
        recipeID: UUID, variant: RecipeArtworkVariant, imagePath: String? = nil,
        layoutAspectRatio: CGFloat? = nil
    ) {
        self.recipeID = recipeID
        self.variant = variant
        self.imagePath = imagePath
        self.layoutAspectRatio = layoutAspectRatio
    }

    init(recipe: Recipe, variant: RecipeArtworkVariant, layoutAspectRatio: CGFloat? = nil) {
        self.init(recipeID: recipe.effectivePlateID, variant: variant, imagePath: recipe.imagePath,
                  layoutAspectRatio: layoutAspectRatio)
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
                    maxPixelDimension: maxPixelDimension
                )
            } else {
                RecipeEmptyPlateArtworkView(recipeID: recipeID, showsAwaitingTag: variant == .card)
            }
        }
        .accessibilityHidden(true)
    }

    private var maxPixelDimension: CGFloat {
        switch variant {
        case .thumbnail: 320
        case .card: 640
        case .hero: 1200
        }
    }
}
