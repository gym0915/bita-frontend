/**
 * [INPUT]: depends on Recipe from Core/Domain/Recipe; depends on RecipeStepContent and RecipeDisplayFormat from Features/RecipeDetail; depends on QiShiFlowLayout, QiShiIconView, QiShiColor, QiShiTypography, QiShiSpacing, QiShiRadius, QiShiBorder, QiShiShadow, QiShiDetailHeroLayout from Core/DesignSystem
 * [OUTPUT]: 提供详情章节、食材卡、器具和步骤列表；步骤列表转发用量点击。
 * [POS]: renders the structured magazine-style content cards inside RecipeDetailView's warm-paper sheet
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct RecipeDetailSectionContainer<Content: View>: View {
    let title: LocalizedStringKey
    let icon: QiShiIcon
    var count: Int? = nil
    let identifier: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
            HStack(spacing: QiShiSpacing.xSmall) {
                QiShiIconView(
                    icon: icon,
                    size: 15,
                    isDecorative: true,
                    tint: QiShiColor.iconPrimary,
                    usesExpressiveAsset: false
                )
                .frame(width: 28, height: 28)
                .background(QiShiColor.surfaceSubtle.opacity(0.6), in: Circle())

                Text(title)
                    .qiShiTypography(.title, lineSpacing: 0)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("recipe-detail-section-" + identifier)

                if let count, count > 0 {
                    Spacer(minLength: QiShiSpacing.small)
                    Text(count, format: .number)
                        .qiShiTypography(.metadata, lineSpacing: 0)
                        .foregroundStyle(QiShiColor.textMuted)
                        .accessibilityHidden(true)
                }
            }
            content()
        }
        .padding(.vertical, QiShiSpacing.medium)
    }
}

struct RecipeDetailIngredientsCard: View {
    let items: [Recipe.Ingredient]
    @Environment(\.locale) private var locale

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                ingredientRow(item)
                    .padding(.vertical, QiShiSpacing.small)
                if index < items.count - 1 {
                    Rectangle()
                        .fill(QiShiColor.borderSubtle.opacity(0.5))
                        .frame(height: QiShiBorder.hairline)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, QiShiSpacing.medium)
        .padding(.vertical, QiShiSpacing.xxSmall)
        .background {
            cardShape
                .fill(QiShiColor.surfaceRaised)
                .overlay {
                    cardShape.strokeBorder(
                        QiShiColor.borderSubtle.opacity(0.75),
                        lineWidth: QiShiBorder.hairline
                    )
                }
                .qiShiShadow(.surfaceFloating)
        }
    }

    private func ingredientRow(_ item: Recipe.Ingredient) -> some View {
        let substitutes = item.substitutes
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let amount = RecipeDisplayFormat.ingredientAmount(item, locale: locale)

        return VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.xSmall) {
                    Text(item.name)
                        .qiShiTypography(.body, lineSpacing: 0)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .fixedSize()
                    Spacer(minLength: QiShiSpacing.small)
                    Text(amount)
                        .qiShiTypography(.quantity, lineSpacing: 0)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .fixedSize()
                }

                // 长数量或大字号改为上下排列，避免数量截断或挤压食材名。
                VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                    Text(item.name)
                        .qiShiTypography(.body)
                        .foregroundStyle(QiShiColor.textPrimary)
                    Text(amount)
                        .qiShiTypography(.quantity)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !substitutes.isEmpty {
                let prefix = RecipeDisplayFormat.localized("recipeDetail.ingredient.substitutePrefix", locale: locale)
                Text(prefix + substitutes.joined(separator: locale.language.languageCode == .english ? ", " : "、"))
                    .qiShiTypography(.caption, lineSpacing: 0)
                    .foregroundStyle(QiShiColor.textMuted)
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

        QiShiFlowLayout(spacing: QiShiSpacing.xSmall) {
            ForEach(Array(equipmentChips.enumerated()), id: \.offset) { _, label in
                Text(label)
                    .qiShiTypography(.callout, lineSpacing: 0)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, QiShiSpacing.small + 2)
                    .padding(.vertical, 7)
                    .background(
                        QiShiColor.surfaceSubtle.opacity(0.55),
                        in: RoundedRectangle(cornerRadius: QiShiRadius.controlRegular, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: QiShiRadius.controlRegular, style: .continuous)
                            .strokeBorder(
                                QiShiColor.borderSubtle.opacity(0.55),
                                lineWidth: QiShiBorder.hairline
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
                HStack(alignment: .top, spacing: QiShiSpacing.small) {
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
                .padding(.vertical, QiShiSpacing.regular)
                .accessibilityIdentifier(accessibilityPrefix + entry.id.uuidString)

                if index < entries.count - 1 {
                    Rectangle()
                        .fill(QiShiColor.borderSubtle.opacity(0.45))
                        .frame(height: QiShiBorder.hairline)
                        .padding(.leading, QiShiDetailHeroLayout.stepBadgeSize + QiShiSpacing.small)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func stepNumberBadge(number: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: QiShiSpacing.xSmall, style: .continuous)
        return Text(number)
            .qiShiTypography(.detailStepNumber, lineSpacing: 0)
            .foregroundStyle(accented ? QiShiColor.textPrimary : QiShiColor.textSecondary)
            .frame(
                minWidth: QiShiDetailHeroLayout.stepBadgeSize,
                minHeight: QiShiDetailHeroLayout.stepBadgeSize
            )
            .background(
                accented
                    ? QiShiColor.surfaceSubtle
                    : QiShiColor.surfaceSubtle.opacity(0.6),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    QiShiColor.borderSubtle.opacity(accented ? 0.95 : 0.65),
                    lineWidth: QiShiBorder.hairline
                )
            }
            .padding(.top, 1)
            .accessibilityHidden(true)
    }
}

struct RecipeDetailTipsCard: View {
    let tips: [String]

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                HStack(alignment: .top, spacing: QiShiSpacing.xSmall) {
                    QiShiIconView(
                        icon: .starFour,
                        size: 15,
                        isDecorative: true,
                        tint: QiShiColor.iconPrimary
                    )
                    .padding(.top, 3)
                    Text(tip)
                        .qiShiTypography(.callout)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(QiShiSpacing.medium)
        .background {
            cardShape
                .fill(QiShiColor.surfaceSubtle.opacity(0.65))
                .overlay {
                    cardShape.strokeBorder(
                        QiShiColor.borderSubtle.opacity(0.75),
                        lineWidth: QiShiBorder.hairline
                    )
                }
        }
    }
}
