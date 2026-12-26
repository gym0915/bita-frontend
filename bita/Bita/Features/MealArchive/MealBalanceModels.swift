/**
 * [INPUT]: 依赖 MealNutritionSnapshot、MealIngredientCategory 与 Foundation/SwiftUI 基础类型。
 * [OUTPUT]: 提供 8 大类与 18 细分饮食均衡模型、彩虹排序、营养素汇总、整数供能占比、食材去重和来源合并、七日营养数据与纯函数聚合器 MealBalanceAggregator。
 * [POS]: 食记页角落彩虹贴纸与现代营养统计 Sheet 的领域数据层，不持有任何视图状态或存储实现。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftUI

/// 8 大核心饮食均衡分类（两层结构：表面 8 大类，展开看 18 细分）。
enum MealBalanceGroup: String, CaseIterable, Identifiable, Hashable, Sendable {
    case grainsTubers
    case vegetablesMushrooms
    case fruits
    case meatPoultrySeafood
    case eggs
    case legumesSoy
    case nutsSeeds
    case dairy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grainsTubers: "谷物薯类"
        case .vegetablesMushrooms: "蔬菜菌菇"
        case .fruits: "水果"
        case .meatPoultrySeafood: "肉禽水产"
        case .eggs: "蛋类"
        case .legumesSoy: "豆类及豆制品"
        case .nutsSeeds: "坚果种子"
        case .dairy: "乳制品"
        }
    }

    var shortTitle: String {
        switch self {
        case .grainsTubers: "谷薯"
        case .vegetablesMushrooms: "蔬菌"
        case .fruits: "水果"
        case .meatPoultrySeafood: "肉水产"
        case .eggs: "蛋"
        case .legumesSoy: "豆制品"
        case .nutsSeeds: "坚果种子"
        case .dairy: "乳制品"
        }
    }

    /// 彩虹从外到内排序：1 水果 → 2 肉禽水产 → 3 蛋类 → 4 豆类及豆制品 → 5 蔬菜菌菇 → 6 乳制品 → 7 坚果种子 → 8 谷物薯类。
    var rainbowOrder: Int {
        switch self {
        case .fruits: 1
        case .meatPoultrySeafood: 2
        case .eggs: 3
        case .legumesSoy: 4
        case .vegetablesMushrooms: 5
        case .nutsSeeds: 7
        case .dairy: 6
        case .grainsTubers: 8
        }
    }

    static var rainbowOrderedCases: [MealBalanceGroup] {
        allCases.sorted { $0.rainbowOrder < $1.rainbowOrder }
    }

    var emoji: String {
        switch self {
        case .grainsTubers: "🍠"
        case .vegetablesMushrooms: "🥬"
        case .fruits: "🍓"
        case .meatPoultrySeafood: "🐟"
        case .eggs: "🍳"
        case .legumesSoy: "🫛"
        case .nutsSeeds: "🌰"
        case .dairy: "🥛"
        }
    }

    /// 8 大类饮食色谱颜色，统一消费 `QiShiColor` 设计令牌。
    var paletteColor: Color {
        switch self {
        case .grainsTubers: QiShiColor.mealBalanceGrains
        case .vegetablesMushrooms: QiShiColor.mealBalanceVegetables
        case .fruits: QiShiColor.mealBalanceFruits
        case .meatPoultrySeafood: QiShiColor.mealBalanceMeat
        case .eggs: QiShiColor.mealBalanceEggs
        case .legumesSoy: QiShiColor.mealBalanceLegumes
        case .nutsSeeds: QiShiColor.mealBalanceNuts
        case .dairy: QiShiColor.mealBalanceDairy
        }
    }

    /// 归属于该大类的 18 细分食材分类编码。
    var subcategoryCodes: [String] {
        switch self {
        case .grainsTubers: ["grains_tubers"]
        case .vegetablesMushrooms: ["vegetables", "mushrooms_algae"]
        case .fruits: ["fruits"]
        case .meatPoultrySeafood: ["red_meat", "poultry", "seafood"]
        case .eggs: ["eggs"]
        case .legumesSoy: ["legumes_soy"]
        case .nutsSeeds: ["nuts_seeds"]
        case .dairy: ["dairy"]
        }
    }

    static func group(forIngredientCategory code: String) -> MealBalanceGroup? {
        switch code {
        case "grains_tubers": .grainsTubers
        case "vegetables", "mushrooms_algae": .vegetablesMushrooms
        case "fruits": .fruits
        case "red_meat", "poultry", "seafood": .meatPoultrySeafood
        case "eggs": .eggs
        case "legumes_soy": .legumesSoy
        case "nuts_seeds": .nutsSeeds
        case "dairy": .dairy
        default: nil
        }
    }
}

/// 吃了才展示的彩蛋品类（不作为缺口提醒）。
enum MealBonusGroup: String, CaseIterable, Identifiable, Hashable, Sendable {
    case teaCoffee

    var id: String { rawValue }

    var title: String {
        switch self {
        case .teaCoffee: "茶咖"
        }
    }

    var emoji: String {
        switch self {
        case .teaCoffee: "☕"
        }
    }

    var ingredientCategoryCode: String {
        switch self {
        case .teaCoffee: "tea_coffee_cocoa"
        }
    }

    static func bonus(forIngredientCategory code: String) -> MealBonusGroup? {
        switch code {
        case "tea_coffee_cocoa": .teaCoffee
        default: nil
        }
    }
}

/// 盆栽枝头长出的奇趣花朵类型；`assetName` 与 Assets.xcassets 中的手绘 PNG 严格对应。
enum MealPlantBloomKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case grains
    case vegetables
    case fruits
    case eggs
    case legumes
    case dairy
    case seafood
    case redMeat
    case poultry
    case nuts
    case teaCoffee

    var id: String { rawValue }

    var assetName: String {
        switch self {
        case .grains: "bloom_grains"
        case .vegetables: "bloom_vegetables"
        case .fruits: "bloom_fruits"
        case .eggs: "bloom_eggs"
        case .legumes: "bloom_legumes"
        case .dairy: "bloom_dairy"
        case .seafood: "bloom_seafood"
        case .redMeat: "bloom_red_meat"
        case .poultry: "bloom_poultry"
        case .nuts: "bloom_nuts"
        case .teaCoffee: "bloom_tea_coffee"
        }
    }

    var displayName: String {
        switch self {
        case .grains: "紫薯花"
        case .vegetables: "嫩叶花"
        case .fruits: "小草莓花"
        case .eggs: "荷包蛋花"
        case .legumes: "大豆花"
        case .dairy: "奶瓶花"
        case .seafood: "小鱼花"
        case .redMeat: "肉排花"
        case .poultry: "鸡腿花"
        case .nuts: "小榛果"
        case .teaCoffee: "咖啡花"
        }
    }

    /// 对应的 8 大类（彩蛋花朵为 nil）。
    var balanceGroup: MealBalanceGroup? {
        switch self {
        case .grains: .grainsTubers
        case .vegetables: .vegetablesMushrooms
        case .fruits: .fruits
        case .eggs: .eggs
        case .legumes: .legumesSoy
        case .dairy: .dairy
        case .seafood, .redMeat, .poultry: .meatPoultrySeafood
        case .nuts: .nutsSeeds
        case .teaCoffee: nil
        }
    }

    var tintColor: Color {
        switch self {
        case .grains: Color(red: 0.56, green: 0.40, blue: 0.54)
        case .vegetables: Color(red: 0.35, green: 0.54, blue: 0.32)
        case .fruits: Color(red: 0.85, green: 0.36, blue: 0.42)
        case .eggs: Color(red: 0.91, green: 0.74, blue: 0.31)
        case .legumes: Color(red: 0.84, green: 0.72, blue: 0.42)
        case .dairy: Color(red: 0.38, green: 0.55, blue: 0.70)
        case .seafood: Color(red: 0.34, green: 0.52, blue: 0.68)
        case .redMeat: Color(red: 0.74, green: 0.36, blue: 0.30)
        case .poultry: Color(red: 0.80, green: 0.55, blue: 0.30)
        case .nuts: Color(red: 0.62, green: 0.44, blue: 0.30)
        case .teaCoffee: Color(red: 0.44, green: 0.34, blue: 0.28)
        }
    }
}

/// 单条食记用于饮食均衡与宏量营养统计的轻量输入。
struct MealBalanceSource: Equatable, Sendable {
    let mealID: UUID
    let mealDate: Date
    var mealLocalDate: String = ""
    let snapshot: MealNutritionSnapshot
}

/// 能量与四大营养素汇总（单位：kcal / g；与服务端 computeMealNutritionTotals 同口径）。
struct MealMacroSummary: Equatable, Sendable {
    let energyKcal: Double
    let proteinG: Double
    let fatG: Double
    let carbsG: Double
    let fiberG: Double
    let hasNutritionData: Bool
    let recordedDayCount: Int

    var macroEnergySum: Double {
        proteinG * 4 + carbsG * 4 + fatG * 9
    }

    var proteinEnergyRatio: Double {
        guard macroEnergySum > 0 else { return 0 }
        return (proteinG * 4) / macroEnergySum
    }

    var carbsEnergyRatio: Double {
        guard macroEnergySum > 0 else { return 0 }
        return (carbsG * 4) / macroEnergySum
    }

    var fatEnergyRatio: Double {
        guard macroEnergySum > 0 else { return 0 }
        return (fatG * 9) / macroEnergySum
    }

    /// 按蛋白质、碳水、脂肪排列。最大余数相同时按此顺序补足。
    var energyPercentages: [Int] {
        guard macroEnergySum.isFinite, macroEnergySum > 0,
              proteinG >= 0, carbsG >= 0, fatG >= 0 else { return [] }
        let shares = [proteinEnergyRatio, carbsEnergyRatio, fatEnergyRatio].map { $0 * 100 }
        var result = shares.map { Int($0) }
        let remainders = shares.indices.map { shares[$0] - Double(result[$0]) }
        let order = shares.indices.sorted { remainders[$0] > remainders[$1] }
        for index in order.prefix(100 - result.reduce(0, +)) {
            result[index] += 1
        }
        return result
    }

    static let empty = MealMacroSummary(
        energyKcal: 0,
        proteinG: 0,
        fatG: 0,
        carbsG: 0,
        fiberG: 0,
        hasNutritionData: false,
        recordedDayCount: 0
    )
}

/// 本周可选的每日营养指标。
enum MealNutritionMetric: String {
    case energy = "能量"
    case protein = "蛋白质"
    case carbs = "碳水"
    case fat = "脂肪"
    case fiber = "膳食纤维"
}

struct MealDailyDiversityPoint: Identifiable, Equatable, Sendable {
    let localDate: String
    let uniqueIngredientCount: Int
    let coveredGroupCount: Int
    let nutrients: [MealNutritionMetric: Double]

    var id: String { localDate }
}

/// 某食材在某道菜中的贡献溯源。
struct MealBalanceIngredientEntry: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let ingredientName: String
    let emoji: String
    var dishNames: [String]
    struct Source: Hashable, Sendable {
        let date: String
        let dish: String
        let grams: Double?
    }
    var sources: [Source] = []
    var occurrences: Int = 1

    static func grouped(_ entries: [Self]) -> [Self] {
        var result: [Self] = []
        var indices: [String: Int] = [:]
        for entry in entries {
            let key = entry.ingredientName.lowercased()
            if let index = indices[key] {
                result[index].occurrences += entry.occurrences
                result[index].sources += entry.sources
                for dish in entry.dishNames where !result[index].dishNames.contains(dish) {
                    result[index].dishNames.append(dish)
                }
            } else {
                indices[key] = result.count
                result.append(entry)
            }
        }
        return result
    }
}

/// 18 细分食材分类统计项。
struct MealBalanceSubcategoryStat: Identifiable, Equatable, Sendable {
    let code: String
    let title: String
    let emoji: String
    let dishCount: Int
    let ingredients: [MealBalanceIngredientEntry]

    var id: String { code }
}

/// 8 大类单组统计结果。
struct MealBalanceGroupStat: Identifiable, Equatable, Sendable {
    let group: MealBalanceGroup
    let dishCount: Int
    let uniqueIngredientCount: Int
    let subcategories: [MealBalanceSubcategoryStat]

    var id: MealBalanceGroup { group }
    var isCovered: Bool { dishCount > 0 }
}

/// 彩蛋品类统计结果（仅吃到时出现）。
struct MealBalanceBonusStat: Identifiable, Equatable, Sendable {
    let bonus: MealBonusGroup
    let dishCount: Int
    let ingredients: [MealBalanceIngredientEntry]

    var id: MealBonusGroup { bonus }
}

/// 单日或单周的完整饮食均衡与营养聚合摘要。
struct MealBalanceSummary: Equatable, Sendable {
    let groupStats: [MealBalanceGroupStat]
    let bonusStats: [MealBalanceBonusStat]
    let blooms: [MealPlantBloomKind]
    let coveredGroupCount: Int
    let uniqueIngredientCount: Int
    let mealCount: Int
    var macros: MealMacroSummary = .empty
    var dailyPoints: [MealDailyDiversityPoint] = []

    var coveredGroups: [MealBalanceGroupStat] {
        groupStats.filter(\.isCovered)
    }

    /// 按彩虹从外到内顺序排列的已覆盖分类。
    var rainbowCoveredGroups: [MealBalanceGroupStat] {
        coveredGroups.sorted { $0.group.rainbowOrder < $1.group.rainbowOrder }
    }

    var missingGroups: [MealBalanceGroup] {
        groupStats.filter { !$0.isCovered }.map(\.group)
    }

    var isEmpty: Bool {
        blooms.isEmpty && !macros.hasNutritionData
    }

    static let empty = MealBalanceSummary(
        groupStats: MealBalanceGroup.allCases.map {
            MealBalanceGroupStat(group: $0, dishCount: 0, uniqueIngredientCount: 0, subcategories: [])
        },
        bonusStats: [],
        blooms: [],
        coveredGroupCount: 0,
        uniqueIngredientCount: 0,
        mealCount: 0,
        macros: .empty,
        dailyPoints: []
    )
}

/// 18 细分食材分类中文名。
enum MealIngredientCategoryTitle {
    static func title(for code: String) -> String {
        switch code {
        case "grains_tubers": "谷薯杂粮"
        case "legumes_soy": "豆类与豆制品"
        case "vegetables": "蔬菜"
        case "mushrooms_algae": "菌菇藻类"
        case "fruits": "水果"
        case "nuts_seeds": "坚果种子"
        case "red_meat": "畜肉（红肉）"
        case "poultry": "禽肉"
        case "seafood": "水产海鲜"
        case "eggs": "蛋类"
        case "dairy": "奶及奶制品"
        case "tea_coffee_cocoa": "茶咖可可"
        default: code
        }
    }
}

/// 纯函数饮食均衡聚合器：仅计入未删除、已吃、且角色为 main/supporting 的食材，并按菜去重。
enum MealBalanceAggregator {
    private static let excludedFoodCategories: Set<String> = ["sauces_seasonings", "basics"]
    private static let countedRoles: Set<String> = ["main", "supporting"]

    static func summarize(_ sources: [MealBalanceSource]) -> MealBalanceSummary {
        guard !sources.isEmpty else { return .empty }

        var groupDishKeys: [MealBalanceGroup: Set<String>] = [:]
        var groupIngredientNames: [MealBalanceGroup: Set<String>] = [:]
        var subcategoryDishKeys: [String: Set<String>] = [:]
        var subcategoryEntries: [String: [MealBalanceIngredientEntry]] = [:]
        var bonusDishKeys: [MealBonusGroup: Set<String>] = [:]
        var bonusEntries: [MealBonusGroup: [MealBalanceIngredientEntry]] = [:]
        var activeMealIDs: Set<UUID> = []
        var totalEnergy: Double = 0
        var totalProtein: Double = 0
        var totalFat: Double = 0
        var totalCarbs: Double = 0
        var totalFiber: Double = 0
        var hasNutritionData = false
        var recordedDays: Set<String> = []
        var dayIngredients: [String: Set<String>] = [:]
        var dayGroups: [String: Set<MealBalanceGroup>] = [:]
        var dayNutrients: [String: [MealNutritionMetric: Double]] = [:]

        func resolveMacro(
            food: MealNutritionSnapshot.Food,
            keyPath: KeyPath<MealNutritionSnapshot.Nutrition, Double?>
        ) -> Double? {
            if let direct = food.nutrition[keyPath: keyPath] {
                return direct
            }
            var sum: Double?
            for ingredient in food.ingredients where !ingredient.isDeleted && ingredient.eaten {
                if let val = ingredient.nutrition[keyPath: keyPath] {
                    sum = (sum ?? 0) + val
                }
            }
            return sum
        }

        for source in sources {
            let dayKey = source.mealLocalDate.isEmpty
                ? MealLocalDateFormatter.localDateString(for: source.mealDate, timeZone: .autoupdatingCurrent)
                : source.mealLocalDate

            for food in source.snapshot.foods {
                guard !food.isDeleted, food.eaten else { continue }

                // 汇总宏量营养（与服务端 computeMealNutritionTotals 一致：所有未删除已吃食物计入）。
                let energy = resolveMacro(food: food, keyPath: \.energyKcal)
                let protein = resolveMacro(food: food, keyPath: \.proteinG)
                let fat = resolveMacro(food: food, keyPath: \.fatG)
                let carbs = resolveMacro(food: food, keyPath: \.carbsG)
                let fiber = resolveMacro(food: food, keyPath: \.fiberG)
                if energy != nil || protein != nil || fat != nil || carbs != nil || fiber != nil {
                    hasNutritionData = true
                    recordedDays.insert(dayKey)
                    activeMealIDs.insert(source.mealID)
                }
                if let energy {
                    totalEnergy += energy
                    dayNutrients[dayKey, default: [:]][.energy, default: 0] += energy
                }
                if let protein {
                    totalProtein += protein
                    dayNutrients[dayKey, default: [:]][.protein, default: 0] += protein
                }
                if let fat {
                    totalFat += fat
                    dayNutrients[dayKey, default: [:]][.fat, default: 0] += fat
                }
                if let carbs {
                    totalCarbs += carbs
                    dayNutrients[dayKey, default: [:]][.carbs, default: 0] += carbs
                }
                if let fiber {
                    totalFiber += fiber
                    dayNutrients[dayKey, default: [:]][.fiber, default: 0] += fiber
                }

                if let foodCategory = food.category, excludedFoodCategories.contains(foodCategory) {
                    continue
                }
                let dishKey = "\(source.mealID.uuidString)#\(food.id.uuidString)"
                let dishName = food.name.trimmingCharacters(in: .whitespacesAndNewlines)

                var seenIngredients: Set<String> = []
                for ingredient in food.ingredients {
                    guard !ingredient.isDeleted, ingredient.eaten else { continue }
                    guard countedRoles.contains(ingredient.role) else { continue }
                    guard let code = ingredient.category, !code.isEmpty else { continue }

                    let normalizedName = ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !normalizedName.isEmpty,
                          seenIngredients.insert(code + "|" + normalizedName.lowercased()).inserted else { continue }
                    let emoji = ingredient.emoji?.isEmpty == false
                        ? (ingredient.emoji ?? "🍽️")
                        : (MealIngredientCategory.emoji(for: code) ?? "🍽️")

                    let entry = MealBalanceIngredientEntry(
                        id: "\(dishKey)#\(ingredient.id.uuidString)",
                        ingredientName: normalizedName,
                        emoji: emoji,
                        dishNames: [dishName.isEmpty ? source.snapshot.name : dishName],
                        sources: [.init(date: dayKey, dish: dishName.isEmpty ? source.snapshot.name : dishName,
                                        grams: ingredient.estimatedEatenGrams)]
                    )

                    if let group = MealBalanceGroup.group(forIngredientCategory: code) {
                        activeMealIDs.insert(source.mealID)
                        recordedDays.insert(dayKey)
                        groupDishKeys[group, default: []].insert(dishKey)
                        groupIngredientNames[group, default: []].insert(normalizedName.lowercased())
                        subcategoryDishKeys[code, default: []].insert(dishKey)
                        subcategoryEntries[code, default: []].append(entry)
                        dayIngredients[dayKey, default: []].insert(group.rawValue + "|" + normalizedName.lowercased())
                        dayGroups[dayKey, default: []].insert(group)
                    } else if let bonus = MealBonusGroup.bonus(forIngredientCategory: code) {
                        activeMealIDs.insert(source.mealID)
                        recordedDays.insert(dayKey)
                        bonusDishKeys[bonus, default: []].insert(dishKey)
                        bonusEntries[bonus, default: []].append(entry)
                    }
                }
            }
        }

        let groupStats: [MealBalanceGroupStat] = MealBalanceGroup.allCases.map { group in
            let subStats: [MealBalanceSubcategoryStat] = group.subcategoryCodes.compactMap { code in
                let dishCount = subcategoryDishKeys[code]?.count ?? 0
                guard dishCount > 0 else { return nil }
                return MealBalanceSubcategoryStat(
                    code: code,
                    title: MealIngredientCategoryTitle.title(for: code),
                    emoji: MealIngredientCategory.emoji(for: code) ?? group.emoji,
                    dishCount: dishCount,
                    ingredients: MealBalanceIngredientEntry.grouped(subcategoryEntries[code] ?? [])
                )
            }
            return MealBalanceGroupStat(
                group: group,
                dishCount: groupDishKeys[group]?.count ?? 0,
                uniqueIngredientCount: groupIngredientNames[group]?.count ?? 0,
                subcategories: subStats
            )
        }

        let bonusStats: [MealBalanceBonusStat] = MealBonusGroup.allCases.compactMap { bonus in
            let dishCount = bonusDishKeys[bonus]?.count ?? 0
            guard dishCount > 0 else { return nil }
            return MealBalanceBonusStat(
                bonus: bonus,
                dishCount: dishCount,
                ingredients: bonusEntries[bonus] ?? []
            )
        }

        // 决定性顺序生成枝头花朵（肉禽水产按实际吃到的细分长出对应花朵）。
        var blooms: [MealPlantBloomKind] = []
        if (groupDishKeys[.vegetablesMushrooms]?.count ?? 0) > 0 { blooms.append(.vegetables) }
        if (groupDishKeys[.grainsTubers]?.count ?? 0) > 0 { blooms.append(.grains) }
        if (groupDishKeys[.eggs]?.count ?? 0) > 0 { blooms.append(.eggs) }
        if (subcategoryDishKeys["seafood"]?.count ?? 0) > 0 { blooms.append(.seafood) }
        if (subcategoryDishKeys["red_meat"]?.count ?? 0) > 0 { blooms.append(.redMeat) }
        if (subcategoryDishKeys["poultry"]?.count ?? 0) > 0 { blooms.append(.poultry) }
        if (groupDishKeys[.fruits]?.count ?? 0) > 0 { blooms.append(.fruits) }
        if (groupDishKeys[.legumesSoy]?.count ?? 0) > 0 { blooms.append(.legumes) }
        if (groupDishKeys[.dairy]?.count ?? 0) > 0 { blooms.append(.dairy) }
        if (groupDishKeys[.nutsSeeds]?.count ?? 0) > 0 { blooms.append(.nuts) }
        if (bonusDishKeys[.teaCoffee]?.count ?? 0) > 0 { blooms.append(.teaCoffee) }

        let macros = MealMacroSummary(
            energyKcal: roundTwoDecimals(totalEnergy),
            proteinG: roundTwoDecimals(totalProtein),
            fatG: roundTwoDecimals(totalFat),
            carbsG: roundTwoDecimals(totalCarbs),
            fiberG: roundTwoDecimals(totalFiber),
            hasNutritionData: hasNutritionData,
            recordedDayCount: recordedDays.count
        )

        let dailyPoints = recordedDays.sorted().map { key in
            MealDailyDiversityPoint(
                localDate: key,
                uniqueIngredientCount: dayIngredients[key]?.count ?? 0,
                coveredGroupCount: dayGroups[key]?.count ?? 0,
                nutrients: (dayNutrients[key] ?? [:]).mapValues(roundTwoDecimals)
            )
        }

        return MealBalanceSummary(
            groupStats: groupStats,
            bonusStats: bonusStats,
            blooms: blooms,
            coveredGroupCount: groupStats.filter(\.isCovered).count,
            uniqueIngredientCount: groupStats.reduce(0) { $0 + $1.uniqueIngredientCount },
            mealCount: activeMealIDs.count,
            macros: macros,
            dailyPoints: dailyPoints
        )
    }

    private static func roundTwoDecimals(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (value * 100).rounded() / 100
    }
}
