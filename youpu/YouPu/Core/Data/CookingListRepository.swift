import Foundation
import SwiftData

enum CookingListRepositoryError: Error, Equatable {
    case saveFailed
    case readFailed
}

@MainActor
protocol CookingListRepository: AnyObject {
    func withSyncPage(_ write: () throws -> Void) throws
    func load() throws -> CookingList
    func save(_ cookingList: CookingList) throws
    func deleteAll() throws
}

enum CookingListAddResult: Equatable {
    case added
    case alreadyAdded
    case sourceMissing
    case failed
}

extension CookingListRepository {
    func withSyncPage(_ write: () throws -> Void) throws { try write() }

    func addRecipe(id: UUID, from recipes: any RecipeRepository) throws -> (list: CookingList, added: Bool)? {
        var list = try load()
        if list.contains(recipeID: id) { return (list, false) }
        guard let recipe = try recipes.recipe(id: id) else { return nil }
        _ = list.add(recipe: recipe)
        try save(list)
        return (list, true)
    }

    func removeRecipe(id: UUID) throws -> (list: CookingList, removed: Bool) {
        var list = try load()
        let removed = list.remove(recipeID: id)
        if removed { try save(list) }
        return (list, removed)
    }
}

@MainActor
final class SwiftDataCookingListRepository: CookingListRepository {
    private static let persistentID = UUID(uuidString: "20000000-0000-0000-0000-000000000001")!

    private let context: ModelContext
    private let sharesRecipeContext: Bool
    private var stagingSyncPage = false

    init(container: ModelContainer, sharedContext: ModelContext? = nil) {
        context = sharedContext ?? ModelContext(container)
        sharesRecipeContext = sharedContext != nil
        context.autosaveEnabled = false
    }

    func withSyncPage(_ write: () throws -> Void) throws {
        stagingSyncPage = true
        defer { stagingSyncPage = false }
        do {
            try write()
            if !sharesRecipeContext, context.hasChanges { try context.save() }
        } catch {
            if !sharesRecipeContext { context.rollback() }
            throw error
        }
    }

    func load() throws -> CookingList {
        do {
            guard let model = try persistentModel() else { return CookingList() }
            return try JSONDecoder().decode(CookingList.self, from: model.payload)
        } catch {
            QiShiLogger.error(.recipeGeneration, "cookingListStore.loadFailed error=\(QiShiLogger.describe(error))")
            throw CookingListRepositoryError.readFailed
        }
    }

    func save(_ cookingList: CookingList) throws {
        do {
            let payload = try JSONEncoder().encode(cookingList)
            if let model = try persistentModel() {
                model.payload = payload
            } else {
                context.insert(CookingListPersistentModel(id: Self.persistentID, payload: payload))
            }
            if !stagingSyncPage { try context.save() }
        } catch {
            context.rollback()
            throw CookingListRepositoryError.saveFailed
        }
    }

    func deleteAll() throws {
        do {
            for model in try context.fetch(FetchDescriptor<CookingListPersistentModel>()) {
                context.delete(model)
            }
            if !stagingSyncPage { try context.save() }
        } catch {
            context.rollback()
            throw CookingListRepositoryError.saveFailed
        }
    }

    private func persistentModel() throws -> CookingListPersistentModel? {
        let persistentID = Self.persistentID
        var descriptor = FetchDescriptor<CookingListPersistentModel>(
            predicate: #Predicate { $0.id == persistentID }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

@MainActor
final class InMemoryCookingListRepository: CookingListRepository {
    private var cookingList: CookingList
    private let saveError: CookingListRepositoryError?
    private let readError: CookingListRepositoryError?

    init(
        cookingList: CookingList = CookingList(),
        saveError: CookingListRepositoryError? = nil,
        readError: CookingListRepositoryError? = nil
    ) {
        self.cookingList = cookingList
        self.saveError = saveError
        self.readError = readError
    }

    func load() throws -> CookingList {
        if let readError { throw readError }
        return cookingList
    }

    func save(_ cookingList: CookingList) throws {
        if let saveError { throw saveError }
        self.cookingList = cookingList
    }

    func deleteAll() throws {
        cookingList = CookingList()
    }
}
