/**
 * [INPUT]: 依赖账号同步 API、恢复状态、待推队列、业务仓库和媒体管线。
 * [OUTPUT]: 入队本机编辑，推送已绑定的媒体，合并冲突并拉取服务端记录。
 * [POS]: 每个账号串行推送、引导、增量拉取和回填。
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
    var currentCursor: Int64 { syncState.deltaCursor }
    var mealDates: Set<String> { syncState.mealDates }
    private var hasPendingBackfill: Bool {
        syncState.snapshotSyncSeq != nil && (!syncState.mealsBackfillDone || !syncState.recipesBackfillDone)
    }
    var hasMoreRecipes: Bool { syncState.snapshotSyncSeq != nil && !syncState.recipesBackfillDone }
    var isBootstrapping: Bool { isSyncing && stateStore != nil && syncState.snapshotSyncSeq == nil && currentCursor == 0 }
    var syncState = SyncState()
#if DEBUG
    let conflictLog = SyncConflictLogStore()
#endif
    private(set) var libraryRevision = 0
    private(set) var mealLibraryRevision = 0
    private(set) var recoveryFailureCount = 0
    private var hasRecoveryFailure = false
    var recipeMedia: RecipeSharedMediaStore?
    var recipeBridge: RecipeSyncBridge?
    var onRemoteRecipeChange: ((UUID, Recipe?) -> Void)?
    var mealStore: (any MealSyncStoring)?
    var mealUpload: MediaUploadCoordinator?
    var onMealConflictResolved: ((UUID) -> Void)?
    var restageRejectedMealMedia: ((PendingSyncMutation) throws -> Bool)?
    var canPushMeal: ((UUID) -> Bool)?

    var pendingCount: Int { queue.count - failedCount }
    var failedCount: Int { queue.count { $0.state != .queued } }
    var hasUnsyncedChanges: Bool { closed ? closedHadUnsyncedChanges : !queue.isEmpty || !mealStagingIDs.isEmpty || !storageLoaded || needsPullAfterPush || manualSyncFailed }
    var hasAnyUnsyncedChanges: Bool { hasUnsyncedChanges || mealUpload?.hasPendingOrFailedUploads == true }

    var queue: [PendingSyncMutation] = []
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
    private var closedHadUnsyncedChanges = false

    private let userId: String
    let api: any SyncAPIProviding
    private let pendingStore: any AccountPendingSyncStoring
    private let cursorStore: (any SyncCursorStoring)?
    let stateStore: (any SyncStateStoring)?
    @ObservationIgnored var pageEffects: [() -> Void]?
    @ObservationIgnored var pageQueue: [PendingSyncMutation]?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var backfillInFlight = false
    @ObservationIgnored private var backfillTask: Task<Void, Never>?
    @ObservationIgnored private var retryDelay = 1
    @ObservationIgnored private var recoveryRequests: [RecoveryRequest] = []
    @ObservationIgnored private var recipeRequests: [CheckedContinuation<ManualSyncOutcome, Never>] = []

    private struct RecoveryRequest {
        let range: SyncDateRange
        let continuation: CheckedContinuation<ManualSyncOutcome, Never>
    }

    private static let maxPushBatchSize = 50
    enum PushError: Error { case conflictRetryLimit }
    let repository: any RecipeRepository
    let cookingList: any CookingListRepository
    private let imageStore: any RecipeImageStoring
    private let isSessionActive: () -> Bool
    private let isNetworkAvailable: () -> Bool
    private let onSessionInvalidated: () async -> Void

    init(
        userId: String,
        api: any SyncAPIProviding,
        pendingStore: any AccountPendingSyncStoring,
        cursorStore: (any SyncCursorStoring)? = nil,
        stateStore: (any SyncStateStoring)? = nil,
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
        self.stateStore = stateStore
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
        let paths = ServerRecipeMapper.imagePaths(updated)
        let previousPaths = previous.map(ServerRecipeMapper.imagePaths) ?? [:]
        var saved = updated
        saved.syncedImages.removeAll { image in
            guard let role = MediaPurpose(rawValue: image.role) else { return true }
            return paths[role] != previousPaths[role]
        }
        let snapshot = try ServerRecipeMapper.toSnapshot(saved)
        let boundRoles = Set(snapshot.images.map(\.role))
        let base = previous.flatMap { try? ServerRecipeMapper.toSnapshot($0) }
        let mutation = PendingSyncMutation(
            entityId: updated.id, operation: .upsert, baseRevision: previous?.serverRevision ?? 0,
            baseSnapshot: base, baseMediaPlating: base.map(RecipeMediaPlatingBlock.init), latestSnapshot: snapshot,
            recipeMediaPaths: recipeBridge == nil ? nil : ServerRecipeMapper.syncImagePaths(updated).filter { !boundRoles.contains($0.key.rawValue) }
        )
        try loadStorageIfNeeded()
        try repository.save(saved)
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

    var stagedMealMutationIDs: Set<UUID> {
        Set(queue.filter { $0.waitsForMealMedia == true }.map(\.entityId))
    }

    func recordMealUpsert(entityId: UUID, baseRevision: Int, payload: MealSyncPayloadDTO?,
                          base: MealMergeSnapshot? = nil, waitsForMedia: Bool = false,
                          images: [MealSyncImage]? = nil) throws {
        try enqueue(.init(entityType: .meal, entityId: entityId, operation: .upsert,
                          baseRevision: baseRevision, baseMealSnapshot: base, mealPayload: payload,
                          waitsForMealMedia: waitsForMedia, mealImages: images))
    }

    func queuedMealPayload(for id: UUID) -> MealSyncPayloadDTO? {
        queue.last { $0.entityType == .meal && $0.entityId == id }?.mealPayload
    }

    func queuedMealRestageAssets(for id: UUID) -> Set<UUID> {
        queue.last { $0.entityType == .meal && $0.entityId == id }?.mealRestageAssetIDs ?? []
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
        await retryTask?.value
        if backfillInFlight { _ = await syncTask?.value }
        try checkCanRequest()
        guard let task = startSynchronization(reason: "mealJob") else { throw BackendAPIError.networkUnavailable }
        _ = await task.value
        try checkCanRequest()
    }

    func recordMealDelete(entityId: UUID, baseRevision: Int?) throws {
        mealUpload?.cancelAndPurge(for: entityId, ownerEntityType: .meal)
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
        recipeBridge?.discardUploads(for: recipe.id)
    }

    func cleanupRecipeImages(_ paths: Set<String>) {
        if let recipeMedia {
            recipeMedia.cleanup(paths)
        } else {
            Task { [imageStore] in
                for path in paths { await imageStore.remove(path) }
            }
        }
    }

    var canDownloadRecipeMedia: Bool { !closed && isSessionActive() && isNetworkAvailable() }

    func ensureRecipeMedia(for id: UUID) async throws -> Recipe? {
        if let recipeMedia { return try await recipeMedia.hydrate(id: id) }
        return try repository.recipe(id: id)
    }

    func recipeMediaReady() { startSynchronization(reason: "recipeMediaReady") }
    func mealLibraryDidChange() { mealLibraryRevision += 1 }
    func recipeImagesDidChange() { libraryRevision += 1 }

    func syncOnLaunch() {
        if stateStore != nil, currentCursor == 0, !isNetworkAvailable() { noteRecoveryFailure() }
        recipeBridge?.retryFailed()
        startSynchronization(reason: "launch")
    }

    func handleSceneBecameActive() {
        startSynchronization(reason: "sceneActive")
    }

    func handleNetworkRestored() {
        startSynchronization(reason: "networkRestored")
    }

    func handleNetworkLost() {
        AppLogger.info(.recipeSync, "network.lost pending=\(pendingCount) failed=\(failedCount) inFlight=\(inFlightIDs.count)")
        debounceTask?.cancel()
        debounceTask = nil
        syncTask?.cancel()
        backfillTask?.cancel()
        backfillTask = nil
        retryTask?.cancel()
        retryTask = nil
    }

    func syncManually() async -> ManualSyncOutcome {
        if backfillInFlight { _ = await syncTask?.value }
        guard !Task.isCancelled else { return .failed(message: failureMessage) }
        recipeBridge?.retryFailed()
        retryTask?.cancel()
        retryTask = nil
        guard let task = startSynchronization(reason: "manual", retryFailed: true) else {
            manualSyncFailed = true
            return .failed(message: offlineMessage)
        }
        let result = await task.value
        if !closed, case .failed = result { manualSyncFailed = true }
        return result
    }

    func closeAccount() {
        closedHadUnsyncedChanges = hasUnsyncedChanges
        AppLogger.info(.recipeSync, "account.close pending=\(pendingCount) failed=\(failedCount) cursor=\(currentCursor)")
        closed = true
        recipeMedia?.close()
        syncTask?.cancel()
        debounceTask?.cancel()
        debounceTask = nil
        backfillTask?.cancel()
        backfillTask = nil
        retryTask?.cancel()
        retryTask = nil
        queue.removeAll()
        syncState = SyncState()
        mealStagingIDs.removeAll()
        recipeMedia = nil
        recipeBridge = nil
        mealUpload = nil
        restageRejectedMealMedia = nil
        mealStore = nil
        finishForegroundRequests(.failed(message: failureMessage))
        isSyncing = false
    }

#if DEBUG
    func resetCursorAndPull() async -> ManualSyncOutcome {
        guard !closed, !isSyncing else { return .failed(message: failureMessage) }
        do {
            try loadStorageIfNeeded()
            try commitState(SyncState())
            guard let task = startSynchronization(reason: "debugResetCursor") else { return .failed(message: offlineMessage) }
            return await task.value
        } catch {
            logFailure(error)
            return .failed(message: failureMessage)
        }
    }
#endif

    var failureMessage: String { String(localized: "settings.sync.error.generic") }
    var offlineMessage: String { String(localized: "settings.sync.error.offline") }

    private func loadStorageIfNeeded() throws {
        guard !closed else { throw CancellationError() }
        guard !storageLoaded else { return }
        let savedQueue = try pendingStore.records(for: userId)
        let state = if let stateStore { try stateStore.loadState() }
                    else { SyncState(deltaCursor: try cursorStore?.loadCursor() ?? 0) }
        queue = savedQueue
        syncState = state
        storageLoaded = true
    }

    func commitState(_ updated: SyncState) throws {
        guard updated != syncState else { return }
        if let stateStore { try stateStore.saveState(updated) }
        else { try cursorStore?.saveCursor(updated.deltaCursor) }
        syncState = updated
    }

    func saveQueue(_ updated: [PendingSyncMutation]) throws {
        if pageQueue != nil { pageQueue = updated; return }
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
        AppLogger.info(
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
            AppLogger.info(
                .recipeSync,
                "sync.skip reason=\(reason) closed=\(closed) sessionActive=\(isSessionActive()) online=\(isNetworkAvailable()) pending=\(pendingCount)"
            )
            return nil
        }
        if retryTask != nil { return nil }
        backfillTask?.cancel()
        backfillTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        retryFailedOnNextPass = retryFailedOnNextPass || retryFailed
        if let syncTask {
            needsAnotherPass = true
            AppLogger.info(.recipeSync, "sync.coalesce reason=\(reason) retryFailed=\(retryFailed)")
            return syncTask
        }

        AppLogger.info(.recipeSync, "sync.start reason=\(reason) retryFailed=\(retryFailed) pending=\(pendingCount) failed=\(failedCount) cursor=\(currentCursor)")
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
            finishForegroundRequests(.failed(message: failureMessage))
        }

        do {
            try loadStorageIfNeeded()
            if stateStore != nil {
                try saveQueue(queue.map { mutation in
                    var item = mutation
                    item.conflictRetryCount = 0
                    return item
                })
            }
            repeat {
                needsAnotherPass = false
                if retryFailedOnNextPass {
                    retryFailedOnNextPass = false
                    try retryFailedMutations()
                }
                let bootstrapped = try await synchronizeRecords()
                needsPullAfterPush = false
                while !recoveryRequests.isEmpty {
                    let request = recoveryRequests.removeFirst()
                    do {
                        try await backfillDateRange(request.range)
                        request.continuation.resume(returning: .succeeded)
                    } catch {
                        request.continuation.resume(returning: .failed(message: failureMessage))
                        throw error
                    }
                }
                if !recipeRequests.isEmpty {
                    let requests = recipeRequests
                    recipeRequests.removeAll()
                    do {
                        try await backfillRecipes()
                        requests.forEach { $0.resume(returning: .succeeded) }
                    } catch {
                        requests.forEach { $0.resume(returning: .failed(message: failureMessage)) }
                        throw error
                    }
                }
                if bootstrapped && !needsAnotherPass {
                    scheduleBackgroundBackfill(performDelta: true)
                }
            } while needsAnotherPass
            retryDelay = 1
            manualSyncFailed = false
            if backfillTask == nil { scheduleBackgroundBackfill() }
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
            scheduleRetry()
            return .failed(message: (error as? BackendAPIError) == .networkUnavailable ? offlineMessage : failureMessage)
        }
    }

    private func synchronizeRecords() async throws -> Bool {
        try await pushQueue()
        do {
            let needsBootstrap = stateStore != nil && currentCursor == 0 && syncState.snapshotSyncSeq == nil
            if needsBootstrap { try await bootstrap() }
            else { try await pullChanges() }
            hasRecoveryFailure = false
            return needsBootstrap
        } catch {
            noteRecoveryFailure()
            throw error
        }
    }

    private func noteRecoveryFailure() {
        guard !closed, !Task.isCancelled, !hasRecoveryFailure else { return }
        hasRecoveryFailure = true
        recoveryFailureCount += 1
    }

    func hydrateMealDate(_ date: Date, calendar: Calendar = .current) async -> ManualSyncOutcome {
        guard let range = mealRangeToHydrate(date, calendar: calendar) else { return .succeeded }
        return await withCheckedContinuation { continuation in
            guard startSynchronization(reason: "mealBackfill") != nil else {
                continuation.resume(returning: .failed(message: offlineMessage))
                return
            }
            recoveryRequests.append(.init(range: range, continuation: continuation))
        }
    }

    func loadMoreRecipes() async -> ManualSyncOutcome {
        guard hasMoreRecipes else { return .succeeded }
        return await withCheckedContinuation { continuation in
            guard startSynchronization(reason: "recipeBackfill") != nil else {
                continuation.resume(returning: .failed(message: offlineMessage))
                return
            }
            recipeRequests.append(continuation)
        }
    }

    private func finishForegroundRequests(_ outcome: ManualSyncOutcome) {
        recoveryRequests.forEach { $0.continuation.resume(returning: outcome) }
        recoveryRequests.removeAll()
        recipeRequests.forEach { $0.resume(returning: outcome) }
        recipeRequests.removeAll()
    }

    private func scheduleRetry() {
        guard !closed, isNetworkAvailable(), retryTask == nil else { return }
        let delay = retryDelay
        retryDelay = min(delay * 2, 60)
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            self.retryTask = nil
            self.startSynchronization(reason: "backoff")
        }
    }

    private func scheduleBackgroundBackfill(performDelta: Bool = false) {
        guard stateStore != nil, performDelta || hasPendingBackfill else { return }
        backfillTask = Task(priority: .background) { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self else { return }
            self.backfillTask = nil
            guard self.syncTask == nil, self.retryTask == nil, !self.closed else { return }
            self.backfillInFlight = true
            let task = Task(priority: .background) { await self.runBackfill(performDelta: performDelta) }
            self.syncTask = task
            _ = await task.value
        }
    }

    private func runBackfill(performDelta: Bool) async -> ManualSyncOutcome {
        defer {
            backfillInFlight = false
            syncTask = nil
            if needsAnotherPass && !closed {
                needsAnotherPass = false
                if startSynchronization(reason: "foregroundAfterBackfill") == nil {
                    finishForegroundRequests(.failed(message: failureMessage))
                }
            }
        }
        do {
            if performDelta { try await pullChanges() }
            if needsAnotherPass { return .succeeded }
            if !syncState.mealsBackfillDone { try await backfillMeals() }
            if !needsAnotherPass && hasMoreRecipes { try await backfillRecipes() }
            if !needsAnotherPass && hasPendingBackfill { scheduleBackgroundBackfill() }
            return .succeeded
        } catch let error as BackendAPIError where error.invalidatesSession {
            if !closed && !Task.isCancelled {
                closeAccount()
                await onSessionInvalidated()
            }
            return .failed(message: failureMessage)
        } catch is CancellationError {
            return .failed(message: failureMessage)
        } catch {
            noteRecoveryFailure()
            logFailure(error)
            scheduleRetry()
            return .failed(message: failureMessage)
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

    private func stageRecipeMedia() throws {
        guard let recipeBridge else { return }
        var heads: Set<UUID> = []
        var updated = queue
        for index in updated.indices {
            let mutation = updated[index]
            guard mutation.entityType == .recipe, heads.insert(mutation.entityId).inserted,
                  mutation.state == .queued, mutation.recipeMediaPaths != nil else { continue }
            do {
                guard let snapshot = try recipeBridge.prepare(mutation) else { continue }
                updated[index].latestSnapshot = snapshot
                updated[index].recipeMediaPaths = nil
            } catch {
                logFailure(error)
            }
        }
        try saveQueue(updated)
    }

    private func pushQueue() async throws {
        while true {
            try stageRecipeMedia()
            var heads: Set<SyncEntityKey> = []
            let batch = Array(queue.filter {
                heads.insert($0.entityKey).inserted && $0.state == .queued && $0.recipeMediaPaths == nil && $0.waitsForMealMedia != true &&
                ($0.entityType != .meal || $0.operation == .delete || canPushMeal?($0.entityId) != false)
            }.prefix(Self.maxPushBatchSize))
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
            AppLogger.info(.recipeSync, "queue.compact queue=\(beforeCount)->\(updated.count)")
        }
    }

    private func push(_ batch: [PendingSyncMutation]) async throws {
        try checkCanRequest()
        func logFailure(_ error: Error) {
            for mutation in batch {
                AppLogger.error(.recipeSync, "step=push.failed \(pushFields(mutation)) \(AppLogger.diagnosticFields(error))")
            }
        }
        for mutation in batch {
            AppLogger.info(.recipeSync, "step=push.send \(pushFields(mutation)) base=\(mutation.baseRevision)")
        }
        let newlySentIDs = Set(batch.filter { !$0.awaitingAcknowledgment }.map(\.id))
        // 请求结果未知时保留原幂等键。新编辑排在这条记录之后。
        try setAwaitingAcknowledgment(true, for: newlySentIDs)
        let response: SyncPushResponse
        do {
            response = try await api.push(.init(mutations: batch.map(\.dto)), deadline: .now + .seconds(20))
        } catch BackendAPIError.validationError(let message) {
            try checkActive()
            logFailure(BackendAPIError.validationError(message: message))
            try setAwaitingAcknowledgment(false, for: newlySentIDs)
            // =========================================================================
            // 400 毒丸隔离：单条直接标失败，小批量逐条拆推，大批量二分拆推以放行正常记录
            // =========================================================================
            if batch.count == 1 {
                try markFailed(batch[0], code: "VALIDATION_ERROR", message: message)
            } else if batch.count <= 3 {
                for mutation in batch {
                    try await push([mutation])
                }
            } else {
                let midpoint = batch.count / 2
                try await push(Array(batch[..<midpoint]))
                try await push(Array(batch[midpoint...]))
            }
            return
        } catch let error as BackendAPIError where error == .networkUnavailable || error.invalidatesSession {
            logFailure(error)
            if !closed && !Task.isCancelled {
                // 请求未送达或会话校验拒绝了请求。只解除本次新增的待确认状态。
                try? setAwaitingAcknowledgment(false, for: newlySentIDs)
            }
            throw error
        } catch {
            logFailure(error)
            throw error
        }

        try checkActive()
        var results: [UUID: SyncPushResultItem] = [:]
        for result in response.results {
            guard results.updateValue(result, forKey: result.clientMutationId) == nil else {
                logFailure(BackendAPIError.invalidResponse)
                throw BackendAPIError.invalidResponse
            }
        }
        guard results.count == batch.count, batch.allSatisfy({ mutation in
            guard let result = results[mutation.clientMutationId] else { return false }
            return result.entityId == mutation.entityId && result.entityType == mutation.entityType
        }) else {
            logFailure(BackendAPIError.invalidResponse)
            throw BackendAPIError.invalidResponse
        }

        var reachedConflictLimit = false
        for mutation in batch {
            guard let result = results[mutation.clientMutationId] else { continue }
            do { try apply(result.status, to: mutation) }
            catch PushError.conflictRetryLimit { reachedConflictLimit = true }
        }
        if reachedConflictLimit { throw PushError.conflictRetryLimit }
    }

    private func setAwaitingAcknowledgment(_ awaiting: Bool, for ids: Set<UUID>) throws {
        try saveQueue(queue.map { mutation in
            guard ids.contains(mutation.id) else { return mutation }
            var updated = mutation
            updated.awaitingAcknowledgment = awaiting
            return updated
        })
    }

    private func pushFields(_ mutation: PendingSyncMutation) -> String {
        "\(mutation.entityType.rawValue)Id=\(mutation.entityId) mutationId=\(mutation.clientMutationId) op=\(mutation.operation.rawValue)"
    }

    private func apply(_ result: SyncPushResultItem.Status, to mutation: PendingSyncMutation) throws {
        switch result {
        case .applied(let revision, let syncSeq):
            AppLogger.info(.recipeSync, "step=push.applied \(pushFields(mutation)) rev=\(revision) syncSeq=\(syncSeq)")
            needsPullAfterPush = true
            try finish(mutation, revision: revision)
        case .rejected(let reason):
            AppLogger.warning(.recipeSync, "step=push.rejected \(pushFields(mutation)) reason=\(reason.rawValue)")
            if reason == .notFound, mutation.operation == .delete {
                try saveQueue(queue.filter { $0.id != mutation.id })
            } else if reason == .invalidMediaReference,
                      try restageRejectedMedia(mutation) {
                return
            } else {
                try markFailed(mutation, code: reason.rawValue)
            }
        case .mealConflict(let record):
            AppLogger.warning(.recipeSync, "step=push.conflict \(pushFields(mutation))")
            try resolveMealConflict(mutation, record: record)
        case .conflict(let record):
            try resolveRecipeConflict(mutation, record: record)
        }
    }

    private func finish(_ mutation: PendingSyncMutation, revision: Int) throws {
        if mutation.entityType == .meal {
            try mealStore?.updateMealServerRevision(entityId: mutation.entityId, revision: revision)
            var remaining = queue.filter { $0.id != mutation.id }
            if let index = remaining.firstIndex(where: { $0.entityKey == mutation.entityKey }) {
                var next = remaining[index]
                if mutation.conflictRetryCount == 0 { next.baseRevision = revision }
                if mutation.conflictRetryCount == 0, let accepted = mutation.mealPayload {
                    let base = MealMergeSnapshot(accepted)
                    if let local = next.mealPayload {
                        next.mealPayload = SyncMergeBlocks.mergeMeal(base: next.baseMealSnapshot, local: local, server: base).payload
                    }
                    next.baseMealSnapshot = base
                    next.mealImages = (next.mealImages ?? []) + (mutation.mealImages ?? [])
                }
                remaining[index] = next
            } else {
                mealUpload?.markEntitySynced(ownerEntityId: mutation.entityId)
            }
            try saveQueue(remaining)
            mealLibraryRevision += 1
            return
        }
        var updated = queue.filter { $0.id != mutation.id }
        if let index = updated.firstIndex(where: { $0.entityKey == mutation.entityKey }) {
            var next = updated[index]
            next.baseRevision = revision
            if next.operation == .upsert, let accepted = mutation.latestSnapshot, let local = next.latestSnapshot {
                let base = next.baseSnapshot ?? accepted
                next.latestSnapshot = SyncMergeBlocks.mergeRecipe(
                    base: base, baseMedia: next.baseMediaPlating,
                    local: local, server: accepted, entityId: mutation.entityId
                ).snapshot
                next.baseSnapshot = accepted
                next.baseMediaPlating = RecipeMediaPlatingBlock(accepted)
            }
            updated[index] = next
        } else if mutation.operation == .upsert, let accepted = mutation.latestSnapshot,
                  let recipe = try repository.recipe(id: mutation.entityId),
                  (recipe.serverRevision ?? 0) < revision {
            let acknowledged = try ServerRecipeMapper.applyAcknowledgedSnapshot(accepted, revision: revision, to: recipeBridge?.withUploadedMetadata(recipe, bindings: accepted.images) ?? recipe)
            try repository.save(acknowledged)
            libraryRevision += 1
        }
        try saveQueue(updated)
    }

    func markFailed(_ mutation: PendingSyncMutation, code: String, message: String? = nil) throws {
        var failed = mutation
        failed.state = .failed(code: code, message: message)
        failed.awaitingAcknowledgment = false
        try replace(failed)
    }

    func replace(_ mutation: PendingSyncMutation) throws {
        var updated = queue
        guard let index = updated.firstIndex(where: { $0.id == mutation.id }) else { return }
        updated[index] = mutation
        try saveQueue(updated)
    }

    func checkActive() throws {
        try Task.checkCancellation()
        guard !closed, isSessionActive() else { throw CancellationError() }
    }

    func checkCanRequest() throws {
        try checkActive()
        guard isNetworkAvailable() else { throw BackendAPIError.networkUnavailable }
    }

    private func logFailure(_ error: Error) {
        AppLogger.error(.recipeSync, "sync.failed error=\(AppLogger.describe(error))")
    }
}
