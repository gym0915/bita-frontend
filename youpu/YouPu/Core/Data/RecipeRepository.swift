/**
 * [INPUT]: 依赖 SwiftData、食谱载荷和灶单仓库。
 * [OUTPUT]: 提供食谱查询、写入、照片引用查询和带灶单联动的删除。
 * [POS]: 详情页和同步协调器共用食谱仓库及删除规则。 同步页提交食谱和灶单变更。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData

enum RecipeRepositoryError: Error, Equatable {
    case unavailable
    case saveFailed
    case readFailed
}

struct RecipeQuery: Equatable, Sendable {
    enum Sort: Equatable, Sendable {
        case newestFirst
        case oldestFirst
    }

    var category: String?
    var sort: Sort

    init(category: String? = nil, sort: Sort = .newestFirst) {
        self.category = category
        self.sort = sort
    }
}

struct RecipeStorageSummary: Equatable, Sendable {
    let recipeCount: Int
    let databaseBytes: Int64?
}

/// 菜谱库单次查询快照：在数据库层一次完成总数统计、分类计数、当前分类筛选排序及待处理贴纸扫描。
struct RecipeLibrarySnapshot: Equatable, Sendable {
    let totalRecipeCount: Int
    let categoryCounts: [String: Int]
    let recipes: [Recipe]
    let pendingStickerRecipes: [Recipe]
}

@MainActor
protocol RecipeRepository: AnyObject {
    /// 生产环境持久化仓储开启异步后台查询，避免在主线程执行 SQLite I/O 与 JSON 解码。
    var prefersAsyncQueries: Bool { get }

    func withSyncPage(_ write: () throws -> Void) throws
    func save(_ recipe: Recipe) throws
    func recipe(id: UUID) throws -> Recipe?
    func recipes(matching query: RecipeQuery) throws -> [Recipe]
    func storageSummary() throws -> RecipeStorageSummary
    func delete(id: UUID) throws
    func deleteAll() throws
    func referencedRecipeImagePaths() throws -> Set<String>

    func fetchLibrarySnapshotAsync(category: String?, sort: RecipeQuery.Sort) async throws -> RecipeLibrarySnapshot
    func recipeAsync(id: UUID) async throws -> Recipe?
    func storageSummaryAsync() async throws -> RecipeStorageSummary
}

extension RecipeRepository {
    func withSyncPage(_ write: () throws -> Void) throws { try write() }
    var prefersAsyncQueries: Bool { false }

    func deleteRecipe(
        id: UUID,
        cookingListRepository: any CookingListRepository,
        afterDelete: (Recipe) throws -> Void = { _ in }
    ) throws -> Recipe? {
        let stored = try recipe(id: id)
        let originalList = try cookingListRepository.load()
        var updatedList = originalList
        let removed = updatedList.remove(recipeID: id)
        if removed { try cookingListRepository.save(updatedList) }

        do {
            try delete(id: id)
            if let stored {
                do {
                    try afterDelete(stored)
                } catch {
                    try save(stored)
                    throw error
                }
            }
            return stored
        } catch {
            if removed { try cookingListRepository.save(originalList) }
            throw error
        }
    }

    func recipes() throws -> [Recipe] {
        try recipes(matching: RecipeQuery())
    }

    func referencedRecipeImagePaths() throws -> Set<String> {
        try recipes().reduce(into: Set<String>()) { $0.formUnion($1.imagePaths) }
    }

    func referencedSharedMediaFileNames() throws -> Set<String> {
        Set(try referencedRecipeImagePaths().compactMap(RecipeImageReference.sharedMediaFileName))
    }

    func storageSummary() throws -> RecipeStorageSummary {
        RecipeStorageSummary(recipeCount: try recipes().count, databaseBytes: nil)
    }

    func fetchLibrarySnapshotAsync(category: String?, sort: RecipeQuery.Sort) async throws -> RecipeLibrarySnapshot {
        let allRecipes = try recipes(matching: RecipeQuery(category: nil, sort: sort))
        let counts = allRecipes.reduce(into: [String: Int]()) { partial, recipe in
            partial[recipe.category, default: 0] += 1
        }
        let filtered = category.map { selected in allRecipes.filter { $0.category == selected } } ?? allRecipes
        let pending = allRecipes.filter { $0.pendingStickerBounds != nil }
        return RecipeLibrarySnapshot(
            totalRecipeCount: allRecipes.count,
            categoryCounts: counts,
            recipes: filtered,
            pendingStickerRecipes: pending
        )
    }

    func recipeAsync(id: UUID) async throws -> Recipe? {
        try recipe(id: id)
    }

    func storageSummaryAsync() async throws -> RecipeStorageSummary {
        try storageSummary()
    }
}

/// 脱离 @MainActor 的 SwiftData 后台持久化执行器：
/// 所有 SQLite 查询、索引回填、分类筛选/排序与 JSON 编解码均在后台串行执行，不阻塞主线程。
@ModelActor
actor RecipePersistenceActor {
    private var supportsIndexTable: Bool {
        modelContainer.schema.entities.contains { $0.name == String(describing: RecipeIndexPersistentModel.self) }
    }

    func fetchLibrarySnapshot(category: String?, sort: RecipeQuery.Sort) throws -> RecipeLibrarySnapshot {
        do {
            if supportsIndexTable {
                try backfillIndexIfNeeded()
                return try fetchIndexedLibrarySnapshot(category: category, sort: sort)
            }
            return try fetchLegacyLibrarySnapshot(category: category, sort: sort)
        } catch {
            QiShiLogger.error(
                .recipeGeneration,
                "recipeStore.backgroundListFailed error=\(QiShiLogger.describe(error))"
            )
            throw RecipeRepositoryError.readFailed
        }
    }

    func fetchRecipe(id: UUID) throws -> Recipe? {
        do {
            var descriptor = FetchDescriptor<RecipeV2PersistentModel>(
                predicate: #Predicate { $0.recipeID == id }
            )
            descriptor.fetchLimit = 1
            guard let model = try modelContext.fetch(descriptor).first else { return nil }
            return try JSONDecoder().decode(RecipePersistencePayload.self, from: model.payload).recipe()
        } catch {
            QiShiLogger.error(
                .recipeGeneration,
                "recipeStore.backgroundReadFailed recipe=\(id) error=\(QiShiLogger.describe(error))"
            )
            throw RecipeRepositoryError.readFailed
        }
    }

    func storageSummary(storeURL: URL?) throws -> RecipeStorageSummary {
        do {
            let count = try modelContext.fetchCount(FetchDescriptor<RecipeV2PersistentModel>())
            let bytes = storeURL.flatMap { url -> Int64? in
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                      let size = values.fileSize else { return nil }
                return Int64(size)
            }
            return RecipeStorageSummary(recipeCount: count, databaseBytes: bytes)
        } catch {
            throw RecipeRepositoryError.readFailed
        }
    }

    /// 首次从 V5 升级或外部直接写入底层表后，在后台一次性补齐轻量索引表。
    private func backfillIndexIfNeeded() throws {
        let payloadCount = try modelContext.fetchCount(FetchDescriptor<RecipeV2PersistentModel>())
        let indexCount = try modelContext.fetchCount(FetchDescriptor<RecipeIndexPersistentModel>())
        guard payloadCount != indexCount else { return }

        let existingIndexes = try modelContext.fetch(FetchDescriptor<RecipeIndexPersistentModel>())
        var indexByID = Dictionary(uniqueKeysWithValues: existingIndexes.map { ($0.recipeID, $0) })
        let payloads = try modelContext.fetch(FetchDescriptor<RecipeV2PersistentModel>())
        let validIDs = Set(payloads.map(\.recipeID))

        for index in existingIndexes where !validIDs.contains(index.recipeID) {
            modelContext.delete(index)
            indexByID.removeValue(forKey: index.recipeID)
        }

        let decoder = JSONDecoder()
        for model in payloads where indexByID[model.recipeID] == nil {
            guard let recipe = try? decoder.decode(RecipePersistencePayload.self, from: model.payload).recipe() else {
                continue
            }
            modelContext.insert(RecipeIndexPersistentModel(recipe: recipe))
        }

        if modelContext.hasChanges {
            try modelContext.save()
        }
    }

    /// 全部统计、分类筛选与时间排序下推到 SQLite 索引表，只反序列化最终命中的菜谱记录。
    private func fetchIndexedLibrarySnapshot(
        category: String?,
        sort: RecipeQuery.Sort
    ) throws -> RecipeLibrarySnapshot {
        // 1. 仅读取轻量索引表做总数与分类统计（零 JSON 解码）。
        let allIndexes = try modelContext.fetch(FetchDescriptor<RecipeIndexPersistentModel>())
        var categoryCounts: [String: Int] = [:]
        var pendingIDs: [UUID] = []
        for row in allIndexes {
            categoryCounts[row.category, default: 0] += 1
            if row.hasPendingSticker {
                pendingIDs.append(row.recipeID)
            }
        }

        // 2. 在 SQLite 层通过 #Predicate 与 SortDescriptor 完成分类过滤和时间排序。
        let order: SortOrder = sort == .newestFirst ? .reverse : .forward
        let sortDescriptor = SortDescriptor<RecipeIndexPersistentModel>(\.createdAt, order: order)
        let matchedIndexes: [RecipeIndexPersistentModel]
        if let category {
            let descriptor = FetchDescriptor<RecipeIndexPersistentModel>(
                predicate: #Predicate { $0.category == category },
                sortBy: [sortDescriptor]
            )
            matchedIndexes = try modelContext.fetch(descriptor)
        } else {
            let descriptor = FetchDescriptor<RecipeIndexPersistentModel>(sortBy: [sortDescriptor])
            matchedIndexes = try modelContext.fetch(descriptor)
        }

        let orderedIDs = matchedIndexes.map(\.recipeID)
        let neededIDs = Array(Set(orderedIDs).union(pendingIDs))

        // 3. 仅按需批量拉取命中的 payload 并在后台线程解码，未命中分类的菜谱零解码。
        var decodedByID: [UUID: Recipe] = [:]
        if !neededIDs.isEmpty {
            let payloadDescriptor = FetchDescriptor<RecipeV2PersistentModel>(
                predicate: #Predicate { neededIDs.contains($0.recipeID) }
            )
            let decoder = JSONDecoder()
            for model in try modelContext.fetch(payloadDescriptor) {
                do {
                    decodedByID[model.recipeID] = try decoder.decode(RecipePersistencePayload.self, from: model.payload).recipe()
                } catch {
                    QiShiLogger.error(
                        .recipeGeneration,
                        "recipeStore.skippedUnreadableRecipe recipe=\(model.recipeID) error=\(QiShiLogger.describe(error))"
                    )
                }
            }
        }

        let orderedRecipes = orderedIDs.compactMap { decodedByID[$0] }
        let pendingRecipes = pendingIDs.compactMap { decodedByID[$0] }
        return RecipeLibrarySnapshot(
            totalRecipeCount: allIndexes.count,
            categoryCounts: categoryCounts,
            recipes: orderedRecipes,
            pendingStickerRecipes: pendingRecipes
        )
    }

    /// 兼容未包含 RecipeIndexPersistentModel 的历史 V5 容器（如旧迁移测试），同样在后台线程执行。
    private func fetchLegacyLibrarySnapshot(
        category: String?,
        sort: RecipeQuery.Sort
    ) throws -> RecipeLibrarySnapshot {
        let decoder = JSONDecoder()
        let allRecipes = try modelContext.fetch(FetchDescriptor<RecipeV2PersistentModel>())
            .compactMap { model -> Recipe? in
                do {
                    return try decoder.decode(RecipePersistencePayload.self, from: model.payload).recipe()
                } catch {
                    QiShiLogger.error(
                        .recipeGeneration,
                        "recipeStore.skippedUnreadableRecipe recipe=\(model.recipeID) error=\(QiShiLogger.describe(error))"
                    )
                    return nil
                }
            }
            .sorted { sort == .newestFirst ? $0.createdAt > $1.createdAt : $0.createdAt < $1.createdAt }

        let counts = allRecipes.reduce(into: [String: Int]()) { partial, recipe in
            partial[recipe.category, default: 0] += 1
        }
        let filtered = category.map { selected in allRecipes.filter { $0.category == selected } } ?? allRecipes
        let pending = allRecipes.filter { $0.pendingStickerBounds != nil }
        return RecipeLibrarySnapshot(
            totalRecipeCount: allRecipes.count,
            categoryCounts: counts,
            recipes: filtered,
            pendingStickerRecipes: pending
        )
    }
}

@MainActor
final class SwiftDataRecipeRepository: RecipeRepository {
    let container: ModelContainer
    let prefersAsyncQueries: Bool
    let context: ModelContext
    private var stagingSyncPage = false
    private let backgroundActor: RecipePersistenceActor
    private let storeURL: URL?

    private var supportsIndexTable: Bool {
        container.schema.entities.contains { $0.name == String(describing: RecipeIndexPersistentModel.self) }
    }

    init(
        container: ModelContainer,
        storeURL: URL? = nil,
        prefersAsyncQueries: Bool = false
    ) throws {
        self.container = container
        self.prefersAsyncQueries = prefersAsyncQueries
        self.storeURL = storeURL ?? container.configurations.first(where: { !$0.isStoredInMemoryOnly })?.url
        context = ModelContext(container)
        context.autosaveEnabled = false
        backgroundActor = RecipePersistenceActor(modelContainer: container)
    }

    convenience init(
        configuration: ModelConfiguration,
        storeURL: URL? = nil,
        prefersAsyncQueries: Bool = false
    ) throws {
        let schema = Schema(versionedSchema: RecipeSchemaV6.self)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: RecipeMigrationPlan.self,
            configurations: [configuration]
        )
        try self.init(container: container, storeURL: storeURL, prefersAsyncQueries: prefersAsyncQueries)
    }

    func withSyncPage(_ write: () throws -> Void) throws {
        stagingSyncPage = true
        defer { stagingSyncPage = false }
        do {
            try write()
            if context.hasChanges { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
    }

    func save(_ recipe: Recipe) throws {
        do {
            let payload = try JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))
            if let stored = try v2PersistentModel(id: recipe.id) {
                stored.payload = payload
            } else {
                context.insert(RecipeV2PersistentModel(recipeID: recipe.id, payload: payload))
            }
            if supportsIndexTable {
                if let existingIndex = try indexPersistentModel(id: recipe.id) {
                    existingIndex.update(from: recipe)
                } else {
                    context.insert(RecipeIndexPersistentModel(recipe: recipe))
                }
            }
            if !stagingSyncPage { try context.save() }
        } catch {
            context.rollback()
            QiShiLogger.error(
                .recipeGeneration,
                "recipeStore.saveFailed recipe=\(recipe.id) error=\(QiShiLogger.describe(error))"
            )
            throw RecipeRepositoryError.saveFailed
        }
    }

    func recipe(id: UUID) throws -> Recipe? {
        do {
            guard let model = try v2PersistentModel(id: id) else { return nil }
            return try JSONDecoder().decode(RecipePersistencePayload.self, from: model.payload).recipe()
        } catch {
            QiShiLogger.error(
                .recipeGeneration,
                "recipeStore.readFailed recipe=\(id) error=\(QiShiLogger.describe(error))"
            )
            throw RecipeRepositoryError.readFailed
        }
    }

    func recipes(matching query: RecipeQuery) throws -> [Recipe] {
        do {
            if supportsIndexTable {
                try backfillIndexIfNeededOnContext()
                let order: SortOrder = query.sort == .newestFirst ? .reverse : .forward
                let sortDescriptor = SortDescriptor<RecipeIndexPersistentModel>(\.createdAt, order: order)
                let matchedIndexes: [RecipeIndexPersistentModel]
                if let category = query.category {
                    let descriptor = FetchDescriptor<RecipeIndexPersistentModel>(
                        predicate: #Predicate { $0.category == category },
                        sortBy: [sortDescriptor]
                    )
                    matchedIndexes = try context.fetch(descriptor)
                } else {
                    let descriptor = FetchDescriptor<RecipeIndexPersistentModel>(sortBy: [sortDescriptor])
                    matchedIndexes = try context.fetch(descriptor)
                }
                let orderedIDs = matchedIndexes.map(\.recipeID)
                guard !orderedIDs.isEmpty else { return [] }
                let payloadDescriptor = FetchDescriptor<RecipeV2PersistentModel>(
                    predicate: #Predicate { orderedIDs.contains($0.recipeID) }
                )
                let decoder = JSONDecoder()
                var decodedByID: [UUID: Recipe] = [:]
                for model in try context.fetch(payloadDescriptor) {
                    do {
                        decodedByID[model.recipeID] = try decoder.decode(RecipePersistencePayload.self, from: model.payload).recipe()
                    } catch {
                        QiShiLogger.error(
                            .recipeGeneration,
                            "recipeStore.skippedUnreadableRecipe recipe=\(model.recipeID) error=\(QiShiLogger.describe(error))"
                        )
                    }
                }
                return orderedIDs.compactMap { decodedByID[$0] }
            }

            let recipes = try context.fetch(FetchDescriptor<RecipeV2PersistentModel>())
                .compactMap { model -> Recipe? in
                    do {
                        return try JSONDecoder().decode(RecipePersistencePayload.self, from: model.payload).recipe()
                    } catch {
                        // 旧版本快照可能缺少新增字段；保留原数据，并继续显示可读取的菜谱。
                        QiShiLogger.error(
                            .recipeGeneration,
                            "recipeStore.skippedUnreadableRecipe recipe=\(model.recipeID) error=\(QiShiLogger.describe(error))"
                        )
                        return nil
                    }
                }
                .filter { recipe in query.category.map { recipe.category == $0 } ?? true }
            return recipes.sorted {
                query.sort == .newestFirst ? $0.createdAt > $1.createdAt : $0.createdAt < $1.createdAt
            }
        } catch {
            QiShiLogger.error(
                .recipeGeneration,
                "recipeStore.listFailed error=\(QiShiLogger.describe(error))"
            )
            throw RecipeRepositoryError.readFailed
        }
    }

    func fetchLibrarySnapshotAsync(category: String?, sort: RecipeQuery.Sort) async throws -> RecipeLibrarySnapshot {
        try await backgroundActor.fetchLibrarySnapshot(category: category, sort: sort)
    }

    func recipeAsync(id: UUID) async throws -> Recipe? {
        try await backgroundActor.fetchRecipe(id: id)
    }

    func storageSummaryAsync() async throws -> RecipeStorageSummary {
        try await backgroundActor.storageSummary(storeURL: storeURL)
    }

    func storageSummary() throws -> RecipeStorageSummary {
        let count = try context.fetchCount(FetchDescriptor<RecipeV2PersistentModel>())
        return RecipeStorageSummary(recipeCount: count, databaseBytes: databaseFileBytes)
    }

    func referencedRecipeImagePaths() throws -> Set<String> {
        let decoder = JSONDecoder()
        let models = try context.fetch(FetchDescriptor<RecipeV2PersistentModel>())
        return try models.reduce(into: Set<String>()) { paths, model in
            let recipe = try decoder.decode(RecipePersistencePayload.self, from: model.payload).recipe()
            paths.formUnion(recipe.imagePaths)
        }
    }

    func delete(id: UUID) throws {
        do {
            if let stored = try v2PersistentModel(id: id) { context.delete(stored) }
            if supportsIndexTable, let index = try indexPersistentModel(id: id) { context.delete(index) }
            if !stagingSyncPage { try context.save() }
        } catch {
            context.rollback()
            throw RecipeRepositoryError.saveFailed
        }
    }

    func deleteAll() throws {
        do {
            try context.delete(model: RecipeV2PersistentModel.self)
            if supportsIndexTable {
                try context.delete(model: RecipeIndexPersistentModel.self)
            }
            if !stagingSyncPage { try context.save() }
        } catch {
            context.rollback()
            throw RecipeRepositoryError.saveFailed
        }
    }

    private func v2PersistentModel(id: UUID) throws -> RecipeV2PersistentModel? {
        var descriptor = FetchDescriptor<RecipeV2PersistentModel>(
            predicate: #Predicate { $0.recipeID == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func indexPersistentModel(id: UUID) throws -> RecipeIndexPersistentModel? {
        var descriptor = FetchDescriptor<RecipeIndexPersistentModel>(
            predicate: #Predicate { $0.recipeID == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func backfillIndexIfNeededOnContext() throws {
        let payloadCount = try context.fetchCount(FetchDescriptor<RecipeV2PersistentModel>())
        let indexCount = try context.fetchCount(FetchDescriptor<RecipeIndexPersistentModel>())
        guard payloadCount != indexCount else { return }

        let existingIndexes = try context.fetch(FetchDescriptor<RecipeIndexPersistentModel>())
        var indexByID = Dictionary(uniqueKeysWithValues: existingIndexes.map { ($0.recipeID, $0) })
        let payloads = try context.fetch(FetchDescriptor<RecipeV2PersistentModel>())
        let validIDs = Set(payloads.map(\.recipeID))

        for index in existingIndexes where !validIDs.contains(index.recipeID) {
            context.delete(index)
            indexByID.removeValue(forKey: index.recipeID)
        }
        let decoder = JSONDecoder()
        for model in payloads where indexByID[model.recipeID] == nil {
            guard let recipe = try? decoder.decode(RecipePersistencePayload.self, from: model.payload).recipe() else {
                continue
            }
            context.insert(RecipeIndexPersistentModel(recipe: recipe))
        }
        if context.hasChanges {
            if !stagingSyncPage { try context.save() }
        }
    }

    private var databaseFileBytes: Int64? {
        guard let storeURL else { return nil }
        guard let values = try? storeURL.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else { return nil }
        return Int64(size)
    }
}

@MainActor
final class InMemoryRecipeRepository: RecipeRepository {
    private var storage: [UUID: Recipe]
    private let saveError: RecipeRepositoryError?
    private let readError: RecipeRepositoryError?
    private let deleteError: RecipeRepositoryError?

    init(
        recipes: [Recipe] = [],
        saveError: RecipeRepositoryError? = nil,
        readError: RecipeRepositoryError? = nil,
        deleteError: RecipeRepositoryError? = nil
    ) {
        storage = Dictionary(uniqueKeysWithValues: recipes.map { ($0.id, $0) })
        self.saveError = saveError
        self.readError = readError
        self.deleteError = deleteError
    }

    func withSyncPage(_ write: () throws -> Void) throws {
        let original = storage
        do { try write() }
        catch { storage = original; throw error }
    }

    func save(_ recipe: Recipe) throws {
        if let saveError { throw saveError }
        storage[recipe.id] = recipe
    }

    func recipe(id: UUID) throws -> Recipe? {
        if let readError { throw readError }
        return storage[id]
    }

    func recipes(matching query: RecipeQuery) throws -> [Recipe] {
        if let readError { throw readError }
        let filtered = storage.values.filter { recipe in
            query.category.map { recipe.category == $0 } ?? true
        }
        return filtered.sorted {
            query.sort == .newestFirst ? $0.createdAt > $1.createdAt : $0.createdAt < $1.createdAt
        }
    }

    func storageSummary() throws -> RecipeStorageSummary {
        if let readError { throw readError }
        return RecipeStorageSummary(recipeCount: storage.count, databaseBytes: nil)
    }

    func delete(id: UUID) throws {
        if let deleteError { throw deleteError }
        storage[id] = nil
    }

    func deleteAll() throws {
        storage.removeAll()
    }
}
