/**
 * [INPUT]: 依赖可控任务 API、账号任务文件、食谱仓库和会话协调器。
 * [OUTPUT]: 验证计费拦截、任务轮询、菜名与进度、多菜重试和错误解码。
 * [POS]: 用假响应覆盖服务端入谱的单测边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Synchronization
import Testing
@testable import Bita

@MainActor
struct ServerRecipeJobTests {
    private func checkActiveDots(_ coordinator: RecipeGenerationCoordinator, expected: Int) {
        let card = RecipeLibraryGenerationCardPresentation(generation: coordinator, finishing: nil,
            completedAt: .distantPast, locale: Locale(identifier: "zh-Hans"), onEdit: { _ in })
        guard case let .organizing(_, _, _, _, _, _, _, activeCount) = card.mode() else {
            Issue.record("缺少整理卡片")
            return
        }
        #expect(activeCount == expected)
    }


    @Test func cancelPendingSelectionRemovesBannerWithoutSubmitting() async throws {
        var record = savedRecord(status: .queued)
        record.isTriage = true
        let api = TriageRecipeJobAPI(id: try #require(record.serverJobId), outcome: "needs_selection")
        let store = InMemoryActiveRecipeJobStore(records: [record])
        let coordinator = RecipeGenerationCoordinator(api: api, store: store, recipeRepository: InMemoryRecipeRepository(),
            isAppActive: { true }, pollInterval: .milliseconds(20))
        defer { coordinator.closeAccount() }
        coordinator.restoreOnLaunch()
        try await waitUntil { coordinator.pendingSelection != nil }
        #expect(coordinator.cancelSelection(id: record.localID))
        #expect(coordinator.pendingSelection == nil)
        #expect(try store.loadAll().isEmpty)
        #expect(coordinator.activeTasks.isEmpty)
        let confirmation = await api.lastConfirmation
        #expect(confirmation == nil)
    }

    @Test(arguments: ["auto_dispatched", "needs_selection", "rejected"])
    func triageTransitionsPersistWithoutPlaceholder(outcome: String) async throws {
        var record = savedRecord(status: .queued)
        record.isTriage = true
        let api = TriageRecipeJobAPI(id: try #require(record.serverJobId), outcome: outcome)
        let store = InMemoryActiveRecipeJobStore(records: [record])
        let coordinator = RecipeGenerationCoordinator(api: api, store: store, recipeRepository: InMemoryRecipeRepository(),
            isAppActive: { true }, pollInterval: .milliseconds(20))
        defer { coordinator.closeAccount() }
        coordinator.restoreOnLaunch()
        switch outcome {
        case "auto_dispatched":
            try await waitUntil { coordinator.activeTasks.count == 1 }
            #expect(try store.loadAll().first?.serverJobId == api.childID)
            #expect(coordinator.activeTasks.first?.resolvedName == "cand_1")
        case "needs_selection":
            try await waitUntil { coordinator.pendingSelection != nil }
            #expect(coordinator.activeTasks.isEmpty)
            let pending = try #require(coordinator.pendingSelection)
            let confirmed = await coordinator.confirmSelection(id: pending.localID, candidateIDs: ["cand_1", "cand_2"])
            #expect(confirmed)
            #expect(coordinator.pendingSelection == nil)
            #expect(coordinator.activeTasks.count == 2)
            checkActiveDots(coordinator, expected: 2)
            #expect(Set(coordinator.activeTasks.compactMap(\.resolvedName)) == Set(["cand_1", "cand_2"]))
            let request = try #require(await api.lastConfirmation)
            #expect(Set(request.selections.map(\.plateSeedId)).count == 2)
        default:
            try await waitUntil { coordinator.rejectedEntry != nil }
            #expect(coordinator.activeTasks.isEmpty)
            #expect(coordinator.rejectedEntry?.sourceText == record.sourceText)
        }
    }

    @Test func failedCandidateRetriesExactJob() async throws {
        var record = savedRecord(status: .failed)
        record.requiresTriageRetry = true
        let failedID = try #require(record.serverJobId)
        let api = TriageRecipeJobAPI(id: UUID(), outcome: "needs_selection")
        let store = InMemoryActiveRecipeJobStore(records: [record])
        let coordinator = RecipeGenerationCoordinator(api: api, store: store, recipeRepository: InMemoryRecipeRepository(),
            isAppActive: { false })
        defer { coordinator.closeAccount() }
        coordinator.restoreOnLaunch()
        coordinator.retryTask(id: record.localID)
        try await waitUntil { (try? store.loadAll().first?.status) == .queued }
        let request = try #require(await api.generateRequests.first)
        #expect(request.retryOfJobId == failedID)
        #expect(request.sourceText == nil)
        #expect(request.plateSeedId == record.plateSeedID)
        #expect(request.clientRequestId != record.clientRequestId)
        let body = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: String])
        #expect(body["sourceText"] == nil)
        #expect(body["retryOfJobId"] == failedID.uuidString.lowercased())
        #expect(await api.triageSubmissions == 0)
        #expect(try store.loadAll().first?.isTriage == false)
        #expect(coordinator.pendingSelection == nil)
    }

    @Test func failedCandidateWithoutJobIDFallsBackToTriage() async throws {
        var record = savedRecord(status: .failed)
        record.serverJobId = nil
        record.requiresTriageRetry = true
        let api = TriageRecipeJobAPI(id: UUID(), outcome: "needs_selection")
        let store = InMemoryActiveRecipeJobStore(records: [record])
        let coordinator = RecipeGenerationCoordinator(api: api, store: store, recipeRepository: InMemoryRecipeRepository(),
            isAppActive: { false })
        defer { coordinator.closeAccount() }
        coordinator.restoreOnLaunch()
        coordinator.retryTask(id: record.localID)
        try await waitUntil { (try? store.loadAll().first?.status) == .queued }
        #expect(await api.triageSubmissions == 1)
        #expect(try store.loadAll().first?.isTriage == true)
    }

    @Test func triageDetailDecodesTopLevelResult() throws {
        let id = UUID()
        let json = """
        {"job":{"id":"\(id)","type":"recipe_triage","status":"succeeded",
        "clientRequestId":"\(UUID())","attemptCount":1,"maxAttempts":2,
        "createdAt":"2026-12-16T00:00:00Z","updatedAt":"2026-12-16T00:00:00Z"},
        "result":{"isRecipe":true,"outcome":"needs_selection","rejectReason":null,"truncated":false,
        "autoDispatchedJobId":null,"confirmedAt":null,"confirmedClientRequestId":null,"remainingSlots":2,
        "candidates":[{"candidateId":"cand_1","title":"炒蛋","summary":"炒熟","relationType":"variant"}]}}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let detail = try decoder.decode(BackendJobDetailResponse.self, from: Data(json.utf8))
        guard case let .recipeTriage(result) = detail.result else {
            Issue.record("缺少分诊结果")
            return
        }
        #expect(result.remainingSlots == 2)
        #expect(result.candidates.first?.title == "炒蛋")
    }

    @Test func triageErrorsPreserveQuotaAndConfirmation() async throws {
        let authStore = InMemoryAuthSessionStore(session: .init(
            user: .init(userId: "a", account: "a", displayName: "账号 A"),
            sessionId: "fixture", accessToken: "fixture-access", refreshToken: "fixture-refresh"
        ))
        let client = BackendAPIClient(baseURL: URL(string: "https://jobs.example.test"), store: authStore) { request in
            let status = request.url!.path.contains("confirm") ? 409 : 429
            let body = status == 409 ? "{\"code\":\"TRIAGE_ALREADY_CONFIRMED\"}" :
                "{\"code\":\"TOO_MANY_ACTIVE_JOBS\",\"message\":\"配额不足\",\"details\":{\"remainingSlots\":2}}"
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        await #expect(throws: BackendAPIError.triageTooManyActiveJobs(message: "配额不足", remainingSlots: 2)) {
            try await client.submitRecipeTriage(.init(sourceText: "炒鸡蛋", clientRequestId: UUID(), retryOfJobId: nil, plateSeedId: nil), deadline: .now + .seconds(2))
        }
        await #expect(throws: BackendAPIError.triageAlreadyConfirmed) {
            try await client.confirmRecipeTriage(id: UUID(), request: .init(clientRequestId: UUID(), selections: [.init(candidateId: "cand_1", plateSeedId: UUID())]), deadline: .now + .seconds(2))
        }
    }
    @Test(arguments: [
        (ages: [5.0], delay: Duration.seconds(2)),
        (ages: [20.0], delay: Duration.seconds(3)),
        (ages: [25.0], delay: Duration.seconds(3)),
        (ages: [60.0], delay: Duration.seconds(5)),
        (ages: [70.0], delay: Duration.seconds(5)),
        (ages: [70.0, 5.0], delay: Duration.seconds(2))
    ])
    func pollingUsesAgeOfNewestPollableJob(ages: [TimeInterval], delay: Duration) async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let active = ages.map { age in
            var record = savedRecord(status: .queued)
            record.startedAt = now.addingTimeInterval(-age)
            return record
        }
        var failed = savedRecord(status: .failed)
        failed.startedAt = now
        let store = InMemoryActiveRecipeJobStore(records: active + [failed])
        let observed = Mutex<TimeInterval?>(nil)
        let coordinator = RecipeGenerationCoordinator(
            api: FakeRecipeJobAPI(), store: store, recipeRepository: InMemoryRecipeRepository(),
            isAppActive: { true },
            pollDelay: { age in
                observed.withLock { $0 = age }
                return RecipeGenerationCoordinator.defaultPollDelay(elapsed: age)
            },
            now: { now }
        )
        defer { coordinator.closeAccount() }

        coordinator.restoreOnLaunch()
        try await waitUntil { observed.withLock { $0 != nil } }
        let elapsed = try #require(observed.withLock { $0 })
        #expect(elapsed == ages.min())
        #expect(RecipeGenerationCoordinator.defaultPollDelay(elapsed: elapsed) == delay)
    }

    @Test func newSubmissionInterruptsPollingSleep() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var old = savedRecord(status: .queued)
        old.startedAt = now.addingTimeInterval(-70)
        let api = FakeRecipeJobAPI()
        let store = InMemoryActiveRecipeJobStore(records: [old])
        let observed = Mutex<[TimeInterval]>([])
        let coordinator = RecipeGenerationCoordinator(
            api: api, store: store, recipeRepository: InMemoryRecipeRepository(),
            isAppActive: { true },
            pollDelay: { age in
                observed.withLock { $0.append(age) }
                return .seconds(30)
            },
            now: { now }
        )
        defer { coordinator.closeAccount() }

        coordinator.restoreOnLaunch()
        try await waitUntil { observed.withLock { !$0.isEmpty } }
        #expect(coordinator.submit(sourceText: "青椒炒肉") == .submitted)
        try await waitUntil { observed.withLock { $0.count == 2 } }
        #expect(observed.withLock { $0 } == [70, 0])
        let submittedID = try #require(await api.requests.first?.clientRequestId)
        #expect(await api.fetchedIDs.contains(submittedID))
    }

    @Test func progressFieldsDecodeAndDisplay() throws {
        let id = UUID()
        let json = """
        {"id":"\(id)","type":"recipe_generate","status":"processing",
        "clientRequestId":"\(UUID())","attemptCount":1,"maxAttempts":2,
        "createdAt":"2026-12-16T00:00:00Z","updatedAt":"2026-12-16T00:00:00Z",
        "displayTitle":"韩式辣白菜","progressStage":"thinking"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let job = try decoder.decode(BackendJobSummary.self, from: Data(json.utf8))
        #expect(job.displayTitle == "韩式辣白菜")
        #expect(job.progressStage == "thinking")
        var record = savedRecord(status: .processing)
        record.displayTitle = job.displayTitle
        record.progressStage = job.progressStage
        let store = InMemoryActiveRecipeJobStore(records: [record])
        let coordinator = makeCoordinator(api: FakeRecipeJobAPI(), store: store, foreground: { false })
        defer { coordinator.closeAccount() }
        coordinator.restoreOnLaunch()
        let presentation = RecipeLibraryGenerationCardPresentation(
            generation: coordinator, finishing: nil, completedAt: .distantPast,
            locale: Locale(identifier: "zh-Hans"), onEdit: { _ in }
        )
        guard case let .organizing(title, _, _, _, _, _, _, _) = presentation.mode(now: record.startedAt) else {
            Issue.record("缺少整理卡片")
            return
        }
        #expect(title == "韩式辣白菜")
        #expect(try JSONDecoder().decode(ActiveRecipeJobRecord.self, from: JSONEncoder().encode(record)) == record)
    }

    @Test func progressCopyMapsStagesAndRotatesThinking() {
        let copies = ["queued": "灶台热身中，马上轮到这道菜啦", "extracting_ingredients": "正在清点食材和用量，一样都不落下…", "structuring_prep": "正在安排开火前的备菜顺序…", "structuring_steps": "正在把做法拆成一步步顺手的指引…", "polishing": "核对计时和火候提醒，马上就能出锅啦！", "saving": "装盘收尾中，这就端进你的食谱库…"]
        for (stage, copy) in copies { #expect(RecipeLibraryGenerationCardPresentation.progressCopy(stage: stage, elapsed: 0) == copy) }
        let thinking = ["正在细读做法，帮你记下每个小细节…", "琢磨火候和步骤顺序中，好菜不怕等…", "正在悄悄帮你避开容易翻车的坑…", "快理出头绪了，离开 App 也会继续帮你整理哦"]
        for (index, copy) in thinking.enumerated() { #expect(RecipeLibraryGenerationCardPresentation.progressCopy(stage: "thinking", elapsed: Double(index * 7)) == copy) }
        #expect(RecipeLibraryGenerationCardPresentation.progressCopy(stage: "thinking", elapsed: 28) == thinking[0])
        #expect(RecipeLibraryGenerationCardPresentation.progressCopy(stage: "unknown", elapsed: 0) == nil)
    }

    @Test func oldJobJSONDefaultsToFirstAttempt() throws {
        var job = savedRecord(status: .processing)
        job.processingStartedAt = job.startedAt
        let data = try JSONEncoder().encode([job])
        var records = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        records[0].removeValue(forKey: "attemptCount")
        let oldData = try JSONSerialization.data(withJSONObject: records)

        #expect(try JSONDecoder().decode([ActiveRecipeJobRecord].self, from: oldData) == [job])
        job.attemptCount = 2
        #expect(try JSONDecoder().decode(ActiveRecipeJobRecord.self, from: JSONEncoder().encode(job)) == job)
    }

    @Test func processingCopySwitchesAtThirtySecondsAndPrefersRetry() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var job = savedRecord(status: .processing)
        job.processingStartedAt = now
        let id = try #require(job.serverJobId)
        let api = FakeRecipeJobAPI()
        await api.setDetail(id: id, .success(.processing), attemptCount: 2)
        let store = InMemoryActiveRecipeJobStore(records: [job])
        let coordinator = makeCoordinator(api: api, store: store, foreground: { false })
        defer { coordinator.closeAccount() }
        coordinator.restoreOnLaunch()
        let presentation = RecipeLibraryGenerationCardPresentation(
            generation: coordinator, finishing: nil, completedAt: .distantPast,
            locale: Locale(identifier: "zh-Hans"), onEdit: { _ in }
        )

        #expect(presentation.longProcessingDeadline == now.addingTimeInterval(30))
        #expect(organizingStatus(presentation.mode(now: now.addingTimeInterval(29.999))) == "后台整理中")
        #expect(organizingStatus(presentation.mode(now: now.addingTimeInterval(30))) == "长食谱精细整理中")

        coordinator.handleSceneBecameActive()
        try await waitUntil { coordinator.activeTasks.first?.attemptCount == 2 }
        #expect(try store.loadAll().first?.attemptCount == 2)
        #expect(presentation.longProcessingDeadline == nil)
        #expect(organizingStatus(presentation.mode(now: now)) == "正在重新整理中")
        #expect(organizingStatus(presentation.mode(now: now.addingTimeInterval(30))) == "正在重新整理中")
    }

    @Test(arguments: ["TOO_MANY_ACTIVE_JOBS", "AI_RATE_LIMITED"])
    func backendTransportRecognizesOnlyActiveJobLimit(code: String) async throws {
        let message = "请等待当前任务完成"
        let authStore = InMemoryAuthSessionStore(session: .init(
            user: .init(userId: "a", account: "a", displayName: "账号 A"),
            sessionId: "fixture", accessToken: "fixture-access", refreshToken: "fixture-refresh"
        ))
        let client = BackendAPIClient(baseURL: URL(string: "https://jobs.example.test"), store: authStore) { request in
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: 429, httpVersion: nil, headerFields: nil
            ))
            let output = """
                {"code":"\(code)","message":"\(message)"}
                """
            return (Data(output.utf8), response)
        }
        let expected: BackendAPIError = code == "TOO_MANY_ACTIVE_JOBS"
            ? .tooManyActiveJobs(message: message) : .unexpectedStatus(429)

        await #expect(throws: expected) {
            try await client.submitRecipeGenerate(
                .init(sourceText: "蛋炒饭", clientRequestId: UUID(), retryOfJobId: nil, plateSeedId: nil),
                deadline: .now + .seconds(2)
            )
        }
    }

    @Test(arguments: [false, true])
    func activeJobLimitPreservesSubmissionForRetry(retryingPriorJob: Bool) async throws {
        let message = "当前任务已达上限，请等待完成后重试"
        var submitting = savedRecord(status: .submitting)
        submitting.retryOfJobId = retryingPriorJob ? UUID() : nil
        let api = FakeRecipeJobAPI(submissions: [.failure(.tooManyActiveJobs(message: message)), .success(.queued)])
        let store = InMemoryActiveRecipeJobStore(records: [submitting])
        let coordinator = makeCoordinator(api: api, store: store, foreground: { false })
        defer { coordinator.closeAccount() }

        coordinator.restoreOnLaunch()
        try await waitUntil { coordinator.failedTasks.first?.errorCode == "TOO_MANY_ACTIVE_JOBS" }
        let failed = try #require(try store.loadAll().first)
        #expect(failed.failureKind == .submitFailed)
        #expect(failed.serverJobId == nil)
        #expect(failed.sourceText == submitting.sourceText)
        #expect(failed.clientRequestId == submitting.clientRequestId)
        #expect(failed.retryOfJobId == submitting.retryOfJobId)
        let presentation = RecipeLibraryGenerationCardPresentation(
            generation: coordinator, finishing: nil, completedAt: .distantPast,
            locale: Locale(identifier: "zh-Hans"), onEdit: { _ in }
        )
        guard case let .failed(_, _, reason, _, _, retry, _, _) = presentation.mode() else {
            Issue.record("应显示失败卡")
            return
        }
        #expect(reason == message)
        retry()
        try await waitUntil { coordinator.activeTasks.first?.stage == .queued }
        let requests = await api.requests
        let expected = CreateRecipeGenerateJobRequest(
            sourceText: submitting.sourceText, clientRequestId: submitting.clientRequestId,
            retryOfJobId: submitting.retryOfJobId, plateSeedId: submitting.plateSeedID
        )
        #expect(requests == [expected, expected])
    }

    @Test func submitRetryReusesKeyAndEditedSourceGetsNewKey() async throws {
        let api = FakeRecipeJobAPI(submissions: [.failure(.timeout), .failure(.timeout), .success(.queued)])
        let store = InMemoryActiveRecipeJobStore()
        let coordinator = makeCoordinator(api: api, store: store, foreground: { false })
        defer { coordinator.closeAccount() }

        #expect(coordinator.submit(sourceText: "  番茄 两个\n煮熟  ") == .submitted)
        #expect(coordinator.activeTasks.isEmpty)
        #expect(coordinator.submit(sourceText: "番茄 两个 煮熟") == .duplicateInActiveQueue)
        try await waitUntil { coordinator.failedTasks.first?.failureKind == .submitTimeout }
        #expect(coordinator.submit(sourceText: "番茄 两个 煮熟") == .duplicateInFailedQueue)
        let initial = try #require(store.loadAll().first)

        coordinator.retryTask(id: initial.localID)
        try await waitUntil { coordinator.failedTasks.first?.failureKind == .submitTimeout }
        #expect(try store.loadAll().first?.clientRequestId == initial.clientRequestId)

        #expect(coordinator.submit(sourceText: "番茄 三个煮熟", replacingFailedTaskID: initial.localID) == .submitted)
        try await waitUntil { coordinator.activeTasks.first?.stage == .queued }
        let requests = await api.requests
        #expect(requests.count == 3)
        #expect(requests[0] == requests[1])
        #expect(requests.last?.clientRequestId != initial.clientRequestId)
        #expect(requests.last?.retryOfJobId == nil)
        #expect(coordinator.activeTasks.first?.plateSeedID == initial.plateSeedID)
    }

    @Test func inPlaceLimitKeepsDraftAndAllowsResubmission() async throws {
        let api = FakeRecipeJobAPI(submissions: [.failure(.billing(.freeConcurrency)), .success(.queued)])
        let store = InMemoryActiveRecipeJobStore(records: [savedRecord(status: .queued)])
        let coordinator = makeCoordinator(api: api, store: store, foreground: { false })
        defer { coordinator.closeAccount() }

        let source = "蛋炒饭"
        let blocked = await coordinator.submitInPlace(sourceText: source)
        #expect(blocked == .billingBlocked)
        #expect(try store.loadAll().count == 1)
        #expect(coordinator.failedTasks.isEmpty)
        let accepted = await coordinator.submitInPlace(sourceText: source)
        #expect(accepted == .submitted)
        #expect(try store.loadAll().contains { $0.sourceText == source && $0.status == .queued })
    }

    @Test func backgroundLimitKeepsOriginalText() async throws {
        let api = FakeRecipeJobAPI(submissions: [.failure(.billing(.subscriberConcurrency))])
        let store = InMemoryActiveRecipeJobStore(records: [])
        let coordinator = makeCoordinator(api: api, store: store, foreground: { false })
        defer { coordinator.closeAccount() }

        #expect(coordinator.submit(sourceText: "蛋炒饭") == .submitted)
        try await waitUntil { coordinator.failedTasks.first?.errorCode == "SUBSCRIBER_CONCURRENCY_LIMIT" }
        #expect(try store.loadAll().first?.sourceText == "蛋炒饭")
    }

    @Test func offlineSubmitWaitsForManualRetry() async throws {
        let connectivity = Connectivity(online: false)
        let api = FakeRecipeJobAPI()
        let store = InMemoryActiveRecipeJobStore()
        let coordinator = makeCoordinator(api: api, store: store, online: { connectivity.online })
        defer { coordinator.closeAccount() }

        #expect(coordinator.submit(sourceText: "芹菜炒香干") == .submitted)
        let initial = try #require(store.loadAll().first)
        #expect(initial.failureKind == .submitOffline)
        #expect(await api.requests.isEmpty)
        connectivity.online = true
        coordinator.handleNetworkChanged()
        #expect(coordinator.failedTasks.count == 1)
        coordinator.retryTask(id: initial.localID)
        try await waitUntil { coordinator.activeTasks.first?.stage == .queued }
        #expect(await api.requests.first?.clientRequestId == initial.clientRequestId)
    }

    @Test func queuedProcessingAndSucceededBindOneRecipe() async throws {
        let api = FakeRecipeJobAPI()
        let store = InMemoryActiveRecipeJobStore()
        let repository = InMemoryRecipeRepository()
        let coordinator = makeCoordinator(api: api, store: store, repository: repository)
        defer { coordinator.closeAccount() }

        #expect(coordinator.submit(sourceText: "菠菜加盐拌匀") == .submitted)
        try await waitUntil { coordinator.activeTasks.first?.stage == .queued }
        let job = try #require(store.loadAll().first)
        let id = try #require(job.serverJobId)
        #expect(job.processingStartedAt == nil)

        await api.setDetail(id: id, .success(.processing))
        try await waitUntil { coordinator.activeTasks.first?.processingStartedAt != nil }
        let processingStart = coordinator.activeTasks.first?.processingStartedAt
        try await Task.sleep(for: .milliseconds(30))
        #expect(coordinator.activeTasks.first?.processingStartedAt == processingStart)

        #expect(await api.requests.first?.plateSeedId == job.plateSeedID)
        let serverSeed = UUID()
        let result = recipeRecord(plateSeedId: serverSeed)
        await api.setDetail(id: id, .success(.succeeded), recipe: result)
        try await waitUntil { coordinator.lastCompletedRecipeID == result.id }
        let recipe = try #require(try repository.recipe(id: result.id))
        #expect(recipe.effectivePlateID == serverSeed)
        #expect(coordinator.lastCompletedItem?.plateSeedID == serverSeed)
        #expect(coordinator.completedInSessionCount == 1)
        #expect(try store.loadAll().isEmpty)

        var edited = recipe
        edited.name = "本地改名"
        edited.imagePath = "local-photo.png"
        try repository.save(edited)
        let replay = try ServerRecipeMapper.save(result, plateSeedID: UUID(), in: repository)
        #expect(replay.name == edited.name)
        #expect(replay.imagePath == edited.imagePath)
        #expect(replay.effectivePlateID == serverSeed)
        #expect(try repository.recipes().count == 1)

        #expect(coordinator.submit(sourceText: "黄瓜加醋拌匀") == .submitted)
        try await waitUntil { coordinator.activeTasks.first?.stage == .queued }
        checkActiveDots(coordinator, expected: 1)
    }

    @Test(arguments: [BackendAPIError.networkUnavailable, .timeout, .serverError(503)])
    func pollFailureKeepsTaskAndResumes(error: BackendAPIError) async throws {
        let api = FakeRecipeJobAPI()
        let job = savedRecord(status: .processing)
        let id = try #require(job.serverJobId)
        await api.setDetail(id: id, .failure(error))
        let connectivity = Connectivity(online: true)
        let store = InMemoryActiveRecipeJobStore(records: [job])
        let coordinator = makeCoordinator(api: api, store: store, online: { connectivity.online })
        defer { coordinator.closeAccount() }

        coordinator.restoreOnLaunch()
        try await waitUntil { coordinator.isOfflineWaiting }
        #expect(coordinator.activeTasks.first?.stage == .processing)
        #expect(coordinator.failedTasks.isEmpty)
        connectivity.online = false
        coordinator.handleNetworkChanged()

        let result = recipeRecord()
        await api.setDetail(id: id, .success(.succeeded), recipe: result)
        connectivity.online = true
        coordinator.handleNetworkChanged()
        try await waitUntil { coordinator.lastCompletedRecipeID == result.id }
        #expect(!coordinator.isOfflineWaiting)
        #expect(await api.requests.isEmpty)
    }

    @Test func executionFailureRetryUsesNewKeyAndOriginalJobID() async throws {
        let job = savedRecord(status: .processing)
        let id = try #require(job.serverJobId)
        let api = FakeRecipeJobAPI()
        await api.setDetail(id: id, .success(.failed), message: "服务端测试失败")
        let store = InMemoryActiveRecipeJobStore(records: [job])
        let coordinator = makeCoordinator(api: api, store: store)
        defer { coordinator.closeAccount() }

        coordinator.restoreOnLaunch()
        try await waitUntil { coordinator.failedTasks.count == 1 }
        #expect(coordinator.failedTasks.first?.errorMessage == "服务端测试失败")
        coordinator.retryTask(id: job.localID)
        try await waitUntil { coordinator.activeTasks.first?.stage == .queued }
        let request = try #require(await api.requests.first)
        #expect(request.retryOfJobId == id)
        #expect(request.clientRequestId != job.clientRequestId)
        #expect(coordinator.activeTasks.first?.plateSeedID == job.plateSeedID)
    }

    @Test func coldStartFetchesOnlyStoredIDsAndResendsInterruptedSubmission() async throws {
        let running = savedRecord(status: .processing)
        let submitting = savedRecord(status: .submitting, source: "洋葱炒蛋")
        let id = try #require(running.serverJobId)
        let api = FakeRecipeJobAPI()
        let result = recipeRecord()
        await api.setDetail(id: id, .success(.succeeded), recipe: result)
        let store = InMemoryActiveRecipeJobStore(records: [running, submitting])
        let coordinator = makeCoordinator(api: api, store: store)
        defer { coordinator.closeAccount() }

        coordinator.restoreOnLaunch()
        coordinator.handleSceneBecameActive()
        try await waitUntil { coordinator.lastCompletedRecipeID == result.id }
        let requests = await api.requests
        #expect(requests.count == 1)
        #expect(requests.first?.clientRequestId == submitting.clientRequestId)
        let fetched = await api.fetchedIDs
        #expect(fetched.filter { $0 == id }.count == 1)
        #expect(Set(fetched).isSubset(of: [id, submitting.clientRequestId]))
    }

    @Test func missingJobRemovesExpiredCard() async throws {
        let job = savedRecord(status: .queued)
        let api = FakeRecipeJobAPI()
        await api.setDetail(id: try #require(job.serverJobId), .failure(.jobNotFound))
        let store = InMemoryActiveRecipeJobStore(records: [job])
        let coordinator = makeCoordinator(api: api, store: store)
        defer { coordinator.closeAccount() }
        coordinator.restoreOnLaunch()
        try await waitUntil { (try? store.loadAll().isEmpty) == true }
        #expect(coordinator.failedTasks.isEmpty)
    }

    @Test(arguments: [false, true])
    func revokedTaskEndsSessionAndClearsOnlyCurrentAccount(duringPoll: Bool) async throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let user = AuthUser(userId: "a", account: "account-a", displayName: "账号 A")
        let authStore = InMemoryAuthSessionStore(session: .init(
            user: user, sessionId: "fixture", accessToken: "fixture-access", refreshToken: "fixture-refresh"
        ))
        let client = BackendAPIClient(baseURL: URL(string: "https://jobs.example.test"), store: authStore) { request in
            let url = try #require(request.url)
            #expect(url.path.hasPrefix("/api/v1/jobs/"))
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: 401, httpVersion: nil, headerFields: nil
            ))
            return (Data(#"{"code":"SESSION_REVOKED"}"#.utf8), response)
        }
        let session = SessionCoordinator(
            store: authStore, client: client, monitorNetwork: false,
            initialNetworkAvailable: false, debounce: .seconds(30)
        )
        await session.start()
        session.networkDidChange(isAvailable: true)
        let base = AppDependencies.makeLive(authSession: session)
        let scoped = base.scoped(for: user.userId, applicationSupport: support)
        let scope = ActiveAccountScope(userId: user.userId, dependencies: scoped)
        let store = scoped.activeRecipeJobStore
        let other = FileActiveRecipeJobStore(fileURL: AccountStorageLayout(
            userId: "b", applicationSupport: support
        ).activeRecipeJobs)
        let otherJob = savedRecord(status: .failed)
        try other.saveAll([otherJob])
        let coordinator = scope.recipeGeneration
        if duringPoll {
            try store.saveAll([savedRecord(status: .processing)])
            coordinator.handleSceneBecameActive()
        } else {
            #expect(coordinator.submit(sourceText: "烧青菜") == .submitted)
        }
        try await waitUntil { session.state == .unauthenticated }
        scope.close()
        #expect(session.pendingSessionRevokedNotice)
        #expect(authStore.loadSession() == nil)
        let retained = try #require(try store.loadAll().first)
        #expect(duringPoll ? retained.serverJobId != nil : retained.status == .failed)
        #expect(try other.loadAll() == [otherJob])
        #expect(coordinator.activeTasks.isEmpty && coordinator.failedTasks.isEmpty)
        let path = try #require(scoped.accountLayout?.activeRecipeJobs.path)
        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test func accountCloseCancelsOutstandingSubmit() async throws {
        let api = FakeRecipeJobAPI(delaySubmissions: true)
        let store = InMemoryActiveRecipeJobStore()
        let coordinator = makeCoordinator(api: api, store: store)
        let (started, signal) = AsyncStream<Void>.makeStream()
        await api.observeStart(signal)
        #expect(coordinator.submit(sourceText: "麻婆豆腐") == .submitted)
        for await _ in started { break }
        coordinator.closeAccount()
        for _ in 0..<100 {
            if await api.cancelledSubmission { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await api.cancelledSubmission)
        #expect(try store.loadAll().first?.status == .failed)
        #expect(try store.loadAll().first?.serverJobId == nil)
    }

    @Test func backendTransportEncodesTaskBodyAndDecodesBothDateFormats() async throws {
        let id = UUID()
        let clientID = UUID()
        let serverSeed = UUID()
        let user = AuthUser(userId: "a", account: "account-a", displayName: "账号 A")
        let authStore = InMemoryAuthSessionStore(session: .init(
            user: user, sessionId: "fixture", accessToken: "fixture-access", refreshToken: "fixture-refresh"
        ))
        let draftJSON = try JSONEncoder().encode(RecipeDraft.fixture)
        let client = BackendAPIClient(baseURL: URL(string: "https://jobs.example.test"), store: authStore) { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access")
            let job = """
                {"id":"\(id)","type":"recipe_generate","status":"succeeded",
                 "clientRequestId":"\(clientID)","retryOfJobId":null,"resultRecipeId":"\(id)",
                 "errorCode":null,"errorMessage":null,"attemptCount":1,"maxAttempts":2,
                 "startedAt":null,"completedAt":null,"createdAt":"2026-10-09T12:00:00Z",
                 "updatedAt":"2026-10-09T12:00:00.123Z"}
                """
            let output: String
            if request.httpMethod == "POST" {
                #expect(url.path == "/api/v1/jobs/recipe-generate")
                let data = try #require(request.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
                #expect(body == ["sourceText": "蛋炒饭", "clientRequestId": clientID.uuidString.lowercased(),
                                  "retryOfJobId": id.uuidString.lowercased(),
                                  "plateSeedId": serverSeed.uuidString.lowercased()])
                output = "{\"job\":\(job)}"
            } else {
                #expect(url.path == "/api/v1/jobs/\(id.uuidString.lowercased())")
                var content = try #require(JSONSerialization.jsonObject(with: draftJSON) as? [String: Any])
                content["review"] = [["step": NSNull(), "type": "提醒", "note": "测试"]]
                let reviewed = try JSONSerialization.data(withJSONObject: content)
                output = """
                    {"job":\(job),"recipe":{"id":"\(id)","title":"食谱","schemaVersion":"v1",
                     "content":\(String(decoding: reviewed, as: UTF8.self)),"plateSeedId":"\(serverSeed)","revision":1,
                     "createdAt":"2026-10-09T12:00:00Z","updatedAt":"2026-10-09T12:00:00.123Z"}}
                    """
            }
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: request.httpMethod == "POST" ? 202 : 200, httpVersion: nil, headerFields: nil
            ))
            return (Data(output.utf8), response)
        }
        let request = CreateRecipeGenerateJobRequest(sourceText: "蛋炒饭", clientRequestId: clientID, retryOfJobId: id, plateSeedId: serverSeed)
        let summary = try await client.submitRecipeGenerate(request, deadline: .now + .seconds(2))
        #expect(summary.status == .succeeded)
        #expect(abs(summary.updatedAt.timeIntervalSince(summary.createdAt) - 0.123) < 0.0001)
        let detail = try await client.fetchJobDetail(id: id, deadline: .now + .seconds(2))
        let record = try #require(detail.recipe)
        let seed = UUID()
        let mapped = try ServerRecipeMapper.recipe(from: record, plateSeedID: seed)
        #expect(mapped.id == id && mapped.plateSeedID == serverSeed)
        #expect(mapped.createdAt == record.createdAt && mapped.updatedAt == record.updatedAt)

        for (version, draft) in [("v2", record.content), ("v1", RecipeDraft(name: "", ingredients: [], steps: []))] {
            let invalid = BackendRecipeRecord(id: id, title: "", schemaVersion: version, content: draft, plateSeedId: nil,
                                              revision: 1, createdAt: .now, updatedAt: .now)
            #expect(throws: (any Error).self) { try ServerRecipeMapper.recipe(from: invalid, plateSeedID: seed) }
        }
    }

    @Test func invalidRetryTargetClearsRetryOfJobIdForNextAttempt() async throws {
        let originalJobID = UUID()
        let failedRecord = ActiveRecipeJobRecord(
            localID: UUID(), clientRequestId: UUID(), serverJobId: originalJobID,
            plateSeedID: UUID(), sourceText: "葱油拌面", status: .failed,
            failureKind: .serverFailed, createdAt: .now, startedAt: .now, updatedAt: .now
        )
        let store = InMemoryActiveRecipeJobStore(records: [failedRecord])
        let api = FakeRecipeJobAPI(submissions: [.failure(.jobRetryNotAllowed), .success(.queued)])
        let coordinator = makeCoordinator(api: api, store: store)
        coordinator.restoreOnLaunch()
        coordinator.retryTask(id: failedRecord.localID)
        try await waitUntil { coordinator.failedTasks.first?.errorCode == "JOB_RETRY_NOT_ALLOWED" }
        let stored = try #require(try store.loadAll().first)
        #expect(stored.retryOfJobId == nil && stored.serverJobId == nil)

        coordinator.retryTask(id: failedRecord.localID)
        try await waitUntil { coordinator.activeTasks.first?.stage == .queued }
        let requests = await api.requests
        #expect(requests.count == 2)
        #expect(requests[0].retryOfJobId == originalJobID)
        #expect(requests[1].retryOfJobId == nil)
        #expect(requests[1].clientRequestId != requests[0].clientRequestId)
    }

    @Test func succeededJobWithoutRecipeStopsPollingAndAllowsRetry() async throws {
        let record = savedRecord(status: .processing, source: "糖醋里脊")
        let serverID = try #require(record.serverJobId)
        let api = FakeRecipeJobAPI()
        await api.setDetail(id: serverID, .success(.succeeded), recipe: nil)
        let store = InMemoryActiveRecipeJobStore(records: [record])
        let coordinator = makeCoordinator(api: api, store: store)
        coordinator.handleSceneBecameActive()
        try await waitUntil { coordinator.failedTasks.first?.errorCode == "INVALID_RECIPE" }
        #expect(coordinator.activeTasks.isEmpty)
        let stored = try #require(try store.loadAll().first)
        #expect(stored.serverJobId == nil && stored.retryOfJobId == nil)
    }

    private func organizingStatus(_ mode: RecipeOrganizingDeckCardView.Mode?) -> String {
        guard case let .organizing(_, _, status, _, _, _, _, _) = mode else {
            Issue.record("应显示整理卡")
            return ""
        }
        return status
    }

    private func recipeRecord(plateSeedId: UUID? = nil) -> BackendRecipeRecord {
        .init(id: UUID(), title: RecipeDraft.fixture.name, schemaVersion: "v1", content: .fixture, plateSeedId: plateSeedId,
              revision: 1, createdAt: .now, updatedAt: .now)
    }

    private func savedRecord(status: ActiveRecipeJobStatus, source: String = "番茄炒蛋") -> ActiveRecipeJobRecord {
        .init(localID: UUID(), clientRequestId: UUID(), serverJobId: status == .submitting ? nil : UUID(),
              plateSeedID: UUID(), sourceText: source, status: status,
              createdAt: .now, startedAt: .now, updatedAt: .now)
    }

    private func makeCoordinator(
        api: FakeRecipeJobAPI, store: InMemoryActiveRecipeJobStore,
        repository: InMemoryRecipeRepository = .init(),
        online: @escaping @MainActor () -> Bool = { true },
        foreground: @escaping @MainActor () -> Bool = { true }
    ) -> RecipeGenerationCoordinator {
        .init(api: api, store: store, recipeRepository: repository, isNetworkAvailable: online,
              isAppActive: foreground, pollInterval: .milliseconds(10))
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }
}

@MainActor
private final class Connectivity {
    var online: Bool
    init(online: Bool) { self.online = online }
}

private actor FakeRecipeJobAPI: RecipeJobAPIProviding {
    private var submissions: [Result<BackendJobStatus, BackendAPIError>]
    private var details: [UUID: Result<BackendJobDetailResponse, BackendAPIError>] = [:]
    private let delaySubmissions: Bool
    private var startSignal: AsyncStream<Void>.Continuation?
    private(set) var requests: [CreateRecipeGenerateJobRequest] = []
    private(set) var fetchedIDs: [UUID] = []
    private(set) var cancelledSubmission = false

    init(submissions: [Result<BackendJobStatus, BackendAPIError>] = [], delaySubmissions: Bool = false) {
        self.submissions = submissions
        self.delaySubmissions = delaySubmissions
    }

    func observeStart(_ signal: AsyncStream<Void>.Continuation) { startSignal = signal }

    func setDetail(
        id: UUID, _ status: Result<BackendJobStatus, BackendAPIError>,
        recipe: BackendRecipeRecord? = nil, message: String? = nil, attemptCount: Int = 1
    ) {
        details[id] = status.map {
            .init(
                job: summary(id: id, requestID: id, status: $0, recipe: recipe, message: message, attemptCount: attemptCount),
                recipe: recipe
            )
        }
    }

    func submitRecipeGenerate(
        _ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary {
        requests.append(request)
        startSignal?.yield(())
        if delaySubmissions {
            do { try await Task.sleep(for: .seconds(30)) }
            catch {
                cancelledSubmission = true
                throw error
            }
        }
        let status = submissions.isEmpty ? .queued : try submissions.removeFirst().get()
        return summary(id: request.clientRequestId, requestID: request.clientRequestId, status: status)
    }

    func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse {
        fetchedIDs.append(id)
        if let detail = details[id] { return try detail.get() }
        return .init(job: summary(id: id, requestID: id, status: .queued), recipe: nil)
    }

    private func summary(
        id: UUID, requestID: UUID, status: BackendJobStatus,
        recipe: BackendRecipeRecord? = nil, message: String? = nil, attemptCount: Int = 1
    ) -> BackendJobSummary {
        .init(id: id, type: "recipe_generate", status: status, clientRequestId: requestID,
              retryOfJobId: nil, resultRecipeId: recipe?.id, errorCode: nil, errorMessage: message,
              attemptCount: attemptCount, maxAttempts: 2, startedAt: .now, completedAt: nil, createdAt: .now, updatedAt: .now)
    }
}

private actor TriageRecipeJobAPI: RecipeJobAPIProviding {
    let id: UUID
    let outcome: String
    nonisolated let childID = UUID()
    private(set) var lastConfirmation: ConfirmRecipeTriageRequest?
    private(set) var triageSubmissions = 0
    private(set) var generateRequests: [CreateRecipeGenerateJobRequest] = []

    init(id: UUID, outcome: String) { self.id = id; self.outcome = outcome }

    func submitRecipeGenerate(_ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
        generateRequests.append(request)
        return summary(id: request.clientRequestId, type: "recipe_generate", status: .queued)
    }

    func submitRecipeTriage(_ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
        triageSubmissions += 1
        return summary(id: id, type: "recipe_triage", status: .queued)
    }

    func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse {
        guard id == self.id else { return .init(job: summary(id: id, type: "recipe_generate", status: .queued), recipe: nil) }
        let result = RecipeTriageResult(isRecipe: outcome != "rejected", outcome: outcome,
            rejectReason: outcome == "rejected" ? "不是食谱" : nil, truncated: false,
            autoDispatchedJobId: outcome == "auto_dispatched" ? childID : nil,
            confirmedAt: nil, confirmedClientRequestId: nil, remainingSlots: 2,
            candidates: ["cand_1", "cand_2"].map { .init(candidateId: $0, title: $0, summary: "做法", relationType: "variant") })
        return .init(job: summary(id: id, type: "recipe_triage", status: .succeeded), recipe: nil, result: .recipeTriage(result))
    }

    func confirmRecipeTriage(id: UUID, request: ConfirmRecipeTriageRequest, deadline: ContinuousClock.Instant) async throws -> ConfirmRecipeTriageResponse {
        lastConfirmation = request
        return .init(triageJobId: id, dispatchedJobs: request.selections.map {
            .init(candidateId: $0.candidateId, jobId: UUID(), title: $0.candidateId, plateSeedId: $0.plateSeedId, status: .queued)
        })
    }

    private func summary(id: UUID, type: String, status: BackendJobStatus) -> BackendJobSummary {
        .init(id: id, type: type, status: status, clientRequestId: UUID(), retryOfJobId: nil,
              resultRecipeId: nil, errorCode: nil, errorMessage: nil, attemptCount: 1, maxAttempts: 2,
              startedAt: .now, completedAt: nil, createdAt: .now, updatedAt: .now)
    }
}
