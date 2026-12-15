/**
 * [INPUT]: 依赖同步协调器、可控 API 和账号存储。
 * [OUTPUT]: 验证队列、冲突、分页和摆盘展示图的增量上传。
 * [POS]: 同步测试使用独立的内存仓库和临时账号目录。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import YouPu

@MainActor
struct RecipeSyncTests {
    @Test func consecutiveEditsKeepTheOriginalBase() throws {
        let base = try Self.recipe()
        let harness = Harness(recipes: [base])
        var previous = base
        var originalKey: UUID?
        for index in 1...5 {
            var next = previous
            next.name = "第 \(index) 次编辑"
            try harness.sync.recordRecipeUpsert(previous: previous, updated: next)
            if index == 1 { originalKey = harness.queue.first?.clientMutationId }
            previous = next
        }

        let mutation = try #require(harness.queue.first)
        #expect(harness.queue.count == 1)
        #expect(mutation.baseRevision == 1)
        #expect(try mutation.baseSnapshot == ServerRecipeMapper.toSnapshot(base))
        #expect(mutation.latestSnapshot?.content.name == previous.name)
        #expect(mutation.clientMutationId != originalKey)
        #expect(harness.sync.hasUnsyncedChanges)
        harness.sync.closeAccount()
    }

    @Test(arguments: [0, 1])
    func queuedUpsertThenDelete(revision: Int) throws {
        let recipe = try Self.recipe(revision: revision)
        let harness = Harness(recipes: revision == 0 ? [] : [recipe])
        let previous: Recipe? = revision == 0 ? nil : recipe
        try harness.sync.recordRecipeUpsert(previous: previous, updated: recipe)
        try harness.sync.recordRecipeDelete(recipe)
        if revision == 0 {
            #expect(harness.queue.isEmpty)
            #expect(!harness.sync.hasUnsyncedChanges)
        } else {
            let mutation = try #require(harness.queue.first)
            #expect(harness.queue.count == 1)
            #expect(mutation.operation == .delete)
            #expect(mutation.baseRevision == 1)
            #expect(mutation.baseSnapshot == nil && mutation.latestSnapshot == nil)
        }
        harness.sync.closeAccount()
    }

    @Test func editingWhilePushIsInFlightRebasesTheNextMutation() async throws {
        let gate = SyncGate()
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { await gate.wait() }
            return FakeSyncAPI.applied(request, revision: index + 2)
        })
        let base = try Self.recipe()
        let harness = Harness(api: api, recipes: [base])
        var first = base
        first.name = "在途版本"
        try harness.sync.recordRecipeUpsert(previous: base, updated: first)
        let original = try #require(harness.queue.first)
        let run = Task { await harness.sync.syncManually() }
        defer { harness.sync.closeAccount() }
        let started = try await Self.waitForFirstPush(api)
        guard started else {
            await gate.open()
            Issue.record("首次推送没有启动")
            return
        }

        var second = first
        second.tips = ["飞行中新增"]
        do {
            try harness.sync.recordRecipeUpsert(previous: first, updated: second)
            #expect(harness.queue.count == 2)
            #expect(harness.queue.first?.clientMutationId == original.clientMutationId)
            #expect(harness.queue.first?.latestSnapshot == original.latestSnapshot)
        } catch {
            await gate.open()
            throw error
        }

        await gate.open()
        #expect(await run.value == .succeeded)
        let pushes = await api.pushes
        #expect(pushes.count == 2)
        #expect(pushes.last?.mutations.first?.baseRevision == 2)
        #expect(try pushes.last?.mutations.first?.payload == ServerRecipeMapper.toSnapshot(second).content)
        #expect(try harness.repository.recipe(id: base.id)?.serverRevision == 3)
    }

    @Test func deletingNewRecipeWhileItsCreationIsInFlightStillPushesDelete() async throws {
        let gate = SyncGate()
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { await gate.wait() }
            return FakeSyncAPI.applied(request, revision: index + 1)
        })
        let recipe = try Self.recipe(revision: 0)
        let harness = Harness(api: api)
        try harness.sync.recordRecipeUpsert(previous: nil, updated: recipe)
        let run = Task { await harness.sync.syncManually() }
        defer { harness.sync.closeAccount() }
        let started = try await Self.waitForFirstPush(api)
        guard started else {
            await gate.open()
            Issue.record("创建请求没有启动")
            return
        }

        do {
            var edited = recipe
            edited.name = "稍后删除"
            try harness.sync.recordRecipeUpsert(previous: recipe, updated: edited)
            _ = try harness.repository.deleteRecipe(id: recipe.id, cookingListRepository: harness.cookingList) {
                try harness.sync.recordRecipeDelete($0)
            }
        } catch {
            await gate.open()
            throw error
        }
        await gate.open()
        #expect(await run.value == .succeeded)
        let pushes = await api.pushes
        #expect(pushes.map { $0.mutations[0].operation } == [.upsert, .delete])
        #expect(pushes.last?.mutations.first?.baseRevision == 1)
    }

    @Test func unconnectedFirstPushLeavesLaterEditsInOneMutation() async throws {
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { throw BackendAPIError.networkUnavailable }
            return FakeSyncAPI.applied(request, revision: 2)
        })
        let base = try Self.recipe()
        let harness = Harness(api: api, recipes: [base])
        defer { harness.sync.closeAccount() }
        var previous = base
        for index in 1...3 {
            var edit = previous
            edit.name = "第 \(index) 次编辑"
            try harness.sync.recordRecipeUpsert(previous: previous, updated: edit)
            if index == 1 {
                #expect(await harness.sync.syncManually() == .failed(message: String(localized: "settings.sync.error.offline")))
                #expect(harness.queue.first?.awaitingAcknowledgment == false)
            }
            #expect(harness.sync.pendingCount == 1)
            previous = edit
        }

        harness.sync.handleNetworkRestored()
        #expect(await harness.sync.syncManually() == .succeeded)
        let sent = await api.pushes.dropFirst().flatMap(\.mutations)
        #expect(sent.map(\.operation) == [.upsert])
        #expect(try sent.first?.payload == ServerRecipeMapper.toSnapshot(previous).content)
    }

    @Test func weakNetworkReplayKeepsClientMutationIdWithoutNewEdit() async throws {
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { throw BackendAPIError.timeout }
            return FakeSyncAPI.applied(request, revision: 2)
        })
        let base = try Self.recipe()
        let harness = Harness(api: api, recipes: [base])
        defer { harness.sync.closeAccount() }
        var first = base
        first.name = "首次提交"
        try harness.sync.recordRecipeUpsert(previous: base, updated: first)
        if case .succeeded = await harness.sync.syncManually() { Issue.record("超时应失败并保留原变更") }
        let original = try #require(harness.queue.first)
        #expect(original.awaitingAcknowledgment)

        #expect(await harness.sync.syncManually() == .succeeded)
        let pushes = await api.pushes
        #expect(pushes.count == 2)
        #expect(pushes[0].mutations.first?.clientMutationId == pushes[1].mutations.first?.clientMutationId)
        #expect(pushes[0].mutations.first?.payload == pushes[1].mutations.first?.payload)
    }

    @Test func inFlightTimeoutCompactsSubsequentEditsIntoSingleMutation() async throws {
        let gate = SyncGate()
        let base = try Self.recipe()
        var first = base
        first.name = "第 1 次编辑"
        let firstSnapshot = try ServerRecipeMapper.toSnapshot(first)
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 {
                await gate.wait()
                throw BackendAPIError.timeout
            }
            if index == 1 {
                // 模拟极极端情况：上次超时的第 1 次请求其实已被服务端落库为 rev=2
                let mutation = request.mutations[0]
                return .init(results: [.init(
                    clientMutationId: mutation.clientMutationId, entityType: .recipe, entityId: mutation.entityId,
                    status: .conflict(serverRecord: .init(
                        revision: 2, syncSeq: 2, updatedAt: Date(timeIntervalSince1970: 2_000),
                        deletedAt: nil, plateSeedId: firstSnapshot.plateSeedID, data: firstSnapshot.content
                    ))
                )])
            }
            return FakeSyncAPI.applied(request, revision: 3)
        })
        let harness = Harness(api: api, recipes: [base])
        defer { harness.sync.closeAccount() }

        try harness.sync.recordRecipeUpsert(previous: base, updated: first)
        let pendingRun = Task { await harness.sync.syncManually() }
        let started = try await Self.waitForFirstPush(api)
        guard started else {
            await gate.open()
            Issue.record("首次推送未启动")
            return
        }

        // 在第 1 次推送尚在途挂起期间连续修改第 2、3 次
        var second = first
        second.name = "第 2 次编辑"
        try harness.sync.recordRecipeUpsert(previous: first, updated: second)
        var third = second
        third.name = "第 3 次编辑"
        try harness.sync.recordRecipeUpsert(previous: second, updated: third)

        await gate.open()
        if case .succeeded = await pendingRun.value { Issue.record("超时请求应失败") }

        // 失败退出后应自动折叠为 1 条最新快照，保留最初 baseRevision 与 baseSnapshot
        #expect(harness.sync.pendingCount == 1)
        let compacted = try #require(harness.queue.first)
        #expect(compacted.baseRevision == 1)
        #expect(try compacted.baseSnapshot == ServerRecipeMapper.toSnapshot(base))
        #expect(try compacted.latestSnapshot == ServerRecipeMapper.toSnapshot(third))

        // 恢复联网后通过冲突三路合并无损收敛到第 3 次编辑
        #expect(await harness.sync.syncManually() == .succeeded)
        let finalPushed = await api.pushes.last?.mutations.first
        #expect(finalPushed?.baseRevision == 2)
        #expect(finalPushed?.payload?.name == "第 3 次编辑")
        #expect(try harness.repository.recipe(id: base.id)?.name == "第 3 次编辑")
    }

    @Test func timedOutOfflineCreateFollowedByDeleteDoesNotCancelOut() async throws {
        let created = try Self.recipe(revision: 0)
        let createdSnapshot = try ServerRecipeMapper.toSnapshot(created)
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { throw BackendAPIError.timeout }
            if index == 1 {
                // 模拟首次新建超时但其实已在服务端落库为 rev=1
                let mutation = request.mutations[0]
                return .init(results: [.init(
                    clientMutationId: mutation.clientMutationId, entityType: .recipe, entityId: mutation.entityId,
                    status: .conflict(serverRecord: .init(
                        revision: 1, syncSeq: 1, updatedAt: Date(timeIntervalSince1970: 1_500),
                        deletedAt: nil, plateSeedId: createdSnapshot.plateSeedID, data: createdSnapshot.content
                    ))
                )])
            }
            return FakeSyncAPI.applied(request, revision: 2)
        })
        let harness = Harness(api: api)
        defer { harness.sync.closeAccount() }

        try harness.sync.recordRecipeUpsert(previous: nil, updated: created)
        if case .succeeded = await harness.sync.syncManually() { Issue.record("新建超时应保留待确认标记") }
        #expect(harness.queue.first?.awaitingAcknowledgment == true)

        try harness.sync.recordRecipeDelete(created)
        #expect(harness.sync.pendingCount == 1)
        #expect(harness.queue.first?.operation == .delete)

        #expect(await harness.sync.syncManually() == .succeeded)
        let lastMutation = await api.pushes.last?.mutations.first
        #expect(lastMutation?.operation == .delete)
        #expect(lastMutation?.baseRevision == 1)
    }

    @Test func mixedValidationFailurePreservesEarlierAcknowledgment() async throws {
        let created = try Self.recipe(revision: 0)
        let invalid = try Self.recipe(revision: 0)
        let api = FakeSyncAPI(push: { request, index in
            if request.mutations.count > 1 || request.mutations.first?.entityId == invalid.id {
                throw BackendAPIError.validationError(message: "字段不合规")
            }
            if index == 0 || index == 2 { throw BackendAPIError.timeout }
            return FakeSyncAPI.applied(request, revision: 1)
        })
        let harness = Harness(api: api)
        defer { harness.sync.closeAccount() }

        try harness.sync.recordRecipeUpsert(previous: nil, updated: created)
        _ = await harness.sync.syncManually()
        let original = try #require(harness.queue.first)
        #expect(original.awaitingAcknowledgment)

        try harness.sync.recordRecipeUpsert(previous: nil, updated: invalid)
        _ = await harness.sync.syncManually()
        #expect(await api.pushes.map { $0.mutations.count } == [1, 2, 1])
        #expect(harness.queue.first?.awaitingAcknowledgment == true)
        #expect(harness.queue.last?.awaitingAcknowledgment == false)
        #expect(harness.queue.first?.clientMutationId == original.clientMutationId)

        _ = await harness.sync.syncManually()
        let singleRecipePushes = await api.pushes.filter { $0.mutations.count == 1 }
            .flatMap(\.mutations).filter { $0.entityId == created.id }
        #expect(singleRecipePushes.count == 3)
        #expect(singleRecipePushes.allSatisfy {
            $0.clientMutationId == original.clientMutationId && $0.payload == original.latestSnapshot?.content
        })
        #expect(harness.queue.map(\.entityId) == [invalid.id])
        #expect(harness.queue.first?.state == .failed(code: "VALIDATION_ERROR", message: "字段不合规"))
    }

    @Test func conflictMergesDistinctIngredientsAndUses() async throws {
        var base = try Self.recipe()
        var draft = try ServerRecipeMapper.toSnapshot(base).content
        let firstStep = try #require(draft.steps.first?.step)
        let secondStep = "调味出锅"
        draft.steps.append(.init(order: draft.steps.count + 1, step: secondStep, details: "加盐翻炒出锅", timers: [], highlights: [], tips: []))
        draft.ingredients = [
            .init(name: "番茄", category: "vegetables", emoji: "🍅", isEstimated: false, substitutes: [],
                  uses: [.init(at: firstStep, quantityValue: 6, unit: "个", anchor: "番茄", quantityModifier: nil)], role: "main"),
            .init(name: "鸡蛋", category: "eggs", emoji: "🥚", isEstimated: false, substitutes: [],
                  uses: [.init(at: firstStep, quantityValue: 4, unit: "个", anchor: "鸡蛋", quantityModifier: nil)], role: "main"),
            .init(name: "盐", category: "seasonings_spices", emoji: "🧂", isEstimated: false, substitutes: [],
                  uses: [
                    .init(at: firstStep, quantityValue: 1, unit: "g", anchor: "盐", quantityModifier: nil),
                    .init(at: secondStep, quantityValue: 1, unit: "g", anchor: "盐", quantityModifier: nil),
                  ], role: "seasoning")
        ]
        base = try ServerRecipeMapper.recipe(
            entityId: base.id,
            from: .init(revision: 1, syncSeq: 1, updatedAt: Date(timeIntervalSince1970: 1_000), deletedAt: nil, plateSeedId: base.plateSeedID, data: draft),
            existing: nil
        )
        let original = try ServerRecipeMapper.toSnapshot(base)

        // 设备 A（真机）：鸡蛋 4->6，盐@firstStep 1->2
        var localDraft = original.content
        localDraft.ingredients[1].uses[0].quantityValue = 6
        localDraft.ingredients[2].uses[0].quantityValue = 2
        let localRecipe = try ServerRecipeMapper.recipe(
            entityId: base.id,
            from: .init(revision: 1, syncSeq: 1, updatedAt: base.updatedAt, deletedAt: nil, plateSeedId: base.plateSeedID, data: localDraft),
            existing: base
        )

        // 设备 B（模拟器）：番茄 6->8，盐@secondStep 1->1.5
        var serverDraft = original.content
        serverDraft.ingredients[0].uses[0].quantityValue = 8
        serverDraft.ingredients[2].uses[1].quantityValue = 1.5
        let remoteDraft = serverDraft

        let api = FakeSyncAPI(push: { request, index in
            let mutation = request.mutations[0]
            if index == 0 {
                return .init(results: [.init(
                    clientMutationId: mutation.clientMutationId, entityType: .recipe, entityId: mutation.entityId,
                    status: .conflict(serverRecord: .init(
                        revision: 2, syncSeq: 2, updatedAt: Date(timeIntervalSince1970: 2_000),
                        deletedAt: nil, plateSeedId: original.plateSeedID, data: remoteDraft
                    ))
                )])
            }
            return FakeSyncAPI.applied(request, revision: 3)
        })
        let harness = Harness(api: api, recipes: [base])
        defer { harness.sync.closeAccount() }

        try harness.sync.recordRecipeUpsert(previous: base, updated: localRecipe)
        #expect(await harness.sync.syncManually() == .succeeded)

        let pushed = try #require(await api.pushes.last?.mutations.first?.payload)
        #expect(pushed.ingredients[0].uses[0].quantityValue == 8)   // 保留设备 B 对番茄的修改
        #expect(pushed.ingredients[1].uses[0].quantityValue == 6)   // 保留设备 A 对鸡蛋的修改
        #expect(pushed.ingredients[2].uses[0].quantityValue == 2)   // 保留设备 A 对盐步骤1的修改
        #expect(pushed.ingredients[2].uses[1].quantityValue == 1.5) // 保留设备 B 对盐步骤2的修改

        let saved = try #require(try harness.repository.recipe(id: base.id))
        #expect(saved.serverRevision == 3)
        #expect(saved.ingredients[0].uses[0].quantityValue == 8)
        #expect(saved.ingredients[1].uses[0].quantityValue == 6)
    }

    @Test func conflictOverwritesOnlyCollidingIngredientUse() async throws {
        var base = try Self.recipe()
        var draft = try ServerRecipeMapper.toSnapshot(base).content
        let step = try #require(draft.steps.first?.step)
        draft.ingredients = [
            .init(name: "番茄", category: "vegetables", emoji: "🍅", isEstimated: false, substitutes: [],
                  uses: [.init(at: step, quantityValue: 6, unit: "个", anchor: "番茄", quantityModifier: nil)], role: "main"),
            .init(name: "鸡蛋", category: "eggs", emoji: "🥚", isEstimated: false, substitutes: [],
                  uses: [.init(at: step, quantityValue: 4, unit: "个", anchor: "鸡蛋", quantityModifier: nil)], role: "main")
        ]
        base = try ServerRecipeMapper.recipe(
            entityId: base.id,
            from: .init(revision: 1, syncSeq: 1, updatedAt: Date(timeIntervalSince1970: 1_000), deletedAt: nil, plateSeedId: base.plateSeedID, data: draft),
            existing: nil
        )
        let original = try ServerRecipeMapper.toSnapshot(base)

        var local = original
        local.content.ingredients[1].uses[0].quantityValue = 6 // 撞车：本地把鸡蛋改 6

        var server = original
        server.content.ingredients[0].uses[0].quantityValue = 8 // 不撞车：服务端把番茄改 8
        server.content.ingredients[1].uses[0].quantityValue = 5 // 撞车：服务端把鸡蛋改 5

        let merged = RecipeThreeWayMerger.merge(base: original, local: local, server: server, entityId: base.id)
        #expect(merged.content.ingredients[0].uses[0].quantityValue == 8)
        #expect(merged.content.ingredients[1].uses[0].quantityValue == 6)
    }

    enum ConflictScenario: CaseIterable {
        case distinctFields, sameField, brokenStepReference
    }

    @Test(arguments: ConflictScenario.allCases)
    func conflictMergesAndRetries(scenario: ConflictScenario) async throws {
        let base = try Self.recipe()
        let original = try ServerRecipeMapper.toSnapshot(base)
        var local = original
        var server = original
        var expected = original
        switch scenario {
        case .distinctFields:
            local.content.tips = ["本机贴士"]
            server.content.name = "云端菜名"
            expected.content.tips = local.content.tips
            expected.content.name = server.content.name
        case .sameField:
            local.content.name = "本机菜名"
            server.content.name = "云端菜名"
            expected = local
        case .brokenStepReference:
            local.content.ingredients[0].uses[0].quantityValue = 3
            server.content.steps[0].step = "新步骤"
            server.content.ingredients[0].uses[0].at = "新步骤"
            server.content.equipment[0].uses[0].at = "新步骤"
            server.content.tools[0].uses[0].at = "新步骤"
            // 本机改动落在器具，合并云端步骤后会引用旧名。
            local.content.tools[0].uses[0].anchor = "新锚点"
            expected = local
        }
        let remote = Self.record(server.content, revision: 2, seq: 12, seed: server.plateSeedID)
        let accepted = Self.record(expected.content, revision: 3, seq: 13, seed: expected.plateSeedID)
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { return .init(results: [FakeSyncAPI.result(request.mutations[0], .conflict(serverRecord: remote))]) }
            return FakeSyncAPI.applied(request, revision: 3)
        }, pull: { cursor, _ in
            .init(changes: [.init(entityType: .recipe, entityId: base.id, record: accepted)],
                  nextCursor: max(cursor, 13), hasMore: false)
        })
        let harness = Harness(api: api, recipes: [base])
        let edited = try ServerRecipeMapper.recipe(
            entityId: base.id, from: Self.record(local.content, revision: 1, seq: 1, seed: local.plateSeedID),
            existing: base
        )
        try harness.sync.recordRecipeUpsert(previous: base, updated: edited)
        defer { harness.sync.closeAccount() }
        #expect(await harness.sync.syncManually() == .succeeded)
        let histories = await api.pushes
        #expect(histories.count == 2)
        #expect(histories.first?.mutations.first?.clientMutationId != histories.last?.mutations.first?.clientMutationId)
        #expect(histories.last?.mutations.first?.baseRevision == 2)
        #expect(histories.last?.mutations.first?.payload == expected.content)
        let actual = try #require(try harness.repository.recipe(id: base.id))
        #expect(try ServerRecipeMapper.toSnapshot(actual) == expected)
        #expect(actual.updatedAt == accepted.updatedAt)
    }

    @Test func editAfterConflictAcknowledgmentKeepsTheMergedServerFields() async throws {
        let gate = SyncGate()
        let base = try Self.recipe()
        let remote = Self.record(Self.draft(name: "云端新菜名"), revision: 2, seq: 2)
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { return .init(results: [FakeSyncAPI.result(request.mutations[0], .conflict(serverRecord: remote))]) }
            return FakeSyncAPI.applied(request, revision: index + 2)
        }, pull: { cursor, _ in
            await gate.wait()
            return .init(changes: [], nextCursor: cursor, hasMore: false)
        })
        let harness = Harness(api: api, recipes: [base])
        defer { harness.sync.closeAccount() }
        var edit = base
        edit.tips = ["离线贴士"]
        try harness.sync.recordRecipeUpsert(previous: base, updated: edit)
        let run = Task { await harness.sync.syncManually() }
        for _ in 0..<200 {
            if await !api.cursors.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await !api.cursors.isEmpty)
        #expect(harness.sync.hasUnsyncedChanges)

        do {
            let current = try #require(try harness.repository.recipe(id: base.id))
            #expect(current.name == "云端新菜名")
            #expect(current.serverRevision == 3 && current.updatedAt == base.updatedAt)
            var next = current
            next.flavor.taste = "淡"
            try harness.sync.recordRecipeUpsert(previous: current, updated: next)
            harness.sync.handleSceneBecameActive()
        } catch {
            await gate.open()
            throw error
        }
        await gate.open()
        #expect(await run.value == .succeeded)
        let last = await api.pushes.last?.mutations.first
        #expect(last?.baseRevision == 3)
        #expect(last?.payload?.name == "云端新菜名")
        #expect(last?.payload?.tips == ["离线贴士"])
        #expect(last?.payload?.flavor.taste == "淡")
    }

    nonisolated static func draft(name: String = "蒸蛋") -> RecipeDraft {
        .init(id: "源内容", name: name, cuisineTags: ["家常"], category: "eggs_legumes", season: ["春"],
              cookingMethods: ["steam"], difficulty: "简单",
              time: .init(stated: .init(minutes: 8, text: "8 分钟"), stepsActiveMinutes: 2,
                          stepsWaitMinutes: 6, basis: "原文"),
              servings: .init(stated: "两人", estimatedPeople: 2),
              equipment: [.init(name: "蒸锅", required: true, uses: [.init(at: "蒸蛋", anchor: nil)])],
              ingredients: [.init(name: "蛋", category: "eggs",
                                  uses: [.init(at: "蒸蛋", quantityValue: 2, unit: "个")])],
              flavor: .init(taste: "鲜", mouthfeel: "滑"),
              tools: [.init(name: "勺", uses: [.init(at: "蒸蛋", anchor: nil)])],
              preparation: [.init(step: "调匀", details: "打匀蛋液")],
              steps: [.init(step: "蒸蛋", details: "放入蒸锅",
                            timers: [.init(label: "蒸制", seconds: 480, text: "8 分钟")])],
              tips: ["可加葱"],
              review: [.init(step: nil, type: .reminder, note: "盖严")])
    }

    static func recipe(revision: Int = 1) throws -> Recipe {
        var recipe = try Recipe(confirmedDraft: draft(), timestamp: Date(timeIntervalSince1970: 1))
        recipe.serverRevision = revision == 0 ? nil : revision
        return recipe
    }

    nonisolated static func record(
        _ draft: RecipeDraft?, revision: Int, seq: Int64, seed: UUID? = nil
    ) -> SyncServerRecipeRecord {
        let date = Date(timeIntervalSince1970: Double(seq))
        return .init(revision: revision, syncSeq: seq, updatedAt: date,
                     deletedAt: draft == nil ? date : nil, plateSeedId: seed, data: draft)
    }

    static func waitForFirstPush(_ api: FakeSyncAPI) async throws -> Bool {
        for _ in 0..<200 {
            if await !api.pushes.isEmpty { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @MainActor
    struct Harness {
        let repository: InMemoryRecipeRepository
        let cookingList = InMemoryCookingListRepository()
        let pending = InMemoryAccountPendingSyncStore()
        let cursor = InMemorySyncCursorStore()
        let sync: SyncCoordinator

        var queue: [PendingSyncMutation] { pending.records(for: "test") }

        init(api: FakeSyncAPI = FakeSyncAPI(), recipes: [Recipe] = []) {
            repository = InMemoryRecipeRepository(recipes: recipes)
            sync = SyncCoordinator(userId: "test", api: api, pendingStore: pending, cursorStore: cursor,
                                   repository: repository, cookingList: cookingList)
        }
    }
}

actor FakeSyncAPI: SyncAPIProviding {
    private(set) var pushes: [SyncPushRequest] = []
    private(set) var cursors: [Int64] = []
    private let respondToPush: @Sendable (SyncPushRequest, Int) async throws -> SyncPushResponse
    private let respondToPull: @Sendable (Int64, Int) async throws -> SyncPullResponse

    init(
        push: @escaping @Sendable (SyncPushRequest, Int) async throws -> SyncPushResponse = {
            FakeSyncAPI.applied($0, revision: $1 + 2)
        },
        pull: @escaping @Sendable (Int64, Int) async throws -> SyncPullResponse = { cursor, _ in
            .init(changes: [], nextCursor: cursor, hasMore: false)
        }
    ) {
        self.respondToPush = push
        self.respondToPull = pull
    }

    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        let index = pushes.count
        pushes.append(request)
        return try await respondToPush(request, index)
    }

    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
        cursors.append(cursor)
        return try await respondToPull(cursor, limit)
    }

    static func applied(_ request: SyncPushRequest, revision: Int) -> SyncPushResponse {
        .init(results: request.mutations.map { result($0, .applied(revision: revision, syncSeq: Int64(revision))) })
    }

    static func result(_ mutation: SyncPushMutationDTO, _ status: SyncPushResultItem.Status) -> SyncPushResultItem {
        .init(clientMutationId: mutation.clientMutationId, entityType: mutation.entityType,
              entityId: mutation.entityId, status: status)
    }
}

actor SyncGate {
    private(set) var isOpen = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func open() {
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}
