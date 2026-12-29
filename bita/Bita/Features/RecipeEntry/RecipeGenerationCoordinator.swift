/**
 * [INPUT]: 依赖任务 API、账号任务存储、食谱仓库、会话状态、计费错误契约和时钟。
 * [OUTPUT]: 提交分诊，保存候选确认，提供原地与后台入谱提交，追踪食谱任务并提供完成事件。
 * [POS]: 协调两阶段任务、菜名和进度阶段。免费原地提交遇计费拦截保留草稿不落失败卡；Pro 后台提交遇计费失败落入失败卡；多菜子任务按服务端任务 ID 精确重试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import UIKit

enum RecipeGenerationSubmitResult: Equatable {
    case submitted, duplicateInActiveQueue, duplicateInFailedQueue, invalidInput, saveFailed, billingBlocked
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
    var inkStartedAt: Date?
    var colorStartedAt: Date?
    var progressStage: String? = nil

    init(
        id: UUID, plateSeedID: UUID, stage: ActiveRecipeJobStatus, startedAt: Date,
        processingStartedAt: Date?, attemptCount: Int = 1, recipeID: UUID? = nil, resolvedName: String? = nil,
        progressStage: String? = nil
    ) {
        self.id = id
        self.plateSeedID = plateSeedID
        self.stage = stage
        self.startedAt = startedAt
        self.processingStartedAt = processingStartedAt
        self.attemptCount = attemptCount
        self.recipeID = recipeID
        self.resolvedName = resolvedName
        self.progressStage = progressStage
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

    var activeTasks: [ActiveRecipeGenerationItem] {
        records.filter { !$0.isTriage && $0.status != .failed }.map(Self.activeItem)
    }

    var failedTasks: [FailedRecipeGenerationItem] {
        records.filter { $0.status == .failed }.map {
            .init(id: $0.localID, plateSeedID: $0.plateSeedID, sourceText: $0.sourceText,
                  failureKind: $0.failureKind, errorCode: $0.errorCode, errorMessage: $0.errorMessage)
        }
    }

    var isActive: Bool { !activeTasks.isEmpty }
    var pendingSelection: ActiveRecipeJobRecord? { records.first { $0.status == .awaitingSelection } }
    var rejectedEntry: ActiveRecipeJobRecord? { records.first { $0.status == .rejected } }
    private(set) var confirmationError: String?
    private(set) var isConfirming = false

    func dismissTriage(id: UUID) {
        _ = persist(records.filter { $0.localID != id })
    }

    func cancelSelection(id: UUID) -> Bool {
        guard !isConfirming, pendingSelection?.localID == id else { return false }
        guard persist(records.filter { $0.localID != id }) else {
            confirmationError = "取消失败，请重试"
            return false
        }
        confirmationError = nil
        return true
    }

    func refreshSelection(id: UUID) async {
        guard var record = records.first(where: { $0.localID == id }), let jobID = record.serverJobId else { return }
        do {
            let detail = try await api.fetchJobDetail(id: jobID, deadline: .now + .seconds(10))
            guard canWork, !Task.isCancelled, case let .recipeTriage(result) = detail.result,
                  let current = records.first(where: { $0.localID == id }), current.status == .awaitingSelection else { return }
            record = current
            if result.confirmedAt != nil && record.confirmation == nil {
                dismissTriage(id: id)
            } else {
                record.triageResult = result
                _ = replace(record)
            }
        } catch {
            if let backend = error as? BackendAPIError, backend.invalidatesSession { await invalidateSession() }
        }
    }

    func confirmSelection(id: UUID, candidateIDs: Set<String>) async -> Bool {
        guard !isConfirming, var record = records.first(where: { $0.localID == id }),
              let jobID = record.serverJobId, let result = record.triageResult else { return false }
        let selected = result.candidates.filter { candidateIDs.contains($0.candidateId) }
        guard !selected.isEmpty, record.confirmation != nil || selected.count <= result.remainingSlots else { return false }
        if record.confirmation == nil {
            record.confirmation = ConfirmRecipeTriageRequest(clientRequestId: UUID(), selections: selected.map {
                .init(candidateId: $0.candidateId, plateSeedId: UUID())
            })
            guard replace(record) else { return false }
        }
        guard let request = record.confirmation else { return false }
        isConfirming = true
        confirmationError = nil
        defer { isConfirming = false }
        do {
            let response = try await api.confirmRecipeTriage(id: jobID, request: request, deadline: .now + .seconds(15))
            guard canWork, !Task.isCancelled else { return false }
            guard response.triageJobId == jobID, response.dispatchedJobs.count == request.selections.count,
                  Set(response.dispatchedJobs.map(\.candidateId)) == Set(request.selections.map(\.candidateId)) else {
                throw BackendAPIError.invalidResponse
            }
            var next = records.filter { $0.localID != id }
            for job in response.dispatchedJobs {
                guard let selection = request.selections.first(where: { $0.candidateId == job.candidateId }) else { continue }
                let timestamp = now()
                var child = ActiveRecipeJobRecord(localID: UUID(), clientRequestId: UUID(), serverJobId: job.jobId,
                    retryOfJobId: nil, plateSeedID: job.plateSeedId ?? selection.plateSeedId,
                    sourceText: record.sourceText, status: .queued, failureKind: nil,
                    createdAt: timestamp, startedAt: timestamp, updatedAt: timestamp)
                child.displayTitle = job.title
                child.isTriage = false
                child.requiresTriageRetry = true
                next.append(child)
            }
            guard persist(next) else { confirmationError = "保存任务失败，请重试"; return false }
            resumePendingJobs()
            return true
        } catch {
            guard canWork, !Task.isCancelled else { return false }
            if let backend = error as? BackendAPIError, backend.invalidatesSession {
                await invalidateSession()
                return false
            }
            if case .triageTooManyActiveJobs(_, let slots) = error as? BackendAPIError {
                record.triageResult?.remainingSlots = slots
                record.confirmation = nil
                _ = replace(record)
                confirmationError = "可选数量已变化，请重新选择"
            } else if case .triageAlreadyConfirmed = error as? BackendAPIError {
                dismissTriage(id: id)
                return true
            } else if case .billing = error as? BackendAPIError {
                record.confirmation = nil
                _ = replace(record)
                confirmationError = nil
            } else {
                confirmationError = "提交失败，请重试"
            }
            return false
        }
    }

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

    private enum PreparedRecord {
        case ready(ActiveRecipeJobRecord)
        case rejected(RecipeGenerationSubmitResult)
    }

    func submit(sourceText: String, replacingFailedTaskID: UUID? = nil) -> RecipeGenerationSubmitResult {
        let record: ActiveRecipeJobRecord
        switch prepareRecord(sourceText: sourceText, replacingFailedTaskID: replacingFailedTaskID) {
        case .ready(let prepared): record = prepared
        case .rejected(let error): return error
        }
        guard replace(record) else { return .saveFailed }
        if record.status == .submitting { startSubmit(record) }
        return .submitted
    }

    func submitInPlace(sourceText: String, replacingFailedTaskID: UUID? = nil) async -> RecipeGenerationSubmitResult {
        let record: ActiveRecipeJobRecord
        switch prepareRecord(sourceText: sourceText, replacingFailedTaskID: replacingFailedTaskID) {
        case .ready(let prepared): record = prepared
        case .rejected(let error): return error
        }
        guard record.status == .submitting else {
            guard replace(record) else { return .saveFailed }
            return .submitted
        }
        do {
            let job = try await submitJob(record)
            guard canWork else { return .saveFailed }
            guard apply(job, to: record) else { return .saveFailed }
            if job.status != .failed {
                if isPollingAsleep { pollingTask?.cancel() }
                startPollingIfNeeded()
            }
            return .submitted
        } catch {
            guard canWork, !Task.isCancelled else { return .saveFailed }
            switch error as? BackendAPIError {
            case let backend? where backend.invalidatesSession:
                await invalidateSession()
                return .billingBlocked
            case .billing:
                return .billingBlocked
            default:
                handleSubmitError(error, for: record)
                return .submitted
            }
        }
    }

    private func prepareRecord(
        sourceText: String, replacingFailedTaskID: UUID?
    ) -> PreparedRecord {
        guard canWork, case let .valid(source) = RecipeSourceValidation.validate(sourceText) else {
            return .rejected(.invalidInput)
        }
        guard loadOnce() else { return .rejected(.saveFailed) }
        let previous = records.first { $0.localID == replacingFailedTaskID && ($0.status == .failed || $0.status == .rejected) }
        let deduplicationKey = RecipeSourceValidation.normalizedForDeduplication(source)
        let duplicates = records.filter {
            $0.localID != replacingFailedTaskID
                && RecipeSourceValidation.normalizedForDeduplication($0.sourceText) == deduplicationKey
        }
        if previous == nil || previous?.isTriage == true {
            if duplicates.contains(where: { $0.status != .failed }) { return .rejected(.duplicateInActiveQueue) }
            if !duplicates.isEmpty { return .rejected(.duplicateInFailedQueue) }
        }
        let sameSource = previous?.sourceText == source
        let previousServerJob = sameSource && previous?.status == .failed ? previous?.serverJobId : nil
        let reuseKey = sameSource && previous?.status == .failed && previousServerJob == nil
        let now = now()
        let online = isNetworkAvailable()
        var record = ActiveRecipeJobRecord(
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
        record.isTriage = previous?.isTriage ?? true
        return .ready(record)
    }

    func retryTask(id: UUID) {
        guard var record = records.first(where: { $0.localID == id && $0.status == .failed }) else { return }
        if record.requiresTriageRetry, record.serverJobId != nil || record.retryOfJobId != nil {
            if let serverJobId = record.serverJobId {
                record.clientRequestId = UUID()
                record.retryOfJobId = serverJobId
                record.serverJobId = nil
            }
            record.isTriage = false
            record.errorCode = nil
            record.errorMessage = nil
            record.status = isNetworkAvailable() ? .submitting : .failed
            record.failureKind = record.status == .failed ? .submitOffline : nil
            record.startedAt = now()
            record.updatedAt = now()
            if replace(record), record.status == .submitting { startSubmit(record) }
            return
        }
        if record.requiresTriageRetry {
            record.isTriage = true
            record.requiresTriageRetry = false
            record.clientRequestId = UUID()
            record.serverJobId = nil
            record.retryOfJobId = nil
            record.triageResult = nil
            record.confirmation = nil
            record.failureKind = nil
            record.errorCode = nil
            record.errorMessage = nil
            record.status = isNetworkAvailable() ? .submitting : .failed
            record.failureKind = isNetworkAvailable() ? nil : .submitOffline
            record.startedAt = now()
            record.updatedAt = now()
            if replace(record), record.status == .submitting { startSubmit(record) }
            return
        }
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
        var item = ActiveRecipeGenerationItem(id: record.localID, plateSeedID: record.plateSeedID, stage: record.status,
              startedAt: record.startedAt, processingStartedAt: record.processingStartedAt,
              attemptCount: record.attemptCount, resolvedName: record.displayTitle, progressStage: record.progressStage)
        item.inkStartedAt = record.inkStartedAt
        item.colorStartedAt = record.colorStartedAt
        return item
    }

    private func startSubmit(_ record: ActiveRecipeJobRecord) {
        submitTasks[record.localID] = Task { [weak self] in
            await self?.performSubmit(record)
        }
    }

    private func submitJob(_ record: ActiveRecipeJobRecord) async throws -> BackendJobSummary {
        let request = CreateRecipeGenerateJobRequest(
            sourceText: record.requiresTriageRetry && record.retryOfJobId != nil ? nil : record.sourceText,
            clientRequestId: record.clientRequestId,
            retryOfJobId: record.retryOfJobId,
            plateSeedId: record.plateSeedID
        )
        return try await (record.isTriage
            ? api.submitRecipeTriage(request, deadline: .now + .seconds(15))
            : api.submitRecipeGenerate(request, deadline: .now + .seconds(15)))
    }

    private func performSubmit(_ record: ActiveRecipeJobRecord) async {
        guard canWork, !Task.isCancelled else { return }
        defer { submitTasks[record.localID] = nil }
        do {
            let job = try await submitJob(record)
            guard canWork, !Task.isCancelled else { return }
            apply(job, to: record)
            if job.status != .failed {
                if isPollingAsleep { pollingTask?.cancel() }
                startPollingIfNeeded()
            }
        } catch {
            guard canWork, !Task.isCancelled else { return }
            if let backend = error as? BackendAPIError, backend.invalidatesSession {
                await invalidateSession()
                return
            }
            handleSubmitError(error, for: record)
        }
    }

    private func handleSubmitError(_ error: Error, for record: ActiveRecipeJobRecord) {
        switch error as? BackendAPIError {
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
        case .tooManyActiveJobs(let message), .triageTooManyActiveJobs(let message, _):
            fail(record, kind: .submitFailed, code: "TOO_MANY_ACTIVE_JOBS", message: message)
        case .billing(let issue):
            fail(record, kind: .submitFailed, code: issue.code, message: MembershipPrompt(issue: issue, snapshot: nil, usage: nil)?.message)
        default:
            fail(record, kind: .submitFailed)
        }
    }

    @discardableResult
    private func fail(
        _ record: ActiveRecipeJobRecord, kind: ActiveRecipeJobFailureKind, code: String? = nil, message: String? = nil
    ) -> Bool {
        var failed = record
        failed.status = .failed
        failed.failureKind = kind
        failed.errorCode = code
        failed.errorMessage = message
        failed.updatedAt = now()
        return replace(failed)
    }

    @discardableResult
    private func apply(_ job: BackendJobSummary, to record: ActiveRecipeJobRecord) -> Bool {
        var updated = record
        updated.serverJobId = job.id
        updated.isTriage = job.type == "recipe_triage"
        updated.updatedAt = job.updatedAt
        updated.attemptCount = max(1, job.attemptCount)
        if let title = job.displayTitle { updated.displayTitle = title }
        if updated.attemptCount != record.attemptCount || job.id != record.serverJobId {
            updated.inkStartedAt = nil
            updated.colorStartedAt = nil
            updated.processingStartedAt = nil
        }
        updated.progressStage = job.progressStage
        if !updated.isTriage {
            switch job.progressStage {
            case "thinking":
                updated.inkStartedAt = updated.inkStartedAt ?? now()
            case "awaiting_output":
                updated.inkStartedAt = nil
                updated.colorStartedAt = nil
            case "generating", "structuring_prep", "structuring_steps", "extracting_ingredients", "polishing", "saving":
                updated.colorStartedAt = updated.colorStartedAt ?? now()
            default: break
            }
        }
        switch job.status {
        case .failed:
            return fail(updated, kind: .serverFailed, code: job.errorCode, message: job.errorMessage)
        case .queued:
            updated.status = .queued
            return updated != record ? replace(updated) : true
        case .processing, .succeeded:
            updated.status = .processing
            updated.processingStartedAt = updated.processingStartedAt ?? job.startedAt ?? now()
            return updated != record ? replace(updated) : true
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
            if detail.job.status == .succeeded, record.isTriage {
                guard case let .recipeTriage(result) = detail.result else { throw BackendAPIError.invalidResponse }
                var updated = record
                updated.triageResult = result
                switch result.outcome {
                case "auto_dispatched":
                    guard let childID = result.autoDispatchedJobId else { throw BackendAPIError.invalidResponse }
                    updated.displayTitle = result.candidates.first?.title
                    updated.inkStartedAt = nil
                    updated.colorStartedAt = nil
                    updated.progressStage = nil
                    updated.serverJobId = childID
                    updated.isTriage = false
                    updated.status = .queued
                    updated.startedAt = now()
                    updated.processingStartedAt = nil
                case "needs_selection": updated.status = .awaitingSelection
                case "rejected": updated.status = .rejected
                default: throw BackendAPIError.invalidResponse
                }
                _ = replace(updated)
            } else if detail.job.status == .succeeded {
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
