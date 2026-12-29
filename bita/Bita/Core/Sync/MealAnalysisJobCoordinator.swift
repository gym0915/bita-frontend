/**
 * [INPUT]: 使用账号任务文件、食记仓储、媒体上传、同步协调器、共用摆盘映射与食记任务 API及 AppLogger。
 * [OUTPUT]: 同步手动分量编辑，冲突时拉取最新食记。提交食记营养、摆盘与分量修改任务，恢复已受理的轮询，并回写食谱摆盘坐标。
 * [POS]: 原图只用于营养分析。摆盘临时绑定识别前景。计费拒绝保留食记同步。保留可恢复的服务端任务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
final class MealAnalysisJobCoordinator {
    var onPlatingInputReleased: ((UUID) -> Void)?
    var recipeForegroundMetadata: ((String, UUID) async throws -> MealSyncImage)?
    var deleteRecipeForeground: ((UUID) async throws -> Void)?
    private let api: any MealJobAPIProviding
    private let jobs: any ActiveMealJobStoring
    private let store: SwiftDataMealPhotoStore
    private let recipes: any RecipeRepository
    private let saveRecipeEdit: (Recipe, Recipe) throws -> Void
    private let prepareMeal: (UUID) async throws -> MealSyncPayloadDTO
    private let prepareRecipe: (UUID, String) async throws -> UUID
    private let pull: () async throws -> Void
    private let online: () -> Bool
    private let sessionActive: () -> Bool
    private let onSessionInvalidated: () async -> Void
    private let sleep: @Sendable (Duration) async throws -> Void

    var onMealUpdated: ((UUID) -> Void)?
    private var records: [ActiveMealJobRecord] = []
    private var preparingMeals: [UUID: Task<Void, Never>] = [:]
    private var tasks: [UUID: (requestID: UUID, task: Task<Void, Never>)] = [:]
    private var manualEdits: Set<UUID> = []
    private var restored = false
    private var closed = false

    init(api: any MealJobAPIProviding, jobs: any ActiveMealJobStoring,
         store: SwiftDataMealPhotoStore, recipes: any RecipeRepository,
         prepareMeal: @escaping (UUID) async throws -> MealSyncPayloadDTO,
         prepareRecipe: @escaping (UUID, String) async throws -> UUID,
         pull: @escaping () async throws -> Void,
         saveRecipeEdit: ((Recipe, Recipe) throws -> Void)? = nil,
         online: @escaping () -> Bool,
         sessionActive: @escaping () -> Bool = { true },
         onSessionInvalidated: @escaping () async -> Void = {},
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.api = api
        self.jobs = jobs
        self.store = store
        self.recipes = recipes
        self.saveRecipeEdit = saveRecipeEdit ?? { _, updated in try recipes.save(updated) }
        self.prepareMeal = prepareMeal
        self.prepareRecipe = prepareRecipe
        self.pull = pull
        self.online = online
        self.sessionActive = sessionActive
        self.onSessionInvalidated = onSessionInvalidated
        self.sleep = sleep
    }

    func restoreOnLaunch() {
        guard !closed else { return }
        if !restored {
            do {
                records = try jobs.loadAll()
                for record in records where record.status != .failed && record.serverJobId == nil {
                    try update(record.localID) { $0.status = .failed; $0.errorCode = "interrupted" }
                }
                for record in records where record.jobType == .mealEdit && record.status != .failed {
                    try bindEdit(record)
                }
                try store.recoverInterruptedTasks(
                    keepingActiveMealIDs: activeNutritionMeals, keepingActiveEditIDs: activeEditIDs
                )
                restored = true
            } catch {
                AppLogger.error(.mealArchive, "mealJobs.restoreFailed error=\(AppLogger.describe(error))")
                return
            }
        }
        guard online() else { return }
        for record in records where record.status != .failed && record.serverJobId != nil {
            launch(record.localID) { [self] in try await poll(record.localID) }
        }
    }

    var activeNutritionMeals: Set<UUID> {
        Set(records.filter { $0.targetType == .meal && $0.jobType.producesInitialNutrition &&
            $0.serverJobId != nil && $0.status != .failed }.map(\.targetID))
    }

    var activeEditIDs: Set<UUID> {
        Set(records.filter {
            $0.jobType == .mealEdit && $0.serverJobId != nil && $0.status != .failed
        }.map(\.localID))
    }

    func isAwaitingEditAcknowledgement(_ localID: UUID) -> Bool {
        guard let record = recordFor(localID) else { return false }
        return record.jobType == .mealEdit && record.status == .submitting && record.serverJobId == nil
    }

    func submitManualEdit(mealID: UUID, request: MealManualEditRequest) async throws {
        try checkActive()
        guard online() else { throw BackendAPIError.networkUnavailable }
        guard !records.contains(where: {
            $0.jobType == .mealEdit && $0.targetID == mealID && $0.status != .failed
        }), manualEdits.insert(mealID).inserted else { throw BackendAPIError.mealEditInProgress }
        defer { manualEdits.remove(mealID) }

        do {
            do {
                let response = try await api.submitManualEdit(mealID: mealID, request: request,
                                                              deadline: .now + .seconds(20))
                try checkActive()
                guard response.mealId == mealID else { throw BackendAPIError.invalidResponse }
                try store.applyManualEditAnalysis(response, baseSnapshotID: request.baseSnapshotId)
            } catch BackendAPIError.mealSnapshotConflict {
                try checkActive()
                try await pull()
                try checkActive()
                guard let refreshed = try store.record(for: mealID) else { throw BackendAPIError.mealNotFound }
                guard refreshed.currentSnapshotID != request.baseSnapshotId else { throw BackendAPIError.timeout }
                throw BackendAPIError.mealSnapshotConflict
            }
        } catch let error as BackendAPIError where error.invalidatesSession {
            if !Task.isCancelled { await invalidateSession() }
            throw error
        }
    }

    func startEdit(mealID: UUID, request: MealEditRequest) {
        guard !closed, sessionActive() else { return }
        let previous = recordFor(request.editID)
        let retryID = previous?.serverJobFailed == true ? previous?.serverJobId : previous?.retryOfJobId
        let record = ActiveMealJobRecord(localID: request.editID, jobType: .mealEdit, targetType: .meal,
            targetID: mealID, clientRequestId: request.requestID, retryOfJobId: retryID, status: .submitting)
        do {
            try persist(records.filter { $0.localID != record.localID } + [record])
        } catch {
            log(error)
            failEdit(record, code: "storageUnavailable")
            return
        }
        guard online() else { fail(record.localID, code: "networkUnavailable"); return }
        launch(record.localID) { [self] in
            do {
                try checkActive()
                traceEdit(record, "submit.begin")
                let submission = try await api.submitMealEdit(.init(
                    mealId: mealID, baseSnapshotId: request.base.id, message: request.text, followUp: nil,
                    clientRequestId: record.clientRequestId, retryOfJobId: record.retryOfJobId
                ), deadline: .now + .seconds(20))
                try await accept(submission.job, localID: record.localID, serverEditID: submission.editId)
            } catch BackendAPIError.mealSnapshotConflict {
                try await refreshEditConflict(record.localID)
            }
        }
    }

    private func refreshEditConflict(_ id: UUID, serverJobFailed: Bool = false) async throws {
        do {
            try await pull()
        } catch let error as BackendAPIError where error.invalidatesSession {
            throw error
        } catch {
            log(error)
        }
        try checkActive()
        fail(id, code: "MEAL_SNAPSHOT_CONFLICT", serverJobFailed: serverJobFailed)
    }

    func networkChanged() {
        if online() {
            restoreOnLaunch()
        } else {
            for task in preparingMeals.values { task.cancel() }
            let unaccepted = records.filter { $0.serverJobId == nil && $0.status != .failed }
            for record in unaccepted {
                tasks.removeValue(forKey: record.localID)?.task.cancel()
                fail(record.localID, code: "networkUnavailable")
            }
        }
    }

    func startMeal(_ id: UUID, retry: Bool = false) {
        startMeal(id, retry: retry, platingOnly: false)
    }

    func startReplacementPlating(_ id: UUID) {
        cancel(targetID: id, targetType: .meal, jobType: .platingRecognition)
        startMeal(id, retry: false, platingOnly: true)
    }

    private func startMeal(_ id: UUID, retry: Bool, platingOnly: Bool) {
        restoreOnLaunch()
        guard !closed, sessionActive(), preparingMeals[id] == nil,
              let meal = try? store.record(for: id) else { return }
        let nutritionType: MealJobType = meal.sourceKind == "recipe" ? .recipeNutrition : .mealImageAnalysis
        let requestsNutrition = !platingOnly && (meal.currentSnapshotID == nil ||
            (nutritionType == .mealImageAnalysis && meal.edible == false))
        if requestsNutrition && records.contains(where: {
            $0.targetType == .meal && $0.targetID == id && $0.jobType == nutritionType && $0.status != .failed
        }) { return }
        if requestsNutrition && !online() {
            setMealStatus(id, status: "failed", blockSync: true)
            return
        }
        guard online() else { return }
        let plating = try? store.platingRecord(for: id)
        let requestsPlating = meal.recognitionInputRole != "original"
            && plating?.disabled != true && plating?.recognition == nil
            && meal.images.contains { ["plating_foreground", "foreground"].contains(ServerMealMapper.serverRole($0.role)) }
            && !records.contains { $0.targetType == .meal && $0.targetID == id &&
                $0.jobType == .platingRecognition && $0.status != .failed }
        var types: [MealJobType] = requestsNutrition ? [nutritionType] : []
        if requestsPlating { types.append(.platingRecognition) }
        guard !types.isEmpty else { return }
        if requestsNutrition { setMealStatus(id, status: "analyzing", blockSync: true) }

        let created = types.map { type in
            newJob(type, targetType: .meal, targetID: id, retry: retry)
        }
        do {
            try persist(records.filter { previous in
                !created.contains { $0.targetType == previous.targetType && $0.targetID == previous.targetID &&
                    $0.jobType == previous.jobType }
            } + created)
        } catch {
            if requestsNutrition { setMealStatus(id, status: "failed", blockSync: true) }
            log(error)
            return
        }
        preparingMeals[id] = Task { [self] in
            defer { preparingMeals[id] = nil }
            do {
                let payload = try await prepareMeal(id)
                try checkActive()
                guard online() else { throw BackendAPIError.networkUnavailable }
                for record in created {
                    launch(record.localID) { [self] in try await submitMeal(record.localID, payload: payload) }
                }
            } catch {
                if closed { return }
                for record in created { logFailure(error, record: record) }
                if (error as? BackendAPIError)?.invalidatesSession == true {
                    await invalidateSession()
                } else {
                    for record in created { fail(record.localID, code: errorCode(error)) }
                }
            }
        }
    }

    func startRecipePlating(id: UUID, foregroundFileName: String, language: String) {
        restoreOnLaunch()
        guard !closed, sessionActive(), online() else { return }
        cancel(targetID: id, targetType: .recipe)
        var record = newJob(.platingRecognition, targetType: .recipe, targetID: id, retry: false)
        record.foregroundFileName = foregroundFileName
        do { try persist(records + [record]) }
        catch { log(error); return }
        let localID = record.localID
        launch(localID) { [self] in
            let asset = try await prepareRecipe(id, foregroundFileName)
            try checkActive()
            guard online() else { throw BackendAPIError.networkUnavailable }
            guard let recipe = try recipes.recipe(id: id),
                  recipe.foregroundImagePath == foregroundFileName ||
                    recipe.syncedImages.contains(where: { $0.assetId == asset && $0.role == "foreground" }) else {
                try remove(localID)
                return
            }
            try update(localID) { $0.foregroundAssetId = asset; $0.status = .submitting }
            if let metadata = try await recipeForegroundMetadata?(foregroundFileName, asset) {
                guard let current = try recipes.recipe(id: id), current.foregroundImagePath == foregroundFileName else {
                    try remove(localID)
                    return
                }
                var updated = current
                updated.foregroundRole = .foreground
                updated.syncedImages.removeAll { $0.role == "foreground" || $0.role == "plating_foreground" }
                updated.syncedImages.append(metadata)
                try saveRecipeEdit(current, updated)
                try await pull()
                try checkActive()
            }
            guard let job = recordFor(localID) else { return }
            let summary = try await api.submitPlatingRecognition(.init(targetType: .recipe, targetId: id,
                imageAssetId: asset, foregroundRole: "foreground", language: language,
                clientRequestId: job.clientRequestId, retryOfJobId: nil), deadline: .now + .seconds(20))
            try await accept(summary, localID: localID)
        }
    }

    func cancel(targetID: UUID, targetType: MealJobTargetType, jobType: MealJobType? = nil) {
        if targetType == .meal, jobType == nil { preparingMeals[targetID]?.cancel() }
        for record in records where record.targetID == targetID && record.targetType == targetType &&
            (jobType == nil || record.jobType == jobType) {
            tasks.removeValue(forKey: record.localID)?.task.cancel()
            do { try remove(record.localID) } catch { log(error) }
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        for task in preparingMeals.values { task.cancel() }
        for entry in tasks.values { entry.task.cancel() }
        if !restored {
            do { records = try jobs.loadAll() } catch { log(error) }
        }
        for record in records where record.status == .submitting && record.serverJobId == nil {
            do { try update(record.localID) { $0.status = .failed; $0.errorCode = "sessionInvalidated" } }
            catch { log(error) }
        }
        onMealUpdated = nil
    }

    private func newJob(_ type: MealJobType, targetType: MealJobTargetType, targetID: UUID,
                        retry: Bool) -> ActiveMealJobRecord {
        let previous = records.first { $0.targetID == targetID && $0.targetType == targetType &&
            $0.jobType == type && $0.status == .failed }
        return ActiveMealJobRecord(jobType: type, targetType: targetType, targetID: targetID,
            retryOfJobId: retry ? (previous?.serverJobFailed == true ? previous?.serverJobId : previous?.retryOfJobId) : nil)
    }

    private func submitMeal(_ id: UUID, payload: MealSyncPayloadDTO) async throws {
        guard let record = recordFor(id), record.status != .failed else { return }
        let mealID = record.targetID
        let trace = "mealId=\(mealID) jobType=\(record.jobType.rawValue) localJobId=\(id)"
        let result: BackendJobSummary
        AppLogger.info(.mealJob, "step=submit.start \(trace)")
        do {
            try checkActive()
            guard online() else { throw BackendAPIError.networkUnavailable }
            try update(id) { $0.status = .submitting }
            let deadline = ContinuousClock.now + .seconds(20)
            switch record.jobType {
            case .mealImageAnalysis:
                let meal = try store.record(for: mealID)
                let replacing = meal?.edible == false
                let role = replacing && payload.recognitionInputRole != "original" ? "plating_foreground" : payload.recognitionInputRole
                guard let asset = payload.images.first(where: { $0.role == role })?.assetId else {
                    throw BackendAPIError.invalidResponse
                }
                result = try await api.submitMealImageAnalysis(.init(mealId: mealID, imageAssetId: asset,
                    clientRequestId: record.clientRequestId, retryOfJobId: record.retryOfJobId,
                    replaceSnapshotId: replacing ? meal?.currentSnapshotID : nil), deadline: deadline)
            case .recipeNutrition:
                guard let input = payload.initialInput else { throw BackendAPIError.invalidResponse }
                result = try await api.submitRecipeNutrition(.init(mealId: mealID, mealSnapshot: input,
                    clientRequestId: record.clientRequestId, retryOfJobId: record.retryOfJobId), deadline: deadline)
            case .platingRecognition:
                let binding = ["plating_foreground", "foreground"].lazy.compactMap { role in
                    payload.images.first { $0.role == role }
                }.first
                guard let binding, payload.recognitionInputRole != "original", payload.plating?.disabled != true else { try remove(id); return }
                try update(id) { $0.foregroundAssetId = binding.assetId }
                result = try await api.submitPlatingRecognition(.init(targetType: .meal, targetId: mealID,
                    imageAssetId: binding.assetId, foregroundRole: binding.role, clientRequestId: record.clientRequestId,
                    retryOfJobId: record.retryOfJobId), deadline: deadline)
            case .mealEdit:
                throw BackendAPIError.invalidResponse
            }
        } catch BackendAPIError.mealAlreadyAnalyzed where record.jobType.producesInitialNutrition {
            AppLogger.notice(.mealJob, "step=submit.alreadyAnalyzed \(trace)")
            try store.setServerAnalysisState("analyzing", blocksSync: false, for: mealID)
            try await pullMealResult(record, snapshotID: nil)
            try remove(id)
            return
        } catch {
            AppLogger.error(.mealJob, "step=submit.failed \(trace) \(AppLogger.diagnosticFields(error))")
            throw error
        }
        AppLogger.info(.mealJob, "step=submit.success \(trace) jobId=\(result.id)")
        try await accept(result, localID: id)
    }

    private func accept(_ summary: BackendJobSummary, localID: UUID, serverEditID: UUID? = nil) async throws {
        try checkActive()
        guard let record = recordFor(localID), record.status != .failed else { return }
        try update(localID) {
            $0.serverJobId = summary.id
            $0.serverEditId = serverEditID
            $0.status = summary.status == .queued ? .queued : .processing
        }
        if let accepted = recordFor(localID), accepted.jobType == .mealEdit {
            traceEdit(accepted, "submit.accepted status=\(summary.status.rawValue)")
            try bindEdit(accepted)
            onMealUpdated?(record.targetID)
        }
        if record.targetType == .meal, record.jobType.producesInitialNutrition {
            try store.setServerAnalysisState("analyzing", blocksSync: false, for: record.targetID)
        }
        try await poll(localID)
    }

    private func bindEdit(_ record: ActiveMealJobRecord) throws {
        guard let editID = record.serverEditId, let jobID = record.serverJobId else { return }
        try store.bindServerEdit(mealID: record.targetID, editID: record.localID,
                                 requestID: record.clientRequestId, serverEditID: editID, serverJobID: jobID)
    }

    private func poll(_ id: UUID) async throws {
        let delays: [Duration] = [.seconds(2), .seconds(3), .seconds(5)]
        var delayIndex = 0
        while let record = recordFor(id), record.status != .failed, let serverID = record.serverJobId {
            try checkActive()
            guard online() else {
                traceEdit(record, "poll.paused offline=true")
                return
            }
            do {
                traceEdit(record, "poll.begin")
                let detail = try await api.fetchJobDetail(id: serverID, deadline: .now + .seconds(20))
                try checkActive()
                traceEdit(record, "poll.result status=\(detail.job.status.rawValue) code=\(detail.job.errorCode ?? "-")")
                switch detail.job.status {
                case .queued, .processing:
                    let status: ActiveMealJobStatus = detail.job.status == .queued ? .queued : .processing
                    if record.status != status { try update(id) { $0.status = status } }
                case .succeeded:
                    try await apply(detail, record: record)
                    try remove(id)
                    return
                case .failed:
                    if detail.job.errorCode == "MEAL_ALREADY_ANALYZED", record.jobType.producesInitialNutrition {
                        try await pullMealResult(record, snapshotID: nil)
                        try remove(id)
                        return
                    }
                    if record.jobType == .mealEdit, detail.job.errorCode == "MEAL_SNAPSHOT_CONFLICT" {
                        try await refreshEditConflict(id, serverJobFailed: true)
                        return
                    }
                    fail(id, code: detail.job.errorCode ?? "failed", message: detail.job.errorMessage, serverJobFailed: true)
                    return
                }
            } catch BackendAPIError.jobNotFound {
                logFailure(BackendAPIError.jobNotFound, record: record)
                try remove(id)
                return
            } catch let error as BackendAPIError where record.jobType != .mealEdit && isTransient(error) {
                logFailure(error, record: record)
                if !online() { return }
            }
            try await sleep(delays[delayIndex])
            delayIndex = min(delayIndex + 1, delays.count - 1)
        }
    }

    private func apply(_ detail: BackendJobDetailResponse, record: ActiveMealJobRecord) async throws {
        if record.targetType == .recipe {
            guard case .platingRecognition(let result) = detail.result,
                  result.targetType == .recipe, result.targetId == record.targetID,
                  result.imageAssetId == record.foregroundAssetId else { throw BackendAPIError.invalidResponse }
            let keepsForeground = try saveRecipePlating(result.recognition, record: record)
            guard !keepsForeground else { return }
            do {
                try await pull()
                try await deleteRecipeForeground?(result.imageAssetId)
            } catch BackendAPIError.mediaInUse {
                // 相同哈希的其他活跃任务仍在使用此资产。
            } catch BackendAPIError.mediaNotFound {
                // 服务端已回收该资产。
            }
            return
        }
        if record.jobType == .platingRecognition {
            try await pull()
            try checkActive()
            guard let meal = try store.record(for: record.targetID),
                  meal.images.contains(where: { $0.mediaAssetID == record.foregroundAssetId }) else { return }
            let plating = try store.platingRecord(for: record.targetID)
            guard plating?.recognition != nil || plating?.disabled == true else { throw BackendAPIError.timeout }
            if plating?.recognition?.isPlatable == false { onPlatingInputReleased?(record.targetID) }
            onMealUpdated?(record.targetID)
            return
        }
        if record.jobType == .mealEdit {
            guard case .mealEdit(let result) = detail.result,
                  result.mealId == record.targetID, result.editId == record.serverEditId,
                  (result.editStatus == "succeeded" && result.resultSnapshotId != nil) ||
                  (result.editStatus == "unchanged" && result.resultSnapshotId == nil) else {
                throw BackendAPIError.invalidResponse
            }
            for attempt in 0..<3 {
                traceEdit(record, "sync.begin attempt=\(attempt + 1) snapshot=\(result.resultSnapshotId?.uuidString ?? "-")")
                try await pull()
                try checkActive()
                let found = try store.hasSyncedEdit(mealID: record.targetID, serverEditID: result.editId,
                                                    snapshotID: result.resultSnapshotId)
                traceEdit(record, "sync.checked attempt=\(attempt + 1) localResult=\(found)")
                if found {
                    traceEdit(record, "refresh.notify callback=\(onMealUpdated != nil)")
                    onMealUpdated?(record.targetID)
                    return
                }
                if attempt < 2 { try await sleep(.seconds(2)) }
            }
            throw BackendAPIError.timeout
        }
        let snapshotID: UUID?
        switch detail.result {
        case .mealImageAnalysis(let result) where result.mealId == record.targetID: snapshotID = result.snapshotId
        case .recipeNutrition(let result) where result.mealId == record.targetID: snapshotID = result.snapshotId
        default: throw BackendAPIError.invalidResponse
        }
        try await pullMealResult(record, snapshotID: snapshotID)
    }

    private func pullMealResult(_ record: ActiveMealJobRecord, snapshotID: UUID?) async throws {
        for attempt in 0..<3 {
            try await pull()
            try checkActive()
            guard let meal = try store.record(for: record.targetID) else { return }
            if (meal.edible == false && snapshotID == nil) || (meal.currentSnapshotID != nil &&
                (snapshotID == nil || meal.nutritionAnalyses.contains { $0.id == snapshotID })) {
                try store.setServerAnalysisState("succeeded", blocksSync: false, for: record.targetID)
                if try store.platingRecord(for: record.targetID)?.recognition?.isPlatable == false {
                    onPlatingInputReleased?(record.targetID)
                }
                onMealUpdated?(record.targetID)
                return
            }
            if attempt < 2 { try await sleep(.seconds(2)) }
        }
        throw BackendAPIError.timeout
    }

    private func saveRecipePlating(_ value: MealSyncRecognition, record: ActiveMealJobRecord) throws -> Bool {
        let id = record.targetID
        guard let previous = try recipes.recipe(id: id), let path = record.foregroundFileName,
              previous.foregroundImagePath == path || previous.syncedImages.contains(where: {
                  $0.assetId == record.foregroundAssetId && $0.role == "foreground"
              }) else { return false }
        let analysis = PlatingStateMapper.recipeAnalysis(value)
        if value.isPlatable && analysis.imageWidth == 0 {
            throw BackendAPIError.invalidResponse
        }
        let keepsForeground = value.isPlatable && (previous.vesselID == nil || previous.foodImagePath == nil)
        var updated = previous
        updated.platableAnalysis = analysis
        if !keepsForeground {
            updated.foregroundRole = nil
            updated.syncedImages.removeAll { $0.role == "foreground" || $0.role == "plating_foreground" }
        }
        try saveRecipeEdit(previous, updated)
        NotificationCenter.default.post(name: .recipePlatableAnalysisSaved, object: nil, userInfo: ["recipeID": id])
        return keepsForeground
    }

    private func launch(_ id: UUID, operation: @escaping () async throws -> Void) {
        guard tasks[id] == nil, let record = recordFor(id), record.status != .failed else { return }
        let requestID = record.clientRequestId
        let task = Task { [self] in
            defer {
                if tasks[id]?.requestID == requestID { tasks[id] = nil }
            }
            do { try await operation() }
            catch let error as BackendAPIError where error.invalidatesSession {
                logFailure(error, record: recordFor(id) ?? record)
                traceEdit(recordFor(id) ?? record, "task.sessionInvalidated code=\(errorCode(error))")
                if !Task.isCancelled { await invalidateSession() }
            } catch {
                logFailure(error, record: recordFor(id) ?? record)
                traceEdit(recordFor(id) ?? record, "task.error code=\(errorCode(error)) cancelled=\(Task.isCancelled)")
                if !closed && !Task.isCancelled {
                    if case BackendAPIError.billing(let issue) = error {
                        fail(id, code: issue.code, blockSync: false)
                    } else {
                        fail(id, code: errorCode(error))
                    }
                }
            }
        }
        tasks[id] = (requestID, task)
    }

    private func invalidateSession() async {
        guard !closed else { return }
        close()
        await onSessionInvalidated()
    }

    private func fail(_ id: UUID, code: String, message: String? = nil, serverJobFailed: Bool = false, blockSync: Bool = true) {
        guard let record = recordFor(id), record.status != .failed else { return }
        if record.targetType == .meal && record.jobType.producesInitialNutrition {
            setMealStatus(record.targetID, status: "failed", blockSync: blockSync)
        }
        do {
            try update(id) {
                $0.status = .failed
                $0.errorCode = code
                $0.errorMessage = message
                $0.serverJobFailed = serverJobFailed
            }
        } catch { log(error) }
        if record.jobType == .mealEdit { failEdit(record, code: code) }
    }

    private func traceEdit(_ record: ActiveMealJobRecord, _ stage: @autoclosure () -> String) {
#if DEBUG
        guard record.jobType == .mealEdit else { return }
        AppLogger.mealEditTrace("\(stage()) meal=\(record.targetID) request=\(record.clientRequestId) localEdit=\(record.localID) job=\(record.serverJobId?.uuidString ?? "-") serverEdit=\(record.serverEditId?.uuidString ?? "-")")
#endif
    }

    private func failEdit(_ record: ActiveMealJobRecord, code: String) {
        traceEdit(record, "edit.failed code=\(code)")
        let message: String?
        switch code {
        case "MEAL_SNAPSHOT_CONFLICT": message = String(localized: "mealEdit.error.mealUpdated")
        case "MEAL_EDIT_IN_PROGRESS", "mealEditInProgress": message = String(localized: "mealEdit.error.inProgress")
        case "MEAL_NO_NUTRITION_SNAPSHOT", "mealNoNutritionSnapshot": message = String(localized: "mealEdit.error.noSnapshot")
        case "networkUnavailable": message = String(localized: "mealEdit.error.offline")
        default: message = nil
        }
        do {
            _ = try store.failServerEdit(mealID: record.targetID, editID: record.localID,
                requestID: record.clientRequestId, errorCode: code, failureMessage: message)
            onMealUpdated?(record.targetID)
        } catch { log(error) }
    }

    private func setMealStatus(_ id: UUID, status: String, blockSync: Bool) {
        do {
            try store.setServerAnalysisState(status, blocksSync: blockSync, for: id)
            onMealUpdated?(id)
        } catch { log(error) }
    }

    private func checkActive() throws {
        try Task.checkCancellation()
        guard !closed, sessionActive() else { throw CancellationError() }
    }

    private func isTransient(_ error: BackendAPIError) -> Bool {
        switch error {
        case .networkUnavailable, .timeout, .serverError: true
        default: false
        }
    }

    private func logFailure(_ error: Error, record: ActiveMealJobRecord) {
        guard record.jobType != .mealEdit else { return }
        AppLogger.error(.mealJob, "\(record.jobType.rawValue).failed itemId=\(record.localID) " +
            "state=\(record.status.rawValue) \(AppLogger.diagnosticFields(error))")
    }

    private func errorCode(_ error: Error) -> String { String(describing: error) }

    private func log(_ error: Error) {
        AppLogger.error(.mealArchive, "mealJobs.saveFailed error=\(AppLogger.describe(error))")
    }

    private func recordFor(_ id: UUID) -> ActiveMealJobRecord? { records.first { $0.localID == id } }

    private func update(_ id: UUID, change: (inout ActiveMealJobRecord) -> Void) throws {
        guard let index = records.firstIndex(where: { $0.localID == id }) else { return }
        var updated = records
        change(&updated[index])
        updated[index].updatedAt = .now
        try persist(updated)
    }

    private func remove(_ id: UUID) throws {
        try persist(records.filter { $0.localID != id })
    }

    private func persist(_ updated: [ActiveMealJobRecord]) throws {
        try jobs.saveAll(updated)
        records = updated
    }
}
