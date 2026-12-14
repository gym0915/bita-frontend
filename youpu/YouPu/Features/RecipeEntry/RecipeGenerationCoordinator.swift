/**
 * [INPUT]: 依赖任务 API、账号任务存储、食谱仓库、会话状态和时钟。
 * [OUTPUT]: 提交任务盘面种子，提供重试、前台轮询与完成事件。
 * [POS]: 按最短等待时长安排前台轮询。关闭时保留已受理任务并将未受理提交标为失败。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import UIKit

enum RecipeGenerationSubmitResult: Equatable {
    case submitted, duplicateInActiveQueue, duplicateInFailedQueue, invalidInput, saveFailed
}

struct ActiveRecipeGenerationItem: Identifiable, Equatable, Sendable {
    let id: UUID
    var plateSeedID: UUID
    let stage: ActiveRecipeJobStatus
    let startedAt: Date
    let processingStartedAt: Date?
    let attemptCount: Int
    var recipeID: UUID? = nil
    var resolvedName: String? = nil

    init(
        id: UUID, plateSeedID: UUID, stage: ActiveRecipeJobStatus, startedAt: Date,
        processingStartedAt: Date?, attemptCount: Int = 1, recipeID: UUID? = nil, resolvedName: String? = nil
    ) {
        self.id = id
        self.plateSeedID = plateSeedID
        self.stage = stage
        self.startedAt = startedAt
        self.processingStartedAt = processingStartedAt
        self.attemptCount = attemptCount
        self.recipeID = recipeID
        self.resolvedName = resolvedName
    }
}

struct FailedRecipeGenerationItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let plateSeedID: UUID
    let sourceText: String
    let failureKind: ActiveRecipeJobFailureKind?
    let errorCode: String?
    let errorMessage: String?
}

@MainActor @Observable
final class RecipeGenerationCoordinator {
    private var records: [ActiveRecipeJobRecord] = []
    private(set) var isOfflineWaiting = false
    private(set) var lastCompletedItem: ActiveRecipeGenerationItem?
    var lastCompletedRecipeID: UUID? { lastCompletedItem?.recipeID }
    private(set) var completedInSessionCount = 0
    var totalInSessionCount: Int { completedInSessionCount + activeTasks.count }

    var activeTasks: [ActiveRecipeGenerationItem] {
        records.filter { $0.status != .failed }.map(Self.activeItem)
    }

    var failedTasks: [FailedRecipeGenerationItem] {
        records.filter { $0.status == .failed }.map {
            .init(id: $0.localID, plateSeedID: $0.plateSeedID, sourceText: $0.sourceText,
                  failureKind: $0.failureKind, errorCode: $0.errorCode, errorMessage: $0.errorMessage)
        }
    }

    var isActive: Bool { !activeTasks.isEmpty }

    private let api: any RecipeJobAPIProviding
    private let store: any ActiveRecipeJobStoring
    private let recipeRepository: any RecipeRepository
    private let isNetworkAvailable: @MainActor () -> Bool
    private let isAppActive: @MainActor () -> Bool
    private let onSessionInvalidated: @MainActor () async -> Void
    private let pollDelay: @Sendable (TimeInterval) -> Duration
    private let now: @Sendable () -> Date

    @ObservationIgnored private var submitTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var isPollingAsleep = false
    private var didRestore = false
    private var isClosed = false
    private var sessionInvalidated = false
    private var sceneIsActive: Bool?

    init(
        api: any RecipeJobAPIProviding,
        store: any ActiveRecipeJobStoring,
        recipeRepository: any RecipeRepository,
        isNetworkAvailable: @escaping @MainActor () -> Bool = { true },
        isAppActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
        onSessionInvalidated: @escaping @MainActor () async -> Void = {},
        pollInterval: Duration? = nil,
        pollDelay: @escaping @Sendable (TimeInterval) -> Duration = RecipeGenerationCoordinator.defaultPollDelay,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.api = api
        self.store = store
        self.recipeRepository = recipeRepository
        self.isNetworkAvailable = isNetworkAvailable
        self.isAppActive = isAppActive
        self.onSessionInvalidated = onSessionInvalidated
        self.pollDelay = if let pollInterval { { _ in pollInterval } } else { pollDelay }
        self.now = now
    }

    nonisolated static func defaultPollDelay(elapsed: TimeInterval) -> Duration {
        if elapsed < 20 { return .seconds(2) }
        if elapsed < 60 { return .seconds(3) }
        return .seconds(5)
    }

    private var canWork: Bool { !isClosed && !sessionInvalidated }
    private var isForeground: Bool { sceneIsActive ?? isAppActive() }

    func restoreOnLaunch() {
        guard canWork, loadOnce() else { return }
        for record in records where record.status == .submitting {
            if record.serverJobId != nil {
                var accepted = record
                accepted.status = .queued
                replace(accepted)
                continue
            }
            guard submitTasks[record.localID] == nil else { continue }
            if isNetworkAvailable() {
                startSubmit(record)
            } else {
                fail(record, kind: .submitOffline)
            }
        }
        resumePendingJobs()
    }

    func handleSceneBecameActive() {
        sceneIsActive = true
        restoreOnLaunch()
    }

    func handleSceneBecameInactive() {
        sceneIsActive = false
        pollingTask?.cancel()
    }

    func handleNetworkChanged() {
        if isNetworkAvailable() {
            isOfflineWaiting = false
            resumePendingJobs()
        } else {
            isOfflineWaiting = records.contains { $0.status.isPollable }
            pollingTask?.cancel()
        }
    }

    func resumePendingJobs() {
        pollingTask?.cancel()
        startPollingIfNeeded()
    }

    func submit(sourceText: String, replacingFailedTaskID: UUID? = nil) -> RecipeGenerationSubmitResult {
        guard canWork, case let .valid(source) = RecipeSourceValidation.validate(sourceText) else {
            return .invalidInput
        }
        guard loadOnce() else { return .saveFailed }
        let deduplicationKey = RecipeSourceValidation.normalizedForDeduplication(source)
        let duplicates = records.filter {
            $0.localID != replacingFailedTaskID
                && RecipeSourceValidation.normalizedForDeduplication($0.sourceText) == deduplicationKey
        }
        if duplicates.contains(where: { $0.status != .failed }) { return .duplicateInActiveQueue }
        if !duplicates.isEmpty { return .duplicateInFailedQueue }

        let previous = records.first { $0.localID == replacingFailedTaskID && $0.status == .failed }
        let sameSource = previous?.sourceText == source
        let previousServerJob = sameSource ? previous?.serverJobId : nil
        let reuseKey = sameSource && previousServerJob == nil
        let now = now()
        let online = isNetworkAvailable()
        let record = ActiveRecipeJobRecord(
            localID: previous?.localID ?? UUID(),
            clientRequestId: (reuseKey ? previous?.clientRequestId : nil) ?? UUID(),
            retryOfJobId: reuseKey ? previous?.retryOfJobId : previousServerJob,
            plateSeedID: previous?.plateSeedID ?? nextPlateSeed(),
            sourceText: source,
            status: online ? .submitting : .failed,
            failureKind: online ? nil : .submitOffline,
            createdAt: previous?.createdAt ?? now,
            startedAt: now,
            updatedAt: now
        )
        guard replace(record) else { return .saveFailed }
        if online { startSubmit(record) }
        return .submitted
    }

    func retryTask(id: UUID) {
        guard let record = records.first(where: { $0.localID == id && $0.status == .failed }) else { return }
        _ = submit(sourceText: record.sourceText, replacingFailedTaskID: id)
    }

    func retryAllFailedTasks() {
        for item in failedTasks { retryTask(id: item.id) }
    }

    func deleteTask(id: UUID) {
        guard canWork, records.contains(where: { $0.localID == id && $0.status == .failed }) else { return }
        _ = persist(records.filter { $0.localID != id })
    }

    func closeAccount() {
        guard !isClosed else { return }
        isClosed = true
        cancelRequests()
        if loadOnce() {
            let retained = records.map { record in
                var record = record
                if record.status == .submitting && record.serverJobId == nil {
                    record.status = .failed
                    record.failureKind = .submitFailed
                    record.errorCode = "sessionInvalidated"
                    record.updatedAt = now()
                }
                return record
            }
            _ = persist(retained)
        }
        records = []
        isOfflineWaiting = false
        lastCompletedItem = nil
        completedInSessionCount = 0
    }

    private func cancelRequests() {
        pollingTask?.cancel()
        for task in submitTasks.values { task.cancel() }
        submitTasks.removeAll()
    }

    private func invalidateSession() async {
        guard canWork else { return }
        sessionInvalidated = true
        cancelRequests()
        await onSessionInvalidated()
    }

    private func loadOnce() -> Bool {
        if didRestore { return true }
        do {
            records = try store.loadAll()
            didRestore = true
            return true
        } catch {
            StartupDiagnostics.failure("recipeJobs.load", error: error)
            return false
        }
    }

    @discardableResult
    private func persist(_ next: [ActiveRecipeJobRecord]) -> Bool {
        do {
            try store.saveAll(next)
            records = next
            return true
        } catch {
            StartupDiagnostics.failure("recipeJobs.save", error: error)
            return false
        }
    }

    @discardableResult
    private func replace(_ record: ActiveRecipeJobRecord) -> Bool {
        var next = records
        if let index = next.firstIndex(where: { $0.localID == record.localID }) {
            next[index] = record
        } else {
            next.append(record)
        }
        return persist(next)
    }

    private func nextPlateSeed() -> UUID {
        let recipes = ((try? recipeRepository.recipes()) ?? []).filter { $0.imagePath?.isEmpty ?? true }
        return RecipeOrganizingPlateCatalog.nextRecipeID(
            existingUnphotographedIDs: recipes.map(\.effectivePlateID) + records.map(\.plateSeedID),
            mostRecentID: records.last?.plateSeedID ?? recipes.first?.effectivePlateID
        )
    }

    private static func activeItem(_ record: ActiveRecipeJobRecord) -> ActiveRecipeGenerationItem {
        .init(id: record.localID, plateSeedID: record.plateSeedID, stage: record.status,
              startedAt: record.startedAt, processingStartedAt: record.processingStartedAt,
              attemptCount: record.attemptCount)
    }

    private func startSubmit(_ record: ActiveRecipeJobRecord) {
        submitTasks[record.localID] = Task { [weak self] in
            await self?.performSubmit(record)
        }
    }

    private func performSubmit(_ record: ActiveRecipeJobRecord) async {
        guard canWork, !Task.isCancelled else { return }
        defer { submitTasks[record.localID] = nil }
        do {
            let job = try await api.submitRecipeGenerate(
                .init(sourceText: record.sourceText, clientRequestId: record.clientRequestId,
                      retryOfJobId: record.retryOfJobId, plateSeedId: record.plateSeedID),
                deadline: .now + .seconds(15)
            )
            guard canWork, !Task.isCancelled else { return }
            apply(job, to: record)
            if job.status != .failed {
                if isPollingAsleep { pollingTask?.cancel() }
                startPollingIfNeeded()
            }
        } catch {
            guard canWork, !Task.isCancelled else { return }
            switch error as? BackendAPIError {
            case let backend? where backend.invalidatesSession:
                await invalidateSession()
            case .timeout:
                fail(record, kind: .submitTimeout)
            case .networkUnavailable:
                fail(record, kind: .submitOffline)
            case .idempotencyConflict:
                failWithNewKey(record, code: "IDEMPOTENCY_CONFLICT")
            case .jobRetryNotAllowed:
                failWithNewKey(record, code: "JOB_RETRY_NOT_ALLOWED")
            case .jobNotFound:
                failWithNewKey(record, code: "JOB_NOT_FOUND")
            case .validationError(let message):
                fail(record, kind: .submitFailed, code: "VALIDATION_ERROR", message: message)
            case .tooManyActiveJobs(let message):
                fail(record, kind: .submitFailed, code: "TOO_MANY_ACTIVE_JOBS", message: message)
            default:
                fail(record, kind: .submitFailed)
            }
        }
    }

    private func fail(
        _ record: ActiveRecipeJobRecord, kind: ActiveRecipeJobFailureKind, code: String? = nil, message: String? = nil
    ) {
        var failed = record
        failed.status = .failed
        failed.failureKind = kind
        failed.errorCode = code
        failed.errorMessage = message
        failed.updatedAt = now()
        replace(failed)
    }

    private func apply(_ job: BackendJobSummary, to record: ActiveRecipeJobRecord) {
        var updated = record
        updated.serverJobId = job.id
        updated.updatedAt = job.updatedAt
        updated.attemptCount = max(1, job.attemptCount)
        switch job.status {
        case .failed:
            fail(updated, kind: .serverFailed, code: job.errorCode, message: job.errorMessage)
        case .queued:
            updated.status = .queued
            if updated != record { replace(updated) }
        case .processing, .succeeded:
            updated.status = .processing
            updated.processingStartedAt = record.processingStartedAt ?? job.startedAt ?? now()
            if updated != record { replace(updated) }
        }
    }

    private func startPollingIfNeeded() {
        guard canWork, isForeground, records.contains(where: { $0.status.isPollable }) else { return }
        guard isNetworkAvailable() else {
            isOfflineWaiting = true
            return
        }
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in await self?.poll() }
    }

    private func poll() async {
        defer {
            pollingTask = nil
            startPollingIfNeeded()
        }
        while canWork && isForeground && isNetworkAvailable() && !Task.isCancelled {
            var fetchedIDs: Set<UUID> = []
            while let record = records.first(where: {
                $0.status.isPollable && !fetchedIDs.contains($0.serverJobId ?? $0.localID)
            }) {
                guard canWork, !Task.isCancelled, isNetworkAvailable() else { return }
                fetchedIDs.insert(record.serverJobId ?? record.localID)
                await fetch(record)
            }
            guard !Task.isCancelled,
                  let latestStart = records.lazy.filter({ $0.status.isPollable }).map(\.startedAt).max()
            else { return }
            let elapsed = max(0, now().timeIntervalSince(latestStart))
            isPollingAsleep = true
            defer { isPollingAsleep = false }
            do {
                try await Task.sleep(for: pollDelay(elapsed))
            } catch {
                return
            }
        }
    }

    private func fetch(_ record: ActiveRecipeJobRecord) async {
        guard let id = record.serverJobId else { return }
        do {
            let detail = try await api.fetchJobDetail(id: id, deadline: .now + .seconds(10))
            guard canWork, !Task.isCancelled else { return }
            isOfflineWaiting = false
            if detail.job.status == .succeeded {
                try complete(record, from: detail.recipe)
            } else {
                apply(detail.job, to: record)
            }
        } catch {
            guard canWork, !Task.isCancelled else { return }
            switch error as? BackendAPIError {
            case let backend? where backend.invalidatesSession:
                await invalidateSession()
            case .jobNotFound:
                _ = persist(records.filter { $0.localID != record.localID })
            case _ where error is ServerRecipeMapper.MappingError || error is RecipeDraftValidationError:
                failWithNewKey(record, code: "INVALID_RECIPE")
            case .networkUnavailable, .timeout, .serverError:
                isOfflineWaiting = true
            default:
                StartupDiagnostics.failure("recipeJobs.result", error: error)
            }
        }
    }

    private func failWithNewKey(_ record: ActiveRecipeJobRecord, code: String) {
        var retry = record
        retry.clientRequestId = UUID()
        retry.serverJobId = nil
        retry.retryOfJobId = nil
        fail(retry, kind: .submitFailed, code: code)
    }

    private func complete(_ record: ActiveRecipeJobRecord, from result: BackendRecipeRecord?) throws {
        guard let result else { throw ServerRecipeMapper.MappingError.missingRecipe }
        let recipe = try ServerRecipeMapper.save(result, plateSeedID: record.plateSeedID, in: recipeRepository)
        guard persist(records.filter { $0.localID != record.localID }) else { return }
        var item = Self.activeItem(record)
        item.plateSeedID = recipe.effectivePlateID
        item.recipeID = recipe.id
        item.resolvedName = recipe.name
        lastCompletedItem = item
        completedInSessionCount += 1
    }
}
