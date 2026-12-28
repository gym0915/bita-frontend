/**
 * [INPUT]: 依赖 MealNutritionCalculator、MealPortionStepPolicy 与食记快照。
 * [OUTPUT]: 验证每 100g 基准、标签、食用状态联动及分量档位。
 * [POS]: 覆盖手动分量编辑与服务端重算的共同边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import Bita

struct MealNutritionCalculatorTests {
    private typealias Calculator = MealNutritionCalculator
    private let foodID = UUID()
    private let itemID = UUID()

    private func snapshot() -> MealNutritionSnapshot {
        let item = MealNutritionSnapshot.Ingredient(
            id: itemID, name: "米饭", estimatedRetainedGrams: 100, estimatedEatenGrams: 100,
            eaten: true, isDeleted: false, nutrition: .unknown,
            nutritionPer100g: .init(proteinG: 12.34, fatG: 3.21, carbsG: 23.45, fiberG: 1.11, alcoholG: 0.5)
        )
        let food = MealNutritionSnapshot.Food(
            id: foodID, name: "炒饭", estimatedGrams: 110, estimatedEatenGrams: 110,
            eaten: true, isDeleted: false, ingredients: [item], nutrition: .unknown,
            residualNutrition: .init(fatG: 2)
        )
        return .init(name: "午饭", foods: [Calculator.recalculate(food)])
    }

    private func edit(_ item: UUID?, eaten: Bool = true, grams: Double? = nil) -> MealManualEdit {
        .init(foodID: foodID, ingredientID: item, eaten: eaten, estimatedEatenGrams: grams)
    }

    @Test func roundsMacrosBeforeEnergyAndPreservesBrothWeight() {
        let result = Calculator.applying(edit(itemID, grams: 33.333), to: snapshot())
        let food = result.foods[0]
        #expect(food.estimatedEatenGrams == 43.33)
        #expect(food.ingredients[0].nutrition == .init(energyKcal: 58.54, proteinG: 4.11, fatG: 1.07,
                                                       carbsG: 7.82, fiberG: 0.37, alcoholG: 0.17))
        #expect(food.nutrition.fatG == 3.07)
        #expect(Calculator.totals(result).energyKcal == 76.54)
    }

    @Test func removingLastIngredientExcludesResidualAndRestoresWithoutLoss() {
        let original = snapshot()
        let off = Calculator.applying(edit(itemID, eaten: false), to: original)
        #expect(off.isValid)
        #expect(!off.foods[0].eaten)
        #expect(off.foods[0].ingredients[0].estimatedEatenGrams == 100)
        #expect(off.foods[0].ingredients[0].nutrition == original.foods[0].ingredients[0].nutrition)
        #expect(Calculator.totals(off) == .init(energyKcal: 0, proteinG: 0, fatG: 0, carbsG: 0, fiberG: 0))
        #expect(Calculator.applying(edit(itemID), to: off) == original)
    }

    @Test func restoringWholeFoodRevivesOnlyActiveIngredientsAndRefillsExplicitZero() {
        var original = snapshot()
        var other = original.foods[0].ingredients[0]
        other.id = UUID()
        other.eaten = false
        other.estimatedEatenGrams = 37
        original.foods[0].ingredients.append(other)
        var deleted = other
        deleted.id = UUID()
        deleted.isDeleted = true
        original.foods[0].ingredients.append(deleted)
        let off = Calculator.applying(edit(itemID, grams: 0), to: original)
        let restored = Calculator.applying(edit(nil), to: off).foods[0]
        #expect(restored.eaten)
        #expect(restored.ingredients[0].eaten)
        #expect(restored.ingredients[0].estimatedEatenGrams == 100)
        #expect(restored.ingredients[1].eaten)
        #expect(restored.ingredients[1].estimatedEatenGrams == 37)
        #expect(restored.ingredients[2] == deleted)
        #expect(restored.nutrition.proteinG == 16.91)
        #expect(restored.estimatedEatenGrams == 0)
        let scaled = Calculator.applying(edit(nil, grams: 220), to: Calculator.applying(edit(itemID, grams: 0), to: snapshot()))
        #expect(scaled.foods[0].ingredients[0].estimatedEatenGrams == 200)
    }

    @Test func scalesOnlyIncludedIngredientsAndResidual() {
        var original = snapshot()
        var other = original.foods[0].ingredients[0]
        other.id = UUID()
        other.eaten = false
        original.foods[0].ingredients.append(other)
        let off = Calculator.applying(edit(nil, eaten: false), to: original)
        #expect(off.foods[0].ingredients == original.foods[0].ingredients)
        #expect(Calculator.applying(edit(nil), to: off) == original)
        let result = Calculator.applying(edit(nil, grams: 165), to: off)
        #expect(result.foods[0].ingredients[0].estimatedEatenGrams == 150)
        #expect(result.foods[0].ingredients[1] == other)
        #expect(result.foods[0].residualNutrition.fatG == 3)
        #expect(result.foods[0].estimatedEatenGrams == 165)
    }

    @Test func packageLabelTakesPriorityAndUnknownMacrosStayUnknown() {
        var original = snapshot()
        original.foods[0].ingredients = []
        original.foods[0].nutritionPer100g = .init(labelKcalPer100G: 312.5)
        let result = Calculator.applying(edit(nil, grams: 57.89), to: original)
        #expect(Calculator.totals(result).energyKcal == 180.91)
        #expect(Calculator.totals(result).proteinG == nil)
        #expect(Calculator.scalePer100g(.init(proteinG: 1), grams: nil) == .unknown)
    }

    @Test func explicitZeroNormalizesAndDeletedFoodsStayExcluded() {
        var original = snapshot()
        var deleted = original.foods[0]
        deleted.id = UUID()
        deleted.isDeleted = true
        deleted.ingredients = []
        original.foods.append(deleted)
        let result = Calculator.applying(edit(itemID, grams: 0.001), to: original)
        #expect(!result.foods[0].ingredients[0].eaten)
        #expect(result.foods[0].ingredients[0].estimatedEatenGrams == 0)
        #expect(Calculator.totals(result).energyKcal == 0)
    }

    @Test func versionTwoRequiresBothNutritionFields() throws {
        let data = try JSONEncoder().encode(snapshot())
        #expect(try JSONDecoder().decode(MealNutritionSnapshot.self, from: data) == snapshot())
        for field in ["nutritionPer100g", "residualNutrition"] {
            let malformed = String(decoding: data, as: UTF8.self).replacingOccurrences(of: field, with: "missing")
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(MealNutritionSnapshot.self, from: Data(malformed.utf8))
            }
        }
    }

    @Test func portionBoundaries() {
        let steps = [0, 19.99, 20, 99.99, 100, 499.99, 500, 50000].map { MealPortionStepPolicy.step($0) }
        #expect(steps == [2, 2, 5, 5, 10, 10, 50, 50])
        let chips = [19.99, 20, 50, 200, 1000].map { MealPortionStepPolicy.chips($0) }
        #expect(chips == [[-5, -2, 2, 5], [-10, -5, 5, 10], [-50, -10, 10, 50],
                          [-100, -50, 50, 100], [-500, -100, 100, 500]])
    }
}
