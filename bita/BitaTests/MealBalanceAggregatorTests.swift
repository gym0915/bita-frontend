/**
 * [INPUT]: 依赖食记营养快照、饮食统计与洞洞墙排布引擎。
 * [OUTPUT]: 验证食材聚合、营养统计、贴纸位置与堆叠顺序。
 * [POS]: 食记页面纯值测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UIKit
@testable import Bita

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
        eaten: Bool = true,
        isDeleted: Bool = false,
        ingredients: [MealNutritionSnapshot.Ingredient]
    ) -> MealNutritionSnapshot.Food {
        MealNutritionSnapshot.Food(
            id: UUID(),
            name: name,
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

    @Test func nutsAndDailyFiber() {
        var nut = makeIngredient(name: "核桃", category: "nuts_seeds")
        nut.estimatedEatenGrams = 15
        var food = makeFood(name: "坚果", ingredients: [nut])
        food.nutrition.fiberG = 0
        let summary = MealBalanceAggregator.summarize(["2026-12-16", "2026-12-17"].map {
            MealBalanceSource(mealID: UUID(), mealDate: .now, mealLocalDate: $0,
                              snapshot: .init(name: food.name, foods: [food]))
        })
        #expect(summary.coveredGroups.map(\.group) == [.nutsSeeds])
        #expect(summary.uniqueIngredientCount == 1)
        #expect(!summary.isEmpty)
        #expect(summary.dailyPoints.compactMap { $0.nutrients[.fiber] } == [0, 0])
        #expect(summary.dailyPoints.first?.nutrients[.energy] == nil)
        let entry = summary.coveredGroups.first?.subcategories.first?.ingredients.first
        #expect(entry?.sources.compactMap(\.grams) == [15, 15])
    }

    @Test func energyPercentagesUseLargestRemainders() {
        func shares(_ protein: Double, _ carbs: Double, _ fat: Double) -> [Int] {
            MealMacroSummary(energyKcal: 0, proteinG: protein, fatG: fat, carbsG: carbs, fiberG: 0,
                             hasNutritionData: true, recordedDayCount: 1).energyPercentages
        }
        #expect(shares(323, 933, 191) == [19, 55, 26])
        #expect(shares(9, 9, 4) == [34, 33, 33])
        #expect(shares(0, 0, 4) == [0, 0, 100])
        #expect(MealMacroSummary.empty.energyPercentages.isEmpty)
    }

    @Test func groupsRepeatedIngredientsByDish() throws {
        let chicken = makeIngredient(name: "鸡肉", category: "poultry")
        let crumbs = makeIngredient(name: "面包糠", category: "grains_tubers", role: "supporting")
        let fried = makeFood(name: "炸鸡柳", ingredients: [chicken, chicken, crumbs])
        let soup = makeFood(name: "鸡汤", ingredients: [chicken])
        let sources = [fried, soup, soup].enumerated().map { index, food in
            MealBalanceSource(mealID: UUID(), mealDate: .now, mealLocalDate: "2026-12-2\(index)",
                              snapshot: .init(name: food.name, foods: [food]))
        }
        let summary = MealBalanceAggregator.summarize(sources)
        #expect(summary.uniqueIngredientCount == 2)
        #expect(summary.dailyPoints.map(\.uniqueIngredientCount) == [2, 1, 1])
        #expect(!summary.missingGroups.contains(.grainsTubers))
        let meatEntries = try #require(
            summary.coveredGroups.first { $0.group == .meatPoultrySeafood }?.subcategories.first?.ingredients
        )
        #expect(meatEntries.count == 1)
        #expect(meatEntries.first?.occurrences == 3)
        #expect(meatEntries.first?.dishNames == ["炸鸡柳", "鸡汤"])
    }

    @Test func trimsWhitespaceAndMergesSameIngredientAcrossDishes() throws {
        func dish(_ name: String, _ ingredients: [String]) -> MealNutritionSnapshot.Food {
            makeFood(name: name, ingredients: ingredients.map {
                makeIngredient(name: $0, category: "vegetables")
            })
        }
        let foods = [dish("炒青菜", ["小白菜", " 小白菜 "]), dish("清炒青菜", ["小白菜"]),
                     dish("韩式辣白菜", ["大白菜"])]
        let source = MealBalanceSource(mealID: UUID(), mealDate: .now, mealLocalDate: "2026-12-24",
                                       snapshot: .init(name: "晚饭", foods: foods))
        let summary = MealBalanceAggregator.summarize([source])
        #expect(summary.uniqueIngredientCount == 2)
        #expect(summary.dailyPoints.first?.uniqueIngredientCount == 2)
        let group = try #require(summary.coveredGroups.first)
        #expect(group.uniqueIngredientCount == 2)
        let entries = try #require(group.subcategories.first?.ingredients)
        #expect(entries.map(\.ingredientName) == ["小白菜", "大白菜"])
        #expect(entries.first?.occurrences == 2)
        #expect(entries.first?.dishNames == ["炒青菜", "清炒青菜"])
    }

    @Test func emptySourcesReturnEmptySummary() {
        let summary = MealBalanceAggregator.summarize([])
        #expect(summary.isEmpty)
        #expect(summary.coveredGroupCount == 0)
        #expect(summary.uniqueIngredientCount == 0)
        #expect(summary.missingGroups.count == 8)
    }

    @Test func deduplicatesPerDishAndExcludesSeasoningsAndDeletedItems() {
        let kimchi = makeFood(
            name: "韩式辣白菜",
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
            ingredients: [
                makeIngredient(name: "芝麻", category: "nuts_seeds", role: "seasoning")
            ]
        )
        let source = MealBalanceSource(
            mealID: UUID(),
            mealDate: .now,
            snapshot: MealNutritionSnapshot(name: "泡菜", foods: [kimchi, sauce])
        )

        let summary = MealBalanceAggregator.summarize([source])
        #expect(summary.coveredGroupCount == 1)
        #expect(summary.uniqueIngredientCount == 3)
        #expect(summary.coveredGroups.map(\.group) == [.vegetablesMushrooms])

        let vegStat = summary.groupStats.first { $0.group == .vegetablesMushrooms }
        #expect(vegStat?.dishCount == 1)
        #expect(vegStat?.uniqueIngredientCount == 3)
        #expect(summary.bonusStats.isEmpty)
    }

    @Test func tracksDistinctMeatSubcategoriesAndBonusGroups() {
        let jellyfish = makeFood(
            name: "海蜇头",
            ingredients: [makeIngredient(name: "海蜇", category: "seafood", role: "main")]
        )
        let meatballSoup = makeFood(
            name: "番茄肉丸汤",
            ingredients: [
                makeIngredient(name: "猪肉丸", category: "red_meat", role: "main"),
                makeIngredient(name: "番茄", category: "vegetables", role: "supporting")
            ]
        )
        let latte = makeFood(
            name: "拿铁",
            ingredients: [
                makeIngredient(name: "牛奶", category: "dairy", role: "main"),
                makeIngredient(name: "浓缩咖啡", category: "tea_coffee_cocoa", role: "supporting")
            ]
        )
        let source = MealBalanceSource(
            mealID: UUID(),
            mealDate: .now,
            snapshot: MealNutritionSnapshot(name: "午餐", foods: [jellyfish, meatballSoup, latte])
        )

        let summary = MealBalanceAggregator.summarize([source])
        // 8 大类命中：蔬菜菌菇 + 肉禽水产 + 奶制品 = 3 类（茶咖属于彩蛋，不计入 8 大类）
        #expect(!summary.isEmpty)
        #expect(summary.coveredGroupCount == 3)
        #expect(summary.uniqueIngredientCount == 4)
        #expect(Set(summary.coveredGroups.map(\.group)) == [.vegetablesMushrooms, .meatPoultrySeafood, .dairy])

        let meatGroup = summary.groupStats.first { $0.group == .meatPoultrySeafood }
        #expect(meatGroup?.dishCount == 2)
        #expect(meatGroup?.subcategories.map(\.code) == ["red_meat", "seafood"])
        #expect(summary.bonusStats.map(\.bonus) == [.teaCoffee])
    }

    @Test func aggregatesMacrosAcrossMealsAndOrdersRainbowFromOuterToInner() {
        let day1 = "2026-12-22"
        let day2 = "2026-12-23"
        let foodA = MealNutritionSnapshot.Food(
            id: UUID(),
            name: "番茄炒蛋",
            emoji: nil,
            quantityText: nil,
            estimatedGrams: 200,
            estimatedEatenGrams: 200,
            eaten: true,
            isDeleted: false,
            ingredients: [
                makeIngredient(name: "番茄", category: "vegetables", role: "main"),
                makeIngredient(name: "鸡蛋", category: "eggs", role: "main")
            ],
            nutrition: .init(energyKcal: 240, proteinG: 14, fatG: 16, carbsG: 10, fiberG: 2.5),
            assumption: nil
        )
        let foodB = MealNutritionSnapshot.Food(
            id: UUID(),
            name: "蓝莓燕麦碗",
            emoji: nil,
            quantityText: nil,
            estimatedGrams: 250,
            estimatedEatenGrams: 250,
            eaten: true,
            isDeleted: false,
            ingredients: [
                makeIngredient(name: "燕麦", category: "grains_tubers", role: "main"),
                makeIngredient(name: "蓝莓", category: "fruits", role: "supporting")
            ],
            nutrition: .init(energyKcal: 360, proteinG: 12, fatG: 8, carbsG: 60, fiberG: 7.5),
            assumption: nil
        )
        let uneatenFood = MealNutritionSnapshot.Food(
            id: UUID(),
            name: "未吃炸鸡",
            emoji: nil,
            quantityText: nil,
            estimatedGrams: 150,
            estimatedEatenGrams: 0,
            eaten: false,
            isDeleted: false,
            ingredients: [makeIngredient(name: "鸡肉", category: "poultry", role: "main", eaten: false)],
            nutrition: .init(energyKcal: 500, proteinG: 30, fatG: 35, carbsG: 15, fiberG: 0),
            assumption: nil
        )

        let summary = MealBalanceAggregator.summarize([
            MealBalanceSource(mealID: UUID(), mealDate: .now, mealLocalDate: day1, snapshot: .init(name: "餐1", foods: [foodA, uneatenFood])),
            MealBalanceSource(mealID: UUID(), mealDate: .now, mealLocalDate: day2, snapshot: .init(name: "餐2", foods: [foodB]))
        ])

        #expect(summary.macros.hasNutritionData)
        #expect(summary.macros.energyKcal == 600)
        #expect(summary.macros.proteinG == 26)
        #expect(summary.macros.fatG == 24)
        #expect(summary.macros.carbsG == 70)
        #expect(summary.macros.fiberG == 10)
        #expect(summary.macros.recordedDayCount == 2)
        #expect(summary.dailyPoints.map(\.localDate) == [day1, day2])
        #expect(summary.dailyPoints[0].nutrients == [.energy: 240, .protein: 14, .fat: 16, .carbs: 10, .fiber: 2.5])
        #expect(summary.dailyPoints[1].nutrients == [.energy: 360, .protein: 12, .fat: 8, .carbs: 60, .fiber: 7.5])
        // 彩虹顺序：水果(1) -> 蛋类(3) -> 蔬菜菌菇(5) -> 谷物薯类(8)
        #expect(summary.rainbowCoveredGroups.map(\.group) == [.fruits, .eggs, .vegetablesMushrooms, .grainsTubers])
    }

    @Test func pegboardLayoutPlacesNewItemsBelowDateAndAvoidsExistingAndRainbow() {
        let existingID = UUID()
        let firstNewID = UUID()
        let secondNewID = UUID()
        let boardWidth: CGFloat = 390
        let existing = MealWallPlacement(x: 0.19, y: 0.34, angle: -2, zIndex: 41)
        let assigned = MealWallLayoutEngine.assignMissingPlacements(
            items: [
                (id: existingID, existing: existing),
                (id: firstNewID, existing: nil),
                (id: secondNewID, existing: nil)
            ],
            boardWidth: boardWidth,
            hasRainbow: true
        )
        #expect(assigned[existingID] == nil)
        let p1 = assigned[firstNewID]!
        let p2 = assigned[secondNewID]!
        #expect(p1.zIndex == 42)
        #expect(p2.zIndex == 43)
        var layers = [existingID: existing, firstNewID: p1, secondNewID: p2]
        #expect(MealWallLayoutEngine.stackRanks(layers)[secondNewID] == 3)
        let next = MealWallLayoutEngine.nextLayer(layers.values)
        layers[existingID]?.zIndex = next
        #expect(MealWallLayoutEngine.stackRanks(layers)[existingID] == 3)
        #expect(MealWallLayoutEngine.stackRanks(layers)[firstNewID] == 1)
        let c0 = MealWallLayoutEngine.point(for: existing, boardWidth: boardWidth)
        let c1 = MealWallLayoutEngine.point(for: p1, boardWidth: boardWidth)
        let c2 = MealWallLayoutEngine.point(for: p2, boardWidth: boardWidth)
        #expect(c1.y >= MealWallLayoutEngine.topDateKeepOutBottom)
        #expect(hypot(c1.x - c0.x, c1.y - c0.y) >= 80)
        #expect(hypot(c2.x - c1.x, c2.y - c1.y) >= 80)
        // 右上角彩虹禁入区不得被默认落点侵入
        let rainbowRect = CGRect(
            x: boardWidth - MealWallLayoutEngine.topRainbowKeepOutWidth,
            y: 0,
            width: MealWallLayoutEngine.topRainbowKeepOutWidth,
            height: MealWallLayoutEngine.topRainbowKeepOutHeight
        )
        let side = MealWallLayoutEngine.plateSide(for: boardWidth)
        #expect(!rainbowRect.intersects(CGRect(x: c1.x - side / 2, y: c1.y - side / 2, width: side, height: side)))
        #expect(!rainbowRect.intersects(CGRect(x: c2.x - side / 2, y: c2.y - side / 2, width: side, height: side)))
    }

    @Test func pegboardArtworkVisualTierPrioritizesPlatedOverOriginalAndVision() throws {
        let vessel = try #require(PlateTemplate.options.first)
        let platedRequest = try #require(PlatedArtworkRequest(
            id: UUID(),
            vesselID: vessel.id,
            placement: nil,
            foodPath: nil,
            localURL: URL(fileURLWithPath: "/tmp/food.png"),
            descriptor: nil
        ))
        let platedPhoto = MealPhoto(id: UUID(), savedAt: .now, image: UIImage(), platedArtwork: platedRequest)
        let originalPhoto = MealPhoto(id: UUID(), savedAt: .now, image: UIImage(), showsOriginalSticker: true)
        let visionPhoto = MealPhoto(id: UUID(), savedAt: .now, image: UIImage())
        let recipeEmptyPlatePhoto = MealPhoto(
            id: UUID(),
            savedAt: .now,
            image: UIImage(),
            snapshot: MealSnapshot(
                name: "无图食谱",
                source: .recipe,
                ingredients: [],
                recipeServingsText: nil,
                recipeEstimatedPeople: nil,
                consumedAmountText: nil,
                consumedMultiplier: nil,
                sourceRecipeID: UUID(),
                sourceRecipeName: "无图食谱",
                sourceRecipeUpdatedAt: nil
            )
        )

        #expect(MealWallLayoutEngine.artworkTier(for: platedPhoto) == .plated)
        #expect(MealWallLayoutEngine.artworkTier(for: recipeEmptyPlatePhoto) == .plated)
        #expect(MealWallLayoutEngine.artworkTier(for: originalPhoto) == .originalSticker)
        #expect(MealWallLayoutEngine.artworkTier(for: visionPhoto) == .visionCutout)

        let baseSide: CGFloat = 104
        let platedSide = MealWallLayoutEngine.artworkSide(for: platedPhoto, plateSide: baseSide)
        let originalSide = MealWallLayoutEngine.artworkSide(for: originalPhoto, plateSide: baseSide)
        let visionSide = MealWallLayoutEngine.artworkSide(for: visionPhoto, plateSide: baseSide)
        #expect(platedSide > originalSide)
        #expect(originalSide > visionSide)
        #expect(platedSide == 106)
        #expect(originalSide == 89)
        #expect(visionSide == 87)
    }
}
