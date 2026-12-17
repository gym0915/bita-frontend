/**
 * [INPUT]: 依赖食谱 JSON 样本与 Foundation JSONSerialization。
 * [OUTPUT]: 提供完整食谱样本及字段异常变体。
 * [POS]: 食谱解码、持久化和营养快照测试共用此样本。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
@testable import YouPu

enum CurrentRecipeFixture {
    private static let json = #"""
    {
      "id": "",
      "name": "潮汕海鲜粥",
      "servings": {"stated": null, "estimated_people": 2},
      "ingredients": [
        {"name": "干香菇", "category": "mushrooms_algae", "role": "supporting", "emoji": "🍄", "is_estimated": true, "substitutes": [], "uses": [{"at": "泡发干香菇", "quantity_value": 4, "unit": "朵", "quantity_modifier": null, "anchor": "干香菇"}]},
        {"name": "咸鸭蛋", "category": "eggs", "role": "supporting", "emoji": "🥚", "is_estimated": true, "substitutes": [], "uses": [{"at": "炒咸蛋黄和芝麻酱", "quantity_value": 2, "unit": "个", "quantity_modifier": null, "anchor": "咸蛋黄"}]},
        {"name": "河虾", "category": "seafood", "role": "main", "emoji": "🦐", "is_estimated": true, "substitutes": [], "uses": [{"at": "处理虾", "quantity_value": 200, "unit": "g", "quantity_modifier": null, "anchor": "河虾"}]},
        {"name": "小海鲜", "category": "seafood", "role": "main", "emoji": "🍽️", "is_estimated": true, "substitutes": [], "uses": [{"at": "准备小海鲜", "quantity_value": 100, "unit": "g", "quantity_modifier": null, "anchor": "小海鲜"}]},
        {"name": "大米", "category": "grains_tubers", "role": "main", "emoji": "🍚", "is_estimated": true, "substitutes": [], "uses": [{"at": "泡米", "quantity_value": 100, "unit": "g", "quantity_modifier": null, "anchor": "大米"}]},
        {"name": "水", "category": "water", "role": "seasoning", "emoji": "💧", "is_estimated": true, "substitutes": [], "uses": [{"at": "加水煮汤", "quantity_value": 1000, "unit": "ml", "quantity_modifier": null, "anchor": "水"}]},
        {"name": "生姜", "category": "vegetables", "role": "seasoning", "emoji": "🫚", "is_estimated": true, "substitutes": [], "uses": [{"at": "加水煮汤", "quantity_value": 4, "unit": "片", "quantity_modifier": null, "anchor": null}]},
        {"name": "香菜", "category": "vegetables", "role": "seasoning", "emoji": "🌿", "is_estimated": true, "substitutes": ["芹菜"], "uses": [{"at": "加香菜", "quantity_value": 10, "unit": "g", "quantity_modifier": null, "anchor": "香菜"}]},
        {"name": "食用油", "category": "oils_fats", "role": "seasoning", "emoji": "🍽️", "is_estimated": true, "substitutes": [], "uses": [{"at": "炒虾油", "quantity_value": 12, "unit": "ml", "quantity_modifier": null, "anchor": "油"}]},
        {"name": "盐", "category": "seasonings_spices", "role": "seasoning", "emoji": "🧂", "is_estimated": true, "substitutes": [], "uses": [{"at": "调味", "quantity_value": 2, "unit": "g", "quantity_modifier": null, "anchor": "盐"}]},
        {"name": "胡椒粉", "category": "seasonings_spices", "role": "seasoning", "emoji": "🧂", "is_estimated": true, "substitutes": [], "uses": [{"at": "撒胡椒粉出锅", "quantity_value": 1, "unit": "g", "quantity_modifier": null, "anchor": "胡椒粉"}]},
        {"name": "芝麻酱", "category": "seasonings_spices", "role": "seasoning", "emoji": "🧂", "is_estimated": false, "substitutes": [], "uses": [{"at": "炒咸蛋黄和芝麻酱", "quantity_value": 1, "unit": "勺", "quantity_modifier": null, "anchor": "芝麻酱"}]}
      ],
      "preparation": [
        {"step": "泡发干香菇", "details": "将干香菇放入碗中，提前泡发。", "highlights": [], "timers": [], "tips": []},
        {"step": "处理虾", "details": "取下河虾的虾头，留作炒虾油。将虾身放在案板上，用刀剖成两半。", "highlights": [], "timers": [], "tips": ["河虾虾身可以不剖开；剖开后更方便食用。"]},
        {"step": "准备小海鲜", "details": "可准备小海鲜，洗净、沥干。", "highlights": [], "timers": [], "tips": []},
        {"step": "泡米", "details": "将大米放入碗中，提前浸泡。", "highlights": [], "timers": [], "tips": []}
      ],
      "steps": [
        {"order": 1, "step": "炒虾油", "details": "砂锅中放油，加入虾头，煸炒至出虾油。", "highlights": [], "timers": [], "tips": []},
        {"order": 2, "step": "炒咸蛋黄和芝麻酱", "details": "加入咸蛋黄，不使用蛋白。加入芝麻酱，炒香。", "highlights": [], "timers": [], "tips": []},
        {"order": 3, "step": "加水煮汤", "details": "加入水。", "highlights": [], "timers": [], "tips": []},
        {"order": 4, "step": "捞出虾头和生姜", "details": "汤烧开后，捞出虾头和生姜。", "highlights": ["烧开"], "timers": [], "tips": []},
        {"order": 5, "step": "下米和香菇炖煮", "details": "加入泡好的大米和干香菇，炖15分钟。", "highlights": [], "timers": [{"label": "炖煮", "seconds": 900, "text": "15分钟"}], "tips": ["炖粥时可在锅沿架两根筷子，减少扑锅。"]},
        {"order": 6, "step": "调味", "details": "粥将熬好时，加入盐调味。", "highlights": [], "timers": [], "tips": []},
        {"order": 7, "step": "烫海鲜", "details": "加入虾和小海鲜，煮1分钟。", "highlights": [], "timers": [], "tips": ["虾和小海鲜容易熟，入锅后不要久煮。"]},
        {"order": 8, "step": "加香菜", "details": "加入香菜。", "highlights": [], "timers": [], "tips": []},
        {"order": 9, "step": "撒胡椒粉出锅", "details": "出锅前撒入胡椒粉。", "highlights": [], "timers": [], "tips": []}
      ],
      "tips": [
        "河虾虾身可以不剖开；剖开后更方便食用。",
        "炖粥时可在锅沿架两根筷子，减少扑锅。",
        "虾和小海鲜容易熟，入锅后不要久煮。"
      ],
      "review": [
        {"step": "准备小海鲜", "type": "补漏", "note": "原文没说小海鲜怎么处理，补充了洗净沥干"}
      ],
      "time": {"stated": null, "prep_active_minutes": 10, "prep_wait_minutes": 30, "steps_active_minutes": 6, "steps_wait_minutes": 20, "basis": "部分估算"},
      "equipment": [
        {"name": "砂锅", "required": false, "substitute": "普通汤锅", "uses": [{"at": "炒虾油", "anchor": "砂锅"}, {"at": "炒咸蛋黄和芝麻酱", "anchor": null}, {"at": "加水煮汤", "anchor": null}, {"at": "捞出虾头和生姜", "anchor": null}, {"at": "下米和香菇炖煮", "anchor": null}, {"at": "调味", "anchor": null}, {"at": "烫海鲜", "anchor": null}, {"at": "加香菜", "anchor": null}, {"at": "撒胡椒粉出锅", "anchor": null}]}
      ],
      "tools": [
        {"name": "刀", "uses": [{"at": "处理虾", "anchor": "刀"}]},
        {"name": "案板", "uses": [{"at": "处理虾", "anchor": "案板"}]},
        {"name": "筷子", "uses": [{"at": "下米和香菇炖煮", "anchor": null}]},
        {"name": "碗", "uses": [{"at": "泡发干香菇", "anchor": "碗"}, {"at": "泡米", "anchor": "碗"}]}
      ],
      "cuisine_tags": ["潮汕菜"],
      "category": "staples",
      "emoji": "🥣",
      "season": ["四季"],
      "cooking_methods": ["stew", "saute", "boil"],
      "difficulty": "中等",
      "flavor": {"taste": "咸鲜", "mouthfeel": "绵滑"}
    }
    """#

    static func data() throws -> Data {
        Data(json.utf8)
    }

    static func object() throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data()) as? [String: Any] else {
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
            for key in ["equipment", "tools", "tips"] { object[key] = [Any]() }
        case .missingOptionalArrays:
            for key in ["equipment", "tools", "tips"] { object.removeValue(forKey: key) }
        case .missingName: object.removeValue(forKey: "name")
        case .missingIngredients: object.removeValue(forKey: "ingredients")
        case .missingSteps: object.removeValue(forKey: "steps")
        case .wrongIngredientsType: object["ingredients"] = "本应为数组"
        case .wrongQuantityType, .missingUseUnit, .wrongUseUnitType:
            guard var ingredients = object["ingredients"] as? [[String: Any]],
                  var ingredient = ingredients.first,
                  var uses = ingredient["uses"] as? [[String: Any]],
                  var use = uses.first else {
                throw CocoaError(.fileReadCorruptFile)
            }
            switch self {
            case .missingUseUnit: use.removeValue(forKey: "unit")
            case .wrongUseUnitType: use["unit"] = 1
            default: use["quantity_value"] = "500"
            }
            uses[0] = use
            ingredient["uses"] = uses
            ingredients[0] = ingredient
            object["ingredients"] = ingredients
        case .malformedJSON, .truncatedJSON: break
        }
        return try JSONSerialization.data(withJSONObject: object)
    }
}
