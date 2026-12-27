/**
 * [INPUT]: depends on AppIconView, AppButton, AppColor, AppTypography, AppSpacing from Core/DesignSystem; depends on UIKit Asset Catalog lookup for optional empty-state 3D illustrations
 * [OUTPUT]: exports AppStateKind, AppStateIllustration, and AppStateView unified empty/error presentation
 * [POS]: shared empty and error screen layout across RecipeLibrary, CookingList, MealArchive, and RecipeDetail
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

enum AppStateKind: CaseIterable, Equatable {
    case empty
    case error

    var icon: AppIcon {
        switch self {
        case .empty: .recipes
        case .error: .error
        }
    }

    var defaultIllustration: AppStateIllustration {
        switch self {
        case .empty: .emptyRecipes
        case .error: .error
        }
    }
}

/// 空状态与异常页的微立体插画槽位；将 Figma 导出的 120×120pt PNG 放入 Assets.xcassets 后自动启用。
enum AppStateIllustration: String, CaseIterable, Equatable {
    case emptyRecipes = "illustration_empty_recipes"
    case emptySearch = "illustration_empty_search"
    case emptyCookingList = "illustration_empty_cooking_list"
    case emptyMeals = "illustration_empty_meals"
    case error = "illustration_state_error"

    var assetName: String { rawValue }

    var fallbackIcon: AppIcon {
        switch self {
        case .emptyRecipes: .recipes
        case .emptySearch: .search
        case .emptyCookingList: .addToCookingList
        case .emptyMeals: .capture
        case .error: .error
        }
    }
}

struct AppStateView: View {
    let kind: AppStateKind
    let illustration: AppStateIllustration?
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let actionTitle: LocalizedStringKey?
    let actionAccessibilityIdentifier: String?
    let action: (() -> Void)?

    init(
        kind: AppStateKind,
        illustration: AppStateIllustration? = nil,
        title: LocalizedStringKey,
        message: LocalizedStringKey,
        actionTitle: LocalizedStringKey? = nil,
        actionAccessibilityIdentifier: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.illustration = illustration
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.actionAccessibilityIdentifier = actionAccessibilityIdentifier
        self.action = action
    }

    private var resolvedIllustration: AppStateIllustration {
        illustration ?? kind.defaultIllustration
    }

    var body: some View {
        VStack(spacing: AppSpacing.medium) {
            stateVisual

            VStack(spacing: AppSpacing.xSmall) {
                Text(title)
                    .appTypography(.title)
                    .foregroundStyle(AppColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text(message)
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 280)

            if let actionTitle, let action {
                AppButton(role: .primary, background: .filled, fillsWidth: false, action: action) {
                    Text(actionTitle)
                }
                .accessibilityIdentifier(actionAccessibilityIdentifier ?? "")
                .padding(.top, AppSpacing.xxSmall)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.xLarge)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var stateVisual: some View {
        if let uiImage = UIImage(named: resolvedIllustration.assetName) {
            Image(uiImage: uiImage)
                .renderingMode(.original)
                .resizable()
                .scaledToFit()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
        } else {
            AppIconView(
                icon: illustration?.fallbackIcon ?? kind.icon,
                size: 26,
                isDecorative: true,
                tint: kind == .error ? AppColor.statusError : AppColor.iconSecondary,
                usesExpressiveAsset: false
            )
            .frame(width: 56, height: 56)
            .background(
                kind == .error ? AppColor.statusError.opacity(0.08) : AppColor.surfaceSubtle,
                in: Circle()
            )
        }
    }
}

#if DEBUG
#Preview("AppStateView · Empty and Error") {
    ScrollView {
        VStack(spacing: AppSpacing.large) {
            AppStateView(
                kind: .empty,
                illustration: .emptyRecipes,
                title: "gallery.components.state.empty.title",
                message: "gallery.components.state.empty.message"
            )
            AppStateView(
                kind: .error,
                illustration: .error,
                title: "gallery.components.state.error.title",
                message: "gallery.components.state.error.message",
                actionTitle: "gallery.components.state.retry",
                action: {}
            )
        }
    }
    .background(AppColor.surfaceCanvas)
}
#endif
