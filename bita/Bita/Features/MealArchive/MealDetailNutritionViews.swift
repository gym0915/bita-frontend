/**
 * [INPUT]: 依赖营养快照、食物用量和设计系统。
 * [OUTPUT]: 提供食记营养摘要及食物行视图。
 * [POS]: 食记详情使用本文件展示营养数据。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct MealFoodIngredient {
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
        self.init(name: ingredient.name, category: ingredient.category, emoji: ingredient.emoji,
                  intakeGrams: isUneaten ? nil : ingredient.estimatedEatenGrams,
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
    let category: String?
    let emoji: String?
    let ingredients: [MealFoodIngredient]
    var nutrition: MealFoodNutrition? = nil
    let identifier: String
    let titleStyle: QiShiTypographyStyle
    var usesCompactNutrition = false
    var showsNutritionSummary = true
    var isUneaten = false
    @State private var isExpanded = false

    private var canExpand: Bool {
        !ingredients.isEmpty || (isUneaten && nutrition != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
            if !canExpand {
                title
            } else {
                Button { isExpanded.toggle() } label: {
                    if usesCompactNutrition {
                        title.contentShape(Rectangle())
                    } else {
                        HStack {
                            title
                            Spacer(minLength: QiShiSpacing.small)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption)
                                .foregroundStyle(QiShiColor.textSecondary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifier)
                .accessibilityValue(Text(isExpanded ? "mealDetail.ingredientsExpanded" : "mealDetail.ingredientsCollapsed"))
            }
            if isExpanded {
                ForEach(Array(ingredients.enumerated()), id: \.offset) { index, ingredient in
                    HStack {
                        if let emoji = ingredient.emoji ?? ingredient.category.flatMap({ MealIngredientCategory.emoji(for: $0) }) {
                            Text(verbatim: emoji).accessibilityHidden(true)
                        }
                        Text(verbatim: ingredient.displayName)
                        if let roleKey = ingredient.roleLabelKey { badge(roleKey) }
                        if ingredient.isUneaten { uneatenBadge }
                        if nutrition != nil {
                            Spacer()
                            if ingredient.isUneaten {
                                if let grams = ingredient.preparedGrams {
                                    preparedWeight(grams)
                                        .fixedSize()
                                }
                            } else {
                                Text(ingredient.intakeGrams.map { "≈\(formattedGrams($0)) g" } ?? "—")
                                    .contentTransition(.numericText())
                                    .qiShiTypography(usesCompactNutrition ? .quantity : .body)
                                    .foregroundStyle(QiShiColor.textSecondary)
                            }
                        }
                    }
                    .qiShiTypography(.body)
                    .padding(.leading, QiShiSpacing.large)
                    .accessibilityIdentifier("\(identifier)-ingredient-\(index)")
                }
            }
        }
        .onChange(of: isUneaten) { _, uneaten in
            if uneaten { isExpanded = false }
        }
    }

    private var uneatenBadge: some View {
        badge("mealEdit.notEaten")
    }

    private func badge(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .qiShiTypography(.caption)
            .foregroundStyle(QiShiColor.textSecondary)
            .padding(.horizontal, QiShiSpacing.small)
            .padding(.vertical, QiShiSpacing.xxSmall)
            .background(QiShiColor.surfaceSubtle, in: Capsule())
            .fixedSize()
    }

    private func formattedGrams(_ grams: Double) -> String {
        grams.formatted(.number.precision(.fractionLength(0)))
    }

    private func preparedWeight(_ grams: Double) -> some View {
        Text("mealDetail.preparedWeight \(formattedGrams(grams))")
            .qiShiTypography(.caption)
            .foregroundStyle(QiShiColor.textSecondary)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            HStack(alignment: .firstTextBaseline) {
                if let symbol = emoji.flatMap({ $0.isEmpty ? nil : $0 }) ?? category.flatMap({ MealFoodCategory.emoji(for: $0) }) {
                    Text(verbatim: symbol).accessibilityHidden(true)
                }
                Text(verbatim: isUneaten ? name : quantity.trimmingCharacters(in: .whitespacesAndNewlines) + name)
                    .qiShiTypography(titleStyle)
                if isUneaten { uneatenBadge }
                Spacer(minLength: QiShiSpacing.small)
                if let nutrition, showsNutritionSummary {
                    Text(nutrition.energy.map { "\($0.formatted(.number.precision(.fractionLength(0)))) kcal" } ?? "— kcal")
                        .contentTransition(.numericText())
                        .qiShiTypography(usesCompactNutrition ? .quantity : .body)
                        .foregroundStyle(usesCompactNutrition ? QiShiColor.textSecondary : QiShiColor.textPrimary)
                }
                if usesCompactNutrition && canExpand {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            if let nutrition, showsNutritionSummary, !isUneaten || isExpanded {
                if usesCompactNutrition {
                    HStack(alignment: .top, spacing: QiShiSpacing.small) {
                        compactNutrient("mealDetail.protein", nutrition.protein)
                        compactNutrient("mealDetail.fat", nutrition.fat)
                        compactNutrient("mealDetail.carbs", nutrition.carbs)
                        compactNutrient("mealDetail.fiber", nutrition.fiber)
                    }
                } else {
                    HStack(spacing: QiShiSpacing.small) {
                        nutrientLabel("mealDetail.protein", nutrition.protein)
                        nutrientLabel("mealDetail.fat", nutrition.fat)
                        nutrientLabel("mealDetail.carbs", nutrition.carbs)
                        nutrientLabel("mealDetail.fiber", nutrition.fiber)
                    }
                    .foregroundStyle(QiShiColor.textSecondary)
                }
            }
        }
    }

    private func compactNutrient(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
            Text(title)
                .foregroundStyle(QiShiColor.textSecondary)
            Text(value.map { "\($0.formatted(.number.precision(.fractionLength(0)))) g" } ?? "—")
                .contentTransition(.numericText())
                .qiShiTypography(.quantity)
                .foregroundStyle(QiShiColor.textPrimary)
        }
        .qiShiTypography(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func nutrientLabel(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        Text("\(Text(title))\(Text(value.map { " \($0.formatted(.number.precision(.fractionLength(0)))) g" } ?? " —"))")
            .qiShiTypography(.detailStepNumber)
            .fixedSize(horizontal: false, vertical: true)
    }
}
