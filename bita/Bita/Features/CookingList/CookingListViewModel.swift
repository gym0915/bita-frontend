import Foundation
import Observation

enum CookingListPhase: Equatable {
    case idle
    case loading
    case content
    case empty
    case failure
}

enum CookingListChangeResult: Equatable {
    case changed
    case unchanged
    case failed
}

@MainActor
@Observable
final class CookingListViewModel {
    private let recipeRepository: any RecipeRepository
    private let cookingListRepository: any CookingListRepository

    private(set) var phase: CookingListPhase = .idle
    private(set) var cookingList = CookingList()
    private(set) var additionCount = 0
    private(set) var missingSourceRecipeIDs: Set<UUID> = []

    init(
        recipeRepository: any RecipeRepository,
        cookingListRepository: any CookingListRepository
    ) {
        self.recipeRepository = recipeRepository
        self.cookingListRepository = cookingListRepository
    }

    func load() {
        phase = .loading
        do {
            apply(try cookingListRepository.load())
        } catch {
            phase = cookingList.dishes.isEmpty ? .empty : .failure
        }
    }

    func removeDish(id: UUID) -> CookingListChangeResult {
        do {
            let result = try cookingListRepository.removeRecipe(id: id)
            apply(result.list)
            return result.removed ? .changed : .unchanged
        } catch {
            return .failed
        }
    }

    func addDish(id: UUID) -> CookingListAddResult {
        do {
            guard let result = try cookingListRepository.addRecipe(id: id, from: recipeRepository) else {
                return .sourceMissing
            }
            apply(result.list)
            if result.added { additionCount += 1 }
            return result.added ? .added : .alreadyAdded
        } catch {
            return .failed
        }
    }

    func toggleShoppingItem(_ id: CookingList.ShoppingItemID) -> CookingListChangeResult {
        guard cookingList.shoppingItems.contains(where: { $0.id == id }) else { return .unchanged }
        var updated = cookingList
        updated.toggleShoppingItem(id)
        return persist(updated)
    }

    private func persist(_ updated: CookingList) -> CookingListChangeResult {
        do {
            try cookingListRepository.save(updated)
            apply(updated)
            return .changed
        } catch {
            return .failed
        }
    }

    private func apply(_ list: CookingList) {
        cookingList = list
        refreshSourceMetadataAndMissingSources()
        phase = cookingList.dishes.isEmpty ? .empty : .content
    }

    private func refreshSourceMetadataAndMissingSources() {
        var missingSources = Set<UUID>()
        var imagePathsChanged = false
        for index in cookingList.dishes.indices {
            let dish = cookingList.dishes[index]
            do {
                guard let recipe = try recipeRepository.recipe(id: dish.sourceRecipeID) else {
                    missingSources.insert(dish.sourceRecipeID)
                    continue
                }
                if cookingList.dishes[index].imagePath != recipe.imagePath {
                    cookingList.dishes[index].imagePath = recipe.imagePath
                    imagePathsChanged = true
                }
                if cookingList.dishes[index].category == nil {
                    cookingList.dishes[index].category = recipe.category
                }
                if cookingList.dishes[index].prepActiveMinutes == nil {
                    cookingList.dishes[index].prepActiveMinutes = recipe.time.prepActiveMinutes
                }
                if cookingList.dishes[index].prepWaitMinutes == nil {
                    cookingList.dishes[index].prepWaitMinutes = recipe.time.prepWaitMinutes
                }
                if cookingList.dishes[index].stepsActiveMinutes == nil {
                    cookingList.dishes[index].stepsActiveMinutes = recipe.time.stepsActiveMinutes
                }
                if cookingList.dishes[index].stepsWaitMinutes == nil {
                    cookingList.dishes[index].stepsWaitMinutes = recipe.time.stepsWaitMinutes
                }
                if cookingList.dishes[index].tips.isEmpty {
                    cookingList.dishes[index].tips = recipe.tips
                }
            } catch {
                continue
            }
        }
        missingSourceRecipeIDs = missingSources
        if imagePathsChanged {
            try? cookingListRepository.save(cookingList)
        }
    }
}
