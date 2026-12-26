import Foundation

struct ObjectRecognition: Codable, Sendable, Equatable {
    /// 换算后的坐标基于方向校正后的完整前景画布。
    struct ForegroundCoordinates: Codable, Sendable, Equatable {
        var imageWidth: Int
        var imageHeight: Int
        var subjectPoints: [[Int]]?
    }

    struct Food: Codable, Sendable, Equatable {
        struct Ingredient: Codable, Sendable, Equatable {
            let name: String
            let category: String
            let emoji: String
            let estimatedGrams: Double?
            let role: String

            enum CodingKeys: String, CodingKey {
                case name, category, role, emoji
                case estimatedGrams = "estimated_grams"
            }

            init(name: String, category: String, emoji: String, estimatedGrams: Double? = nil, role: String = "main") {
                self.name = name
                self.category = category
                self.emoji = emoji
                self.estimatedGrams = estimatedGrams
                self.role = role
            }
        }
        struct Nutrition: Codable, Sendable, Equatable {
            let energyKcal: Double
            let carbsG: Double
            let proteinG: Double
            let fatG: Double
            let fiberG: Double

            enum CodingKeys: String, CodingKey {
                case energyKcal = "energy_kcal"
                case carbsG = "carbs_g", proteinG = "protein_g", fatG = "fat_g", fiberG = "fiber_g"
            }
        }
        struct Quantity: Codable, Sendable, Equatable {
            let value: Int
            let unit: String
            let size: String?

            var displayText: String {
                let units = ["ge": "个", "ke": "颗", "li": "粒", "zhi": "只", "gen": "根",
                             "ban": "瓣", "pian": "片", "duo": "朵", "tiao": "条", "kuai": "块",
                             "ba": "把", "sheet": "张", "bulb": "头", "plant": "棵", "segment": "段",
                             "chuan": "串", "bowl": "碗", "dish": "碟", "plate": "盘", "cup": "杯",
                             "basin": "盆", "pot": "锅", "bottle": "瓶", "box": "盒", "pack": "包",
                             "bag": "袋", "can": "罐", "portion": "份", "pile": "堆"]
                let modifier = size == "large" ? "大" : (size == "small" ? "小" : "")
                return "\(value)\(modifier)\(units[unit] ?? unit)"
            }
        }

        let name: String
        let category: String
        let emoji: String
        let structuredQuantity: Quantity
        let servingG: Int
        let ingredients: [Ingredient]
        let nutrition: Nutrition
        let cookingMethod: String
        var quantity: String { structuredQuantity.displayText }

        enum CodingKeys: String, CodingKey {
            case name, category, emoji, ingredients, nutrition
            case structuredQuantity = "quantity", servingG = "serving_g", cookingMethod = "cooking_method"
        }
    }

    let name: String
    var edible: Bool? = nil
    var category: String? = nil
    var confidence: Double? = nil
    var categoryCode: String? = nil
    var language: String? = nil
    var isPlatable: Bool? = nil
    var subjectPoints: [[Int]]? = nil
    var negativePoints: [[Int]] = []
    var foregroundCoordinates: ForegroundCoordinates? = nil
    var foods: [Food]? = nil

    enum CodingKeys: String, CodingKey {
        case name, edible, category, confidence, language, foregroundCoordinates, foods
        case categoryCode = "category_code"
        case isPlatable = "is_platable"
        case subjectPoints = "subject_points"
        case negativePoints = "negative_points"
    }
}


/// 食物内容快照独立于来源食谱；图片识别或食谱工序可以暂时为空。
struct MealSnapshot: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case image, recipe, voice
    }

    struct Amount: Codable, Equatable, Sendable {
        var value: Double?
        var unit: String?
        var modifier: String?
        var sourceStepCode: String? = nil
        var sourceAnchor: String? = nil
        var stepID: UUID? = nil
        var id: UUID? = nil
    }

    struct Ingredient: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var category: String?
        var amounts: [Amount]
        var sourceRecipeIngredientID: UUID?
        var isEstimated: Bool? = nil
        var emoji: String? = nil
        var role: String = "main"
    }

    struct Step: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var phase: String
        var sortOrder: Int
        var sourceStepID: UUID?
        var sourceStepCode: String?
        var details: String
    }

    var name: String?
    var source: Source
    var recognition: ObjectRecognition? = nil
    var ingredients: [Ingredient]
    var recipeServingsText: String?
    var recipeEstimatedPeople: Double?
    var consumedAmountText: String?
    var consumedMultiplier: Double?
    /// 来源仅用于说明，不用于读取或同步食记。
    var sourceRecipeID: UUID?
    var sourceRecipeName: String?
    var sourceRecipeUpdatedAt: Date?
    var steps: [Step] = []
    var cookingMethods: [String]? = nil
    var category: String? = nil
    var emoji: String? = nil
}

extension MealSnapshot {
    /// 输出营养提示词需要的食记快照，不读取来源食谱。
    func recipeNutritionInputJSON() throws -> String {
        guard source == .recipe else { throw CocoaError(.coderInvalidValue) }
        func optional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }

        let ingredientValues: [[String: Any]] = ingredients.map { ingredient in
            let amounts: [[String: Any]] = ingredient.amounts.map { amount in
                ["id": optional(amount.id?.uuidString), "value": optional(amount.value), "unit": optional(amount.unit),
                 "modifier": optional(amount.modifier), "sourceStepCode": optional(amount.sourceStepCode),
                 "sourceAnchor": optional(amount.sourceAnchor), "stepID": optional(amount.stepID?.uuidString)]
            }
            return ["id": ingredient.id.uuidString, "name": ingredient.name, "category": optional(ingredient.category),
                    "isEstimated": optional(ingredient.isEstimated), "amounts": amounts]
        }
        let stepValues: [[String: Any]] = steps.map { step in
            ["id": step.id.uuidString, "phase": step.phase, "sortOrder": step.sortOrder,
             "sourceStepCode": optional(step.sourceStepCode), "details": step.details]
        }
        let food: [String: Any] = [
            "name": optional(name), "category": optional(category), "sourceKind": "recipe",
            "cookingMethods": optional(cookingMethods),
            "ingredients": ingredientValues, "steps": stepValues
        ]
        let data = try JSONSerialization.data(withJSONObject: ["foods": [food]],
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        return text
    }
}

/// 单条食记用于饮食均衡与宏量营养统计的轻量输入。
struct MealBalanceSource: Equatable, Sendable {
    let mealID: UUID
    let mealDate: Date
    var mealLocalDate: String = ""
    let snapshot: MealNutritionSnapshot
}
