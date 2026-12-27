/**
 * [INPUT]: 依赖 SwiftUI、CookingList、RecipeDisplayFormat、RecipeArtworkView、RecipeStepContent、CookingStepTimerContent 与设计系统 Token。
 * [OUTPUT]: 提供 CookingDishGroupView、CookingStepDetailView、CookingStepNumberBadge、CookingStepSeparator 与 CookingDishSeparator。
 * [POS]: Features/CookingList 中准备与制作页签共用的菜品分组头部和步骤内容组件。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct CookingDishGroupView<Content: View>: View {
    let dish: CookingList.DishSnapshot
    let index: Int
    var hidesContentGuide: Bool = false
    var durationMinutes: Int? = nil
    let durationIdentifier: String
    let isSourceMissing: Bool
    var onRemove: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            HStack(alignment: .top, spacing: AppSpacing.regular) {
                RecipeArtworkView(
                    recipeID: dish.sourceRecipeID,
                    variant: .thumbnail,
                    imagePath: dish.imagePath
                )
                .frame(width: AppSpacing.xxLarge, height: AppSpacing.xxLarge)

                HStack(alignment: .top, spacing: AppSpacing.small) {
                    VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                        HStack(alignment: .top, spacing: AppSpacing.small) {
                            Text(dish.name)
                                .appTypography(.recipeCardTitle)
                                .foregroundStyle(AppColor.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("cooking-dish-title-\(index)")

                            if let durationMinutes {
                                Text(AppFormat.duration(minutes: Double(durationMinutes), locale: locale))
                                    .appTypography(.metadata)
                                    .foregroundStyle(AppColor.textMuted)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .accessibilityIdentifier(durationIdentifier)
                            }
                        }

                        if !RecipeCategory.label(dish.effectiveCategory).isEmpty {
                            let category = RecipeCategory.label(dish.effectiveCategory)
                            Text(LocalizedStringKey(category))
                                .appTypography(.metadata)
                                .foregroundStyle(AppColor.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let onRemove {
                        Button(role: .destructive, action: onRemove) {
                            AppIconView(
                                icon: .deleteMenu,
                                size: AppIconSize.small,
                                isDecorative: true,
                                tint: AppColor.textMuted
                            )
                            .frame(width: AppTouchTarget.minimum, height: AppTouchTarget.minimum)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(y: -AppSpacing.small)
                        .accessibilityLabel(Text("cookingList.remove"))
                        .accessibilityIdentifier("cooking-remove-\(index)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isSourceMissing {
                Text("cookingList.source.missing")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AppSpacing.small)
                    .background(AppColor.surfaceRaised, in: RoundedRectangle(cornerRadius: AppRadius.controlSmall))
                    .accessibilityIdentifier("cooking-source-missing-\(index)")
            }

            if hidesContentGuide {
                content()
            } else {
                content()
                    .padding(.leading, AppSpacing.regular)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(AppColor.borderSubtle)
                            .frame(width: AppBorder.hairline)
                    }
            }
        }
        .padding(.bottom, AppSpacing.large)
    }
}

struct CookingStepDetailView: View {
    let title: String
    let details: String
    let usages: [Recipe.IngredientUsage]
    let utensils: [String]
    let timers: [Recipe.Timer]
    let tips: [String]
    let highlights: [String]
    let timerKey: String
    let destination: CookingCountdownStore.Destination
    let countdownStore: CookingCountdownStore

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            Text(title)
                .appTypography(.body)
                .fontWeight(.regular)
                .accessibilityAddTraits(.isHeader)

            if !usages.isEmpty {
                metadataLine(systemImage: "leaf", text: ingredientUsageText(usages))
            }

            if !utensils.isEmpty {
                metadataLine(
                    systemImage: "frying.pan",
                    text: AttributedString(
                        utensils.joined(separator: locale.language.languageCode == .chinese ? "，" : ", ")
                    )
                )
            }

            if timers.contains(where: { $0.seconds > 0 }) {
                CookingStepTimerContent(
                    details: details,
                    timers: timers,
                    highlights: highlights,
                    keyPrefix: timerKey,
                    destination: destination,
                    store: countdownStore
                )
                RecipeTipList(tips: tips)
            } else {
                RecipeStepContent(
                    title: "",
                    details: details,
                    usages: [],
                    timers: timers,
                    tips: tips,
                    highlights: highlights
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ingredientUsageText(_ usages: [Recipe.IngredientUsage]) -> AttributedString {
        let separator = locale.language.languageCode == .chinese ? "，" : ", "
        var result = AttributedString()

        for (index, usage) in usages.enumerated() {
            if index > 0 {
                var separatorText = AttributedString(separator)
                separatorText.foregroundColor = AppColor.textSecondary
                result += separatorText
            }

            var name = AttributedString(usage.name + " ")
            name.foregroundColor = AppColor.textSecondary
            result += name

            var amount = AttributedString(
                RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale)
            )
            amount.foregroundColor = AppColor.textPrimary
            result += amount
        }

        return result
    }

    private func metadataLine(systemImage: String, text: AttributedString) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.xSmall) {
            Image(systemName: systemImage)
                .font(AppTypography.symbolFont(13, weight: .regular))
                .foregroundStyle(AppColor.textMuted)
                .frame(width: 16, alignment: .center)
                .padding(.top, 3)
                .accessibilityHidden(true)
            Text(text)
                .appTypography(.callout)
                .foregroundStyle(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct CookingStepNumberBadge: View {
    let number: Int

    @Environment(\.locale) private var locale

    var body: some View {
        Text(number, format: .number.locale(locale))
            .appTypography(.metadata)
            .fontWeight(.medium)
            .foregroundStyle(AppColor.textSecondary)
            .frame(width: AppIconSize.medium, height: AppIconSize.medium)
            .background(
                AppColor.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: AppRadius.controlSmall, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

struct CookingStepSeparator: View {
    var body: some View {
        Rectangle()
            .fill(AppColor.borderSubtle)
            .frame(height: AppBorder.hairline)
            .padding(.leading, AppIconSize.medium + AppSpacing.small)
            .accessibilityHidden(true)
    }
}

struct CookingDishSeparator: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: AppBorder.standard / 2))
                path.addLine(to: CGPoint(x: geometry.size.width, y: AppBorder.standard / 2))
            }
            .stroke(
                AppColor.borderSubtle.opacity(0.85),
                style: StrokeStyle(
                    lineWidth: AppBorder.standard,
                    dash: [AppSpacing.xSmall, AppSpacing.xSmall]
                )
            )
        }
        .frame(height: AppBorder.standard)
        .padding(.vertical, AppSpacing.xSmall)
        .accessibilityHidden(true)
    }
}
