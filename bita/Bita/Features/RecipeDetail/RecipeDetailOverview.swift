/**
 * [INPUT]: 依赖通用布局 Token； depends on Recipe from Core/Domain/Recipe; depends on RecipeDisplayFormat from RecipeStepPresentation; depends on AppFlowLayout, AppIconView, AppColor, AppTypography, AppSpacing, AppRadius, AppBorder, AppShadow from Core/DesignSystem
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
        VStack(alignment: .leading, spacing: AppSpacing.regular) {
            if !recipe.cuisineTags.isEmpty {
                AppFlowLayout(spacing: AppSpacing.xSmall) {
                    tags(recipe.cuisineTags)
                }
            }

            unifiedDashboardCard
        }
        .padding(.top, AppSpacing.small)
        .padding(.bottom, AppSpacing.medium)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-detail-overview")
    }

    private var unifiedDashboardCard: some View {
        let cardShape = RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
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
        icon: AppIcon,
        value: String,
        numeric: Bool,
        id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
            HStack(spacing: AppSpacing.xxSmall) {
                AppIconView(
                    icon: icon,
                    size: AppIconSize.small,
                    isDecorative: true,
                    tint: AppColor.iconPrimary
                )
                Text(label)
                    .appTypography(.caption, lineSpacing: 0)
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(1)
            }
            Text(metricValue(value, numeric: numeric))
                .appTypography(.bodyEmphasized, lineSpacing: 0)
                .foregroundStyle(AppColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, AppSpacing.xxSmall)
        }
        .padding(.horizontal, AppSpacing.regular)
        .padding(.vertical, AppSpacing.regular)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
        .accessibilityIdentifier("recipe-detail-" + id)
    }

    private func accessibleMetricRow(
        label: LocalizedStringKey,
        icon: AppIcon,
        value: String,
        numeric: Bool,
        id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
            HStack(spacing: AppSpacing.xSmall) {
                AppIconView(
                    icon: icon,
                    size: AppDetailHeroLayout.metricIconSize,
                    isDecorative: true,
                    tint: AppColor.iconPrimary
                )
                Text(label)
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
            }
            Text(metricValue(value, numeric: numeric))
                .appTypography(.bodyEmphasized)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppSpacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(value))
        .accessibilityIdentifier("recipe-detail-" + id)
    }

    private var flavorRow: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                    HStack(spacing: AppSpacing.xSmall) {
                        AppIconView(
                            icon: .recipeMouthfeel,
                            size: AppDetailHeroLayout.metricIconSize,
                            isDecorative: true,
                            tint: AppColor.iconPrimary
                        )
                        Text("recipeDetail.summary.mouthfeel")
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    Text(flavor)
                        .appTypography(.bodyEmphasized)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: AppSpacing.small) {
                    HStack(spacing: AppSpacing.xxSmall) {
                        AppIconView(
                            icon: .recipeMouthfeel,
                            size: AppIconSize.small,
                            isDecorative: true,
                            tint: AppColor.iconPrimary
                        )
                        Text("recipeDetail.summary.mouthfeel")
                            .appTypography(.caption, lineSpacing: 0)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    .fixedSize()

                    Text(flavor)
                        .appTypography(.callout)
                        .fontWeight(.medium)
                        .foregroundStyle(AppColor.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, AppSpacing.regular)
        .padding(.vertical, AppSpacing.small + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("recipeDetail.summary.mouthfeel"))
        .accessibilityValue(Text(flavor))
        .accessibilityIdentifier("recipe-detail-flavor")
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(AppColor.borderSubtle.opacity(0.65))
            .frame(width: AppBorder.hairline)
            .padding(.vertical, AppSpacing.small)
            .accessibilityHidden(true)
    }

    private var horizontalHairline: some View {
        Rectangle()
            .fill(AppColor.borderSubtle.opacity(0.65))
            .frame(height: AppBorder.hairline)
            .padding(.horizontal, AppSpacing.regular)
            .accessibilityHidden(true)
    }

    private func metricValue(_ value: String, numeric: Bool) -> AttributedString {
        var result = AttributedString(value)
        guard numeric else { return result }
        // 保留原文单位、约数和人数区间，只给数字应用品牌字体，避免改变中文单位字体。
        let expression = try? NSRegularExpression(pattern: "[0-9]+(?:[.,/–−-][0-9]+)*")
        for match in expression?.matches(in: value, range: NSRange(value.startIndex..., in: value)) ?? [] {
            if let stringRange = Range(match.range, in: value), let range = Range(stringRange, in: result) {
                result[range].font = AppTypography.font(.detailMetricNumber, locale: locale, scaledSize: metricNumberSize)
            }
        }
        return result
    }

    private func tags(_ values: [String]) -> some View {
        ForEach(Array(values.enumerated()), id: \.offset) { _, value in
            Text(verbatim: value)
                .appTypography(.caption, lineSpacing: 0)
                .foregroundStyle(AppColor.textSecondary)
                .padding(.horizontal, AppSpacing.small)
                .padding(.vertical, 5)
                .background(AppColor.surfaceSubtle.opacity(0.55), in: Capsule())
                .overlay {
                    Capsule()
                        .strokeBorder(AppColor.borderSubtle.opacity(0.65), lineWidth: AppBorder.hairline)
                }
        }
    }
}
