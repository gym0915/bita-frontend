/**
 * [INPUT]: 依赖 RecipeDraft、同步媒体元数据和 Foundation 食谱值。
 * [OUTPUT]: 提供食谱、照片引用、摆盘状态、服务端版本和步骤用量。
 * [POS]: 食谱持久化与展示共用的领域模型。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum RecipeCategory {
    static let labels: [String: String] = [
        "meat": "肉类", "seafood": "海鲜", "vegetables": "蔬菜", "eggs_legumes": "蛋豆",
        "staples": "主食", "soups": "汤羹", "salads_cold_dishes": "沙拉凉菜", "snacks": "小吃",
        "desserts": "甜品", "beverages": "饮品", "basics": "基础配方", "other": "其他"
    ]
    static let options = ["meat", "seafood", "vegetables", "eggs_legumes", "staples", "soups",
                          "salads_cold_dishes", "snacks", "desserts", "beverages", "basics", "other"]
    static func label(_ category: String) -> String { labels[category] ?? labels["other"]! }
}

/// 可食图的位置以盘面中心为原点，并以盘面边长为单位。
struct PlatePlacement: Codable, Equatable, Sendable {
    var foodScale: Double
    var offsetX: Double
    var offsetY: Double
    var plateAngle: Double
}

struct Recipe: Identifiable, Equatable, Sendable {
    struct Use: Codable, Equatable, Sendable {
        var at: String
        var quantityValue: Double
        var unit: String
        var anchor: String?
        var quantityModifier: String? = nil

        private enum CodingKeys: String, CodingKey { case at, quantityValue, unit, anchor, quantityModifier }

        init(at: String, quantityValue: Double, unit: String, anchor: String?, quantityModifier: String? = nil) {
            self.at = at
            self.quantityValue = quantityValue
            self.unit = unit
            self.anchor = anchor
            self.quantityModifier = quantityModifier
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            at = try values.decode(String.self, forKey: .at)
            quantityValue = try values.decode(Double.self, forKey: .quantityValue)
            unit = try values.decode(String.self, forKey: .unit)
            anchor = try values.decodeIfPresent(String.self, forKey: .anchor)
            quantityModifier = try values.decode(String?.self, forKey: .quantityModifier)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(at, forKey: .at)
            try values.encode(quantityValue, forKey: .quantityValue)
            try values.encode(unit, forKey: .unit)
            try values.encodeIfPresent(anchor, forKey: .anchor)
            try values.encode(quantityModifier, forKey: .quantityModifier)
        }
    }

    struct Ingredient: Identifiable, Codable, Equatable, Sendable {
        static let categoryOrder = ["肉类", "水产类", "蔬菜", "谷薯类", "豆类", "菌菇藻类", "蛋类", "乳制品", "油脂类", "调味品", "坚果类", "水果", "饮品类", "其他"]

        static func normalizedCategory(_ category: String) -> String {
            let labels = ["grains_tubers": "谷薯类", "legumes_soy": "豆类", "vegetables": "蔬菜", "mushrooms_algae": "菌菇藻类", "fruits": "水果", "nuts_seeds": "坚果类", "red_meat": "肉类", "poultry": "肉类", "seafood": "水产类", "eggs": "蛋类", "dairy": "乳制品", "oils_fats": "油脂类", "sugars_sweeteners": "调味品", "seasonings_spices": "调味品", "tea_coffee_cocoa": "饮品类", "alcohol": "饮品类", "water": "饮品类", "other": "其他"]
            let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
            if let label = labels[trimmed] { return label }
            return categoryOrder.contains(trimmed) ? trimmed : "其他"
        }

        let id: UUID
        var name: String
        var category: String
        var emoji: String?
        var isEstimated: Bool
        var substitutes: [String]
        var uses: [Use]
        var role: String

        init(id: UUID = UUID(), name: String, category: String = "其他", emoji: String? = nil, isEstimated: Bool = true,
             substitutes: [String] = [], uses: [Use] = [], role: String = "main") {
            self.id = id
            self.name = name
            self.category = category
            self.emoji = emoji
            self.isEstimated = isEstimated
            self.substitutes = substitutes
            self.uses = uses
            self.role = role
        }

        private enum CodingKeys: String, CodingKey {
            case id, name, category, role, emoji, isEstimated, substitutes, uses
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            name = try values.decode(String.self, forKey: .name)
            category = try values.decodeIfPresent(String.self, forKey: .category) ?? "其他"
            role = try values.decode(String.self, forKey: .role)
            emoji = try values.decodeIfPresent(String.self, forKey: .emoji)
            isEstimated = try values.decode(Bool.self, forKey: .isEstimated)
            substitutes = try values.decode([String].self, forKey: .substitutes)
            uses = try values.decode([Use].self, forKey: .uses)
        }

        func encode(to encoder: Encoder) throws {
            var values = encoder.container(keyedBy: CodingKeys.self)
            try values.encode(id, forKey: .id)
            try values.encode(name, forKey: .name)
            try values.encode(category, forKey: .category)
            try values.encode(role, forKey: .role)
            try values.encodeIfPresent(emoji, forKey: .emoji)
            try values.encode(isEstimated, forKey: .isEstimated)
            try values.encode(substitutes, forKey: .substitutes)
            try values.encode(uses, forKey: .uses)
        }

        /// 只合并相同单位，保留各单位首次出现的顺序，不推测换算关系。
        var quantities: [Quantity] {
            var result: [Quantity] = []
            for use in uses {
                if let index = result.firstIndex(where: { $0.unit == use.unit && $0.modifier == use.quantityModifier }) {
                    result[index].value += use.quantityValue
                } else {
                    result.append(.init(value: use.quantityValue, unit: use.unit, modifier: use.quantityModifier))
                }
            }
            return result
        }

        var displayAmount: String? {
            let amounts = quantities.compactMap { quantity -> String? in
                guard quantity.value.isFinite, !quantity.unit.isEmpty else { return nil }
                return quantity.value.formatted(.number.precision(.fractionLength(0...6))) + " " + (quantity.modifier ?? "") + quantity.unit
            }
            return amounts.isEmpty ? nil : amounts.joined(separator: " + ")
        }
    }

    struct Quantity: Codable, Equatable, Sendable {
        var value: Double
        var unit: String
        var modifier: String? = nil
    }

    struct StatedTime: Codable, Equatable, Sendable {
        var minutes: Double
        var text: String
    }

    struct Time: Codable, Equatable, Sendable {
        var stated: StatedTime?
        var prepActiveMinutes: Int?
        var prepWaitMinutes: Int?
        var stepsActiveMinutes: Int?
        var stepsWaitMinutes: Int?
        var basis: String

        init(stated: StatedTime? = nil, prepActiveMinutes: Int? = nil, prepWaitMinutes: Int? = nil,
             stepsActiveMinutes: Int? = nil, stepsWaitMinutes: Int? = nil, basis: String = "") {
            self.stated = stated
            self.prepActiveMinutes = prepActiveMinutes
            self.prepWaitMinutes = prepWaitMinutes
            self.stepsActiveMinutes = stepsActiveMinutes
            self.stepsWaitMinutes = stepsWaitMinutes
            self.basis = basis
        }

        var preparationMinutes: Int? {
            guard let prepActiveMinutes, let prepWaitMinutes else { return nil }
            return prepActiveMinutes + prepWaitMinutes
        }

        var stepsMinutes: Int? {
            guard let stepsActiveMinutes, let stepsWaitMinutes else { return nil }
            return stepsActiveMinutes + stepsWaitMinutes
        }

        /// 原文用时优先，否则仅求四项净时间之和，不添加机动时间。
        var totalMinutes: Double? {
            if let stated { return stated.minutes }
            guard let preparationMinutes, let stepsMinutes else { return nil }
            return Double(preparationMinutes) + Double(stepsMinutes)
        }
    }

    struct Servings: Codable, Equatable, Sendable {
        var stated: String?
        var estimatedPeople: Double?

        init(stated: String? = nil, estimatedPeople: Double? = nil) {
            self.stated = stated
            self.estimatedPeople = estimatedPeople
        }
    }

    struct UtensilUse: Codable, Equatable, Sendable {
        var at: String
        var anchor: String?
    }

    struct Equipment: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        var name: String
        var required: Bool
        var substitute: String?
        var uses: [UtensilUse]

        init(id: UUID = UUID(), name: String, required: Bool = false, substitute: String? = nil, uses: [UtensilUse] = []) {
            self.id = id
            self.name = name
            self.required = required
            self.substitute = substitute
            self.uses = uses
        }

        private enum CodingKeys: String, CodingKey { case id, name, required, substitute, uses }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            required = try container.decode(Bool.self, forKey: .required)
            substitute = try container.decodeIfPresent(String.self, forKey: .substitute)
            // V22 之前保存的器具没有 uses；缺失时视为未关联步骤。
            uses = try container.decodeIfPresent([UtensilUse].self, forKey: .uses) ?? []
        }
    }

    struct Tool: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        var name: String
        var uses: [UtensilUse]

        init(id: UUID = UUID(), name: String, uses: [UtensilUse] = []) {
            self.id = id
            self.name = name
            self.uses = uses
        }

        private enum CodingKeys: String, CodingKey { case id, name, uses }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            // V22 之前保存的工具没有 uses；保留工具名称和原有灶单。
            uses = try container.decodeIfPresent([UtensilUse].self, forKey: .uses) ?? []
        }
    }

    struct Timer: Codable, Equatable, Sendable {
        var label: String
        var seconds: Int
        var text: String
    }

    struct Preparation: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        var step: String
        var details: String
        var timers: [Timer]
        var highlights: [String]
        var tips: [String]

        init(id: UUID = UUID(), step: String = "", details: String, timers: [Timer] = [],
             tips: [String] = [], highlights: [String] = []) {
            self.id = id
            self.step = step
            self.details = details
            self.timers = timers
            self.highlights = highlights
            self.tips = tips
        }

        private enum CodingKeys: String, CodingKey { case id, step, details, timers, highlights, tips }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            step = try values.decode(String.self, forKey: .step)
            details = try values.decode(String.self, forKey: .details)
            timers = try values.decode([Timer].self, forKey: .timers)
            highlights = try values.decode([String].self, forKey: .highlights)
            tips = try values.decode([String].self, forKey: .tips)
        }
    }

    struct CookingStep: Identifiable, Codable, Equatable, Sendable {
        let id: UUID
        var order: Int
        var step: String
        var details: String
        var timers: [Timer]
        var highlights: [String]
        var tips: [String]

        init(id: UUID = UUID(), order: Int = 1, step: String = "", details: String, timers: [Timer] = [],
             tips: [String] = [], highlights: [String] = []) {
            self.id = id
            self.order = order
            self.step = step
            self.details = details
            self.timers = timers
            self.highlights = highlights
            self.tips = tips
        }

        private enum CodingKeys: String, CodingKey { case id, order, step, details, timers, highlights, tips }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            order = try values.decode(Int.self, forKey: .order)
            step = try values.decode(String.self, forKey: .step)
            details = try values.decode(String.self, forKey: .details)
            timers = try values.decode([Timer].self, forKey: .timers)
            highlights = try values.decode([String].self, forKey: .highlights)
            tips = try values.decode([String].self, forKey: .tips)
        }
    }

    struct Flavor: Codable, Equatable, Sendable {
        var taste: String?
        var mouthfeel: String?

        init(taste: String? = nil, mouthfeel: String? = nil) {
            self.taste = taste
            self.mouthfeel = mouthfeel
        }
    }

    struct IngredientUsage: Equatable, Sendable, Identifiable {
        let ingredientID: UUID
        let useIndex: Int
        var id: String { "\(ingredientID.uuidString)-\(useIndex)" }
        let name: String
        let quantityValue: Double
        let quantityUnit: String
        var quantityModifier: String? = nil
        /// 不能定位的锚点转为段下展示；原始 uses 不改变。
        let anchor: String?
    }

    /// 新结果保存前景画布像素坐标及原始归一化坐标；旧结果依原版本解释。
    struct PlatableAnalysis: Codable, Equatable, Sendable {
        var isPlatable: Bool
        var subjectPoints: [[Int]]?
        var imageWidth: Int
        var imageHeight: Int
        var promptVersion: String
        var name: String? = nil
        var language: String? = nil
        var coordinateSpace: String? = nil
        var normalizedSubjectPoints: [[Int]]? = nil
        var edible: Bool
        var negativePoints: [[Int]]
    }

    let id: UUID
    var serverRevision: Int? = nil
    var sourceContentID: String? = nil
    var review: [RecipeDraft.ReviewItem]? = nil
    var plateSeedID: UUID? = nil
    var effectivePlateID: UUID { plateSeedID ?? id }
    var syncedImages: [MealSyncImage] = []
    var foregroundRole: MediaPurpose? = nil
    var platingDisabled = false
    var name: String
    var vesselID: String?
    var imagePath: String?
    var originalImagePath: String?
    var croppedImagePath: String?
    var foregroundImagePath: String? = nil
    var visionStickerImagePath: String? = nil
    var pendingStickerBounds: CGRect? = nil
    var foodImagePath: String?
    var platePlacement: PlatePlacement?
    var platableAnalysis: PlatableAnalysis? = nil
    var cuisineTags: [String]
    var category: String
    var emoji: String? = nil
    var season: [String]
    var cookingMethods: [String]
    var difficulty: String
    var time: Time
    var servings: Servings
    var equipment: [Equipment]
    var ingredients: [Ingredient]
    var flavor: Flavor
    var searchTags: [String]
    var tools: [Tool]
    var preparation: [Preparation]
    var steps: [CookingStep]
    var tips: [String]
    let createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), name: String, imagePath: String? = nil,
         originalImagePath: String? = nil, croppedImagePath: String? = nil, vesselID: String? = nil,
         foodImagePath: String? = nil, platePlacement: PlatePlacement? = nil,
         cuisineTags: [String] = [], category: String = "other", season: [String] = [],
         cookingMethods: [String] = [], difficulty: String = "", time: Time = .init(),
         servings: Servings = .init(), equipment: [Equipment] = [],
         ingredients: [Ingredient] = [], flavor: Flavor = .init(), searchTags: [String] = [],
         tools: [Tool] = [], preparation: [Preparation] = [], steps: [CookingStep] = [],
         tips: [String] = [], createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id
        self.name = name
        self.vesselID = vesselID
        self.foodImagePath = foodImagePath
        self.platePlacement = platePlacement
        self.imagePath = imagePath
        self.originalImagePath = originalImagePath
        self.croppedImagePath = croppedImagePath
        self.cuisineTags = cuisineTags
        self.category = category
        self.season = season
        self.cookingMethods = cookingMethods
        self.difficulty = difficulty
        self.time = time
        self.servings = servings
        self.equipment = equipment
        self.ingredients = ingredients
        self.flavor = flavor
        self.searchTags = searchTags
        self.tools = tools
        self.preparation = preparation
        self.steps = steps
        self.tips = tips
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var orderedSteps: [CookingStep] {
        steps.enumerated().sorted {
            $0.element.order == $1.element.order ? $0.offset < $1.offset : $0.element.order < $1.element.order
        }.map(\.element)
    }

    var imagePaths: Set<String> {
        Set([imagePath, originalImagePath, croppedImagePath, foregroundImagePath,
             visionStickerImagePath, foodImagePath].compactMap { $0 })
    }

    /// 名称必须在整道菜中唯一，避免把用量挂到错误步骤。
    func ingredientUsages(forStep name: String) -> [IngredientUsage] {
        Self.ingredientUsages(forStep: name, ingredients: ingredients, preparation: preparation, steps: steps)
    }

    static func ingredientUsages(forStep name: String, ingredients: [Ingredient], preparation: [Preparation], steps: [CookingStep]) -> [IngredientUsage] {
        let candidates = preparation.map { ($0.step, $0.details) } + steps.map { ($0.step, $0.details) }
        let matches = candidates.filter { $0.0 == name }
        guard matches.count == 1, let details = matches.first?.1 else { return [] }
        return ingredients.flatMap { ingredient in
            ingredient.uses.enumerated().filter { $0.element.at == name }.map { index, use in
                IngredientUsage(ingredientID: ingredient.id, useIndex: index, name: ingredient.name,
                                quantityValue: use.quantityValue, quantityUnit: use.unit, quantityModifier: use.quantityModifier,
                                anchor: use.anchor.flatMap { !$0.isEmpty && details.contains($0) ? $0 : nil })
            }
        }
    }
}

extension Recipe {
    init(confirmedDraft draft: RecipeDraft, id: UUID = UUID(), timestamp: Date = .now) throws {
        let draft = try draft.validated()
        self.init(
            id: id, name: draft.name, cuisineTags: draft.cuisineTags, category: draft.category,
            season: draft.season, cookingMethods: draft.cookingMethods, difficulty: draft.difficulty,
            time: .init(stated: draft.time.stated.map { .init(minutes: $0.minutes, text: $0.text) },
                        prepActiveMinutes: draft.time.prepActiveMinutes, prepWaitMinutes: draft.time.prepWaitMinutes,
                        stepsActiveMinutes: draft.time.stepsActiveMinutes, stepsWaitMinutes: draft.time.stepsWaitMinutes,
                        basis: draft.time.basis),
            servings: .init(stated: draft.servings.stated, estimatedPeople: draft.servings.estimatedPeople),
            equipment: draft.equipment.map { .init(name: $0.name, required: $0.required, substitute: $0.substitute, uses: $0.uses.map { .init(at: $0.at, anchor: $0.anchor) }) },
            ingredients: draft.ingredients.map { item in
                .init(name: item.name, category: item.category, emoji: item.emoji, isEstimated: item.isEstimated,
                      substitutes: item.substitutes,
                      uses: item.uses.map { .init(at: $0.at, quantityValue: $0.quantityValue, unit: $0.unit, anchor: $0.anchor, quantityModifier: $0.quantityModifier) },
                      role: item.role)
            },
            flavor: .init(taste: draft.flavor.taste, mouthfeel: draft.flavor.mouthfeel), searchTags: [], tools: draft.tools.map { .init(name: $0.name, uses: $0.uses.map { .init(at: $0.at, anchor: $0.anchor) }) },
            preparation: draft.preparation.map {
                .init(step: $0.step, details: $0.details, timers: $0.timers.map(\.domainValue), tips: $0.tips, highlights: $0.highlights)
            },
            steps: draft.steps.map {
                .init(order: $0.order, step: $0.step, details: $0.details,
                      timers: $0.timers.map(\.domainValue), tips: $0.tips, highlights: $0.highlights)
            }, tips: draft.tips, createdAt: timestamp, updatedAt: timestamp
        )
        sourceContentID = draft.id.isEmpty ? nil : draft.id
        review = draft.review
        emoji = draft.emoji
        searchTags = refreshedSearchTags()
    }

    func refreshedSearchTags() -> [String] {
        let methods = [
            "deep_fry": "炸", "saute": "炒", "pan_fry": "煎", "flash_fry": "爆",
            "steam": "蒸", "boil": "煮", "stew": "炖", "braise": "烧",
            "master_stock": "卤", "hot_pot_dip": "涮", "simmer_covered": "焖",
            "thick_stew": "烩", "blanch": "焯", "long_simmer": "熬", "griddle": "烙",
            "roast": "烤", "smoke": "熏", "cold_mix": "凉拌", "raw": "生食",
            "pickle_cure": "腌渍", "ferment": "发酵", "chill_set": "冷藏定型",
            "blend_brew": "搅打调制", "other": "其他"
        ]
        let ingredientCategories: Set<String> = ["grains_tubers", "legumes_soy", "vegetables",
            "mushrooms_algae", "red_meat", "poultry", "seafood"]
        var values = self.cuisineTags
        if let category = RecipeCategory.labels[self.category] { values.append(category) }
        values.append(contentsOf: self.season)
        values.append(contentsOf: self.cookingMethods.compactMap { methods[$0] })
        values.append(self.difficulty)
        values.append(contentsOf: [self.flavor.taste, self.flavor.mouthfeel].compactMap { $0 })
        values.append(contentsOf: self.equipment.map(\.name))
        values.append(contentsOf: self.ingredients.filter { ingredientCategories.contains($0.category) }.map(\.name))
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

private extension RecipeDraft.Timer {
    var domainValue: Recipe.Timer { .init(label: label, seconds: seconds, text: text) }
}
