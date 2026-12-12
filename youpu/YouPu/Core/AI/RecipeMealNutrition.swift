/**
 * [INPUT]: 依赖食谱领域模型、食记快照和 JSON 响应提取。
 * [OUTPUT]: 提供食谱转食记的冻结输入和营养结果校验。
 * [POS]: 冻结输入供服务端任务提交。营养模型供业务视图与测试共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

protocol RecipeMealNutritionAnalyzing: Sendable {
    func analyzeRecipeMeal(mealID: UUID, requestID: UUID, snapshotJSON: String) async throws -> RecipeMealNutritionResponse
}

struct RecipeMealNutritionResponse: Sendable {
    let result: RecipeMealNutritionResult
    let rawJSON: String
    let promptVersion: String
    let provider: String
    let modelName: String
}

struct RecipeMealNutritionResult: Codable, Equatable, Sendable {
    struct Nutrition: Codable, Equatable, Sendable {
        let energyKcal: Int?
        let carbsG: Int?
        let proteinG: Int?
        let fatG: Int?
        let fiberG: Int?
        enum CodingKeys: String, CodingKey {
            case energyKcal = "energy_kcal", carbsG = "carbs_g", proteinG = "protein_g", fatG = "fat_g", fiberG = "fiber_g"
        }
        var valid: Bool {
            [energyKcal, carbsG, proteinG, fatG, fiberG].allSatisfy { $0.map { $0 >= 0 } ?? true }
                && (fiberG == nil || carbsG == nil || fiberG! <= carbsG!)
        }
    }
    struct ReferenceNutrition: Codable, Equatable, Sendable {
        let energyKcal: Double?
        let carbsG: Double?
        let proteinG: Double?
        let fatG: Double?
        let fiberG: Double?
        enum CodingKeys: String, CodingKey {
            case energyKcal = "energy_kcal", carbsG = "carbs_g", proteinG = "protein_g", fatG = "fat_g", fiberG = "fiber_g"
        }
        var valid: Bool {
            [energyKcal, carbsG, proteinG, fatG, fiberG].allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true }
                && (fiberG == nil || carbsG == nil || fiberG! <= carbsG!)
        }
    }
    struct Ingredient: Codable, Equatable, Sendable { let name: String; let category: String? }
    struct Quantity: Codable, Equatable, Sendable { let value: Int; let unit: String; let size: String? }
    struct AmountAnalysis: Codable, Equatable, Sendable {
        let amountID: String
        let estimatedInputG: Int?
        let estimatedRetainedG: Int?
        let assumption: String
        enum CodingKeys: String, CodingKey {
            case amountID = "amount_id", estimatedInputG = "estimated_input_g", estimatedRetainedG = "estimated_retained_g", assumption
        }
    }
    struct NutritionBasis: Codable, Equatable, Sendable {
        let weightG: Int?
        let foodState: String
        let referencePer100g: ReferenceNutrition?
        let explanation: String
        enum CodingKeys: String, CodingKey {
            case weightG = "weight_g", foodState = "food_state", referencePer100g = "reference_per_100g", explanation
        }
    }
    struct IngredientAnalysis: Codable, Equatable, Sendable {
        let ingredientID: String
        let amounts: [AmountAnalysis]
        let nutritionBasis: NutritionBasis
        let nutrition: Nutrition
        enum CodingKeys: String, CodingKey {
            case ingredientID = "ingredient_id", amounts, nutritionBasis = "nutrition_basis", nutrition
        }
    }
    struct Food: Codable, Equatable, Sendable {
        let name: String
        let category: String?
        let quantity: Quantity
        let servingG: Int?
        let ingredients: [Ingredient]
        let ingredientAnalysis: [IngredientAnalysis]
        let weightAdjustmentG: Int?
        let weightAdjustmentReason: String
        let nutrition: Nutrition
        enum CodingKeys: String, CodingKey {
            case name, category, quantity, ingredients, nutrition
            case servingG = "serving_g", ingredientAnalysis = "ingredient_analysis"
            case weightAdjustmentG = "weight_adjustment_g", weightAdjustmentReason = "weight_adjustment_reason"
        }
    }
    let name: String
    let summary: String
    let edible: Bool
    let foods: [Food]
}

private struct RecipeMealNutritionInput: Decodable {
    struct Amount: Decodable { let id: String }
    struct Ingredient: Decodable { let id: String; let name: String; let category: String?; let amounts: [Amount] }
    struct Food: Decodable { let name: String; let category: String?; let sourceKind: String; let ingredients: [Ingredient] }
    let foods: [Food]
}

enum RecipeMealNutritionParser {
    static func parse(_ raw: String, snapshotJSON: String, requestID: String = UUID().uuidString) throws -> (RecipeMealNutritionResult, String) {
        let input = try JSONDecoder().decode(RecipeMealNutritionInput.self, from: Data(snapshotJSON.utf8))
        guard input.foods.count == 1, let source = input.foods.first, source.sourceKind == "recipe" else { throw QiShiAIError.validationFailed }
        let data = try AIJSONResponse.extract(raw, requestID: requestID)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              requiredKeys(root, ["name", "summary", "edible", "foods"]),
              let foods = root["foods"] as? [[String: Any]], foods.count == 1,
              let food = foods.first,
              requiredKeys(food, ["name", "category", "quantity", "serving_g", "ingredients", "ingredient_analysis", "weight_adjustment_g", "weight_adjustment_reason", "nutrition"]),
              let quantity = food["quantity"] as? [String: Any], requiredKeys(quantity, ["value", "unit", "size"]),
              let ingredients = food["ingredients"] as? [[String: Any]],
              ingredients.allSatisfy({ requiredKeys($0, ["name", "category"]) }),
              let analyses = food["ingredient_analysis"] as? [[String: Any]],
              analyses.allSatisfy(validAnalysisShape),
              let nutrition = food["nutrition"] as? [String: Any], validNutritionShape(nutrition)
        else { throw QiShiAIError.invalidResponse }
        let result = try JSONDecoder().decode(RecipeMealNutritionResult.self, from: data)
        let output = result.foods[0]
        guard !result.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !result.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              result.name == source.name, output.name == source.name, output.category == source.category,
              output.quantity.value == 1, output.quantity.unit == "portion", output.quantity.size == nil,
              output.servingG.map({ $0 >= 0 }) ?? true,
              output.nutrition.valid,
              output.ingredients.count == source.ingredients.count,
              output.ingredientAnalysis.count == source.ingredients.count,
              Set(source.ingredients.map(\.id)).count == source.ingredients.count,
              Set(source.ingredients.flatMap { $0.amounts.map(\.id) }).count == source.ingredients.reduce(0, { $0 + $1.amounts.count })
        else { throw QiShiAIError.validationFailed }
        for (index, ingredient) in source.ingredients.enumerated() {
            let displayed = output.ingredients[index]
            let analysis = output.ingredientAnalysis[index]
            guard displayed.name == ingredient.name, displayed.category == ingredient.category,
                  analysis.ingredientID == ingredient.id,
                  analysis.amounts.map(\.amountID) == ingredient.amounts.map(\.id),
                  Set(ingredient.amounts.map(\.id)).count == ingredient.amounts.count,
                  analysis.nutrition.valid, analysis.nutritionBasis.referencePer100g?.valid ?? true,
                  analysis.nutritionBasis.weightG.map({ $0 >= 0 }) ?? true,
                  analysis.amounts.allSatisfy({ ($0.estimatedInputG.map { $0 >= 0 } ?? true) && ($0.estimatedRetainedG.map { $0 >= 0 } ?? true) })
            else { throw QiShiAIError.validationFailed }
        }
        return (result, String(decoding: data, as: UTF8.self))
    }
    private static func requiredKeys(_ object: [String: Any], _ keys: [String]) -> Bool { keys.allSatisfy { object[$0] != nil } }
    private static func validNutritionShape(_ object: [String: Any]) -> Bool {
        requiredKeys(object, ["energy_kcal", "carbs_g", "protein_g", "fat_g", "fiber_g"])
    }
    private static func validAnalysisShape(_ object: [String: Any]) -> Bool {
        guard requiredKeys(object, ["ingredient_id", "amounts", "nutrition_basis", "nutrition"]),
              let amounts = object["amounts"] as? [[String: Any]],
              amounts.allSatisfy({ requiredKeys($0, ["amount_id", "estimated_input_g", "estimated_retained_g", "assumption"]) }),
              let basis = object["nutrition_basis"] as? [String: Any],
              requiredKeys(basis, ["weight_g", "food_state", "reference_per_100g", "explanation"]),
              (basis["reference_per_100g"] is NSNull || (basis["reference_per_100g"] as? [String: Any]).map(validNutritionShape) == true),
              let nutrition = object["nutrition"] as? [String: Any], validNutritionShape(nutrition) else { return false }
        return true
    }
}

#if DEBUG
extension FixtureObjectRecognizer: RecipeMealNutritionAnalyzing {
    func analyzeRecipeMeal(mealID: UUID, requestID: UUID, snapshotJSON: String) async throws -> RecipeMealNutritionResponse {
        if slowMealAnalysis { try await Task.sleep(for: .seconds(8)) }
        let input = try JSONDecoder().decode(RecipeMealNutritionInput.self, from: Data(snapshotJSON.utf8))
        guard let source = input.foods.first else { throw QiShiAIError.invalidResponse }
        let unknown = RecipeMealNutritionResult.Nutrition(energyKcal: nil, carbsG: nil, proteinG: nil, fatG: nil, fiberG: nil)
        let unknownReference = RecipeMealNutritionResult.ReferenceNutrition(energyKcal: nil, carbsG: nil, proteinG: nil, fatG: nil, fiberG: nil)
        let analyses = source.ingredients.map { ingredient in
            RecipeMealNutritionResult.IngredientAnalysis(
                ingredientID: ingredient.id,
                amounts: ingredient.amounts.map { .init(amountID: $0.id, estimatedInputG: nil, estimatedRetainedG: nil, assumption: "") },
                nutritionBasis: .init(weightG: nil, foodState: "", referencePer100g: unknownReference, explanation: ""), nutrition: unknown)
        }
        let food = RecipeMealNutritionResult.Food(name: source.name, category: source.category,
            quantity: .init(value: 1, unit: "portion", size: nil), servingG: nil,
            ingredients: source.ingredients.map { .init(name: $0.name, category: $0.category) },
            ingredientAnalysis: analyses, weightAdjustmentG: nil, weightAdjustmentReason: "", nutrition: unknown)
        let result = RecipeMealNutritionResult(name: source.name, summary: "食谱成品营养估算。", edible: true, foods: [food])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let rawJSON = String(decoding: try encoder.encode(result), as: UTF8.self)
        return RecipeMealNutritionResponse(result: result, rawJSON: rawJSON, promptVersion: "recipe-data-nutrition-prompt-v1.0.0", provider: "Fixture", modelName: "fixture")
    }
}
#endif
