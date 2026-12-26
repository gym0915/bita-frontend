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
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            HStack(alignment: .top, spacing: QiShiSpacing.regular) {
                RecipeArtworkView(
                    recipeID: dish.sourceRecipeID,
                    variant: .thumbnail,
                    imagePath: dish.imagePath
                )
                .frame(width: QiShiSpacing.xxLarge, height: QiShiSpacing.xxLarge)

                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                        HStack(alignment: .top, spacing: QiShiSpacing.small) {
                            Text(dish.name)
                                .qiShiTypography(.recipeCardTitle)
                                .foregroundStyle(QiShiColor.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("cooking-dish-title-\(index)")

                            if let durationMinutes {
                                Text(QiShiFormat.duration(minutes: Double(durationMinutes), locale: locale))
                                    .qiShiTypography(.metadata)
                                    .foregroundStyle(QiShiColor.textMuted)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .accessibilityIdentifier(durationIdentifier)
                            }
                        }

                        if !RecipeCategory.label(dish.effectiveCategory).isEmpty {
                            let category = RecipeCategory.label(dish.effectiveCategory)
                            Text(LocalizedStringKey(category))
                                .qiShiTypography(.metadata)
                                .foregroundStyle(QiShiColor.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let onRemove {
                        Button(role: .destructive, action: onRemove) {
                            QiShiIconView(
                                icon: .deleteMenu,
                                size: QiShiIconSize.small,
                                isDecorative: true,
                                tint: QiShiColor.textMuted
                            )
                            .frame(width: QiShiTouchTarget.minimum, height: QiShiTouchTarget.minimum)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(y: -QiShiSpacing.small)
                        .accessibilityLabel(Text("cookingList.remove"))
                        .accessibilityIdentifier("cooking-remove-\(index)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isSourceMissing {
                Text("cookingList.source.missing")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(QiShiSpacing.small)
                    .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: QiShiRadius.controlSmall))
                    .accessibilityIdentifier("cooking-source-missing-\(index)")
            }

            if hidesContentGuide {
                content()
            } else {
                content()
                    .padding(.leading, QiShiSpacing.regular)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(QiShiColor.borderSubtle)
                            .frame(width: QiShiBorder.hairline)
                    }
            }
        }
        .padding(.bottom, QiShiSpacing.large)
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
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            Text(title)
                .qiShiTypography(.body)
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
                separatorText.foregroundColor = QiShiColor.textSecondary
                result += separatorText
            }

            var name = AttributedString(usage.name + " ")
            name.foregroundColor = QiShiColor.textSecondary
            result += name

            var amount = AttributedString(
                RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale)
            )
            amount.foregroundColor = QiShiColor.textPrimary
            result += amount
        }

        return result
    }

    private func metadataLine(systemImage: String, text: AttributedString) -> some View {
        HStack(alignment: .top, spacing: QiShiSpacing.xSmall) {
            Image(systemName: systemImage)
                .font(QiShiTypography.symbolFont(13, weight: .regular))
                .foregroundStyle(QiShiColor.textMuted)
                .frame(width: 16, alignment: .center)
                .padding(.top, 3)
                .accessibilityHidden(true)
            Text(text)
                .qiShiTypography(.callout)
                .foregroundStyle(QiShiColor.textSecondary)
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
            .qiShiTypography(.metadata)
            .fontWeight(.medium)
            .foregroundStyle(QiShiColor.textSecondary)
            .frame(width: QiShiIconSize.medium, height: QiShiIconSize.medium)
            .background(
                QiShiColor.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: QiShiRadius.controlSmall, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

struct CookingStepSeparator: View {
    var body: some View {
        Rectangle()
            .fill(QiShiColor.borderSubtle)
            .frame(height: QiShiBorder.hairline)
            .padding(.leading, QiShiIconSize.medium + QiShiSpacing.small)
            .accessibilityHidden(true)
    }
}

struct CookingDishSeparator: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: QiShiBorder.standard / 2))
                path.addLine(to: CGPoint(x: geometry.size.width, y: QiShiBorder.standard / 2))
            }
            .stroke(
                QiShiColor.borderSubtle.opacity(0.85),
                style: StrokeStyle(
                    lineWidth: QiShiBorder.standard,
                    dash: [QiShiSpacing.xSmall, QiShiSpacing.xSmall]
                )
            )
        }
        .frame(height: QiShiBorder.standard)
        .padding(.vertical, QiShiSpacing.xSmall)
        .accessibilityHidden(true)
    }
}
