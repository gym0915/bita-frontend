/**
 * [INPUT]: 依赖 Recipe 快照与 Foundation 值类型。
 * [OUTPUT]: 提供灶单、采购项、可替代食材及用量汇总模型。
 * [POS]: 灶单持久化与展示共用的领域模型。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct CookingList: Codable, Equatable, Sendable {
    enum ShoppingItemID: Codable, Hashable, Sendable {
        case name(String)

        case ingredient(recipeID: UUID, ingredientID: UUID)
    }

    struct DishSnapshot: Identifiable, Codable, Equatable, Sendable {
        let sourceRecipeID: UUID
        var id: UUID { sourceRecipeID }
        var name: String
        var imagePath: String?
        var category: String?
        var prepActiveMinutes: Int?
        var prepWaitMinutes: Int?
        var stepsActiveMinutes: Int?
        var stepsWaitMinutes: Int?
        var ingredients: [Recipe.Ingredient]
        var equipment: [Recipe.Equipment]?
        var tools: [Recipe.Tool]?
        var preparation: [Recipe.Preparation]
        var cookingSteps: [Recipe.CookingStep]
        var tips: [String]

        init(recipe: Recipe) {
            sourceRecipeID = recipe.id
            name = recipe.name
            imagePath = recipe.imagePath
            category = recipe.category
            prepActiveMinutes = recipe.time.prepActiveMinutes
            prepWaitMinutes = recipe.time.prepWaitMinutes
            stepsActiveMinutes = recipe.time.stepsActiveMinutes
            stepsWaitMinutes = recipe.time.stepsWaitMinutes
            ingredients = recipe.ingredients
            equipment = recipe.equipment
            tools = recipe.tools
            preparation = recipe.preparation
            cookingSteps = recipe.steps
            tips = recipe.tips
        }

        var effectiveCategory: String { category ?? "other" }

        var preparationMinutes: Int? {
            guard let prepActiveMinutes, let prepWaitMinutes else { return nil }
            return prepActiveMinutes + prepWaitMinutes
        }

        var cookingMinutes: Int? {
            guard let stepsActiveMinutes, let stepsWaitMinutes else { return nil }
            return stepsActiveMinutes + stepsWaitMinutes
        }

        var orderedCookingSteps: [Recipe.CookingStep] {
            cookingSteps.enumerated()
                .sorted {
                    $0.element.order == $1.element.order
                        ? $0.offset < $1.offset
                        : $0.element.order < $1.element.order
                }
                .map(\.element)
        }

        func ingredientUsages(forStep name: String) -> [Recipe.IngredientUsage] {
            Recipe.ingredientUsages(forStep: name, ingredients: ingredients, preparation: preparation, steps: cookingSteps)
        }

        func utensils(forStep name: String) -> [String] {
            let equipmentNames = (equipment ?? []).compactMap { item in
                item.uses.contains { $0.at == name } ? item.name : nil
            }
            let toolNames = (tools ?? []).compactMap { item in
                item.uses.contains { $0.at == name } ? item.name : nil
            }
            var seen = Set<String>()
            return (equipmentNames + toolNames).filter { utensil in
                !utensil.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && seen.insert(utensil).inserted
            }
        }
    }

    struct ShoppingSource: Identifiable, Equatable, Sendable {
        let recipeID: UUID
        let recipeName: String
        let ingredientID: UUID
        let category: String
        let substitutes: [String]
        let quantities: [Recipe.Quantity]

        var id: String { recipeID.uuidString + ":" + ingredientID.uuidString }
    }

    struct ShoppingItem: Identifiable, Equatable, Sendable {
        let id: ShoppingItemID
        var name: String
        var sources: [ShoppingSource]

        var category: String {
            guard let first = sources.first else { return "其他" }
            let category = Recipe.Ingredient.normalizedCategory(first.category)
            return sources.allSatisfy { Recipe.Ingredient.normalizedCategory($0.category) == category }
                ? category : "其他"
        }

        var sourceRecipeIDs: [UUID] {
            var seen = Set<UUID>()
            return sources.compactMap { source in
                seen.insert(source.recipeID).inserted ? source.recipeID : nil
            }
        }

        var quantities: [Recipe.Quantity] {
            Self.quantities(from: sources)
        }

        var substitutes: [String] {
            var seen = Set<String>()
            var result: [String] = []
            for raw in sources.flatMap(\.substitutes) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
                result.append(trimmed)
            }
            return result
        }

        static func quantities(from sources: [ShoppingSource]) -> [Recipe.Quantity] {
            var totals: [Recipe.Quantity] = []
            for quantity in sources.flatMap(\.quantities) {
                if let index = totals.firstIndex(where: { $0.unit == quantity.unit && $0.modifier == quantity.modifier }) {
                    totals[index].value += quantity.value
                } else {
                    totals.append(quantity)
                }
            }
            return totals
        }
    }

    var dishes: [DishSnapshot] = []
    var completedShoppingItemIDs: Set<ShoppingItemID> = []

    func contains(recipeID: UUID) -> Bool {
        dishes.contains { $0.sourceRecipeID == recipeID }
    }

    mutating func add(recipe: Recipe) -> Bool {
        guard !contains(recipeID: recipe.id) else { return false }
        dishes.insert(DishSnapshot(recipe: recipe), at: 0)
        return true
    }

    mutating func remove(recipeID: UUID) -> Bool {
        let previousCompletedItems = Set(
            shoppingItems.filter(isShoppingItemCompleted).map(\.id)
        )
        let oldCount = dishes.count
        dishes.removeAll { $0.sourceRecipeID == recipeID }
        guard dishes.count != oldCount else { return false }
        completedShoppingItemIDs = previousCompletedItems.intersection(Set(shoppingItems.map(\.id)))
        return true
    }

    func isShoppingItemCompleted(_ item: ShoppingItem) -> Bool {
        completedShoppingItemIDs.contains(item.id)
    }

    mutating func toggleShoppingItem(_ id: ShoppingItemID) {
        guard shoppingItems.contains(where: { $0.id == id }) else { return }
        if completedShoppingItemIDs.contains(id) {
            completedShoppingItemIDs.remove(id)
        } else {
            completedShoppingItemIDs.insert(id)
        }
    }

    var shoppingItems: [ShoppingItem] {
        var items: [ShoppingItem] = []
        var indexes: [ShoppingItemID: Int] = [:]

        for dish in dishes {
            for ingredient in dish.ingredients {
                let name = ingredient.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedName = name.lowercased()
                let id: ShoppingItemID = normalizedName.isEmpty
                    ? .ingredient(recipeID: dish.sourceRecipeID, ingredientID: ingredient.id)
                    : .name(normalizedName)
                let source = ShoppingSource(
                    recipeID: dish.sourceRecipeID,
                    recipeName: dish.name,
                    ingredientID: ingredient.id,
                    category: ingredient.category,
                    substitutes: ingredient.substitutes,
                    quantities: ingredient.quantities
                )

                if let index = indexes[id] {
                    items[index].sources.append(source)
                } else {
                    indexes[id] = items.endIndex
                    items.append(ShoppingItem(id: id, name: name, sources: [source]))
                }
            }
        }

        return items
    }

}
