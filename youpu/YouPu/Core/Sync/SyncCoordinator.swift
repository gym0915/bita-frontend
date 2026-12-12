/**
 * [INPUT]: 依赖账号同步 API、队列、游标、食谱与食记仓库。
 * [OUTPUT]: 提供本机变更入队、按食记重试推送、同步触发、状态和账号关闭。
 * [POS]: 每个账号串行同步食谱与食记。食记推送遵守分析上传权限。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation

enum ManualSyncOutcome: Equatable {
    case succeeded
    case failed(message: String)
}

@MainActor @Observable
final class SyncCoordinator {
    private(set) var isSyncing = false
    private(set) var currentCursor: Int64 = 0
    private(set) var libraryRevision = 0
    private(set) var mealLibraryRevision = 0
    var mealStore: (any MealSyncStoring)?
    var mealUpload: MediaUploadCoordinator?
    var onMealConflictResolved: ((UUID) -> Void)?
    var canPushMeal: ((UUID) -> Bool)?

    var pendingCount: Int { queue.count - failedCount }
    var failedCount: Int { queue.count { $0.state != .queued } }
    var hasUnsyncedChanges: Bool { !queue.isEmpty || !mealStagingIDs.isEmpty || !storageLoaded || needsPullAfterPush || manualSyncFailed }
    var hasAnyUnsyncedChanges: Bool { hasUnsyncedChanges || mealUpload?.hasPendingOrFailedUploads == true }

    private var queue: [PendingSyncMutation] = []
    private(set) var mealStagingIDs: Set<UUID> = []

    func beginMealStaging(_ id: UUID) { mealStagingIDs.insert(id) }
    func endMealStaging(_ id: UUID) { mealStagingIDs.remove(id) }
    private var storageLoaded = false
    private var manualSyncFailed = false
    private var needsPullAfterPush = false

    @ObservationIgnored private var syncTask: Task<ManualSyncOutcome, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var inFlightIDs: Set<UUID> = []
    @ObservationIgnored private var needsAnotherPass = false
    @ObservationIgnored private var retryFailedOnNextPass = false
    @ObservationIgnored private var closed = false

    private let userId: String
    private let api: any SyncAPIProviding
    private let pendingStore: any AccountPendingSyncStoring
    private let cursorStore: any SyncCursorStoring
    private let repository: any RecipeRepository
    private let cookingList: any CookingListRepository
    private let imageStore: any RecipeImageStoring
    private let isSessionActive: () -> Bool
    private let isNetworkAvailable: () -> Bool
    private let onSessionInvalidated: () async -> Void

    init(
        userId: String,
        api: any SyncAPIProviding,
        pendingStore: any AccountPendingSyncStoring,
        cursorStore: any SyncCursorStoring,
        repository: any RecipeRepository,
        cookingList: any CookingListRepository,
        imageStore: any RecipeImageStoring = LocalRecipeImageStore(),
        isSessionActive: @escaping () -> Bool = { true },
        isNetworkAvailable: @escaping () -> Bool = { true },
        onSessionInvalidated: @escaping () async -> Void = {}
    ) {
        self.userId = userId
        self.api = api
        self.pendingStore = pendingStore
        self.cursorStore = cursorStore
        self.repository = repository
        self.cookingList = cookingList
        self.imageStore = imageStore
        self.isSessionActive = isSessionActive
        self.isNetworkAvailable = isNetworkAvailable
        self.onSessionInvalidated = onSessionInvalidated
        do {
            try loadStorageIfNeeded()
        } catch {
            logFailure(error)
        }
    }

    func recordRecipeUpsert(previous: Recipe?, updated: Recipe) throws {
        let snapshot = try ServerRecipeMapper.toSnapshot(updated)
        let base = previous.flatMap { try? ServerRecipeMapper.toSnapshot($0) }
        let mutation = PendingSyncMutation(
            entityId: updated.id, operation: .upsert, baseRevision: previous?.serverRevision ?? 0,
            baseSnapshot: base, latestSnapshot: snapshot
        )
        try loadStorageIfNeeded()
        try repository.save(updated)
        do {
            try enqueue(mutation)
        } catch {
            if let previous {
                try repository.save(previous)
            } else {
                try repository.delete(id: updated.id)
            }
            throw error
        }
    }

    func recordMealUpsert(entityId: UUID, baseRevision: Int, payload: MealSyncPayloadDTO) throws {
        try enqueue(.init(entityType: .meal, entityId: entityId, operation: .upsert,
                          baseRevision: baseRevision, mealPayload: payload))
    }

    func prepareMealJobPush(id: UUID) throws {
        try saveQueue(queue.map { mutation in
            guard mutation.entityType == .meal, mutation.entityId == id,
                  mutation.operation == .upsert, mutation.state != .queued else { return mutation }
            var updated = mutation
            updated.state = .queued
            return updated
        })
    }

    func hasPendingMealPush(id: UUID) -> Bool {
        queue.contains { $0.entityType == .meal && $0.entityId == id }
    }

    func syncNow() async throws {
        guard let task = startSynchronization(reason: "mealJob") else { throw BackendAPIError.networkUnavailable }
        _ = await task.value
        try checkCanRequest()
    }

    func recordMealDelete(entityId: UUID, baseRevision: Int?) throws {
        mealUpload?.cancelAndPurge(for: entityId)
        if let baseRevision {
            try enqueue(.init(entityType: .meal, entityId: entityId, operation: .delete,
                              baseRevision: baseRevision))
        } else if queue.contains(where: { $0.entityType == .meal && $0.entityId == entityId &&
            (inFlightIDs.contains($0.id) || $0.awaitingAcknowledgment) }) {
            try enqueue(.init(entityType: .meal, entityId: entityId, operation: .delete, baseRevision: 0))
        } else {
            try saveQueue(queue.filter { !($0.entityType == .meal && $0.entityId == entityId) })
        }
    }

    func recordRecipeDelete(_ recipe: Recipe) throws {
        try enqueue(.init(entityId: recipe.id, operation: .delete, baseRevision: recipe.serverRevision ?? 0))
    }

    func syncOnLaunch() { startSynchronization(reason: "launch") }
    func handleSceneBecameActive() { startSynchronization(reason: "sceneActive") }
    func handleNetworkRestored() { startSynchronization(reason: "networkRestored") }

    func handleNetworkLost() {
        QiShiLogger.info(.recipeSync, "network.lost pending=\(pendingCount) failed=\(failedCount) inFlight=\(inFlightIDs.count)")
        debounceTask?.cancel()
        debounceTask = nil
        syncTask?.cancel()
    }

    func syncManually() async -> ManualSyncOutcome {
        guard let task = startSynchronization(reason: "manual", retryFailed: true) else {
            manualSyncFailed = true
            return .failed(message: offlineMessage)
        }
        let result = await task.value
        if !closed, case .failed = result { manualSyncFailed = true }
        return result
    }

    func closeAccount() {
        QiShiLogger.info(.recipeSync, "account.close pending=\(pendingCount) failed=\(failedCount) cursor=\(currentCursor)")
        closed = true
        syncTask?.cancel()
        debounceTask?.cancel()
        debounceTask = nil
        isSyncing = false
    }

#if DEBUG
    func resetCursorAndPull() async -> ManualSyncOutcome {
        guard !closed, !isSyncing else { return .failed(message: failureMessage) }
        do {
            try loadStorageIfNeeded()
            try cursorStore.resetCursor()
            currentCursor = 0
            guard let task = startSynchronization(reason: "debugResetCursor") else { return .failed(message: offlineMessage) }
            return await task.value
        } catch {
            logFailure(error)
            return .failed(message: failureMessage)
        }
    }
#endif

    private var failureMessage: String { String(localized: "settings.sync.error.generic") }
    private var offlineMessage: String { String(localized: "settings.sync.error.offline") }

    private func loadStorageIfNeeded() throws {
        guard !closed else { throw CancellationError() }
        guard !storageLoaded else { return }
        let savedQueue = try pendingStore.records(for: userId)
        let cursor = try cursorStore.loadCursor()
        queue = savedQueue
        currentCursor = cursor
        storageLoaded = true
    }

    private func saveQueue(_ updated: [PendingSyncMutation]) throws {
        guard updated != queue else { return }
        try pendingStore.save(updated, for: userId)
        queue = updated
    }

    private func enqueue(_ mutation: PendingSyncMutation) throws {
        try loadStorageIfNeeded()
        let beforeCount = queue.count
        var updated = queue
        updated.enqueue(mutation, inFlightIDs: inFlightIDs)
        guard updated != queue else { return }
        try saveQueue(updated)
        QiShiLogger.info(
            .recipeSync,
            "enqueue entityId=\(mutation.entityId.uuidString.lowercased()) op=\(mutation.operation.rawValue) baseRev=\(mutation.baseRevision) hasBase=\(mutation.baseSnapshot != nil) queue=\(beforeCount)->\(updated.count) inFlight=\(inFlightIDs.count) online=\(isNetworkAvailable())"
        )

        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.startSynchronization(reason: "debounce")
        }
    }

    @discardableResult
    private func startSynchronization(reason: String, retryFailed: Bool = false) -> Task<ManualSyncOutcome, Never>? {
        guard !closed, isSessionActive(), isNetworkAvailable() else {
            QiShiLogger.info(
                .recipeSync,
                "sync.skip reason=\(reason) closed=\(closed) sessionActive=\(isSessionActive()) online=\(isNetworkAvailable()) pending=\(pendingCount)"
            )
            return nil
        }
        debounceTask?.cancel()
        debounceTask = nil
        retryFailedOnNextPass = retryFailedOnNextPass || retryFailed
        if let syncTask {
            needsAnotherPass = true
            QiShiLogger.info(.recipeSync, "sync.coalesce reason=\(reason) retryFailed=\(retryFailed)")
            return syncTask
        }

        QiShiLogger.info(.recipeSync, "sync.start reason=\(reason) retryFailed=\(retryFailed) pending=\(pendingCount) failed=\(failedCount) cursor=\(currentCursor)")
        isSyncing = true
        let task = Task { [self] in await runSynchronization() }
        syncTask = task
        return task
    }

    private func runSynchronization() async -> ManualSyncOutcome {
        defer {
            syncTask = nil
            isSyncing = false
            retryFailedOnNextPass = false
            needsAnotherPass = false
        }

        do {
            try loadStorageIfNeeded()
            repeat {
                needsAnotherPass = false
                if retryFailedOnNextPass {
                    retryFailedOnNextPass = false
                    try retryFailedMutations()
                }
                try await pushQueue()
                try await pullChanges()
                needsPullAfterPush = false
            } while needsAnotherPass
            manualSyncFailed = false
            return queue.isEmpty ? .succeeded : .failed(message: failureMessage)
        } catch let error as BackendAPIError where error.invalidatesSession {
            if !closed && !Task.isCancelled {
                closeAccount()
                await onSessionInvalidated()
            }
            return .failed(message: failureMessage)
        } catch is CancellationError {
            return .failed(message: failureMessage)
        } catch {
            logFailure(error)
            return .failed(message: (error as? BackendAPIError) == .networkUnavailable ? offlineMessage : failureMessage)
        }
    }

    private func retryFailedMutations() throws {
        try saveQueue(queue.map { mutation in
            guard case .failed = mutation.state else { return mutation }
            var retry = mutation
            retry.state = .queued
            retry.conflictRetryCount = 0
            return retry
        })
    }

    private func pushQueue() async throws {
        while true {
            var heads: Set<UUID> = []
            let batch = Array(queue.filter {
                heads.insert($0.entityId).inserted && $0.state == .queued &&
                ($0.entityType != .meal || $0.operation == .delete || canPushMeal?($0.entityId) != false)
            }.prefix(50))
            guard !batch.isEmpty else { return }

            inFlightIDs = Set(batch.map(\.id))
            do {
                let permitted = batch.filter {
                    $0.entityType != .meal || $0.operation == .delete || canPushMeal?($0.entityId) != false
                }
                if !permitted.isEmpty { try await push(permitted) }
                inFlightIDs.removeAll()
            } catch {
                inFlightIDs.removeAll()
                if !closed {
                    try? compactQueueAfterFailure()
                }
                throw error
            }
        }
    }

    private func compactQueueAfterFailure() throws {
        let beforeCount = queue.count
        var updated = queue
        updated.compactQueuedMutations(inFlightIDs: inFlightIDs)
        try saveQueue(updated)
        if updated.count != beforeCount {
            QiShiLogger.info(.recipeSync, "queue.compact queue=\(beforeCount)->\(updated.count)")
        }
    }

    private func push(_ batch: [PendingSyncMutation]) async throws {
        try checkCanRequest()
        let summary = batch.map {
            "\($0.entityId.uuidString.lowercased()):\($0.operation.rawValue)@base\($0.baseRevision)#\($0.clientMutationId.uuidString.prefix(8).lowercased())"
        }.joined(separator: ",")
        QiShiLogger.info(.recipeSync, "push.send count=\(batch.count) items=[\(summary)]")
        let newlySentIDs = Set(batch.filter { !$0.awaitingAcknowledgment }.map(\.id))
        // 请求结果未知时保留原幂等键。新编辑排在这条记录之后。
        try setAwaitingAcknowledgment(true, for: newlySentIDs)
        let response: SyncPushResponse
        do {
            response = try await api.push(.init(mutations: batch.map(\.dto)), deadline: .now + .seconds(20))
        } catch BackendAPIError.validationError(let message) {
            try checkActive()
            QiShiLogger.warning(.recipeSync, "push.validationError count=\(batch.count) message=\(message ?? "")")
            try setAwaitingAcknowledgment(false, for: newlySentIDs)
            if batch.count == 1 {
                try markFailed(batch[0], code: "VALIDATION_ERROR", message: message)
            } else {
                for mutation in batch {
                    try await push([mutation])
                }
            }
            return
        } catch let error as BackendAPIError where error == .networkUnavailable || error.invalidatesSession {
            QiShiLogger.warning(.recipeSync, "push.aborted error=\(error) unlocking=\(newlySentIDs.count)")
            if !closed && !Task.isCancelled {
                // 请求未送达或会话校验拒绝了请求。只解除本次新增的待确认状态。
                try? setAwaitingAcknowledgment(false, for: newlySentIDs)
            }
            throw error
        }

        try checkActive()
        var results: [UUID: SyncPushResultItem] = [:]
        for result in response.results {
            guard results.updateValue(result, forKey: result.clientMutationId) == nil else {
                throw BackendAPIError.invalidResponse
            }
        }
        guard results.count == batch.count, batch.allSatisfy({ mutation in
            guard let result = results[mutation.clientMutationId] else { return false }
            return result.entityId == mutation.entityId && result.entityType == mutation.entityType
        }) else { throw BackendAPIError.invalidResponse }

        for mutation in batch {
            guard let result = results[mutation.clientMutationId] else { continue }
            try apply(result.status, to: mutation)
        }
    }

    private func setAwaitingAcknowledgment(_ awaiting: Bool, for ids: Set<UUID>) throws {
        try saveQueue(queue.map { mutation in
            guard ids.contains(mutation.id) else { return mutation }
            var updated = mutation
            updated.awaitingAcknowledgment = awaiting
            return updated
        })
    }

    private func apply(_ result: SyncPushResultItem.Status, to mutation: PendingSyncMutation) throws {
        let idTag = mutation.entityId.uuidString.lowercased()
        switch result {
        case .applied(let revision, let syncSeq):
            QiShiLogger.info(.recipeSync, "push.applied entityId=\(idTag) op=\(mutation.operation.rawValue) rev=\(revision) syncSeq=\(syncSeq)")
            needsPullAfterPush = true
            try finish(mutation, revision: revision)
        case .rejected(let reason):
            QiShiLogger.warning(.recipeSync, "push.rejected entityId=\(idTag) op=\(mutation.operation.rawValue) reason=\(reason.rawValue)")
            if reason == .notFound, mutation.operation == .delete {
                try saveQueue(queue.filter { $0.id != mutation.id })
            } else {
                try markFailed(mutation, code: reason.rawValue)
            }
        case .mealConflict(let record):
            guard let mealStore else { throw BackendAPIError.invalidResponse }
            QiShiLogger.info(.recipeSync, "meal.conflict entityId=\(idTag) serverRev=\(record.revision)")
            if record.deletedAt != nil {
                try mealStore.applySyncedMealDeletion(entityId: mutation.entityId)
            } else if let data = record.data {
                try mealStore.applySyncedMeal(entityId: mutation.entityId, revision: record.revision, data: data)
            } else { throw BackendAPIError.invalidResponse }
            mealUpload?.cancelAndPurge(for: mutation.entityId)
            onMealConflictResolved?(mutation.entityId)
            try saveQueue(queue.filter { !($0.entityType == .meal && $0.entityId == mutation.entityId) })
            mealLibraryRevision += 1
        case .conflict(let record):
            QiShiLogger.info(.recipeSync, "push.conflict entityId=\(idTag) op=\(mutation.operation.rawValue) baseRev=\(mutation.baseRevision) serverRev=\(record.revision) serverDeleted=\(record.deletedAt != nil)")
            if record.deletedAt != nil {
                try deleteLocalRecipe(id: mutation.entityId)
                try saveQueue(queue.filter { $0.entityId != mutation.entityId })
                return
            }
            try resolveConflict(mutation, record: record)
        }
    }

    private func finish(_ mutation: PendingSyncMutation, revision: Int) throws {
        if mutation.entityType == .meal {
            try mealStore?.updateMealServerRevision(entityId: mutation.entityId, revision: revision)
            var remaining = queue.filter { $0.id != mutation.id }
            if let index = remaining.firstIndex(where: { $0.entityType == .meal && $0.entityId == mutation.entityId }) {
                remaining[index].baseRevision = revision
            } else {
                mealUpload?.markEntitySynced(ownerEntityId: mutation.entityId)
            }
            try saveQueue(remaining)
            mealLibraryRevision += 1
            return
        }
        var updated = queue.filter { $0.id != mutation.id }
        if let index = updated.firstIndex(where: { $0.entityId == mutation.entityId }) {
            var next = updated[index]
            next.baseRevision = revision
            if next.operation == .upsert, let accepted = mutation.latestSnapshot, let local = next.latestSnapshot {
                let base = next.baseSnapshot ?? accepted
                next.latestSnapshot = RecipeThreeWayMerger.merge(
                    base: base, local: local, server: accepted, entityId: mutation.entityId
                )
                next.baseSnapshot = accepted
            }
            updated[index] = next
        } else if mutation.operation == .upsert, let accepted = mutation.latestSnapshot,
                  let recipe = try repository.recipe(id: mutation.entityId),
                  (recipe.serverRevision ?? 0) < revision {
            let acknowledged = try ServerRecipeMapper.applyAcknowledgedSnapshot(accepted, revision: revision, to: recipe)
            try repository.save(acknowledged)
            libraryRevision += 1
        }
        try saveQueue(updated)
    }

    private func resolveConflict(_ mutation: PendingSyncMutation, record: SyncServerRecipeRecord) throws {
        let idTag = mutation.entityId.uuidString.lowercased()
        guard mutation.conflictRetryCount < 3 else {
            QiShiLogger.warning(.recipeSync, "conflict.limitReached entityId=\(idTag) serverRev=\(record.revision)")
            try markFailed(mutation, code: "CONFLICT_RETRY_LIMIT")
            return
        }
        var retry = mutation
        retry.baseRevision = record.revision
        retry.clientMutationId = UUID()
        retry.conflictRetryCount += 1
        retry.awaitingAcknowledgment = false
        QiShiLogger.info(.recipeSync, "conflict.retry entityId=\(idTag) op=\(mutation.operation.rawValue) attempt=\(retry.conflictRetryCount)/3 nextBaseRev=\(record.revision) hasBase=\(mutation.baseSnapshot != nil)")
        if mutation.operation == .upsert {
            guard let content = record.data, let local = mutation.latestSnapshot else {
                throw BackendAPIError.invalidResponse
            }
            let server = RecipeSyncSnapshot(content: try content.validated(forSync: true),
                                            plateSeedID: record.plateSeedId)
            retry.latestSnapshot = RecipeThreeWayMerger.merge(
                base: mutation.baseSnapshot, local: local, server: server, entityId: mutation.entityId
            )
            retry.baseSnapshot = server
        }
        try replace(retry)
    }

    private func markFailed(_ mutation: PendingSyncMutation, code: String, message: String? = nil) throws {
        var failed = mutation
        failed.state = .failed(code: code, message: message)
        failed.awaitingAcknowledgment = false
        try replace(failed)
    }

    private func replace(_ mutation: PendingSyncMutation) throws {
        var updated = queue
        guard let index = updated.firstIndex(where: { $0.id == mutation.id }) else { return }
        updated[index] = mutation
        try saveQueue(updated)
    }

    private func pullChanges() async throws {
        var hasMore: Bool
        repeat {
            try checkCanRequest()
            let page = try await api.pull(cursor: currentCursor, limit: 100, deadline: .now + .seconds(20))
            try checkActive()
            guard page.nextCursor >= currentCursor, !page.hasMore || page.nextCursor > currentCursor else {
                throw BackendAPIError.invalidResponse
            }
            let protected = Set(queue.map(\.entityId))
                .union(mealStagingIDs)
                .union(mealUpload?.items.filter { $0.ownerEntityType == .meal }.map(\.ownerEntityId) ?? [])
            QiShiLogger.info(.recipeSync, "pull.page cursor=\(currentCursor) changes=\(page.changes.count) nextCursor=\(page.nextCursor) hasMore=\(page.hasMore) protected=\(protected.count)")
            for change in page.changes {
                if protected.contains(change.entityId) &&
                    !(change.entityType == .meal && change.mealRecord?.deletedAt != nil) {
                    QiShiLogger.info(.recipeSync, "pull.skipProtected entityId=\(change.entityId.uuidString.lowercased())")
                    continue
                }
                try apply(change)
            }
            if currentCursor != page.nextCursor {
                try cursorStore.saveCursor(page.nextCursor)
                currentCursor = page.nextCursor
            }
            hasMore = page.hasMore
        } while hasMore
    }

    private func apply(_ change: SyncPullChange) throws {
        if change.entityType == .meal {
            guard let mealStore, let record = change.mealRecord else { throw BackendAPIError.invalidResponse }
            if record.deletedAt != nil {
                try mealStore.applySyncedMealDeletion(entityId: change.entityId)
                mealUpload?.cancelAndPurge(for: change.entityId)
                try saveQueue(queue.filter { !($0.entityType == .meal && $0.entityId == change.entityId) })
            } else if let data = record.data {
                try mealStore.applySyncedMeal(entityId: change.entityId, revision: record.revision, data: data)
                if !data.edits.isEmpty {
                    QiShiLogger.mealEditTrace("sync.applied meal=\(change.entityId) seq=\(record.syncSeq) snapshot=\(data.currentSnapshotId?.uuidString ?? "-") edits=\(data.edits.map { "\($0.id):\($0.status)" })")
                }
            } else { throw BackendAPIError.invalidResponse }
            onMealConflictResolved?(change.entityId)
            mealLibraryRevision += 1
            return
        }
        let record = change.record
        if record.deletedAt != nil {
            try deleteLocalRecipe(id: change.entityId)
        } else {
            let existing = try repository.recipe(id: change.entityId)
            if let existing, let revision = existing.serverRevision {
                if revision > record.revision { return }
                if revision == record.revision, existing.updatedAt == record.updatedAt,
                   let snapshot = try? ServerRecipeMapper.toSnapshot(existing), snapshot.content == record.data,
                   record.plateSeedId == nil || record.plateSeedId == snapshot.plateSeedID {
                    return
                }
            }
            let recipe = try ServerRecipeMapper.recipe(entityId: change.entityId, from: record, existing: existing)
            try repository.save(recipe)
            libraryRevision += 1
        }
    }

    private func deleteLocalRecipe(id: UUID) throws {
        let recipe = try repository.deleteRecipe(id: id, cookingListRepository: cookingList)
        if let recipe {
            Task { [imageStore] in await imageStore.removeImages(of: recipe) }
        }
        libraryRevision += 1
    }

    private func checkActive() throws {
        try Task.checkCancellation()
        guard !closed, isSessionActive() else { throw CancellationError() }
    }

    private func checkCanRequest() throws {
        try checkActive()
        guard isNetworkAvailable() else { throw BackendAPIError.networkUnavailable }
    }

    private func logFailure(_ error: Error) {
        QiShiLogger.error(.recipeSync, "sync.failed error=\(QiShiLogger.describe(error))")
    }
}
