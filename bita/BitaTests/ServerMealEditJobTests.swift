/**
 * [INPUT]: 使用真实食记仓储和同步协调器，以及任务 API 替身。
 * [OUTPUT]: 提供手动编辑测试共用的账号环境。验证语音修改的提交、轮询、增量拉取、无变更提示和失败重试。
 * [POS]: 覆盖本机对话与服务端营养快照的合并边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import Bita

@MainActor
struct ServerMealEditJobTests {
    @Test("提交立即展示用户消息，按阶梯轮询后原地同步营养与饮食均衡")
    func successfulEditUpdatesNutritionAndKeepsOneBubble() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        await vm.load(date: meal.date)
        #expect(vm.dailyBalance.coveredGroups.map(\.group) == [.grainsTubers, .eggs])

        #expect(vm.submitMealEdit(id: meal.id, text: "我没吃鸡蛋"))
        let placeholder = try #require(vm.editChats[meal.id]?.first)
        #expect(placeholder.userText == "我没吃鸡蛋")
        #expect(placeholder.status == .processing)
        #expect(try fixture.store.currentRevision(for: meal.id)?.id == meal.snapshot.id)

        try await eventually { await fixture.backend.delays.count >= 3 }
        #expect(await Array(fixture.backend.delays.prefix(3)) == [.seconds(2), .seconds(3), .seconds(5)])
        let accepted = try #require(try fixture.jobs.loadAll().first)
        let editID = try #require(accepted.serverEditId)
        let serverJobID = try #require(accepted.serverJobId)
        let running = try #require(try fixture.store.record(for: meal.id)?.edits.first)
        #expect(running.serverEditID == editID)
        #expect(running.serverJobID == serverJobID)

        let revised = try await fixture.backend.completeLatest(with: .success)
        try await eventually { try fixture.jobs.loadAll().isEmpty }
        let chat = try #require(vm.editChats[meal.id])
        #expect(chat.count == 1)
        #expect(chat.first?.id == placeholder.id)
        #expect(chat.first?.status == .completed)
        #expect(chat.first?.nutritionUpdate?.totals.energy == 100)
        #expect(chat.first?.feedback.isEmpty == false)
        #expect(try fixture.store.currentRevision(for: meal.id)?.id == revised)
        #expect(vm.nutritionSnapshots[meal.id]?.foods.last?.eaten == false)
        #expect(vm.dailyBalance.coveredGroups.map(\.group) == [.grainsTubers])
        #expect(await fixture.backend.pushCount == 0)
    }

    @Test("根视图重建后，打开的食记仍能结束失败加载")
    func rebuiltRootKeepsMealEditCallbackOnAccountArchive() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let page = try await fixture.backend.pull(cursor: 0, limit: 100, deadline: .now + .seconds(1))
        let content = try #require(page.changes.first?.mealRecord?.data)
        let session = SessionCoordinator.fixture(signedIn: true)
        let userID = try #require(session.user?.userId)
        let base = AppDependencies.makeLive(authSession: session)
        let dependencies = base.scoped(for: userID, applicationSupport: fixture.root)
        let scope = ActiveAccountScope(userId: userID, dependencies: dependencies)
        defer { scope.close() }
        let store = try #require(dependencies.mealPhotoStore as? SwiftDataMealPhotoStore)
        let jobs = try #require(scope.mealJobs)
        try store.applySyncedMeal(entityId: meal.id, revision: 1, data: content)

        let openArchive = scope.mealArchive
        let edit = try store.beginEdit(mealID: meal.id, text: "我少吃了一点")
        openArchive.refreshMealRevision(id: meal.id)
        #expect(openArchive.editChats[meal.id]?.first?.status == .processing)

        let rebuiltRoot = RootView(dependencies: dependencies, accountScope: scope)
        defer { withExtendedLifetime(rebuiltRoot) {} }
        let markedFailed = try store.failServerEdit(mealID: meal.id, editID: edit.editID,
                                                     requestID: edit.requestID, errorCode: "AI_OUTPUT_INVALID")
        #expect(markedFailed)
        jobs.onMealUpdated?(meal.id)
        #expect(openArchive.editChats[meal.id]?.first?.status == .failed)
        #expect(openArchive.editChats[meal.id]?.first?.canRetry == true)
        #expect(try store.currentRevision(for: meal.id)?.id == meal.snapshot.id)
    }

    @Test("同步先收到终态时，受理回包合并为一条消息")
    func completionSyncedBeforeSubmissionAcknowledgmentMerges() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        await fixture.backend.holdSubmissionResponse(true)
        #expect(vm.submitMealEdit(id: meal.id, text: "我没吃鸡蛋"))
        let placeholderID = try #require(vm.editChats[meal.id]?.first?.id)
        try await eventually { await fixture.backend.requests.count == 1 }
        let revised = try await fixture.backend.completeLatest(with: .success)
        try await fixture.sync.syncNow()
        #expect(try fixture.store.currentRevision(for: meal.id)?.id == revised)

        vm.refreshMealRevision(id: meal.id)
        #expect(vm.editChats[meal.id]?.map(\.id) == [placeholderID])
        #expect(vm.editChats[meal.id]?.first?.status == .processing)

        await fixture.backend.holdSubmissionResponse(false)
        try await eventually {
            try fixture.jobs.loadAll().isEmpty && vm.editChats[meal.id]?.count == 1
        }
        #expect(vm.editChats[meal.id]?.first?.id == placeholderID)
        #expect(vm.editChats[meal.id]?.first?.status == .completed)
        #expect(vm.editChats[meal.id]?.first?.userText == "我没吃鸡蛋")
    }

    @Test("无变更追问保留五项营养，下一轮从最近已完成消息提取上下文")
    func unchangedEditFeedsNextTurn() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        let original = try #require(try fixture.store.currentRevision(for: meal.id))

        #expect(vm.submitMealEdit(id: meal.id, text: "我少吃了饭"))
        try await eventually { await fixture.backend.requests.count == 1 }
        _ = try await fixture.backend.completeLatest(with: .unchanged)
        try await eventually { vm.editChats[meal.id]?.first?.status == .completed }
        #expect(vm.editChats[meal.id]?.first?.outcome == "unchanged")
        #expect(vm.editChats[meal.id]?.first?.unchangedToast == "原数量仍不明确")
        #expect(vm.editChats[meal.id]?.first?.nutritionUpdate == nil)
        let unchanged = try #require(try fixture.store.currentRevision(for: meal.id))
        #expect(unchanged.id == original.id)
        #expect(unchanged.version == original.version)
        #expect(unchanged.createdAt == original.createdAt)
        let persisted = try JSONDecoder().decode(MealNutritionSnapshot.self, from: unchanged.payload)
        #expect(persisted == meal.snapshot.snapshot)
        #expect(vm.nutritionSnapshots[meal.id] == meal.snapshot.snapshot)

        fixture.online = false
        #expect(vm.submitMealEdit(id: meal.id, text: "这条离线"))
        try await eventually { vm.editChats[meal.id]?.last?.status == .failed }
        fixture.online = true
        #expect(vm.submitMealEdit(id: meal.id, text: "半碗"))
        try await eventually { await fixture.backend.requests.count == 2 }
        let request = try #require(await fixture.backend.requests.last)
        #expect(request.baseSnapshotId == meal.snapshot.id)
        #expect(request.followUp == nil)
    }

    @Test("无变更提示优先使用建议，并在建议为空时使用默认文案")
    func unchangedToastUsesFeedbackOrFallback() {
        func item(_ feedback: [MealEditChatItem.Feedback]) -> MealEditChatItem {
            MealEditChatItem(id: UUID(), userText: "", sentAt: .now, repliedAt: .now,
                             feedback: feedback, nutritionUpdate: nil, status: .completed,
                             canRetry: false, failureMessage: nil, outcome: "unchanged")
        }
        #expect(item([.init(text: "  请说明吃了多少  \n", isWarning: true)]).unchangedToast == "请说明吃了多少")
        #expect(item([]).unchangedToast == "未识别到分量调整信息")
        #expect(item([.init(text: " \n", isWarning: true)]).unchangedToast == "未识别到分量调整信息")
    }

    @Test("离线发送保留消息，重连后只在用户重试时提交")
    func offlineMessageRetriesInPlace() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        fixture.online = false

        #expect(vm.submitMealEdit(id: meal.id, text: "我没吃鸡蛋"))
        try await eventually { vm.editChats[meal.id]?.first?.status == .failed }
        let failed = try #require(vm.editChats[meal.id]?.first)
        let firstAttempt = try #require(try fixture.jobs.loadAll().first?.clientRequestId)
        #expect(failed.userText == "我没吃鸡蛋")
        #expect(failed.canRetry)
        #expect(failed.failureMessage == String(localized: "mealEdit.error.offline"))
        #expect(await fixture.backend.requests.isEmpty)
        #expect(try fixture.store.currentRevision(for: meal.id)?.id == meal.snapshot.id)

        fixture.online = true
        fixture.coordinator.networkChanged()
        try await fixture.sync.syncNow()
        #expect(await fixture.backend.requests.isEmpty)
        #expect(await fixture.backend.pushCount == 0)
        #expect(vm.editChats[meal.id]?.first?.status == .failed)
        vm.retryMealEdit(id: meal.id, editID: failed.id)
        try await eventually { await fixture.backend.requests.count == 1 }
        let retry = try #require(await fixture.backend.requests.first)
        #expect(retry.clientRequestId != firstAttempt)
        #expect(retry.retryOfJobId == nil)
        #expect(retry.baseSnapshotId == meal.snapshot.id)
        #expect(retry.message == failed.userText)
        _ = try await fixture.backend.completeLatest(with: .success)
        try await eventually { vm.editChats[meal.id]?.first?.status == .completed }
        #expect(vm.editChats[meal.id]?.count == 1)
    }

    @Test("快照冲突静默拉取，重试使用新快照和新请求 ID")
    func conflictRefreshesSnapshotBeforeRetry() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        let newest = try await fixture.backend.publishLatestSnapshot(for: meal.id)

        #expect(vm.submitMealEdit(id: meal.id, text: "我没吃鸡蛋"))
        try await eventually { vm.editChats[meal.id]?.first?.status == .failed &&
            vm.nutritionSnapshots[meal.id] == newest.snapshot }
        let failed = try #require(vm.editChats[meal.id]?.first)
        #expect(failed.failureMessage == String(localized: "mealEdit.error.mealUpdated"))
        #expect(failed.canRetry)
        #expect(try fixture.store.currentRevision(for: meal.id)?.id == newest.id)

        vm.retryMealEdit(id: meal.id, editID: failed.id)
        try await eventually { await fixture.backend.requests.count == 2 }
        let requests = await fixture.backend.requests
        #expect(requests.map(\.baseSnapshotId) == [meal.snapshot.id, newest.id])
        #expect(requests[0].clientRequestId != requests[1].clientRequestId)
        #expect(requests[1].retryOfJobId == nil)
        _ = try await fixture.backend.completeLatest(with: .unchanged)
        try await eventually { vm.editChats[meal.id]?.first?.status == .completed }
        #expect(vm.editChats[meal.id]?.count == 1)
    }

    @Test("服务端任务失败保留营养，重试引用失败任务")
    func serverFailureUsesRetryJobID() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let vm = fixture.viewModel
        let original = try #require(try fixture.store.currentRevision(for: meal.id))

        #expect(vm.submitMealEdit(id: meal.id, text: "我没吃鸡蛋"))
        try await eventually { await fixture.backend.requests.count == 1 }
        _ = try await fixture.backend.completeLatest(with: .failed)
        try await eventually { vm.editChats[meal.id]?.first?.status == .failed }
        let failed = try #require(vm.editChats[meal.id]?.first)
        let firstAttempt = try #require(try fixture.jobs.loadAll().first)
        #expect(failed.canRetry)
        #expect(try fixture.store.currentRevision(for: meal.id) == original)

        vm.retryMealEdit(id: meal.id, editID: failed.id)
        try await eventually { await fixture.backend.requests.count == 2 }
        let retry = try #require(await fixture.backend.requests.last)
        #expect(retry.retryOfJobId == firstAttempt.serverJobId)
        #expect(retry.clientRequestId != firstAttempt.clientRequestId)
        _ = try await fixture.backend.completeLatest(with: .success)
        try await eventually { vm.editChats[meal.id]?.first?.status == .completed }
        #expect(vm.editChats[meal.id]?.count == 1)
    }

    @Test("重新打开任务文件和食记库后继续轮询，孤儿消息收口为失败")
    func restoredJobFinishesWithoutResubmission() async throws {
        let fixture = try Fixture(onDisk: true)
        defer { fixture.close() }
        let meal = try await fixture.seed()
        let orphanMeal = try await fixture.seed()
        #expect(fixture.viewModel.submitMealEdit(id: meal.id, text: "我没吃鸡蛋"))
        try await eventually { try fixture.jobs.loadAll().contains { $0.serverJobId != nil } }
        let orphan = try fixture.store.beginEdit(mealID: orphanMeal.id, text: "尚未提交")

        fixture.online = false
        try fixture.reopen()
        fixture.coordinator.restoreOnLaunch()
        #expect(try fixture.store.edits(for: meal.id).first?.status == "running")
        #expect(try fixture.store.edits(for: orphanMeal.id).first?.id == orphan.editID)
        #expect(try fixture.store.edits(for: orphanMeal.id).first?.status == "failed")
        fixture.viewModel.refreshMealRevision(id: orphanMeal.id)
        #expect(fixture.viewModel.editChats[orphanMeal.id]?.first?.canRetry == true)

        _ = try await fixture.backend.completeLatest(with: .success)
        fixture.online = true
        fixture.coordinator.networkChanged()
        try await eventually { fixture.viewModel.editChats[meal.id]?.first?.status == .completed }
        #expect(await fixture.backend.requests.count == 1)
        #expect(fixture.viewModel.editChats[meal.id]?.count == 1)
    }

    @Test("轮询收到会话撤销后停止请求并通知账号作用域")
    func revokedSessionStopsPolling() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let meal = try await fixture.seed()
        await fixture.backend.revokeOnPoll()
        #expect(fixture.viewModel.submitMealEdit(id: meal.id, text: "我没吃鸡蛋"))
        try await eventually { fixture.revocations == 1 }
        let active = try #require(try fixture.jobs.loadAll().first)
        #expect(await fixture.backend.polled == [active.serverJobId].compactMap { $0 })
        #expect(await fixture.backend.delays.isEmpty)
        #expect(try fixture.store.currentRevision(for: meal.id)?.id == meal.snapshot.id)
        fixture.coordinator.restoreOnLaunch()
        #expect(fixture.revocations == 1)
    }

    private func eventually(_ condition: @MainActor () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while try await !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("食记编辑未进入预期状态")
                throw BackendAPIError.timeout
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @MainActor
    final class Fixture {
        let layout: AccountStorageLayout
        let root: URL
        let backend = Backend()
        let recipes = InMemoryRecipeRepository()
        let onDisk: Bool
        var store: SwiftDataMealPhotoStore
        var jobs: FileActiveMealJobStore
        var online = true
        var revocations = 0
        lazy var sync = makeSync()
        lazy var coordinator = makeCoordinator()
        lazy var viewModel = makeViewModel()

        init(onDisk: Bool = false) throws {
            self.onDisk = onDisk
            root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            layout = AccountStorageLayout(userId: "meal-edit-test", applicationSupport: root)
            store = try SwiftDataMealPhotoStore(inMemory: !onDisk, defersTaskRecovery: true,
                baseDirectory: layout.mealStore.deletingLastPathComponent(), imageDirectory: layout.mealImages)
            jobs = FileActiveMealJobStore(fileURL: layout.activeMealJobs)
        }

        func close() {
            coordinator.close()
            sync.closeAccount()
            try? FileManager.default.removeItem(at: root)
        }

        func reopen() throws {
            coordinator.close()
            jobs = FileActiveMealJobStore(fileURL: layout.activeMealJobs)
            store = try SwiftDataMealPhotoStore(inMemory: !onDisk, defersTaskRecovery: true,
                baseDirectory: layout.mealStore.deletingLastPathComponent(), imageDirectory: layout.mealImages)
            sync.mealStore = store
            coordinator = makeCoordinator()
            viewModel = makeViewModel()
        }

        private func makeSync() -> SyncCoordinator {
            let sync = SyncCoordinator(userId: "meal-edit-test", api: backend,
                pendingStore: InMemoryAccountPendingSyncStore(), cursorStore: InMemorySyncCursorStore(),
                repository: recipes, cookingList: InMemoryCookingListRepository(),
                isNetworkAvailable: { [weak self] in self?.online == true })
            sync.mealStore = store
            return sync
        }

        private func makeCoordinator() -> MealAnalysisJobCoordinator {
            MealAnalysisJobCoordinator(api: backend, jobs: jobs, store: store, recipes: recipes,
                prepareMeal: { _ in throw BackendAPIError.invalidResponse },
                prepareRecipe: { _, _ in throw BackendAPIError.invalidResponse },
                pull: { [unowned self] in try await self.sync.syncNow() },
                online: { [weak self] in self?.online == true },
                onSessionInvalidated: { [weak self] in self?.revocations += 1 },
                sleep: { [backend] duration in
                    await backend.recordDelay(duration)
                    try await Task.sleep(for: .milliseconds(20))
                })
        }

        private func makeViewModel() -> MealArchiveViewModel {
            MealArchiveViewModel(store: store, mealJobs: coordinator)
        }

        func seed() async throws -> (id: UUID, date: Date, snapshot: MealSyncedNutritionAnalysisDTO) {
            let id = UUID()
            let day = Date()
            let grain = Self.food(name: "米饭", category: "grains_tubers", energy: 100)
            let egg = Self.food(name: "鸡蛋", category: "eggs", energy: 75)
            let snapshot = MealNutritionSnapshot(name: "米饭和鸡蛋", foods: [grain, egg])
            let initial = Self.analysis(snapshot, version: 1, previousID: nil)
            let meal = MealSyncServerDataDTO(mealDate: day,
                mealLocalDate: MealLocalDateFormatter.localDateString(from: day, in: .autoupdatingCurrent),
                mealTimezone: Calendar.autoupdatingCurrent.timeZone.identifier,
                photoTakenAt: nil, sourceKind: "recipe", title: snapshot.name, recognitionInputRole: nil,
                images: [], plating: nil, pendingStickerBounds: nil, edible: true,
                imageRecognitionStatus: "succeeded", currentSnapshotId: initial.id, nutritionAnalyses: [initial], edits: [])
            await backend.publishMeal(meal, id: id)
            try await sync.syncNow()
            return (id, day, initial)
        }

        private static func food(name: String, category: String, energy: Double) -> MealNutritionSnapshot.Food {
            let nutrition = MealNutritionSnapshot.Nutrition(energyKcal: energy, proteinG: 5, fatG: 2, carbsG: 10, fiberG: 1)
            return .init(id: UUID(), name: name, emoji: nil, quantityText: "一份",
                estimatedGrams: 100, estimatedEatenGrams: 100, eaten: true, isDeleted: false,
                ingredients: [.init(id: UUID(), name: name, category: category, emoji: nil,
                    estimatedRetainedGrams: 100, estimatedEatenGrams: 100, eaten: true, isDeleted: false,
                    nutrition: nutrition, assumption: nil)], nutrition: nutrition, assumption: nil)
        }

        nonisolated static func analysis(_ snapshot: MealNutritionSnapshot, version: Int,
                                         previousID: UUID?) -> MealSyncedNutritionAnalysisDTO {
            let totals = MealNutritionUpdate.Totals(snapshot: snapshot)
            return .init(id: UUID(), version: version, previousSnapshotId: previousID, formatVersion: MealNutritionSnapshot.formatVersion,
                snapshot: snapshot, totals: .init(energyKcal: totals.energy, proteinG: totals.protein,
                    fatG: totals.fat, carbsG: totals.carbs, fiberG: totals.fiber),
                provider: nil, modelName: nil, promptVersion: nil, createdAt: .now)
        }
    }

    actor Backend: MealJobAPIProviding, SyncAPIProviding {
        enum Outcome: Equatable, Sendable { case success, unchanged, failed }

        private struct Submission {
            let request: CreateMealEditJobRequest
            let jobID = UUID()
            let editID = UUID()
        }

        private var meals: [UUID: MealSyncServerDataDTO] = [:]
        private var changes: [UUID: SyncPullChange] = [:]
        private var cursor: Int64 = 0
        private var submissions: [Submission] = []
        private var details: [UUID: BackendJobDetailResponse] = [:]
        private var revokesSession = false
        private var holdsSubmissionResponse = false
        private(set) var requests: [CreateMealEditJobRequest] = []
        private(set) var polled: [UUID] = []
        private(set) var delays: [Duration] = []
        private(set) var pushCount = 0

        func publishMeal(_ meal: MealSyncServerDataDTO, id: UUID) {
            cursor += 1
            meals[id] = meal
            changes[id] = .init(entityId: id, mealRecord: .init(revision: Int(cursor), syncSeq: cursor,
                updatedAt: .now, deletedAt: nil, data: meal))
        }

        func publishLatestSnapshot(for mealID: UUID) throws -> MealSyncedNutritionAnalysisDTO {
            var meal = try #require(meals[mealID])
            let previous = try #require(meal.nutritionAnalyses.last)
            var snapshot = previous.snapshot
            snapshot.name = "另一台设备更新了午饭"
            snapshot.foods[0].nutrition.energyKcal = 90
            let newest = Fixture.analysis(snapshot, version: previous.version + 1, previousID: previous.id)
            meal.nutritionAnalyses.append(newest)
            meal.currentSnapshotId = newest.id
            publishMeal(meal, id: mealID)
            return newest
        }

        private(set) var manualRequests: [MealManualEditRequest] = []
        private var manualError: BackendAPIError?

        func failManualEdit(with error: BackendAPIError) { manualError = error }

        func submitManualEdit(mealID: UUID, request: MealManualEditRequest,
                              deadline: ContinuousClock.Instant) async throws -> MealManualEditResponse {
            manualRequests.append(request)
            while holdsSubmissionResponse { try await Task.sleep(for: .milliseconds(10)) }
            if let manualError { throw manualError }
            let meal = try #require(meals[mealID])
            guard meal.currentSnapshotId == request.baseSnapshotId else {
                throw BackendAPIError.mealSnapshotConflict
            }
            let base = try #require(meal.nutritionAnalyses.last)
            var snapshot = base.snapshot
            snapshot.foods[1].eaten = false
            snapshot.name = "服务端确认的午饭"
            let analysis = Fixture.analysis(snapshot, version: base.version + 1, previousID: base.id)
            return .init(mealId: mealID, unchanged: false, revision: 2, syncSeq: 18, analysis: analysis)
        }

        func submitMealEdit(_ request: CreateMealEditJobRequest,
                            deadline: ContinuousClock.Instant) async throws -> MealEditSubmissionResponse {
            requests.append(request)
            let meal = try #require(meals[request.mealId])
            guard meal.currentSnapshotId == request.baseSnapshotId else {
                throw BackendAPIError.mealSnapshotConflict
            }
            let submission = Submission(request: request)
            submissions.append(submission)
            let job = summary(submission, status: .queued)
            details[job.id] = .init(job: job, recipe: nil)
            while holdsSubmissionResponse { try await Task.sleep(for: .milliseconds(10)) }
            return .init(job: job, editId: submission.editID)
        }

        func completeLatest(with outcome: Outcome) throws -> UUID? {
            let submission = try #require(submissions.last)
            let request = submission.request
            if outcome == .failed {
                details[submission.jobID] = .init(job: summary(submission, status: .failed), recipe: nil)
                return nil
            }

            var meal = try #require(meals[request.mealId])
            var resultID: UUID?
            let status: String
            let response: MealEditResponsePayloadDTO
            if outcome == .success {
                let previous = try #require(meal.nutritionAnalyses.last)
                var snapshot = previous.snapshot
                let last = snapshot.foods.count - 1
                snapshot.foods[last].eaten = false
                snapshot.foods[last].estimatedEatenGrams = 0
                snapshot.name = "已移除鸡蛋的摄入量"
                let revision = Fixture.analysis(snapshot, version: previous.version + 1, previousID: previous.id)
                meal.nutritionAnalyses.append(revision)
                meal.currentSnapshotId = revision.id
                resultID = revision.id
                status = "succeeded"
                response = .init(changes: [], unresolved: [])
            } else {
                status = "unchanged"
                response = .init(changes: [], unresolved: ["原数量仍不明确", "你说的是米饭吗?", "吃了多少？", "没有修改营养"])
            }
            meal.edits.append(.init(id: submission.editID, instructionText: request.message, status: status,
                baseSnapshotId: request.baseSnapshotId, resultSnapshotId: resultID, response: response,
                createdAt: .now, updatedAt: .now))
            publishMeal(meal, id: request.mealId)
            let result = MealEditJobResult(mealId: request.mealId, editId: submission.editID, editStatus: status,
                baseSnapshotId: request.baseSnapshotId, resultSnapshotId: resultID, response: response)
            details[submission.jobID] = .init(job: summary(submission, status: .succeeded), recipe: nil,
                result: .mealEdit(result))
            return resultID
        }

        private func summary(_ submission: Submission, status: BackendJobStatus) -> BackendJobSummary {
            .init(id: submission.jobID, type: "meal_edit", status: status,
                clientRequestId: submission.request.clientRequestId, retryOfJobId: submission.request.retryOfJobId,
                resultRecipeId: nil, errorCode: status == .failed ? "AI_OUTPUT_INVALID" : nil,
                errorMessage: nil, attemptCount: 1, maxAttempts: 2, startedAt: .now, completedAt: nil,
                createdAt: .now, updatedAt: .now, targetEntityType: "meal", targetEntityId: submission.request.mealId)
        }

        func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse {
            polled.append(id)
            if revokesSession { throw BackendAPIError.sessionRevoked }
            return try #require(details[id])
        }

        func revokeOnPoll() { revokesSession = true }

        func holdSubmissionResponse(_ held: Bool) { holdsSubmissionResponse = held }

        func recordDelay(_ duration: Duration) { delays.append(duration) }

        func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
            pushCount += 1
            return .init(results: [])
        }

        func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
            .init(changes: changes.values.filter { ($0.mealRecord?.syncSeq ?? 0) > cursor },
                nextCursor: self.cursor, hasMore: false)
        }

        func submitMealImageAnalysis(_ request: CreateMealImageAnalysisJobRequest,
                                     deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
            throw BackendAPIError.invalidResponse
        }

        func submitRecipeNutrition(_ request: CreateRecipeNutritionJobRequest,
                                   deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
            throw BackendAPIError.invalidResponse
        }

        func submitPlatingRecognition(_ request: CreatePlatingRecognitionJobRequest,
                                      deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
            throw BackendAPIError.invalidResponse
        }

        func listJobs(query: ListJobsQuery, deadline: ContinuousClock.Instant) async throws -> [BackendJobSummary] { [] }
    }
}
