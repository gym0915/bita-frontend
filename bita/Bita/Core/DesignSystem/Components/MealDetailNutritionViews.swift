/**
 * [INPUT]: 依赖营养快照、AppSession 触觉和设计系统。
 * [OUTPUT]: 提供食物与食材编辑入口、未吃标记及可展开的单菜营养和食材明细。
 * [POS]: 食记详情传入编辑回调。拍照预览使用只读模式。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct MealFoodIngredient {
    var id = UUID()
    let name: String
    let category: String?
    var emoji: String? = nil
    var intakeGrams: Double? = nil
    var role: String
    var isUneaten = false
    var preparedGrams: Double? = nil
    var isManualGrams = false

    var displayName: String {
        name
    }

    var roleLabelKey: LocalizedStringKey? {
        switch role {
        case "main": "mealDetail.ingredientRole.main"
        case "supporting": "mealDetail.ingredientRole.supporting"
        case "seasoning": "mealDetail.ingredientRole.seasoning"
        default: nil
        }
    }
}

extension MealFoodIngredient {
    init(_ ingredient: MealNutritionSnapshot.Ingredient, foodEaten: Bool) {
        let isUneaten = !foodEaten || !ingredient.eaten
        self.init(id: ingredient.id, name: ingredient.name, category: ingredient.category, emoji: ingredient.emoji,
                  intakeGrams: ingredient.estimatedEatenGrams,
                  role: ingredient.role, isUneaten: isUneaten, preparedGrams: ingredient.estimatedRetainedGrams,
                  isManualGrams: ingredient.isManualGrams == true)
    }
}

struct MealFoodNutrition {
    let energy: Double?
    let protein: Double?
    let fat: Double?
    let carbs: Double?
    let fiber: Double?
}

struct MealFoodRow: View {
    let name: String
    let quantity: String
    let emoji: String?
    let ingredients: [MealFoodIngredient]
    var nutrition: MealFoodNutrition? = nil
    let identifier: String
    let titleStyle: AppTypographyStyle
    var usesCompactNutrition = false
    var showsNutritionSummary = true
    var isUneaten = false
    var editingID: UUID?
    var foodID: UUID?
    var onEdit: ((UUID?) -> Void)?
    @State private var isExpanded = false
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summary: MealFoodNutrition? {
        showsNutritionSummary ? nutrition : nil
    }

    private var canExpand: Bool {
        summary != nil || !ingredients.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: onEdit == nil ? AppSpacing.regular : 0) {
            if let onEdit {
                HStack(alignment: .center, spacing: 0) {
                    Button { onEdit(nil) } label: {
                        titleContent
                            .padding(.trailing, canExpand ? AppSpacing.small : 0)
                            .frame(maxWidth: canExpand ? nil : .infinity, minHeight: AppTouchTarget.minimum, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PortionRowStyle(active: editingID != nil && editingID == foodID, isFood: true))
                    .layoutPriority(1)
                    .accessibilityIdentifier("\(identifier)-edit")
                    .accessibilityLabel(isUneaten ? Text("mealPortion.skipped \(name)") : Text("mealPortion.included \(name)"))
                    .accessibilityHint("mealPortion.editHint")
                    if canExpand {
                        Button(action: toggle) {
                            HStack(spacing: 0) {
                                Spacer(minLength: 0)
                                arrow
                                    .frame(width: AppTouchTarget.minimum, height: AppTouchTarget.minimum)
                            }
                            .frame(minWidth: AppTouchTarget.minimum, maxWidth: .infinity, minHeight: AppTouchTarget.minimum, alignment: .trailing)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, -10)
                        .accessibilityIdentifier("\(identifier)-toggle")
                        .accessibilityLabel(Text("mealPortion.detail \(name)"))
                        .accessibilityValue(Text(isExpanded ? "mealDetail.ingredientsExpanded" : "mealDetail.ingredientsCollapsed"))
                    }
                }
            } else if !canExpand {
                title
            } else {
                Button(action: toggle) {
                    HStack { title; arrow }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifier)
                .accessibilityValue(Text(isExpanded ? "mealDetail.ingredientsExpanded" : "mealDetail.ingredientsCollapsed"))
            }
            if isExpanded {
                if let summary {
                    nutritionSummary(summary)
                        .padding(.leading, AppSpacing.large)
                        .padding(.vertical, AppSpacing.small)
                }
                ForEach(Array(ingredients.enumerated()), id: \.offset) { index, item in
                    Group {
                        if let onEdit {
                            Button { onEdit(item.id) } label: {
                                ingredientLabel(item)
                                    .padding(.vertical, AppSpacing.xSmall)
                                    .frame(maxWidth: .infinity, minHeight: AppTouchTarget.minimum)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PortionRowStyle(active: editingID == item.id, isFood: false))
                            .accessibilityLabel(ingredientDescription(item))
                            .accessibilityHint("mealPortion.editHint")
                        } else {
                            ingredientLabel(item)
                        }
                    }
                    .padding(.leading, AppSpacing.large)
                    .accessibilityIdentifier("\(identifier)-ingredient-\(index)")
                }
            }
        }
        .onChange(of: isUneaten) { _, uneaten in
            if uneaten { isExpanded = false }
        }
    }

    private var arrow: some View {
        Image(systemName: "chevron.down")
            .font(AppTypography.symbolFont(12, weight: .semibold))
            .foregroundStyle(AppColor.iconSecondary)
            .rotationEffect(.degrees(isExpanded ? 180 : 0))
            .accessibilityHidden(true)
    }

    private func toggle() {
        if onEdit != nil { session?.emitFeedback(.selection) }
        withAnimation(AppMotion.transition(reduceMotion: reduceMotion)) { isExpanded.toggle() }
    }

    private func ingredientDescription(_ item: MealFoodIngredient) -> Text {
        let weight = item.intakeGrams.map(formattedGrams) ?? "—"
        return item.isUneaten
            ? Text("mealPortion.skippedWeight \(item.name) \(weight)")
            : Text("mealPortion.weight \(item.name) \(weight)")
    }

    private func ingredientLabel(_ item: MealFoodIngredient) -> some View {
        HStack(spacing: AppSpacing.xSmall) {
            if let emoji = item.emoji ?? item.category.flatMap({ MealIngredientCategory.emoji(for: $0) }) {
                Text(verbatim: emoji)
                    .font(AppTypography.symbolFont(AppIconSize.small))
                    .opacity(item.isUneaten ? 0.40 : 1)
                    .accessibilityHidden(true)
            }
            Text(verbatim: item.displayName)
                .foregroundStyle(item.isUneaten ? AppColor.textMuted : AppColor.textPrimary)
            if item.isUneaten { uneatenBadge }
            if onEdit == nil, let roleKey = item.roleLabelKey {
                Text(roleKey).appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
                    .padding(.horizontal, AppSpacing.small).padding(.vertical, AppSpacing.xxSmall)
                    .background(AppColor.surfaceSubtle, in: Capsule())
            }
            if nutrition != nil {
                Spacer(minLength: 0)
                let prefix = item.isManualGrams ? "" : "≈"
                Text(verbatim: item.intakeGrams.map { "\(prefix)\(formattedGrams($0)) g" } ?? "—")
                    .contentTransition(.numericText())
                    .appTypography(.quantity)
                    .foregroundStyle(item.isUneaten ? AppColor.textMuted : AppColor.textSecondary)
                    .fixedSize()
            }
        }
        .appTypography(.body)
    }

    private var uneatenBadge: some View {
        Text("mealPortion.uneaten")
            .font(AppTypography.microLabel(size: 11, weight: .medium))
            .foregroundStyle(AppColor.textSecondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(AppColor.surfaceSubtle, in: Capsule())
            .overlay { Capsule().strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.hairline) }
            .fixedSize()
    }

    private func formattedGrams(_ grams: Double) -> String {
        grams.formatted(.number.precision(.fractionLength(0)))
    }

    private var displayEmoji: String? {
        if let emoji, !emoji.isEmpty { return emoji }
        let lead = ingredients.first(where: { $0.role == "main" }) ?? ingredients.first
        if let ingredientEmoji = lead?.emoji, !ingredientEmoji.isEmpty { return ingredientEmoji }
        return lead?.category.flatMap { MealIngredientCategory.emoji(for: $0) }
    }

    private var titleContent: some View {
        HStack(alignment: .firstTextBaseline) {
            if let symbol = displayEmoji {
                Text(verbatim: symbol).opacity(isUneaten ? 0.42 : 1).accessibilityHidden(true)
            }
            Text(verbatim: isUneaten || summary != nil ? name : quantity.trimmingCharacters(in: .whitespacesAndNewlines) + name)
                .appTypography(titleStyle)
                .foregroundStyle(isUneaten ? AppColor.textMuted : AppColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if isUneaten { uneatenBadge }
        }
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline) {
            titleContent
            Spacer(minLength: AppSpacing.small)
        }
    }

    private func nutritionSummary(_ nutrition: MealFoodNutrition) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            Text(nutrition.energy.map { "\($0.formatted(.number.precision(.fractionLength(0)))) kcal" } ?? "— kcal")
                .contentTransition(.numericText())
                .appTypography(usesCompactNutrition ? .quantity : .body)
                .foregroundStyle(usesCompactNutrition ? AppColor.textSecondary : AppColor.textPrimary)
            if usesCompactNutrition {
                HStack(alignment: .top, spacing: AppSpacing.small) {
                    compactNutrient("mealDetail.protein", nutrition.protein)
                    compactNutrient("mealDetail.fat", nutrition.fat)
                    compactNutrient("mealDetail.carbs", nutrition.carbs)
                    compactNutrient("mealDetail.fiber", nutrition.fiber)
                }
            } else {
                HStack(spacing: AppSpacing.small) {
                    nutrientLabel("mealDetail.protein", nutrition.protein)
                    nutrientLabel("mealDetail.fat", nutrition.fat)
                    nutrientLabel("mealDetail.carbs", nutrition.carbs)
                    nutrientLabel("mealDetail.fiber", nutrition.fiber)
                }
                .foregroundStyle(AppColor.textSecondary)
            }
        }
    }

    private func compactNutrient(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
            Text(title)
                .foregroundStyle(AppColor.textSecondary)
            Text(value.map { "\($0.formatted(.number.precision(.fractionLength(0)))) g" } ?? "—")
                .contentTransition(.numericText())
                .appTypography(.quantity)
                .foregroundStyle(AppColor.textPrimary)
        }
        .appTypography(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func nutrientLabel(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        Text("\(Text(title))\(Text(value.map { " \($0.formatted(.number.precision(.fractionLength(0)))) g" } ?? " —"))")
            .appTypography(.detailStepNumber)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PortionRowStyle: ButtonStyle {
    let active: Bool
    let isFood: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RoundedRectangle(cornerRadius: AppRadius.controlRegular)
        let fill = isFood ? AppColor.brandPrimary.opacity(0.05) : AppColor.surfaceSubtle
        configuration.label
            .background {
                shape.fill(fill)
                    .padding(.horizontal, isFood ? -AppSpacing.xSmall : -10)
                    .opacity(pressed ? 1 : 0)
            }
            .scaleEffect(pressed && !isFood && !reduceMotion ? 0.985 : 1)
            .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: pressed)
    }
}
