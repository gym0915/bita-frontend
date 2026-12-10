/**
 * [INPUT]: 依赖 AIModelTransporting、AIJSONResponse 与食记营养快照。
 * [OUTPUT]: 提供食记编辑模型、响应校验器与模型客户端。
 * [POS]: 食记对话修改的 AI 边界，校验快照并交付保存层。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct MealNutritionSnapshot: Codable, Equatable, Sendable {
    struct Nutrition: Codable, Equatable, Sendable {
        var energyKcal: Double?
        var proteinG: Double?
        var fatG: Double?
        var carbsG: Double?
        var fiberG: Double?

        static let unknown = Nutrition(energyKcal: nil, proteinG: nil, fatG: nil, carbsG: nil, fiberG: nil)
        var isValid: Bool {
            [energyKcal, proteinG, fatG, carbsG, fiberG].allSatisfy { $0.map { $0.isFinite && $0 >= 0 } ?? true }
        }
    }
    struct Ingredient: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var category: String?
        var emoji: String?
        var estimatedRetainedGrams: Double?
        var estimatedEatenGrams: Double?
        var eaten: Bool
        var isDeleted: Bool
        var nutrition: Nutrition
        var assumption: String?
        var role: String = "main"
    }
    struct Food: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        var category: String?
        var emoji: String?
        var quantityText: String?
        var estimatedGrams: Double?
        var estimatedEatenGrams: Double?
        var eaten: Bool
        var isDeleted: Bool
        var ingredients: [Ingredient]
        var nutrition: Nutrition
        var assumption: String?
    }
    var name: String
    var foods: [Food]
    var summary: String

    var isValid: Bool {
        let ids = foods.map(\.id) + foods.flatMap { $0.ingredients.map(\.id) }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Set(ids).count == ids.count else { return false }
        func valid(_ n: Double?) -> Bool { n.map { $0.isFinite && $0 >= 0 } ?? true }
        return foods.allSatisfy { food in
            !food.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            valid(food.estimatedGrams) && valid(food.estimatedEatenGrams) && (food.eaten || food.estimatedEatenGrams == 0) && food.nutrition.isValid &&
            food.ingredients.allSatisfy { ingredient in
                !ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                valid(ingredient.estimatedRetainedGrams) && valid(ingredient.estimatedEatenGrams) && (ingredient.eaten || ingredient.estimatedEatenGrams == 0) && ingredient.nutrition.isValid
            }
        }
    }

    var validationIssues: [String] {
        var issues: [String] = []
        let ids = foods.map(\.id) + foods.flatMap { $0.ingredients.map(\.id) }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("empty_snapshot_name") }
        if Set(ids).count != ids.count { issues.append("duplicate_ids") }
        func invalid(_ value: Double?) -> Bool { value.map { !$0.isFinite || $0 < 0 } ?? false }
        for food in foods {
            let prefix = "food=\(food.id)"
            if food.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("\(prefix) empty_name") }
            if invalid(food.estimatedGrams) { issues.append("\(prefix) invalid_estimated_grams") }
            if invalid(food.estimatedEatenGrams) { issues.append("\(prefix) invalid_eaten_grams") }
            if !food.eaten && food.estimatedEatenGrams != 0 { issues.append("\(prefix) uneaten_with_nonzero_or_missing_grams") }
            if !food.nutrition.isValid { issues.append("\(prefix) invalid_nutrition") }
            for ingredient in food.ingredients {
                let item = "\(prefix) ingredient=\(ingredient.id)"
                if ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("\(item) empty_name") }
                if invalid(ingredient.estimatedRetainedGrams) { issues.append("\(item) invalid_retained_grams") }
                if invalid(ingredient.estimatedEatenGrams) { issues.append("\(item) invalid_eaten_grams") }
                if !ingredient.eaten && ingredient.estimatedEatenGrams != 0 { issues.append("\(item) uneaten_with_nonzero_or_missing_grams") }
                if !ingredient.nutrition.isValid { issues.append("\(item) invalid_nutrition") }
            }
        }
        return issues
    }
}

struct MealEditChange: Codable, Equatable, Sendable {
    var foodID: UUID
    var ingredientID: UUID?
    var before: String?
    var after: String
    var displayText: String
    var status: String? = "modify"
    enum CodingKeys: String, CodingKey { case foodID = "foodId", ingredientID = "ingredientId", before, after, displayText, status }
}

struct MealEditResult: Codable, Equatable, Sendable {
    var snapshot: MealNutritionSnapshot?
    var changes: [MealEditChange]
    var unresolved: [String]
    var summary: String
}

struct MealEditFollowUpContext: Codable, Sendable {
    let previousMessage: String
    let question: String
}

protocol MealEditing: Sendable {
    func editMeal(snapshot: MealNutritionSnapshot, message: String, followUp: MealEditFollowUpContext?) async throws -> MealEditResponse
}

struct MealEditResponse: Sendable {
    let result: MealEditResult
    let provider: String
    let modelName: String
    let promptVersion: String
}

enum MealEditParser {
    static func parse(_ output: String, original: MealNutritionSnapshot) throws -> MealEditResult {
        let diagnosticID = UUID()
        do {
            return try validate(output, original: original, diagnosticID: diagnosticID)
        } catch {
            QiShiLogger.error(.mealArchive, "mealEdit.validationFailed diagnosticID=\(diagnosticID) error=\(QiShiLogger.describe(error))")
            if QiShiLogger.isEnabled {
                do {
                    let encoder = JSONEncoder()
                    encoder.keyEncodingStrategy = .convertToSnakeCase
                    QiShiLogger.errorData(.mealArchive, label: "mealEdit.original diagnosticID=\(diagnosticID)", data: try encoder.encode(original))
                } catch {
                    QiShiLogger.error(.mealArchive, "mealEdit.originalEncodingFailed diagnosticID=\(diagnosticID) error=\(QiShiLogger.describe(error))")
                }
                QiShiLogger.errorData(.mealArchive, label: "mealEdit.output diagnosticID=\(diagnosticID)", data: Data(output.utf8))
            }
            throw error
        }
    }

    private static func validate(_ output: String, original: MealNutritionSnapshot, diagnosticID: UUID) throws -> MealEditResult {
        func invalid(_ reason: String) -> QiShiAIError {
            QiShiLogger.error(.mealArchive, "mealEdit.validation diagnosticID=\(diagnosticID) reason=\(reason)")
            return .validationFailed
        }
        let extracted = try AIJSONResponse.extract(output)
        let data = extracted
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var result = try decoder.decode(MealEditResult.self, from: data)
        if let updated = result.snapshot, updated.name != original.name {
            result.changes.removeAll { change in
                guard change.status == "modify", change.ingredientID == nil,
                      change.before == original.name, change.after == updated.name,
                      let oldFood = original.foods.first(where: { $0.id == change.foodID }),
                      let newFood = updated.foods.first(where: { $0.id == change.foodID }) else { return false }
                return oldFood == newFood
            }
        }
        guard !result.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              result.changes.allSatisfy({ !$0.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { QiShiLogger.error(.mealArchive, "mealEdit.validation diagnosticID=\(diagnosticID) reason=empty_summary_or_change_text"); throw QiShiAIError.invalidResponse }
        let allowedStatuses = Set(["keep", "modify", "delete", "add"])
        guard result.changes.allSatisfy({ $0.status.map(allowedStatuses.contains) == true }) else { throw invalid("invalid_change_status") }
        guard result.changes.allSatisfy({ $0.status == "add" || $0.before != nil }) else { throw invalid("missing_change_before") }
        let targets = result.changes.map { "\($0.foodID.uuidString):\($0.ingredientID?.uuidString ?? "food")" }
        guard Set(targets).count == targets.count else { throw invalid("duplicate_change_target") }
        if result.changes.allSatisfy({ $0.status == "keep" }) && (result.snapshot == nil || result.snapshot?.name == original.name) {
            guard result.snapshot == nil || result.snapshot == original else { throw invalid("snapshot_changed_without_changes") }
            for change in result.changes {
                guard let food = original.foods.first(where: { $0.id == change.foodID }),
                      change.ingredientID == nil || food.ingredients.contains(where: { $0.id == change.ingredientID }) else { throw invalid("invalid_keep_target") }
            }
            result.snapshot = nil
            return result
        }
        guard var updated = result.snapshot else { throw invalid("missing_snapshot") }
        let originalIDs = original.foods.map(\.id)
        let updatedIDs = updated.foods.map(\.id)
        let originalIDSet = Set(originalIDs)
        let updatedIDSet = Set(updatedIDs)
        guard updatedIDs.filter({ originalIDSet.contains($0) }) == originalIDs else { throw invalid("original_foods_removed_or_reordered") }
        let changesByFood = Dictionary(grouping: result.changes, by: \.foodID)
        guard Set(changesByFood.keys).isSubset(of: updatedIDSet),
              updatedIDSet.subtracting(originalIDSet).allSatisfy({ id in
                  changesByFood[id]?.contains(where: { $0.ingredientID == nil }) == true
              }) else { throw invalid("invalid_food_change_targets") }
        for index in updated.foods.indices {
            let food = updated.foods[index]
            guard changesByFood[food.id]?.contains(where: { $0.ingredientID == nil }) == true,
                  let quantity = food.quantityText?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !food.name.isEmpty, quantity.hasSuffix(food.name) else { continue }
            let prefix = String(quantity.dropLast(food.name.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            updated.foods[index].quantityText = prefix.isEmpty ? nil : prefix
        }
        for index in updated.foods.indices {
            let food = updated.foods[index]
            guard let oldFood = original.foods.first(where: { $0.id == food.id }),
                  !oldFood.isDeleted, food.isDeleted,
                  changesByFood[food.id]?.contains(where: { $0.ingredientID == nil && $0.status == "delete" }) == true else { continue }
            for ingredientIndex in updated.foods[index].ingredients.indices {
                updated.foods[index].ingredients[ingredientIndex].isDeleted = true
            }
        }
        let zeroNutrition = MealNutritionSnapshot.Nutrition(energyKcal: 0, proteinG: 0, fatG: 0, carbsG: 0, fiberG: 0)
        for index in updated.foods.indices where !updated.foods[index].eaten {
            guard changesByFood[updated.foods[index].id]?.contains(where: { $0.ingredientID == nil }) == true else { continue }
            updated.foods[index].estimatedEatenGrams = 0
            updated.foods[index].nutrition = zeroNutrition
            for ingredientIndex in updated.foods[index].ingredients.indices {
                updated.foods[index].ingredients[ingredientIndex].eaten = false
                updated.foods[index].ingredients[ingredientIndex].estimatedEatenGrams = 0
                updated.foods[index].ingredients[ingredientIndex].nutrition = zeroNutrition
            }
        }
        guard updated.isValid else {
            if QiShiLogger.isEnabled, let data = try? JSONEncoder().encode(updated) {
                QiShiLogger.errorData(.mealArchive, label: "mealEdit.normalizedSnapshot diagnosticID=\(diagnosticID)", data: data)
            }
            throw invalid("invalid_snapshot issues=\(updated.validationIssues)")
        }
        for index in updated.foods.indices {
            guard let before = original.foods.first(where: { $0.id == updated.foods[index].id }) else { continue }
            guard let changes = changesByFood[before.id],
                  changes.contains(where: { $0.ingredientID != nil }),
                  updated.foods[index].estimatedGrams == nil,
                  let originalWeight = before.estimatedGrams else { continue }
            updated.foods[index].estimatedGrams = originalWeight
        }
        for foodIndex in updated.foods.indices {
            guard let changes = changesByFood[updated.foods[foodIndex].id] else { continue }
            let targets = Set(changes.compactMap(\.ingredientID))
            for ingredientIndex in updated.foods[foodIndex].ingredients.indices {
                let ingredient = updated.foods[foodIndex].ingredients[ingredientIndex]
                guard targets.contains(ingredient.id), !ingredient.eaten,
                      ingredient.estimatedEatenGrams == 0 else { continue }
                updated.foods[foodIndex].ingredients[ingredientIndex].nutrition = .init(
                    energyKcal: 0, proteinG: 0, fatG: 0, carbsG: 0, fiberG: 0)
            }
        }
        for before in original.foods {
            guard let after = updated.foods.first(where: { $0.id == before.id }) else { throw invalid("missing_food id=\(before.id)") }
            guard let changes = changesByFood[before.id] else {
                guard before == after else { throw invalid("unreported_food_change id=\(before.id)") }
                continue
            }
            let targets = Set(changes.compactMap(\.ingredientID))
            let oldIDs = Set(before.ingredients.map(\.id))
            let newIDs = Set(after.ingredients.map(\.id))
            guard oldIDs.isSubset(of: newIDs), targets.isSubset(of: oldIDs.union(newIDs)),
                  newIDs.subtracting(oldIDs).isSubset(of: targets) else { throw invalid("invalid_ingredient_ids food=\(before.id) old=\(oldIDs) new=\(newIDs) targets=\(targets)") }
            let wholeFoodChanged = changes.contains { $0.ingredientID == nil && $0.status != "keep" }
            var oldFoodValues = before
            var newFoodValues = after
            oldFoodValues.ingredients = []
            newFoodValues.ingredients = []
            if oldFoodValues != newFoodValues && !wholeFoodChanged {
                throw invalid("unreported_food_values_change food=\(before.id)")
            }
            for ingredient in before.ingredients where !targets.contains(ingredient.id) {
                guard let revised = after.ingredients.first(where: { $0.id == ingredient.id }) else { throw invalid("missing_ingredient food=\(before.id) ingredient=\(ingredient.id)") }
                if changes.contains(where: { $0.ingredientID == nil && $0.status == "delete" }) {
                    var expected = ingredient
                    expected.isDeleted = true
                    guard revised == expected else { throw invalid("unreported_deleted_ingredient_change food=\(before.id) ingredient=\(ingredient.id)") }
                } else if wholeFoodChanged {
                    guard revised.name == ingredient.name, revised.category == ingredient.category,
                          revised.role == ingredient.role,
                          revised.emoji == ingredient.emoji, revised.estimatedRetainedGrams == ingredient.estimatedRetainedGrams,
                          revised.isDeleted == ingredient.isDeleted else { throw invalid("unreported_ingredient_metadata_change food=\(before.id) ingredient=\(ingredient.id)") }
                } else {
                    guard revised == ingredient else { throw invalid("unreported_ingredient_change food=\(before.id) ingredient=\(ingredient.id)") }
                }
            }
            if !changes.contains(where: { $0.ingredientID == nil }) {
                guard before.name == after.name, before.category == after.category, before.emoji == after.emoji,
                      before.quantityText == after.quantityText, before.estimatedGrams == after.estimatedGrams,
                      before.eaten == after.eaten, before.isDeleted == after.isDeleted else { throw invalid("unreported_food_metadata_change food=\(before.id)") }
            }
        }
        for change in result.changes {
            let oldFood = original.foods.first { $0.id == change.foodID }
            guard let newFood = updated.foods.first(where: { $0.id == change.foodID }) else { throw invalid("missing_change_food") }
            if let ingredientID = change.ingredientID {
                let old = oldFood?.ingredients.first { $0.id == ingredientID }
                guard let new = newFood.ingredients.first(where: { $0.id == ingredientID }) else { throw invalid("missing_change_ingredient") }
                switch change.status {
                case "keep": guard old == new else { throw invalid("changed_keep") }
                case "add": guard old == nil, !new.isDeleted else { throw invalid("invalid_add") }
                case "delete": guard let old, !old.isDeleted, new.isDeleted else { throw invalid("invalid_delete") }
                case "modify": guard let old, !old.isDeleted, !new.isDeleted, old != new else { throw invalid("invalid_modify") }
                default: throw invalid("invalid_change_status")
                }
            } else {
                switch change.status {
                case "keep": guard oldFood == newFood else { throw invalid("changed_keep") }
                case "add": guard oldFood == nil, !newFood.isDeleted, newFood.ingredients.allSatisfy({ !$0.isDeleted }) else { throw invalid("invalid_add") }
                case "delete": guard let oldFood, !oldFood.isDeleted, newFood.isDeleted, newFood.ingredients.allSatisfy(\.isDeleted) else { throw invalid("invalid_delete") }
                case "modify": guard let oldFood, !oldFood.isDeleted, !newFood.isDeleted, oldFood != newFood else { throw invalid("invalid_modify") }
                default: throw invalid("invalid_change_status")
                }
            }
        }
        result.snapshot = updated
        return result
    }
}

/// 食记对话式修改业务用例：仅依赖 AIModelTransporting 传输抽象，与具体模型厂商和 API Key 解耦。
struct MealEditClient: MealEditing {
    static let promptVersion = "food-edit-prompt-v1.0.1"
    let transport: any AIModelTransporting
    let promptBundle: Bundle

    init(transport: any AIModelTransporting, promptBundle: Bundle = .main) {
        self.transport = transport
        self.promptBundle = promptBundle
    }

    init(
        keyStore: any APIKeyStoring,
        configuration: DeepSeekConfiguration = DeepSeekConfiguration(),
        urlSession: URLSession = .shared,
        promptBundle: Bundle = .main
    ) {
        self.init(
            transport: DeepSeekModelTransport(keyStore: keyStore, configuration: configuration, urlSession: urlSession),
            promptBundle: promptBundle
        )
    }

    func editMeal(snapshot: MealNutritionSnapshot, message: String, followUp: MealEditFollowUpContext? = nil) async throws -> MealEditResponse {
        if !snapshot.isValid {
            QiShiLogger.error(.mealArchive, "mealEdit.inputValidationFailed issues=\(snapshot.validationIssues)")
        }
        guard snapshot.isValid, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = promptBundle.url(forResource: "food-edit-prompt-v1.0.1", withExtension: "md"),
              let template = try? String(contentsOf: url, encoding: .utf8) else { throw QiShiAIError.configurationFailure }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let payload = try encoder.encode(snapshot)
        guard let snapshotText = String(data: payload, encoding: .utf8) else { throw QiShiAIError.invalidResponse }
        let escapedMessage = try JSONEncoder().encode(message)
        let messageText = String(decoding: escapedMessage, as: UTF8.self)
        let contextText = String(decoding: try JSONEncoder().encode(followUp), as: UTF8.self)
        let prompt = template.replacingOccurrences(of: "{{snapshot}}", with: snapshotText)
            .replacingOccurrences(of: "{{message}}", with: messageText)
            .replacingOccurrences(of: "{{follow_up}}", with: contextText)
        let response = try await transport.generateText(
            instructions: prompt,
            input: "请按要求返回 JSON。",
            schema: nil,
            scene: .mealEdit
        )
        let result = try MealEditParser.parse(response.text, original: snapshot)
        return .init(
            result: result,
            provider: response.metadata.provider,
            modelName: response.metadata.modelName,
            promptVersion: Self.promptVersion
        )
    }
}

extension DeepSeekAIClient: MealEditing {
    func editMeal(snapshot: MealNutritionSnapshot, message: String, followUp: MealEditFollowUpContext? = nil) async throws -> MealEditResponse {
        try await MealEditClient(transport: modelTransport)
            .editMeal(snapshot: snapshot, message: message, followUp: followUp)
    }
}

extension MealNutritionSnapshot {
    static func fromRecipe(_ result: RecipeMealNutritionResult, source: MealSnapshot?) throws -> Self {
        func nutrition(_ n: RecipeMealNutritionResult.Nutrition) -> Nutrition {
            .init(energyKcal: n.energyKcal.map(Double.init), proteinG: n.proteinG.map(Double.init),
                  fatG: n.fatG.map(Double.init), carbsG: n.carbsG.map(Double.init), fiberG: n.fiberG.map(Double.init))
        }
        let foods = try result.foods.map { food -> Food in
            guard food.ingredients.count == food.ingredientAnalysis.count else { throw QiShiAIError.validationFailed }
            let ingredients = try zip(food.ingredients, food.ingredientAnalysis).map { ingredient, analysis -> Ingredient in
                guard let id = UUID(uuidString: analysis.ingredientID) else { throw QiShiAIError.validationFailed }
                let grams = analysis.amounts.compactMap(\.estimatedRetainedG)
                let retained = !analysis.amounts.isEmpty && grams.count == analysis.amounts.count ? Double(grams.reduce(0, +)) : nil
                let sourceIngredient = source?.ingredients.first(where: { $0.id == id })
                return .init(id: id, name: ingredient.name, category: ingredient.category,
                             emoji: sourceIngredient?.emoji,
                             estimatedRetainedGrams: retained, estimatedEatenGrams: retained, eaten: true,
                             isDeleted: false, nutrition: nutrition(analysis.nutrition), assumption: analysis.nutritionBasis.explanation,
                             role: sourceIngredient?.role ?? "main")
            }
            return .init(id: UUID(), name: food.name, category: food.category, emoji: source?.emoji,
                         quantityText: ObjectRecognition.Food.Quantity(value: food.quantity.value, unit: food.quantity.unit, size: food.quantity.size).displayText,
                         estimatedGrams: food.servingG.map(Double.init), estimatedEatenGrams: food.servingG.map(Double.init),
                         eaten: true, isDeleted: false, ingredients: ingredients, nutrition: nutrition(food.nutrition), assumption: nil)
        }
        return .init(name: result.name, foods: foods, summary: result.summary)
    }

    static func fromRecognition(_ recognition: ObjectRecognition) -> Self {
        let foods = (recognition.foods ?? []).map { food in
            let n = food.nutrition
            let nutrition = Nutrition(energyKcal: Double(n.energyKcal), proteinG: Double(n.proteinG),
                                      fatG: Double(n.fatG), carbsG: Double(n.carbsG), fiberG: Double(n.fiberG))
            let ingredients = food.ingredients.map { ingredient in
                Ingredient(id: UUID(), name: ingredient.name, category: ingredient.category, emoji: ingredient.emoji,
                           estimatedRetainedGrams: ingredient.estimatedGrams, estimatedEatenGrams: ingredient.estimatedGrams, eaten: true, isDeleted: false,
                           nutrition: .unknown, assumption: ingredient.estimatedGrams == nil ? nil : "图片识别估算", role: ingredient.role)
            }
            return Food(id: UUID(), name: food.name, category: food.category, emoji: food.emoji,
                        quantityText: food.quantity, estimatedGrams: Double(food.servingG), estimatedEatenGrams: Double(food.servingG),
                        eaten: true, isDeleted: false, ingredients: ingredients, nutrition: nutrition, assumption: nil)
        }
        return .init(name: recognition.name, foods: foods, summary: recognition.summary ?? "")
    }
}

#if DEBUG
extension FixtureObjectRecognizer: MealEditing {
    func editMeal(snapshot: MealNutritionSnapshot, message: String, followUp: MealEditFollowUpContext? = nil) async throws -> MealEditResponse {
        var updated = snapshot
        var changes: [MealEditChange] = []
        for foodIndex in updated.foods.indices {
            for ingredientIndex in updated.foods[foodIndex].ingredients.indices {
                let ingredient = updated.foods[foodIndex].ingredients[ingredientIndex]
                guard message.contains(ingredient.name), message.contains("没吃") else { continue }
                updated.foods[foodIndex].ingredients[ingredientIndex].eaten = false
                updated.foods[foodIndex].ingredients[ingredientIndex].estimatedEatenGrams = 0
                updated.foods[foodIndex].ingredients[ingredientIndex].nutrition = .init(energyKcal: 0, proteinG: 0, fatG: 0, carbsG: 0, fiberG: 0)
                updated.foods[foodIndex].nutrition = updated.foods[foodIndex].ingredients.count == 1
                    ? .init(energyKcal: 0, proteinG: 0, fatG: 0, carbsG: 0, fiberG: 0) : .unknown
                changes.append(.init(foodID: updated.foods[foodIndex].id, ingredientID: ingredient.id, before: "已食用", after: "未食用", displayText: ingredient.name + "未食用"))
            }
        }
        let result = MealEditResult(snapshot: changes.isEmpty ? nil : updated, changes: changes,
                                    unresolved: changes.isEmpty ? ["无法确定修改内容"] : [],
                                    summary: changes.isEmpty ? "无法确定修改内容。" : "已记录\(updated.foods.flatMap(\.ingredients).filter { !$0.eaten }.map(\.name).joined(separator: "、"))未食用。")
        return .init(result: result, provider: "Fixture", modelName: "fixture", promptVersion: MealEditClient.promptVersion)
    }
}
#endif
