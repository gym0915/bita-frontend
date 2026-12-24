/**
 * [INPUT]: depends on QiShiIconSize for the default size;  depends on PikaIconKit for monochrome utility icons; depends on QiShiColor for default semantic icon tint; depends on UIKit Asset Catalog lookup for optional expressive tactile assets
 * [OUTPUT]: exports QiShiIcon semantic icon catalog (including stickerRotate), QiShiIconTier two-layer classification, and QiShiIconView adaptive renderer
 * [POS]: sole icon authority in Core/DesignSystem/Icons; enforces 90% monochrome utility icons and 10% expressive tactile accents across Components and Features
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import PikaIconKit
import SwiftUI
import UIKit

/// 图标双层架构：工具/导航图标保持克制单色线性；核心高频入口支持微立体彩色情绪资产。
enum QiShiIconTier: Equatable {
    case utility
    case expressive
}

enum QiShiIcon: String, CaseIterable, Identifiable {
    case back
    case retry
    case retake
    case close
    case crop
    case microphone
    case remove
    case deleteMenu
    case photo
    case palette
    case search
    case magnifyingGlassPlus
    case magnifyingGlassMinus
    case settings
    case more
    case layout
    case carousel
    case plus
    case minus
    case disclosure
    case addToCookingList
    case home
    case calendarDots
    case returnToday
    case recipes
    case textEntry
    case calorieLog
    case nutritionAnalysis
    case capture
    case captureDisabled
    case appearance
    case screenAwake
    case language
    case haptics
    case connection
    case storage
    case support
    case privacy
    case legal
    case check
    case checkFat
    case success
    case warning
    case sealCheck
    case sealWarning
    case error
    case starFour
    case timerStart
    case timerPause
    case timerReset
    case stickerRotate
    case recipeTime
    case recipeServings
    case recipeMouthfeel
    case categoryAll
    case categoryDish
    case categoryMeat
    case categorySeafood
    case categoryVegetables
    case categoryEggsLegumes
    case categorySaladsColdDishes
    case categoryStaple
    case categorySoup
    case categorySnack
    case categoryDessert
    case categoryDrink
    case categoryPreparation
    case categoryOther
    case cookingListShop
    case cookingListPrep
    case cookingListMake

    var id: Self { self }

    /// 区分安静工具层（90%）与高频情绪点缀层（10%：菜谱分类与灶单三阶段）。
    var tier: QiShiIconTier {
        expressiveAssetName == nil ? .utility : .expressive
    }

    /// 情绪微立体图标在 Assets.xcassets 中的规范资产名；拖入对应 PNG 后自动生效，未配置时回退至单色线框。
    var expressiveAssetName: String? {
        switch self {
        case .categoryAll: "icon_expressive_category_all"
        case .categoryMeat: "icon_expressive_category_meat"
        case .categorySeafood: "icon_expressive_category_seafood"
        case .categoryVegetables: "icon_expressive_category_vegetables"
        case .categoryEggsLegumes: "icon_expressive_category_eggs_legumes"
        case .categorySaladsColdDishes: "icon_expressive_category_salads_cold_dishes"
        case .categoryStaple: "icon_expressive_category_staples"
        case .categorySoup: "icon_expressive_category_soups"
        case .categorySnack: "icon_expressive_category_snacks"
        case .categoryDessert: "icon_expressive_category_desserts"
        case .categoryDrink: "icon_expressive_category_beverages"
        case .categoryPreparation: "icon_expressive_category_basics"
        case .categoryOther: "icon_expressive_category_other"
        case .cookingListShop: "icon_expressive_stage_shop"
        case .cookingListPrep: "icon_expressive_stage_prep"
        case .cookingListMake: "icon_expressive_stage_make"
        default: nil
        }
    }

    var pikaName: String {
        switch self {
        case .back: "arrow-left-stroke-1-5"
        case .retry: "refresh-stroke-1-5"
        case .retake: "arrow-turn-down-left-stroke-1-5"
        case .close: "multiple-cross-cancel-default-stroke-1-5"
        case .crop: "crop-stroke-1-5"
        case .microphone: "mic-microphone-stroke-1-5"
        case .remove: "delete-dustbin01-stroke-1-5"
        case .deleteMenu: "delete-dustbin02-stroke-1-5"
        case .photo: "photo-image-default-stroke-1-5"
        case .palette: "color-palette-stroke-1-5"
        case .search: "search-default-stroke-1-5"
        case .magnifyingGlassPlus: "search-default-zoom-in-stroke-1-5"
        case .magnifyingGlassMinus: "search-default-zoom-out-stroke-1-5"
        case .settings: "settings01-stroke-1-5"
        case .more: "three-dots-menu-horizontal-stroke-1-5"
        case .layout: "grid01-stroke-1-5"
        case .carousel: "layout-grid-two-horizontal-stroke-1-5"
        case .plus: "plus-default-stroke-1-5"
        case .minus: "minus-default-stroke-1-5"
        case .disclosure: "chevron-right-stroke-1-5"
        case .addToCookingList: "food-menu-book-stroke-1-5"
        case .home: "note-default-stroke-1-5"
        case .calendarDots: "calendar-filled-stroke-1-5"
        case .returnToday: "arrow-turn-up-right-stroke-1-5"
        case .recipes: "food-menu-book-stroke-1-5"
        case .textEntry: "text-paragraph-stroke-1-5"
        case .calorieLog: "fire-default-stroke-1-5"
        case .nutritionAnalysis: "sparkle-ai01-stroke-1-5"
        case .capture: "camera-default-stroke-1-5"
        case .captureDisabled: "camera-remove-stroke-1-5"
        case .appearance: "sun-stroke-1-5"
        case .screenAwake: "tablet-stroke-1-5"
        case .language: "earth-globe-stroke-1-5"
        case .haptics: "phone-stroke-1-5"
        case .connection: "key-slant-stroke-1-5"
        case .storage: "database-stroke-1-5"
        case .support: "question-mark-circle-stroke-1-5"
        case .privacy: "shield-check-stroke-1-5"
        case .legal: "balance-scale-law-stroke-1-5"
        case .check: "check-tick-single-stroke-1-5"
        case .checkFat: "check-tick-single-stroke-1-5"
        case .success: "verification-check-stroke-1-5"
        case .warning: "alert-triangle-stroke-1-5"
        case .sealCheck: "verification-check-stroke-1-5"
        case .sealWarning: "alert-triangle-stroke-1-5"
        case .error: "multiple-cross-cancel-circle-stroke-1-5"
        case .starFour: "sparkle-ai01-stroke-1-5"
        case .timerStart: "play-small-stroke-1-5"
        case .timerPause: "pause-small-stroke-1-5"
        case .timerReset: "rotate-left-stroke-1-5"
        case .stickerRotate: "rotate-left-stroke-1-5"
        case .recipeTime: "timer-default-stroke-1-5"
        case .recipeServings: "user-three-stroke-1-5"
        case .recipeMouthfeel: "face-smile-stroke-1-5"
        case .categoryAll: "grid01-stroke-1-5"
        case .categoryDish, .categoryMeat, .categorySeafood, .categoryVegetables, .categoryEggsLegumes, .categorySaladsColdDishes:
            "fork-knife-stroke-1-5"
        case .categoryStaple: "burger-stroke-1-5"
        case .categorySoup: "coffee-cup02-stroke-1-5"
        case .categorySnack: "cookie-stroke-1-5"
        case .categoryDessert: "cake-stroke-1-5"
        case .categoryDrink: "coffee-cup01-stroke-1-5"
        case .categoryPreparation: "tools-stroke-1-5"
        case .categoryOther: "three-dots-menu-horizontal-stroke-1-5"
        case .cookingListShop: "shopping-cart-stroke-1-5"
        case .cookingListPrep: "tools-stroke-1-5"
        case .cookingListMake: "list-number-stroke-1-5"
        }
    }

    var accessibilityLabel: LocalizedStringKey {
        switch self {
        case .deleteMenu: "icon.remove.label"
        case .returnToday: "calendar.today"
        case .recipeTime: "recipeDetail.summary.time"
        case .recipeServings: "recipeDetail.summary.servings"
        case .recipeMouthfeel: "recipeDetail.summary.mouthfeel"
        default: LocalizedStringKey("icon." + rawValue + ".label")
        }
    }

    var menuImage: Image {
        Image(uiImage: PikaIcon.image(pikaName) ?? UIImage())
    }
}

struct QiShiIconView: View {
    let icon: QiShiIcon
    var size: CGFloat = QiShiIconSize.medium
    var isDecorative = false
    var tint: Color = QiShiColor.iconPrimary
    /// 为 true 且 Assets.xcassets 已配置对应微立体资产时，自动以原彩展示；详情标题等需保持纯单色的场景传 false。
    var usesExpressiveAsset = true

    @ViewBuilder
    var body: some View {
        if isDecorative {
            iconImage
                .accessibilityHidden(true)
        } else {
            iconImage
                .accessibilityLabel(icon.accessibilityLabel)
        }
    }

    @ViewBuilder
    private var iconImage: some View {
        if usesExpressiveAsset,
           let assetName = icon.expressiveAssetName,
           let uiImage = UIImage(named: assetName) {
            Image(uiImage: uiImage)
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            PikaIcon(icon.pikaName, size: size, color: tint)
        }
    }
}
