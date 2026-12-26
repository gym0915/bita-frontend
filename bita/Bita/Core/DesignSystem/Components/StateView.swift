/**
 * [INPUT]: depends on QiShiIconView, QiShiButton, QiShiColor, QiShiTypography, QiShiSpacing from Core/DesignSystem; depends on UIKit Asset Catalog lookup for optional empty-state 3D illustrations
 * [OUTPUT]: exports QiShiStateKind, QiShiStateIllustration, and QiShiStateView unified empty/error presentation
 * [POS]: shared empty and error screen layout across RecipeLibrary, CookingList, MealArchive, and RecipeDetail
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

enum QiShiStateKind: CaseIterable, Equatable {
    case empty
    case error

    var icon: QiShiIcon {
        switch self {
        case .empty: .recipes
        case .error: .error
        }
    }

    var defaultIllustration: QiShiStateIllustration {
        switch self {
        case .empty: .emptyRecipes
        case .error: .error
        }
    }
}

/// 空状态与异常页的微立体插画槽位；将 Figma 导出的 120×120pt PNG 放入 Assets.xcassets 后自动启用。
enum QiShiStateIllustration: String, CaseIterable, Equatable {
    case emptyRecipes = "illustration_empty_recipes"
    case emptySearch = "illustration_empty_search"
    case emptyCookingList = "illustration_empty_cooking_list"
    case emptyMeals = "illustration_empty_meals"
    case error = "illustration_state_error"

    var assetName: String { rawValue }

    var fallbackIcon: QiShiIcon {
        switch self {
        case .emptyRecipes: .recipes
        case .emptySearch: .search
        case .emptyCookingList: .addToCookingList
        case .emptyMeals: .capture
        case .error: .error
        }
    }
}

struct QiShiStateView: View {
    let kind: QiShiStateKind
    let illustration: QiShiStateIllustration?
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let actionTitle: LocalizedStringKey?
    let actionAccessibilityIdentifier: String?
    let action: (() -> Void)?

    init(
        kind: QiShiStateKind,
        illustration: QiShiStateIllustration? = nil,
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

    private var resolvedIllustration: QiShiStateIllustration {
        illustration ?? kind.defaultIllustration
    }

    var body: some View {
        VStack(spacing: QiShiSpacing.medium) {
            stateVisual

            VStack(spacing: QiShiSpacing.xSmall) {
                Text(title)
                    .qiShiTypography(.title)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text(message)
                    .qiShiTypography(.callout)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: 280)

            if let actionTitle, let action {
                QiShiButton(role: .primary, background: .filled, fillsWidth: false, action: action) {
                    Text(actionTitle)
                }
                .accessibilityIdentifier(actionAccessibilityIdentifier ?? "")
                .padding(.top, QiShiSpacing.xxSmall)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(QiShiSpacing.xLarge)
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
            QiShiIconView(
                icon: illustration?.fallbackIcon ?? kind.icon,
                size: 26,
                isDecorative: true,
                tint: kind == .error ? QiShiColor.statusError : QiShiColor.iconSecondary,
                usesExpressiveAsset: false
            )
            .frame(width: 56, height: 56)
            .background(
                kind == .error ? QiShiColor.statusError.opacity(0.08) : QiShiColor.surfaceSubtle,
                in: Circle()
            )
        }
    }
}

#if DEBUG
#Preview("QiShiStateView · Empty and Error") {
    ScrollView {
        VStack(spacing: QiShiSpacing.large) {
            QiShiStateView(
                kind: .empty,
                illustration: .emptyRecipes,
                title: "gallery.components.state.empty.title",
                message: "gallery.components.state.empty.message"
            )
            QiShiStateView(
                kind: .error,
                illustration: .error,
                title: "gallery.components.state.error.title",
                message: "gallery.components.state.error.message",
                actionTitle: "gallery.components.state.retry",
                action: {}
            )
        }
    }
    .background(QiShiColor.surfaceCanvas)
}
#endif
