import Foundation
@testable import YouPu

enum CurrentRecipeFixture {
    static func data() throws -> Data {
        guard let url = Bundle.main.url(forResource: "recipe-structuring-prompt-v1.2.0", withExtension: "md") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        guard let section = text.range(of: "## 五、示范"),
              let start = text.range(of: "```json\n", range: section.upperBound..<text.endIndex),
              let end = text.range(of: "\n```", range: start.upperBound..<text.endIndex) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return Data(text[start.upperBound..<end.lowerBound].utf8)
    }

    static func object() throws -> [String: JSONValue] {
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: data()) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }
}

enum CurrentRecipeResponseCase: CaseIterable, Sendable {
    case extraKey, emptyOptionalArrays, missingOptionalArrays, missingName, missingIngredients, missingSteps
    case wrongIngredientsType, missingUseUnit, wrongUseUnitType, wrongQuantityType, malformedJSON, truncatedJSON

    func data() throws -> Data {
        if self == .malformedJSON { return Data(#"{"name" "损坏的 JSON"}"#.utf8) }
        if self == .truncatedJSON { return Data(try CurrentRecipeFixture.data().dropLast(20)) }
        var object = try CurrentRecipeFixture.object()
        switch self {
        case .extraKey: object["extra_note"] = "额外字段"
        case .emptyOptionalArrays:
            for key in ["equipment", "tools", "tips"] { object[key] = .array([]) }
        case .missingOptionalArrays:
            for key in ["equipment", "tools", "tips"] { object.removeValue(forKey: key) }
        case .missingName: object.removeValue(forKey: "name")
        case .missingIngredients: object.removeValue(forKey: "ingredients")
        case .missingSteps: object.removeValue(forKey: "steps")
        case .wrongIngredientsType: object["ingredients"] = "本应为数组"
        case .wrongQuantityType, .missingUseUnit, .wrongUseUnitType:
            if case .array(var ingredients) = object["ingredients"],
               case .object(var ingredient) = ingredients[0],
               case .array(var uses) = ingredient["uses"],
               case .object(var use) = uses[0] {
                switch self {
                case .missingUseUnit: use.removeValue(forKey: "unit")
                case .wrongUseUnitType: use["unit"] = .number(1)
                default: use["quantity_value"] = "500"
                }
                uses[0] = .object(use); ingredient["uses"] = .array(uses)
                ingredients[0] = .object(ingredient); object["ingredients"] = .array(ingredients)
            }
        case .malformedJSON, .truncatedJSON: break
        }
        return try JSONEncoder().encode(JSONValue.object(object))
    }
}
