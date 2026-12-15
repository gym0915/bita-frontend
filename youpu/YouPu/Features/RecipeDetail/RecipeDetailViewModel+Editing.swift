/**
 * [INPUT]: 依赖 RecipeEditing、食谱仓库和账号同步。
 * [OUTPUT]: 提供用量编辑、同步保存、详情媒体下载与旧图清理。
 * [POS]: 共用账号同步保存编辑。选盘时按需补齐食物或前景。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct RecipeDetailMediaRequest: Equatable {
    let assets: [UUID]
    let isOnline: Bool
    let needsFiles: Bool
    let retry: Int
}

extension RecipeDetailViewModel {
    func mediaRequest(retry: Int) -> RecipeDetailMediaRequest {
        RecipeDetailMediaRequest(assets: recipe?.syncedImages.map(\.assetId) ?? [],
            isOnline: recipeSync?.canDownloadRecipeMedia == true,
            needsFiles: recipe.map { PlatedArtworkRequest(recipe: $0) == nil && $0.hasUncachedMedia } == true, retry: retry)
    }

    @discardableResult
    func saveIngredientUse(ingredientID: UUID, useIndex: Int, quantity: Double) -> Bool {
        do {
            guard let latest = try repository.recipe(id: recipeID) else { throw RecipeRepositoryError.saveFailed }
            let updated = try RecipeEditing.editUse(latest, ingredientID: ingredientID, useIndex: useIndex, quantity: quantity)
            try saveRecipeEdit(previous: latest, updated: updated)
            recipe = updated
            saveError = nil
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    func saveRecipeEdit(previous: Recipe, updated: Recipe) throws {
        if let recipeSync {
            try recipeSync.recordRecipeUpsert(previous: previous, updated: updated)
        } else {
            try repository.save(updated)
        }
    }

    func hydrateMedia() async throws {
        guard let recipeSync, recipe?.hasUncachedMedia == true else { return }
        let id = recipeID
        _ = try await recipeSync.ensureRecipeMedia(for: id)
        try Task.checkCancellation()
        guard recipeID == id else { return }
        await loadAsync()
    }

    func cleanReplacedImages(_ paths: Set<String>) async {
        if let recipeSync {
            recipeSync.cleanupRecipeImages(paths)
        } else {
            for path in paths { await imageStore.remove(path) }
        }
    }
}
