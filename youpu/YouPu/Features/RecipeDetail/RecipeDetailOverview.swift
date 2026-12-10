/**
 * [INPUT]: 依赖通用布局 Token； depends on Recipe from Core/Domain/Recipe; depends on RecipeDisplayFormat from RecipeStepPresentation; depends on QiShiFlowLayout, QiShiIconView, QiShiColor, QiShiTypography, QiShiSpacing, QiShiRadius, QiShiBorder, QiShiShadow from Core/DesignSystem
 * [OUTPUT]: provides RecipeDetailOverview unified editorial dashboard card and cuisine tag strip
 * [POS]: renders the structured metadata summary directly beneath the recipe title inside RecipeDetailView
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct RecipeDetailOverview: View {
    let recipe: Recipe
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var metricNumberSize: CGFloat = 24

    private var trimmedDifficulty: String? {
        let value = recipe.difficulty.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
            if !recipe.cuisineTags.isEmpty {
                QiShiFlowLayout(spacing: QiShiSpacing.xSmall) {
                    tags(recipe.cuisineTags)
                }
            }

            unifiedDashboardCard
        }
        .padding(.top, QiShiSpacing.small)
        .padding(.bottom, QiShiSpacing.medium)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-detail-overview")
    }

    private var unifiedDashboardCard: some View {
        let cardShape = RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    accessibleMetricRow(
                        label: "recipeDetail.summary.time",
                        icon: .recipeTime,
                        value: RecipeDisplayFormat.totalTime(recipe.time, locale: locale),
                        numeric: true,
                        id: "time"
                    )
                    horizontalHairline
                    accessibleMetricRow(
                        label: "recipeDetail.summary.servings",
                        icon: .recipeServings,
                        value: RecipeDisplayFormat.servings(recipe.servings, locale: locale),
                        numeric: true,
                        id: "servings"
                    )
                    if let difficulty = trimmedDifficulty {
                        horizontalHairline
                        accessibleMetricRow(
                            label: "recipeDetail.summary.difficulty",
                            icon: .calorieLog,
                            value: difficulty,
                            numeric: false,
                            id: "difficulty"
                        )
                    }
                    horizontalHairline
                    flavorRow
                }
            } else {
                HStack(spacing: 0) {
                    metricCell(
                        label: "recipeDetail.summary.time",
                        icon: .recipeTime,
                        value: RecipeDisplayFormat.totalTime(recipe.time, locale: locale),
                        numeric: true,
                        id: "time"
                    )
                    verticalHairline
                    metricCell(
                        label: "recipeDetail.summary.servings",
                        icon: .recipeServings,
                        value: RecipeDisplayFormat.servings(recipe.servings, locale: locale),
                        numeric: true,
                        id: "servings"
                    )
                    if let difficulty = trimmedDifficulty {
                        verticalHairline
                        metricCell(
                            label: "recipeDetail.summary.difficulty",
                            icon: .calorieLog,
                            value: difficulty,
                            numeric: false,
                            id: "difficulty"
                        )
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                horizontalHairline

                flavorRow
            }
        }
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

    private var flavor: String {
        let values = [recipe.flavor.taste, recipe.flavor.mouthfeel].compactMap { value in
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil as String? }
            return value
        }
        return values.isEmpty
            ? RecipeDisplayFormat.localized("recipeDetail.flavorUnavailable", locale: locale)
            : values.joined(separator: " · ")
    }

    private func metricCell(
        label: LocalizedStringKey,
        icon: QiShiIcon,
        value: String,
        numeric: Bool,
        id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
            HStack(spacing: QiShiSpacing.xxSmall) {
                QiShiIconView(
                    icon: icon,
                    size: QiShiIconSize.small,
                    isDecorative: true,
                    tint: QiShiColor.iconPrimary
                )
                Text(label)
                    .qiShiTypography(.caption, lineSpacing: 0)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .lineLimit(1)
            }
            Text(metricValue(value, numeric: numeric))
                .qiShiTypography(.bodyEmphasized, lineSpacing: 0)
                .foregroundStyle(QiShiColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, QiShiSpacing.xxSmall)
        }
        .padding(.horizontal, QiShiSpacing.regular)
        .padding(.vertical, QiShiSpacing.regular)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
        .accessibilityIdentifier("recipe-detail-" + id)
    }

    private func accessibleMetricRow(
        label: LocalizedStringKey,
        icon: QiShiIcon,
        value: String,
        numeric: Bool,
        id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
            HStack(spacing: QiShiSpacing.xSmall) {
                QiShiIconView(
                    icon: icon,
                    size: QiShiDetailHeroLayout.metricIconSize,
                    isDecorative: true,
                    tint: QiShiColor.iconPrimary
                )
                Text(label)
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)
            }
            Text(metricValue(value, numeric: numeric))
                .qiShiTypography(.bodyEmphasized)
                .foregroundStyle(QiShiColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(QiShiSpacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
        .accessibilityIdentifier("recipe-detail-" + id)
    }

    private var flavorRow: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                    HStack(spacing: QiShiSpacing.xSmall) {
                        QiShiIconView(
                            icon: .recipeMouthfeel,
                            size: QiShiDetailHeroLayout.metricIconSize,
                            isDecorative: true,
                            tint: QiShiColor.iconPrimary
                        )
                        Text("recipeDetail.summary.mouthfeel")
                            .qiShiTypography(.caption)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                    Text(flavor)
                        .qiShiTypography(.bodyEmphasized)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.small) {
                    HStack(spacing: QiShiSpacing.xxSmall) {
                        QiShiIconView(
                            icon: .recipeMouthfeel,
                            size: QiShiIconSize.small,
                            isDecorative: true,
                            tint: QiShiColor.iconPrimary
                        )
                        Text("recipeDetail.summary.mouthfeel")
                            .qiShiTypography(.caption, lineSpacing: 0)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                    .fixedSize()

                    Text(flavor)
                        .qiShiTypography(.callout)
                        .fontWeight(.medium)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, QiShiSpacing.regular)
        .padding(.vertical, QiShiSpacing.small + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("recipeDetail.summary.mouthfeel"))
        .accessibilityValue(Text(flavor))
        .accessibilityIdentifier("recipe-detail-flavor")
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(QiShiColor.borderSubtle.opacity(0.65))
            .frame(width: QiShiBorder.hairline)
            .padding(.vertical, QiShiSpacing.small)
            .accessibilityHidden(true)
    }

    private var horizontalHairline: some View {
        Rectangle()
            .fill(QiShiColor.borderSubtle.opacity(0.65))
            .frame(height: QiShiBorder.hairline)
            .padding(.horizontal, QiShiSpacing.regular)
            .accessibilityHidden(true)
    }

    private func metricValue(_ value: String, numeric: Bool) -> AttributedString {
        var result = AttributedString(value)
        guard numeric else { return result }
        // 保留原文单位、约数和人数区间，只给数字应用品牌字体，避免改变中文单位字体。
        let expression = try? NSRegularExpression(pattern: "[0-9]+(?:[.,/–−-][0-9]+)*")
        for match in expression?.matches(in: value, range: NSRange(value.startIndex..., in: value)) ?? [] {
            if let stringRange = Range(match.range, in: value), let range = Range(stringRange, in: result) {
                result[range].font = QiShiTypography.font(.detailMetricNumber, locale: locale, scaledSize: metricNumberSize)
            }
        }
        return result
    }

    private func tags(_ values: [String]) -> some View {
        ForEach(Array(values.enumerated()), id: \.offset) { _, value in
            Text(verbatim: value)
                .qiShiTypography(.caption, lineSpacing: 0)
                .foregroundStyle(QiShiColor.textSecondary)
                .padding(.horizontal, QiShiSpacing.small)
                .padding(.vertical, 5)
                .background(QiShiColor.surfaceSubtle.opacity(0.55), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(QiShiColor.borderSubtle.opacity(0.65), lineWidth: QiShiBorder.hairline)
                }
        }
    }
}
