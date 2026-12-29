/**
 * [INPUT]: 依赖 MealNutritionSnapshot 的每 100g 基准、剩余营养与食用状态。
 * [OUTPUT]: 提供手动编辑意图、分量步长、营养重算和整餐合计。
 * [POS]: 食记详情与本地食记任务共用的纯值计算器。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct MealManualEdit: Codable, Equatable, Sendable {
    let foodID: UUID
    let ingredientID: UUID?
    let eaten: Bool
    let estimatedEatenGrams: Double?

    enum CodingKeys: String, CodingKey {
        case foodID = "foodId", ingredientID = "ingredientId", eaten, estimatedEatenGrams
    }
}

enum MealPortionStepPolicy {
    static func step(_ grams: Double) -> Double {
        switch grams {
        case ..<20: 2
        case ..<100: 5
        case ..<500: 10
        default: 50
        }
    }

    static func chips(_ grams: Double) -> [Int] {
        switch grams {
        case ..<20: [-5, -2, 2, 5]
        case ..<50: [-10, -5, 5, 10]
        case ..<200: [-50, -10, 10, 50]
        case ..<1000: [-100, -50, 50, 100]
        default: [-500, -100, 100, 500]
        }
    }
}

enum MealNutritionCalculator {
    typealias Nutrition = MealNutritionSnapshot.Nutrition
    typealias Food = MealNutritionSnapshot.Food
    typealias Ingredient = MealNutritionSnapshot.Ingredient

    static func round2(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }

    static func energyKcal(protein: Double, carbs: Double, fat: Double, alcohol: Double) -> Double {
        round2(4 * (protein + carbs) + 9 * fat + 7 * alcohol)
    }

    private static func intake(_ macros: MealNutritionPer100g, grams: Double?) -> Nutrition {
        let energy: Double?
        if let label = macros.labelKcalPer100G, let grams {
            energy = round2(label * grams / 100)
        } else if let protein = macros.proteinG, let carbs = macros.carbsG, let fat = macros.fatG {
            energy = energyKcal(protein: protein, carbs: carbs, fat: fat, alcohol: macros.alcoholG ?? 0)
        } else {
            energy = nil
        }
        return Nutrition(energyKcal: energy, proteinG: macros.proteinG, fatG: macros.fatG,
                         carbsG: macros.carbsG, fiberG: macros.fiberG,
                         alcoholG: macros.alcoholG.flatMap { $0 > 0 ? $0 : nil },
                         labelKcalPer100G: macros.labelKcalPer100G)
    }

    static func scalePer100g(_ basis: MealNutritionPer100g, grams: Double?) -> Nutrition {
        func scale(_ value: Double?) -> Double? {
            guard let grams, let value else { return nil }
            return round2(value * grams / 100)
        }
        return intake(.init(proteinG: scale(basis.proteinG), fatG: scale(basis.fatG),
                            carbsG: scale(basis.carbsG), fiberG: scale(basis.fiberG),
                            alcoholG: scale(basis.alcoholG), labelKcalPer100G: basis.labelKcalPer100G), grams: grams)
    }

    private static func sumKnown(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sum = values.reduce(0, +)
        return sum > 9_007_199_254_740_991.0 / 100 ? sum : round2(sum)
    }

    static func totals(_ snapshot: MealNutritionSnapshot) -> Nutrition {
        let foods = snapshot.foods.filter { !$0.isDeleted && $0.eaten }
        func sum(_ key: KeyPath<Nutrition, Double?>) -> Double? {
            foods.isEmpty ? 0 : sumKnown(foods.compactMap { $0.nutrition[keyPath: key] })
        }
        return Nutrition(energyKcal: sum(\.energyKcal), proteinG: sum(\.proteinG), fatG: sum(\.fatG),
                         carbsG: sum(\.carbsG), fiberG: sum(\.fiberG))
    }

    private static func included(_ food: Food) -> [Ingredient] {
        food.ingredients.filter { !$0.isDeleted && $0.eaten }
    }

    private static func adjustedGrams(_ previous: Food, items: [Ingredient]) -> Double? {
        let prior = included(previous)
        let total = sumKnown(items.compactMap(\.estimatedEatenGrams))
        // 全部未吃后恢复时，用成品与原食材的差值还原汤汁重量。
        let before = prior.isEmpty ? previous.estimatedGrams : previous.estimatedEatenGrams
        let parts = prior.isEmpty ? sumKnown(previous.ingredients.compactMap(\.estimatedRetainedGrams))
                                  : sumKnown(prior.compactMap(\.estimatedEatenGrams))
        guard let before, let parts else { return total }
        return round2(max(0, before - parts + (total ?? 0)))
    }

    static func recalculate(_ input: Food, previous: Food? = nil) -> Food {
        guard !input.isDeleted else { return input }
        var food = input
        for index in food.ingredients.indices where !food.ingredients[index].isDeleted {
            let item = food.ingredients[index]
            food.ingredients[index].nutrition = scalePer100g(item.nutritionPer100g, grams: item.estimatedEatenGrams)
        }
        guard food.eaten else { return food }
        let items = included(food)
        guard !items.isEmpty else {
            if food.ingredients.contains(where: { !$0.isDeleted }) {
                food.eaten = false
            } else {
                food.nutrition = scalePer100g(food.nutritionPer100g, grams: food.estimatedEatenGrams)
            }
            return food
        }
        if let previous { food.estimatedEatenGrams = adjustedGrams(previous, items: items) }
        func macro(_ key: KeyPath<Nutrition, Double?>, _ residual: Double) -> Double? {
            let sum = sumKnown(items.compactMap { $0.nutrition[keyPath: key] })
            guard sum != nil || residual != 0 else { return nil }
            return round2((sum ?? 0) + residual)
        }
        let extra = food.residualNutrition
        let macros = MealNutritionPer100g(
            proteinG: macro(\.proteinG, extra.proteinG), fatG: macro(\.fatG, extra.fatG),
            carbsG: macro(\.carbsG, extra.carbsG), fiberG: macro(\.fiberG, extra.fiberG),
            alcoholG: macro(\.alcoholG, extra.alcoholG ?? 0), labelKcalPer100G: food.nutritionPer100g.labelKcalPer100G
        )
        food.nutrition = intake(macros, grams: food.estimatedEatenGrams)
        return food
    }

    private static func scaleParts(_ food: inout Food, ratio: Double) {
        func scale(_ amount: Double) -> Double { round2(amount * ratio) }
        for index in food.ingredients.indices where food.ingredients[index].eaten && !food.ingredients[index].isDeleted {
            food.ingredients[index].estimatedEatenGrams = food.ingredients[index].estimatedEatenGrams.map(scale)
        }
        let residual = food.residualNutrition
        let alcohol = scale(residual.alcoholG ?? 0)
        food.residualNutrition = .init(proteinG: scale(residual.proteinG), fatG: scale(residual.fatG),
                                       carbsG: scale(residual.carbsG), fiberG: scale(residual.fiberG),
                                       alcoholG: alcohol > 0 ? alcohol : nil)
    }

    static func applying(_ edit: MealManualEdit, to snapshot: MealNutritionSnapshot) -> MealNutritionSnapshot {
        guard let index = snapshot.foods.firstIndex(where: { $0.id == edit.foodID && !$0.isDeleted }) else { return snapshot }
        var result = snapshot
        var food = snapshot.foods[index]
        let grams = edit.estimatedEatenGrams.map(round2)
        let eaten = edit.eaten && grams != 0
        if let id = edit.ingredientID {
            guard let target = food.ingredients.firstIndex(where: { $0.id == id && !$0.isDeleted }) else { return snapshot }
            food.ingredients[target].eaten = eaten
            if let grams {
                if grams != food.ingredients[target].estimatedEatenGrams {
                    food.ingredients[target].isManualGrams = true
                }
                food.ingredients[target].estimatedEatenGrams = grams
            }
            food.eaten = food.eaten || eaten
            result.foods[index] = recalculate(food, previous: snapshot.foods[index])
        } else {
            guard eaten else {
                result.foods[index].eaten = false
                if let grams { result.foods[index].estimatedEatenGrams = grams }
                return result
            }
            food.eaten = true
            if !snapshot.foods[index].eaten, included(food).isEmpty,
               food.ingredients.contains(where: { !$0.isDeleted }) {
                for index in food.ingredients.indices where !food.ingredients[index].isDeleted {
                    food.ingredients[index].eaten = true
                    if food.ingredients[index].estimatedEatenGrams == 0,
                       let retained = food.ingredients[index].estimatedRetainedGrams, retained > 0 {
                        food.ingredients[index].estimatedEatenGrams = retained
                    }
                }
                food = recalculate(food, previous: snapshot.foods[index])
            }
            if let grams, grams != food.estimatedEatenGrams {
                if let current = food.estimatedEatenGrams, current > 0, !included(food).isEmpty {
                    scaleParts(&food, ratio: grams / current)
                    food.estimatedEatenGrams = round2(current * (grams / current))
                } else {
                    food.estimatedEatenGrams = grams
                }
                food = recalculate(food)
                food.estimatedEatenGrams = grams
            }
            result.foods[index] = food
        }
        return result
    }

    static func applyManualEdits(_ snapshot: MealNutritionSnapshot, edits: [MealManualEdit]) -> MealNutritionSnapshot {
        edits.reduce(snapshot) { applying($1, to: $0) }
    }
}
