/**
 * [INPUT]: 依赖营养快照、AppSession 触觉和设计系统。
 * [OUTPUT]: 提供食物和食材编辑入口、独立展开按钮与未吃标记。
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
                  role: ingredient.role, isUneaten: isUneaten, preparedGrams: ingredient.estimatedRetainedGrams)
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

    var body: some View {
        VStack(alignment: .leading, spacing: onEdit == nil ? AppSpacing.regular : 0) {
            if let onEdit {
                HStack(alignment: .top, spacing: 0) {
                    Button { onEdit(nil) } label: {
                        title
                            .frame(maxWidth: .infinity, minHeight: AppTouchTarget.minimum, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PortionRowStyle(active: editingID != nil && editingID == foodID, isFood: true))
                    .accessibilityIdentifier("\(identifier)-edit")
                    .accessibilityLabel(isUneaten ? Text("mealPortion.skipped \(name)") : Text("mealPortion.included \(name)"))
                    .accessibilityHint("mealPortion.editHint")
                    if !ingredients.isEmpty {
                        Button(action: toggle) {
                            arrow
                                .frame(width: AppTouchTarget.minimum, height: AppTouchTarget.minimum)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, -10)
                        .accessibilityIdentifier("\(identifier)-toggle")
                        .accessibilityLabel(Text("mealPortion.detail \(name)"))
                        .accessibilityValue(Text(isExpanded ? "mealDetail.ingredientsExpanded" : "mealDetail.ingredientsCollapsed"))
                    }
                }
            } else if ingredients.isEmpty {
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
            if onEdit == nil, let roleKey = item.roleLabelKey {
                Text(roleKey).appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
                    .padding(.horizontal, AppSpacing.small).padding(.vertical, AppSpacing.xxSmall)
                    .background(AppColor.surfaceSubtle, in: Capsule())
            }
            if nutrition != nil {
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Text(verbatim: item.intakeGrams.map { "≈\(formattedGrams($0)) g" } ?? "—")
                        .contentTransition(.numericText())
                        .appTypography(.quantity)
                        .foregroundStyle(item.isUneaten ? AppColor.textMuted : AppColor.textSecondary)
                    if item.isUneaten { uneatenBadge }
                }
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

    private var title: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            HStack(alignment: .firstTextBaseline) {
                if let symbol = displayEmoji {
                    Text(verbatim: symbol).opacity(isUneaten ? 0.42 : 1).accessibilityHidden(true)
                }
                Text(verbatim: isUneaten ? name : quantity.trimmingCharacters(in: .whitespacesAndNewlines) + name)
                    .appTypography(titleStyle)
                    .foregroundStyle(isUneaten ? AppColor.textMuted : AppColor.textPrimary)
                Spacer(minLength: AppSpacing.small)
                if isUneaten { uneatenBadge }
                if let nutrition, showsNutritionSummary, !isUneaten {
                    Text(nutrition.energy.map { "\($0.formatted(.number.precision(.fractionLength(0)))) kcal" } ?? "— kcal")
                        .contentTransition(.numericText())
                        .appTypography(usesCompactNutrition ? .quantity : .body)
                        .foregroundStyle(usesCompactNutrition ? AppColor.textSecondary : AppColor.textPrimary)
                }
            }
            if let nutrition, showsNutritionSummary, !isUneaten {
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
                shape.fill(active ? AppColor.brandPrimary.opacity(0.07) : fill)
                    .overlay {
                        if active {
                            shape.strokeBorder(AppColor.brandPrimary.opacity(0.18), lineWidth: AppBorder.hairline)
                        }
                    }
                    .padding(.horizontal, isFood ? -AppSpacing.xSmall : -10)
                    .opacity(active || pressed ? 1 : 0)
            }
            .scaleEffect(pressed && !isFood && !reduceMotion ? 0.985 : 1)
            .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: pressed)
            .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: active)
    }
}
