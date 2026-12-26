/**
 * [INPUT]: 依赖同步协调器、账号仓库、恢复 API 替身和临时状态文件。
 * [OUTPUT]: 验证引导、分页回放、版本守卫、批次退避和账号隔离。
 * [POS]: 覆盖同步编排的存储和网络边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData
import Testing
@testable import Bita

@MainActor
struct SyncRecoveryTests {
    @Test(arguments: [false, true])
    func writeFailureKeepsCursorAndRollsBackPage(bootstrap: Bool) async throws {
        let meals = [Self.meal(), Self.meal()]
        let dish = try Self.recipeRecord(revision: 1)
        let api = RecoveryAPI(bootstrap: .init(snapshotSyncSeq: 42, mealDates: ["2026-12-14"], meals: meals,
            mealsBackfill: .init(hasMore: false, nextCursor: nil), recipes: [dish],
            recipesBackfill: .init(hasMore: false, nextCursor: nil)),
            pull: .init(changes: meals.map { .init(entityId: $0.entityId, mealRecord: $0.record) }
                + [.init(entityType: .recipe, entityId: dish.entityId, record: dish.record)],
                nextCursor: 42, hasMore: false))
        let startingState = SyncState(deltaCursor: bootstrap ? 0 : 10)
        let state = InMemorySyncStateStore(state: startingState)
        let mealsStore = try SwiftDataMealPhotoStore(inMemory: true, saveContext: { _ in
            throw CocoaError(.fileWriteOutOfSpace)
        })
        let recipes = InMemoryRecipeRepository()
        let sync = coordinator(api, state: state, recipes: recipes)
        sync.mealStore = mealsStore
        defer { sync.closeAccount() }

        #expect(await sync.syncManually() != .succeeded)
        #expect(state.loadState() == startingState)
        #expect(try mealsStore.record(for: meals[0].entityId) == nil)
        #expect(try mealsStore.record(for: meals[1].entityId) == nil)
        #expect(try recipes.recipe(id: dish.entityId) == nil)
    }

    @Test func accountOpensExistingStoresAndRollsBackMixedPageInOneContext() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "account", applicationSupport: root)
        let seedMeal = Self.meal()
        let seedRecipe = try Self.recipeRecord(revision: 1)
        do {
            let standalone = try SwiftDataMealPhotoStore(baseDirectory: layout.directory)
            try standalone.applySyncedMeal(entityId: seedMeal.entityId, revision: 1, data: #require(seedMeal.record.data))
            let recipeSchema = Schema(versionedSchema: RecipeSchemaV6.self)
            let config = ModelConfiguration("RecipeStore", schema: recipeSchema, url: layout.recipeStore,
                allowsSave: true, cloudKitDatabase: .none)
            let container = try ModelContainer(for: recipeSchema, configurations: [config])
            let repository = try SwiftDataRecipeRepository(container: container, storeURL: layout.recipeStore)
            try repository.save(ServerRecipeMapper.recipe(entityId: seedRecipe.entityId, from: seedRecipe.record, existing: nil))
        }

        let live = AppDependencies.makeLivePersistentRepositories(at: layout)
        let recipes = try #require(live.recipes as? SwiftDataRecipeRepository)
        let meals = try #require(AppDependencies.makeLiveMealPhotoStore(layout, recipeRepository: recipes)
            as? SwiftDataMealPhotoStore)
        #expect(meals.context === recipes.context)
        #expect(try meals.record(for: seedMeal.entityId)?.serverRevision == 1)
        #expect(try recipes.recipe(id: seedRecipe.entityId)?.serverRevision == 1)

        let newMeal = Self.meal()
        let newRecipe = try Self.recipeRecord(revision: 2)
        let invalid = SyncServerRecipeRecord(revision: 2, syncSeq: 9, updatedAt: .now,
            deletedAt: nil, plateSeedId: nil, data: nil)
        let state = InMemorySyncStateStore(state: .init(deltaCursor: 7))
        let api = RecoveryAPI(pull: .init(changes: [
            .init(entityId: newMeal.entityId, mealRecord: newMeal.record),
            .init(entityType: .recipe, entityId: newRecipe.entityId, record: newRecipe.record),
            .init(entityType: .recipe, entityId: UUID(), record: invalid)
        ], nextCursor: 9, hasMore: false))
        let sync = SyncCoordinator(userId: "account", api: api, pendingStore: InMemoryAccountPendingSyncStore(),
            stateStore: state, repository: recipes, cookingList: live.cookingList)
        sync.mealStore = meals
        defer { sync.closeAccount() }
        #expect(await sync.syncManually() != .succeeded)
        #expect(state.loadState().deltaCursor == 7)
        #expect(try meals.record(for: newMeal.entityId) == nil)
        #expect(try recipes.recipe(id: newRecipe.entityId) == nil)
        #expect(try meals.record(for: seedMeal.entityId) != nil)
        #expect(try recipes.recipe(id: seedRecipe.entityId) != nil)
    }

    @Test func deltaAndBackfillKeepNewerRevisionsPendingEditsAndTombstones() async throws {
        let active = Self.meal(revision: 5, title: "较新")
        let deleted = Self.meal(revision: 1)
        let liveRecipe = try Self.recipeRecord(revision: 5)
        let pendingRecipe = try Self.recipeRecord(revision: 1)
        let recipeID = liveRecipe.entityId
        let oldRecipe = try Self.recipeRecord(id: recipeID, revision: 2)
        let tombstone = SyncServerMealRecord(revision: 6, syncSeq: 31, updatedAt: .now, deletedAt: .now, data: nil)
        let api = RecoveryAPI(pull: .init(changes: [
            .init(entityId: deleted.entityId, mealRecord: tombstone)
        ], nextCursor: 31, hasMore: false),
        meals: .init(meals: [deleted, Self.meal(id: active.entityId, revision: 2, title: "旧记录")],
                     hasMore: false, nextCursor: nil),
        recipes: .init(recipes: [oldRecipe, pendingRecipe], hasMore: false, nextCursor: nil))
        let state = InMemorySyncStateStore(state: .init(deltaCursor: 30, snapshotSyncSeq: 30,
            mealsBackfillCursor: .init(beforeLocalDate: "2026-12-15")))
        let mealStore = try SwiftDataMealPhotoStore(inMemory: true)
        try mealStore.applySyncedMeal(entityId: active.entityId, revision: 5, data: #require(active.record.data))
        let current = try ServerRecipeMapper.recipe(entityId: recipeID, from: liveRecipe.record, existing: nil)
        var local = try ServerRecipeMapper.recipe(entityId: pendingRecipe.entityId, from: pendingRecipe.record, existing: nil)
        local.name = "本机编辑"
        let pending = InMemoryAccountPendingSyncStore()
        try pending.save([.init(entityId: local.id, operation: .upsert, baseRevision: 1,
                                state: .failed(code: "offline", message: nil))], for: "account")
        let repo = InMemoryRecipeRepository(recipes: [current, local])
        let sync = coordinator(api, state: state, pending: pending, recipes: repo)
        sync.mealStore = mealStore
        defer { sync.closeAccount() }

        try await sync.pullChanges()
        try await sync.backfillMeals()
        try await sync.backfillRecipes()

        #expect(try mealStore.record(for: active.entityId)?.syncedTitle == "较新")
        #expect(try mealStore.record(for: active.entityId)?.serverRevision == 5)
        #expect(try mealStore.record(for: deleted.entityId) == nil)
        #expect(try repo.recipe(id: recipeID)?.serverRevision == 5)
        #expect(try repo.recipe(id: local.id)?.name == "本机编辑")
        #expect(state.loadState().mealsBackfillDone && state.loadState().recipesBackfillDone)
    }

    @Test(arguments: [false, true])
    func orderedPushBatchesStopOnFailure(fails: Bool) async throws {
        let ids = (0..<120).map { _ in UUID() }
        let pending = InMemoryAccountPendingSyncStore()
        let mutations = ids.map { PendingSyncMutation(entityId: $0, operation: .delete, baseRevision: 1) }
        try pending.save(mutations, for: "account")
        let api = RecoveryAPI(failPush: fails ? 2 : nil)
        let sync = coordinator(api, state: InMemorySyncStateStore(state: .init(deltaCursor: 9)), pending: pending)
        defer { sync.closeAccount() }

        let outcome = await sync.syncManually()
        let batches = await api.batches
        #expect(batches.map(\.count) == (fails ? [50, 50] : [50, 50, 20]))
        #expect(batches.flatMap { $0 }.map(\.entityId) == Array(ids.prefix(fails ? 100 : 120)))
        #expect(try pending.records(for: "account").map(\.entityId) == Array(ids.dropFirst(fails ? 50 : 120)))
        #expect((outcome == .succeeded) != fails)
        if fails {
            sync.handleSceneBecameActive()
            #expect(await api.batches.count == 2)
        }
    }

    @Test func recreatedCoordinatorResumesOnlyItsOwnStateAndQueueOnLaunch() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layoutA = AccountStorageLayout(userId: "account", applicationSupport: root)
        let layoutB = AccountStorageLayout(userId: "other", applicationSupport: root)
        let stateA = FileSyncStateStore(fileURL: layoutA.syncState)
        let stateB = FileSyncStateStore(fileURL: layoutB.syncState)
        let pending = FileAccountPendingSyncStore(applicationSupport: root)
        let original = SyncState(deltaCursor: 77, snapshotSyncSeq: 70,
            mealsBackfillCursor: .init(beforeLocalDate: "2026-12-08", beforeMealDate: "2026-12-08T00:00:00.000127Z",
                                      beforeId: UUID()), recipesBackfillDone: true, mealDates: ["2026-12-01"],
            hydratedDateRanges: [.init(fromDate: "2026-12-02", toDate: "2026-12-08")])
        try stateA.saveState(original)
        let previous = coordinator(RecoveryAPI(), state: stateA, pending: pending, online: { false })
        let id = UUID()
        try previous.recordMealDelete(entityId: id, baseRevision: 3)
        previous.closeAccount()

        let other = SyncCoordinator(userId: "other", api: RecoveryAPI(), pendingStore: pending,
            stateStore: stateB, repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository())
        #expect(other.pendingCount == 0 && other.currentCursor == 0 && other.mealDates.isEmpty)
        other.closeAccount()

        let api = RecoveryAPI()
        let resumed = coordinator(api, state: stateA, pending: pending)
        defer { resumed.closeAccount() }
        #expect(resumed.pendingCount == 1 && resumed.currentCursor == 77)
        #expect(resumed.mealDates == original.mealDates)
        resumed.syncOnLaunch()
        for _ in 0..<100 {
            if !resumed.isSyncing { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await api.batches.flatMap { $0 }.map(\.entityId) == [id])
        #expect(await api.pullCursors == [77])
        #expect(try pending.records(for: "account").isEmpty)
        #expect(try pending.records(for: "other").isEmpty)
        #expect(try stateA.loadState() == original)
    }

    @Test func validationErrorWithStateStoreIsolatesBadRecordAndStillPulls() async {
        let ids = (0..<3).map { _ in UUID() }
        let badID = ids[1]
        let pending = InMemoryAccountPendingSyncStore()
        pending.save(ids.map { PendingSyncMutation(entityId: $0, operation: .delete, baseRevision: 1) }, for: "account")
        let api = RecoveryAPI(invalidEntityIDs: [badID])
        let sync = coordinator(api, state: InMemorySyncStateStore(state: .init(deltaCursor: 15)), pending: pending)
        defer { sync.closeAccount() }

        let outcome = await sync.syncManually()
        #expect(outcome != .succeeded)
        #expect(await api.batches.map(\.count) == [3, 1, 1, 1])
        #expect(await api.pullCursors == [15])
        #expect(sync.pendingCount == 0)
        #expect(sync.failedCount == 1)
        let remaining = pending.records(for: "account")
        #expect(remaining.map(\.entityId) == [badID])
        #expect(remaining.first?.state == .failed(code: "VALIDATION_ERROR", message: "字段不合规"))
    }

    @Test func largeBatchValidationErrorBinarySplitsWithStateStore() async {
        let ids = (0..<10).map { _ in UUID() }
        let badID = ids[6]
        let pending = InMemoryAccountPendingSyncStore()
        pending.save(ids.map { PendingSyncMutation(entityId: $0, operation: .delete, baseRevision: 1) }, for: "account")
        let api = RecoveryAPI(invalidEntityIDs: [badID])
        let sync = coordinator(api, state: InMemorySyncStateStore(state: .init(deltaCursor: 22)), pending: pending)
        defer { sync.closeAccount() }

        let outcome = await sync.syncManually()
        let batchSizes = await api.batches.map(\.count)
        #expect(outcome != .succeeded)
        #expect(batchSizes == [10, 5, 5, 2, 1, 1, 3])
        #expect(await api.pullCursors == [22])
        #expect(sync.pendingCount == 0)
        #expect(sync.failedCount == 1)
        let remaining = pending.records(for: "account")
        #expect(remaining.map(\.entityId) == [badID])
        #expect(remaining.first?.state == .failed(code: "VALIDATION_ERROR", message: "字段不合规"))
    }

    private func coordinator(_ api: RecoveryAPI, state: any SyncStateStoring,
                             pending: any AccountPendingSyncStoring = InMemoryAccountPendingSyncStore(),
                             recipes: any RecipeRepository = InMemoryRecipeRepository(),
                             online: @escaping () -> Bool = { true }) -> SyncCoordinator {
        SyncCoordinator(userId: "account", api: api, pendingStore: pending, stateStore: state,
            repository: recipes, cookingList: InMemoryCookingListRepository(), isNetworkAvailable: online)
    }

    private static func meal(id: UUID = UUID(), revision: Int = 1, title: String = "测试食记") -> SyncMealEntry {
        .init(entityId: id, record: .init(revision: revision, syncSeq: Int64(revision), updatedAt: .now,
            deletedAt: nil, data: .init(mealDate: .now, mealLocalDate: "2026-12-14", mealTimezone: "GMT",
                photoTakenAt: nil, sourceKind: "photo", title: title, recognitionInputRole: nil,
                images: [], plating: nil, pendingStickerBounds: nil, edible: nil,
                imageRecognitionStatus: nil, currentSnapshotId: nil, nutritionAnalyses: [], edits: [])))
    }

    private static func recipeRecord(id: UUID = UUID(), revision: Int) throws -> SyncRecipeEntry {
        let content = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        return .init(entityId: id, record: .init(revision: revision, syncSeq: Int64(revision),
            updatedAt: .now, deletedAt: nil, plateSeedId: nil, data: content))
    }
}

private actor RecoveryAPI: SyncAPIProviding {
    let boot: SyncBootstrapResponse?
    let page: SyncPullResponse?
    let meals: MealBackfillResponse?
    let recipes: RecipeBackfillResponse?
    let failPush: Int?
    let invalidEntityIDs: Set<UUID>
    private(set) var batches: [[SyncPushMutationDTO]] = []
    private(set) var pullCursors: [Int64] = []

    init(bootstrap: SyncBootstrapResponse? = nil, pull: SyncPullResponse? = nil,
         meals: MealBackfillResponse? = nil, recipes: RecipeBackfillResponse? = nil,
         failPush: Int? = nil, invalidEntityIDs: Set<UUID> = []) {
        boot = bootstrap
        page = pull
        self.meals = meals
        self.recipes = recipes
        self.failPush = failPush
        self.invalidEntityIDs = invalidEntityIDs
    }

    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        batches.append(request.mutations)
        if batches.count == failPush { throw BackendAPIError.serverError(503) }
        if request.mutations.contains(where: { invalidEntityIDs.contains($0.entityId) }) {
            throw BackendAPIError.validationError(message: "字段不合规")
        }
        return .init(results: request.mutations.map {
            .init(clientMutationId: $0.clientMutationId, entityType: $0.entityType, entityId: $0.entityId,
                  status: .applied(revision: $0.baseRevision + 1, syncSeq: 80))
        })
    }

    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
        pullCursors.append(cursor)
        return page ?? .init(changes: [], nextCursor: cursor, hasMore: false)
    }

    func bootstrap(localDate: String, deadline: ContinuousClock.Instant) async throws -> SyncBootstrapResponse {
        guard let boot else { throw BackendAPIError.notConfigured }
        return boot
    }

    func backfillMeals(snapshotSyncSeq: Int64, query: MealBackfillQuery,
                       deadline: ContinuousClock.Instant) async throws -> MealBackfillResponse {
        guard let meals else { throw BackendAPIError.notConfigured }
        return meals
    }

    func backfillRecipes(snapshotSyncSeq: Int64, cursor: RecipeBackfillCursor?, limit: Int,
                         deadline: ContinuousClock.Instant) async throws -> RecipeBackfillResponse {
        guard let recipes else { throw BackendAPIError.notConfigured }
        return recipes
    }
}
