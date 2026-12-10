/**
 * [INPUT]: 依赖 Recipe 值类型。
 * [OUTPUT]: 提供单条食材用量的数量校验与更新。
 * [POS]: 食谱详情保存用量的纯函数规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum RecipeEditing {
    enum Error: Swift.Error { case invalidQuantity, missingIngredient, missingUse }

    static func normalizedQuantity(_ value: Double) throws -> Double {
        guard value.isFinite, value > 0 else { throw Error.invalidQuantity }
        let rounded = (value * 10).rounded() / 10
        guard abs(value - rounded) < 1e-9, rounded > 0 else { throw Error.invalidQuantity }
        return rounded
    }

    static func editUse(_ recipe: Recipe, ingredientID: UUID, useIndex: Int, quantity: Double) throws -> Recipe {
        var result = recipe
        guard let index = result.ingredients.firstIndex(where: { $0.id == ingredientID }) else { throw Error.missingIngredient }
        guard result.ingredients[index].uses.indices.contains(useIndex) else { throw Error.missingUse }
        result.ingredients[index].uses[useIndex].quantityValue = try normalizedQuantity(quantity)
        result.ingredients[index].isEstimated = false
        return result
    }
}
