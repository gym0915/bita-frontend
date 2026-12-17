import Foundation
import SwiftData

enum RecipeGenerationTaskStoreError: Error, Equatable {
    case unavailable
    case saveFailed
    case readFailed
}

@MainActor
protocol RecipeGenerationTaskStoring: AnyObject {
    func save(_ task: RecipeGenerationTaskRecord) throws
    func task(id: UUID) throws -> RecipeGenerationTaskRecord?
    func recoverableTasks() throws -> [RecipeGenerationTaskRecord]
    func delete(ids: Set<UUID>) throws
    func deleteAll() throws
}

@Model
final class RecipeGenerationTaskPersistentModel {
    @Attribute(.unique) var taskID: UUID
    var payload: Data

    init(taskID: UUID, payload: Data) {
        self.taskID = taskID
        self.payload = payload
    }
}

@MainActor
final class SwiftDataRecipeGenerationTaskStore: RecipeGenerationTaskStoring {
    private let context: ModelContext

    init(container: ModelContainer) {
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    func save(_ task: RecipeGenerationTaskRecord) throws {
        do {
            let payload = try JSONEncoder().encode(task)
            if let stored = try persistentModel(id: task.id) {
                stored.payload = payload
            } else {
                context.insert(RecipeGenerationTaskPersistentModel(taskID: task.id, payload: payload))
            }
            try context.save()
        } catch {
            context.rollback()
            QiShiLogger.error(
                .recipeGeneration,
                "generationTaskStore.saveFailed task=\(task.id) status=\(task.status.rawValue) error=\(QiShiLogger.describe(error))"
            )
            throw RecipeGenerationTaskStoreError.saveFailed
        }
    }

    func task(id: UUID) throws -> RecipeGenerationTaskRecord? {
        do {
            guard let model = try persistentModel(id: id) else { return nil }
            return try JSONDecoder().decode(RecipeGenerationTaskRecord.self, from: model.payload)
        } catch {
            QiShiLogger.error(
                .recipeGeneration,
                "generationTaskStore.readFailed task=\(id) error=\(QiShiLogger.describe(error))"
            )
            throw RecipeGenerationTaskStoreError.readFailed
        }
    }

    func recoverableTasks() throws -> [RecipeGenerationTaskRecord] {
        do {
            return try context.fetch(FetchDescriptor<RecipeGenerationTaskPersistentModel>())
                .map { try JSONDecoder().decode(RecipeGenerationTaskRecord.self, from: $0.payload) }
                .filter(\.status.isRecoverable)
                .sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            QiShiLogger.error(
                .recipeGeneration,
                "generationTaskStore.recoverableTasksFailed error=\(QiShiLogger.describe(error))"
            )
            throw RecipeGenerationTaskStoreError.readFailed
        }
    }

    func deleteAll() throws {
        do {
            try context.delete(model: RecipeGenerationTaskPersistentModel.self)
            try context.save()
        } catch {
            context.rollback()
            QiShiLogger.error(
                .recipeGeneration,
                "generationTaskStore.deleteAllFailed error=\(QiShiLogger.describe(error))"
            )
            throw RecipeGenerationTaskStoreError.saveFailed
        }
    }

    func delete(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        do {
            let models = try context.fetch(FetchDescriptor<RecipeGenerationTaskPersistentModel>())
            for model in models where ids.contains(model.taskID) {
                context.delete(model)
            }
            try context.save()
        } catch {
            context.rollback()
            QiShiLogger.error(
                .recipeGeneration,
                "generationTaskStore.deleteFailed count=\(ids.count) error=\(QiShiLogger.describe(error))"
            )
            throw RecipeGenerationTaskStoreError.saveFailed
        }
    }

    private func persistentModel(id: UUID) throws -> RecipeGenerationTaskPersistentModel? {
        var descriptor = FetchDescriptor<RecipeGenerationTaskPersistentModel>(
            predicate: #Predicate { $0.taskID == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

@MainActor
final class InMemoryRecipeGenerationTaskStore: RecipeGenerationTaskStoring {
    private var storage: [UUID: RecipeGenerationTaskRecord]
    private let saveError: RecipeGenerationTaskStoreError?
    private let readError: RecipeGenerationTaskStoreError?

    init(
        tasks: [RecipeGenerationTaskRecord] = [],
        saveError: RecipeGenerationTaskStoreError? = nil,
        readError: RecipeGenerationTaskStoreError? = nil
    ) {
        storage = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        self.saveError = saveError
        self.readError = readError
    }

    func save(_ task: RecipeGenerationTaskRecord) throws {
        if let saveError { throw saveError }
        storage[task.id] = task
    }

    func task(id: UUID) throws -> RecipeGenerationTaskRecord? {
        if let readError { throw readError }
        return storage[id]
    }

    func recoverableTasks() throws -> [RecipeGenerationTaskRecord] {
        if let readError { throw readError }
        return storage.values
            .filter(\.status.isRecoverable)
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func deleteAll() throws {
        storage.removeAll()
    }

    func delete(ids: Set<UUID>) throws {
        for id in ids {
            storage.removeValue(forKey: id)
        }
    }
}
