/**
 * [INPUT]: 依赖 RecipeEditing、食谱仓库和账号同步。
 * [OUTPUT]: 提供单条用量的即时保存。
 * [POS]: 从仓库读取最新食谱。登录账号的内容编辑在保存时入队。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

extension RecipeDetailViewModel {
    @discardableResult
    func saveIngredientUse(ingredientID: UUID, useIndex: Int, quantity: Double) -> Bool {
        do {
            guard let latest = try repository.recipe(id: recipeID) else { throw RecipeRepositoryError.saveFailed }
            let updated = try RecipeEditing.editUse(latest, ingredientID: ingredientID, useIndex: useIndex, quantity: quantity)
            if let recipeSync {
                try recipeSync.recordRecipeUpsert(previous: latest, updated: updated)
            } else {
                try repository.save(updated)
            }
            recipe = updated
            saveError = nil
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }
}
