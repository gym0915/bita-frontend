/**
 * [INPUT]: 依赖营养快照、食物用量和设计系统。
 * [OUTPUT]: 提供食记营养摘要及食物行视图。
 * [POS]: 食记详情使用本文件展示营养数据。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct MealSummaryView: View {
    let summary: String
    let animate: Bool
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = ""

    init(summary: String, animate: Bool) {
        self.summary = summary
        self.animate = animate
    }

    var body: some View {
        Text(verbatim: summary)
            .hidden()
            .overlay(alignment: .topLeading) {
                Text(verbatim: visible)
            }
            .qiShiTypography(.body)
            .foregroundStyle(QiShiColor.textPrimary)
            .padding(QiShiSpacing.regular)
            .background {
                RoundedRectangle(cornerRadius: QiShiRadius.card)
                    .fill(QiShiColor.surfaceRaised)
                    .qiShiShadow(.surfaceFloating)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(Text(verbatim: summary))
            .fixedSize(horizontal: false, vertical: true)
            .task(id: AnimationID(summary: summary, animate: animate, reduceMotion: reduceMotion)) {
                visible = ""
                if !animate || reduceMotion { visible = summary; return }
                for (index, character) in summary.enumerated() {
                    guard !Task.isCancelled else { return }
                    visible.append(character)
                    if index % 4 == 0 { session.emitFeedback(.selection) }
                    do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
                }
            }
    }

    private struct AnimationID: Equatable {
        let summary: String
        let animate: Bool
        let reduceMotion: Bool
    }
}

struct MealFoodIngredient {
    let name: String
    let category: String?
    var emoji: String? = nil
    var intakeGrams: Double? = nil
    var role: String
    var isUneaten = false
    var preparedGrams: Double? = nil

    var displayName: String {
        "\(name)（\(role)）"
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
        Text("mealEdit.notEaten")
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
                if let nutrition {
                    Text(nutrition.energy.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) kcal" } ?? "— kcal")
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
            if let nutrition, !isUneaten || isExpanded {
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
            Text(value.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) g" } ?? "—")
                .qiShiTypography(.quantity)
                .foregroundStyle(QiShiColor.textPrimary)
        }
        .qiShiTypography(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func nutrientLabel(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        Text("\(Text(title))\(Text(value.map { " \($0.formatted(.number.precision(.fractionLength(0...2)))) g" } ?? " —"))")
            .qiShiTypography(.detailStepNumber)
            .fixedSize(horizontal: false, vertical: true)
    }
}
