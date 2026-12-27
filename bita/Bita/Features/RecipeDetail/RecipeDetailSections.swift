/**
 * [INPUT]: depends on Recipe from Core/Domain/Recipe; depends on RecipeStepContent and RecipeDisplayFormat from Features/RecipeDetail; depends on AppFlowLayout, AppIconView, AppColor, AppTypography, AppSpacing, AppRadius, AppBorder, AppShadow, AppDetailHeroLayout from Core/DesignSystem
 * [OUTPUT]: 提供详情章节、食材卡、器具和步骤列表；步骤列表转发用量点击。
 * [POS]: renders the structured magazine-style content cards inside RecipeDetailView's warm-paper sheet
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct RecipeDetailSectionContainer<Content: View>: View {
    let title: LocalizedStringKey
    let icon: AppIcon
    var count: Int? = nil
    let identifier: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.regular) {
            HStack(spacing: AppSpacing.xSmall) {
                AppIconView(
                    icon: icon,
                    size: 15,
                    isDecorative: true,
                    tint: AppColor.iconPrimary,
                    usesExpressiveAsset: false
                )
                .frame(width: 28, height: 28)
                .background(AppColor.surfaceSubtle.opacity(0.6), in: Circle())

                Text(title)
                    .appTypography(.title, lineSpacing: 0)
                    .foregroundStyle(AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("recipe-detail-section-" + identifier)

                if let count, count > 0 {
                    Spacer(minLength: AppSpacing.small)
                    Text(count, format: .number)
                        .appTypography(.metadata, lineSpacing: 0)
                        .foregroundStyle(AppColor.textMuted)
                        .accessibilityHidden(true)
                }
            }
            content()
        }
        .padding(.vertical, AppSpacing.medium)
    }
}

struct RecipeDetailIngredientsCard: View {
    let items: [Recipe.Ingredient]
    @Environment(\.locale) private var locale

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                ingredientRow(item)
                    .padding(.vertical, AppSpacing.small)
                if index < items.count - 1 {
                    Rectangle()
                        .fill(AppColor.borderSubtle.opacity(0.5))
                        .frame(height: AppBorder.hairline)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, AppSpacing.medium)
        .padding(.vertical, AppSpacing.xxSmall)
        .background {
            cardShape
                .fill(AppColor.surfaceRaised)
                .overlay {
                    cardShape.strokeBorder(
                        AppColor.borderSubtle.opacity(0.75),
                        lineWidth: AppBorder.hairline
                    )
                }
                .appShadow(.surfaceFloating)
        }
    }

    private func ingredientRow(_ item: Recipe.Ingredient) -> some View {
        let substitutesText = RecipeDisplayFormat.ingredientSubstitutes(item.substitutes, locale: locale)
        let amount = RecipeDisplayFormat.ingredientAmount(item, locale: locale)

        return VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: AppSpacing.xSmall) {
                    Text(item.name)
                        .appTypography(.body, lineSpacing: 0)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize()
                    Spacer(minLength: AppSpacing.small)
                    Text(amount)
                        .appTypography(.quantity, lineSpacing: 0)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize()
                }

                // 长数量或大字号改为上下排列，避免数量截断或挤压食材名。
                VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                    Text(item.name)
                        .appTypography(.body)
                        .foregroundStyle(AppColor.textPrimary)
                    Text(amount)
                        .appTypography(.quantity)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let substitutesText {
                Text(substitutesText)
                    .appTypography(.caption, lineSpacing: 0)
                    .foregroundStyle(AppColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recipe-detail-ingredient-" + item.name)
    }
}

struct RecipeDetailEquipmentChips: View {
    let recipe: Recipe
    @Environment(\.locale) private var locale

    var body: some View {
        let equipmentChips: [String] = recipe.equipment.map { equipment in
            guard let substitute = equipment.substitute, !substitute.isEmpty else {
                return equipment.name
            }
            return equipment.name + String(
                format: RecipeDisplayFormat.localized("recipeDetail.equipment.inlineSubstituteFormat", locale: locale),
                locale: locale,
                substitute
            )
        } + recipe.tools.map(\.name)

        AppFlowLayout(spacing: AppSpacing.xSmall) {
            ForEach(Array(equipmentChips.enumerated()), id: \.offset) { _, label in
                Text(label)
                    .appTypography(.callout, lineSpacing: 0)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AppSpacing.small + 2)
                    .padding(.vertical, 7)
                    .background(
                        AppColor.surfaceSubtle.opacity(0.55),
                        in: RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
                            .strokeBorder(
                                AppColor.borderSubtle.opacity(0.55),
                                lineWidth: AppBorder.hairline
                            )
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("recipe-detail-equipment")
    }
}

struct RecipeDetailStepList: View {
    struct Entry: Identifiable {
        let id: UUID
        let orderNumber: Int
        let step: String
        let details: String
        let timers: [Recipe.Timer]
        let tips: [String]
    }

    let recipe: Recipe
    let entries: [Entry]
    let accented: Bool
    let accessibilityPrefix: String
    var onTapUsage: ((Recipe.IngredientUsage) -> Void)? = nil
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                HStack(alignment: .top, spacing: AppSpacing.small) {
                    stepNumberBadge(number: entry.orderNumber.formatted(.number.locale(locale)))
                    RecipeStepContent(
                        title: entry.step,
                        details: entry.details,
                        usages: recipe.ingredientUsages(forStep: entry.step),
                        timers: entry.timers.filter { $0.seconds > 0 },
                        tips: entry.tips,
                        showsUsageTags: true,
                        emphasizesTitle: true,
                        usesPillQuantityTags: true,
                        showsStepTimers: true,
                        onTapUsage: onTapUsage
                    )
                }
                .padding(.vertical, AppSpacing.regular)
                .accessibilityIdentifier(accessibilityPrefix + entry.id.uuidString)

                if index < entries.count - 1 {
                    Rectangle()
                        .fill(AppColor.borderSubtle.opacity(0.45))
                        .frame(height: AppBorder.hairline)
                        .padding(.leading, AppDetailHeroLayout.stepBadgeSize + AppSpacing.small)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func stepNumberBadge(number: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppSpacing.xSmall, style: .continuous)
        return Text(number)
            .appTypography(.detailStepNumber, lineSpacing: 0)
            .foregroundStyle(accented ? AppColor.textPrimary : AppColor.textSecondary)
            .frame(
                minWidth: AppDetailHeroLayout.stepBadgeSize,
                minHeight: AppDetailHeroLayout.stepBadgeSize
            )
            .background(
                accented
                    ? AppColor.surfaceSubtle
                    : AppColor.surfaceSubtle.opacity(0.6),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    AppColor.borderSubtle.opacity(accented ? 0.95 : 0.65),
                    lineWidth: AppBorder.hairline
                )
            }
            .padding(.top, 1)
            .accessibilityHidden(true)
    }
}

struct RecipeDetailTipsCard: View {
    let tips: [String]

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                HStack(alignment: .top, spacing: AppSpacing.xSmall) {
                    AppIconView(
                        icon: .starFour,
                        size: 15,
                        isDecorative: true,
                        tint: AppColor.iconPrimary
                    )
                    .padding(.top, 3)
                    Text(tip)
                        .appTypography(.callout)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(AppSpacing.medium)
        .background {
            cardShape
                .fill(AppColor.surfaceSubtle.opacity(0.65))
                .overlay {
                    cardShape.strokeBorder(
                        AppColor.borderSubtle.opacity(0.75),
                        lineWidth: AppBorder.hairline
                    )
                }
        }
    }
}
