/**
 * [INPUT]: 依赖食谱和灶单快照、账号媒体下载和食记仓库。
 * [OUTPUT]: 提供食谱和灶单的食记写入器。
 * [POS]: 补齐来源媒体后复制图片与摆盘。灶单写入使用冻结的用量和步骤。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import UIKit

@MainActor
struct RecipeMealRecorder {
    let store: any MealRecipeStoring
    let imageStore: any RecipeImageStoring
    var recipeSync: SyncCoordinator? = nil

    func unrecorded(_ dishes: [CookingList.DishSnapshot], on date: Date, calendar: Calendar) throws -> [CookingList.DishSnapshot] {
        try dishes.filter { try !store.hasRecipe(sourceRecipeID: $0.sourceRecipeID, on: date, calendar: calendar) }
    }

    func record(dishes: [CookingList.DishSnapshot], repository: any RecipeRepository, on date: Date) async -> [UUID] {
        var ids: [UUID] = []
        for dish in dishes {
            do {
                let recipe = try repository.recipe(id: dish.sourceRecipeID)
                if let recipe { ids.append(try await record(recipe: recipe, on: date, frozenDish: dish)) }
                else { ids.append(try await record(dish: dish, on: date)) }
            } catch { continue }
        }
        return ids
    }

    func record(recipe: Recipe, on date: Date, frozenDish: CookingList.DishSnapshot? = nil) async throws -> UUID {
        var current = recipe
        var displayData: Data?
        if let recipeSync {
            if recipe.hasUncachedMedia {
                guard let loaded = try await recipeSync.ensureRecipeMedia(for: recipe.id) else {
                    throw RecipeImageError.sourceMissing
                }
                current = loaded
            }
            if let artwork = PlatedArtworkRequest(recipe: current), let path = current.foodImagePath {
                let food = try await imageStore.read(path)
                displayData = try await artwork.compose(food: food)
            }
        }
        let usesOriginal = ServerRecipeMapper.displaySource(for: current) == .original
        let paths = [("display", usesOriginal ? nil : current.imagePath), ("original", current.originalImagePath),
                     ("foreground", current.foregroundImagePath), ("edible", current.foodImagePath),
                     ("crop", current.croppedImagePath)]
        let recognition = current.platableAnalysis.flatMap { try? JSONEncoder().encode($0) }
        return try await write(snapshot: snapshot(from: current, frozenDish: frozenDish), paths: paths,
            date: date, plating: recognition, promptVersion: current.platableAnalysis?.promptVersion,
            vesselID: current.vesselID, placement: current.platePlacement, displayData: displayData)
    }

    func record(dish: CookingList.DishSnapshot, on date: Date) async throws -> UUID {
        try await write(snapshot: snapshot(from: dish), paths: [("display", dish.imagePath)], date: date, plating: nil, promptVersion: nil, vesselID: nil, placement: nil)
    }

    private func write(snapshot: MealSnapshot, paths: [(String, String?)], date: Date, plating: Data?, promptVersion: String?, vesselID: String?, placement: PlatePlacement?, displayData: Data? = nil) async throws -> UUID {
        var images: [String: Data] = [:]
        images["display"] = displayData
        for (role, path) in paths where images[role] == nil {
            if let path, let data = try? await imageStore.read(path), UIImage(data: data) != nil { images[role] = data }
        }
        return try await store.createRecipe(snapshot: snapshot, images: images, on: date, platingPayload: plating, promptVersion: promptVersion, vesselID: vesselID, platePlacement: placement)
    }

    func snapshot(from recipe: Recipe, frozenDish: CookingList.DishSnapshot? = nil) -> MealSnapshot {
        snapshot(name: frozenDish?.name ?? recipe.name, id: recipe.id, updatedAt: recipe.updatedAt,
            ingredients: frozenDish?.ingredients ?? recipe.ingredients,
            preparation: frozenDish?.preparation ?? recipe.preparation,
            cooking: frozenDish?.orderedCookingSteps ?? recipe.orderedSteps,
            servings: recipe.servings.stated, people: recipe.servings.estimatedPeople,
            methods: recipe.cookingMethods, category: frozenDish?.category ?? recipe.category, emoji: recipe.emoji)
    }

    func snapshot(from dish: CookingList.DishSnapshot) -> MealSnapshot {
        snapshot(name: dish.name, id: dish.sourceRecipeID, updatedAt: nil, ingredients: dish.ingredients, preparation: dish.preparation, cooking: dish.orderedCookingSteps, servings: nil, people: nil, methods: nil, category: dish.category, emoji: nil)
    }

    private func snapshot(name: String, id: UUID, updatedAt: Date?, ingredients sourceIngredients: [Recipe.Ingredient], preparation sourcePreparation: [Recipe.Preparation], cooking sourceCooking: [Recipe.CookingStep], servings: String?, people: Double?, methods: [String]?, category: String?, emoji: String?) -> MealSnapshot {
        let preparation = sourcePreparation.enumerated().map { index, step in
            MealSnapshot.Step(id: UUID(), phase: "preparation", sortOrder: index,
                              sourceStepID: step.id, sourceStepCode: step.step, details: step.details)
        }
        let cooking = sourceCooking.enumerated().map { index, step in
            MealSnapshot.Step(id: UUID(), phase: "cooking", sortOrder: index,
                              sourceStepID: step.id, sourceStepCode: step.step, details: step.details)
        }
        let steps = preparation + cooking
        let byCode = Dictionary(grouping: steps.filter { !($0.sourceStepCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                                by: { $0.sourceStepCode! })
        let ingredients = sourceIngredients.map { ingredient in
            MealSnapshot.Ingredient(
                id: UUID(), name: ingredient.name, category: ingredient.category,
                amounts: ingredient.uses.map { use in
                    let matches = byCode[use.at] ?? []
                    return MealSnapshot.Amount(value: use.quantityValue, unit: use.unit,
                                               modifier: use.quantityModifier, sourceStepCode: use.at,
                                               sourceAnchor: use.anchor, stepID: matches.count == 1 ? matches[0].id : nil)
                }, sourceRecipeIngredientID: ingredient.id, isEstimated: ingredient.isEstimated, emoji: ingredient.emoji, role: ingredient.role
            )
        }
        return MealSnapshot(name: name, source: .recipe, ingredients: ingredients,
                            recipeServingsText: servings,
                            recipeEstimatedPeople: people,
                            consumedAmountText: nil, consumedMultiplier: nil,
                            sourceRecipeID: id, sourceRecipeName: name,
                            sourceRecipeUpdatedAt: updatedAt, steps: steps,
                            cookingMethods: methods, category: category, emoji: emoji)
    }

}
