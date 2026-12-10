import Foundation
import Testing
@testable import YouPu

struct MealBalanceAggregatorTests {
    private func makeIngredient(
        name: String,
        category: String,
        role: String = "main",
        eaten: Bool = true,
        isDeleted: Bool = false
    ) -> MealNutritionSnapshot.Ingredient {
        MealNutritionSnapshot.Ingredient(
            id: UUID(),
            name: name,
            category: category,
            emoji: nil,
            estimatedRetainedGrams: nil,
            estimatedEatenGrams: nil,
            eaten: eaten,
            isDeleted: isDeleted,
            nutrition: .unknown,
            assumption: nil,
            role: role
        )
    }

    private func makeFood(
        name: String,
        category: String,
        eaten: Bool = true,
        isDeleted: Bool = false,
        ingredients: [MealNutritionSnapshot.Ingredient]
    ) -> MealNutritionSnapshot.Food {
        MealNutritionSnapshot.Food(
            id: UUID(),
            name: name,
            category: category,
            emoji: nil,
            quantityText: nil,
            estimatedGrams: nil,
            estimatedEatenGrams: nil,
            eaten: eaten,
            isDeleted: isDeleted,
            ingredients: ingredients,
            nutrition: .unknown,
            assumption: nil
        )
    }

    @Test func emptySourcesReturnEmptySummary() {
        let summary = MealBalanceAggregator.summarize([])
        #expect(summary.isEmpty)
        #expect(summary.coveredGroupCount == 0)
        #expect(summary.uniqueIngredientCount == 0)
        #expect(summary.blooms.isEmpty)
        #expect(summary.missingGroups.count == 7)
    }

    @Test func deduplicatesPerDishAndExcludesSeasoningsAndDeletedItems() {
        let kimchi = makeFood(
            name: "韩式辣白菜",
            category: "vegetables",
            ingredients: [
                makeIngredient(name: "大白菜", category: "vegetables", role: "main"),
                makeIngredient(name: "白萝卜", category: "vegetables", role: "supporting"),
                makeIngredient(name: "洋葱", category: "vegetables", role: "supporting"),
                makeIngredient(name: "梨", category: "fruits", role: "seasoning"),
                makeIngredient(name: "粗海盐", category: "seasonings_spices", role: "seasoning"),
                makeIngredient(name: "未吃黄瓜", category: "vegetables", role: "supporting", eaten: false),
                makeIngredient(name: "已删番茄", category: "vegetables", role: "supporting", isDeleted: true)
            ]
        )
        let sauce = makeFood(
            name: "蘸料碟",
            category: "sauces_seasonings",
            ingredients: [
                makeIngredient(name: "芝麻", category: "nuts_seeds", role: "main")
            ]
        )
        let source = MealBalanceSource(
            mealID: UUID(),
            mealDate: .now,
            snapshot: MealNutritionSnapshot(name: "泡菜", foods: [kimchi, sauce], summary: "")
        )

        let summary = MealBalanceAggregator.summarize([source])
        #expect(summary.coveredGroupCount == 1)
        #expect(summary.uniqueIngredientCount == 3)
        #expect(summary.blooms == [.vegetables])

        let vegStat = summary.groupStats.first { $0.group == .vegetablesMushrooms }
        #expect(vegStat?.dishCount == 1)
        #expect(vegStat?.uniqueIngredientCount == 3)
        #expect(summary.bonusStats.isEmpty)
    }

    @Test func emitsDistinctSubBloomsForMeatPoultrySeafoodAndBonusGroups() {
        let jellyfish = makeFood(
            name: "海蜇头",
            category: "seafood",
            ingredients: [makeIngredient(name: "海蜇", category: "seafood", role: "main")]
        )
        let meatballSoup = makeFood(
            name: "番茄肉丸汤",
            category: "soups",
            ingredients: [
                makeIngredient(name: "猪肉丸", category: "red_meat", role: "main"),
                makeIngredient(name: "番茄", category: "vegetables", role: "supporting")
            ]
        )
        let latte = makeFood(
            name: "拿铁",
            category: "beverages",
            ingredients: [
                makeIngredient(name: "牛奶", category: "dairy", role: "main"),
                makeIngredient(name: "浓缩咖啡", category: "tea_coffee_cocoa", role: "supporting")
            ]
        )
        let source = MealBalanceSource(
            mealID: UUID(),
            mealDate: .now,
            snapshot: MealNutritionSnapshot(name: "午餐", foods: [jellyfish, meatballSoup, latte], summary: "")
        )

        let summary = MealBalanceAggregator.summarize([source])
        // 7 大类命中：蔬菜菌菇 + 肉禽水产 + 奶制品 = 3 类（茶咖属于彩蛋，不计入 7 大类）
        #expect(summary.coveredGroupCount == 3)
        #expect(summary.uniqueIngredientCount == 5)
        #expect(summary.blooms.contains(.seafood))
        #expect(summary.blooms.contains(.redMeat))
        #expect(summary.blooms.contains(.vegetables))
        #expect(summary.blooms.contains(.dairy))
        #expect(summary.blooms.contains(.teaCoffee))
        #expect(!summary.blooms.contains(.poultry))

        let meatGroup = summary.groupStats.first { $0.group == .meatPoultrySeafood }
        #expect(meatGroup?.dishCount == 2)
        #expect(meatGroup?.subcategories.count == 2)
        #expect(summary.bonusStats.map(\.bonus) == [.teaCoffee])
    }
}
