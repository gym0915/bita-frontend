/**
 * [INPUT]: 依赖同步协调器、可控 API 和账号存储。
 * [OUTPUT]: 验证队列、冲突、分页和摆盘展示图的增量上传。
 * [POS]: 同步测试使用独立的内存仓库和临时账号目录。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import YouPu

extension RecipeSyncTests {
    @Test func serverTombstoneRemovesRecipeAndCookingListReference() async throws {
        let base = try Self.recipe()
        let tombstone = Self.record(nil, revision: 2, seq: 4)
        let api = FakeSyncAPI(push: { request, _ in
            .init(results: [FakeSyncAPI.result(request.mutations[0], .conflict(serverRecord: tombstone))])
        })
        let harness = Harness(api: api, recipes: [base])
        var list = CookingList()
        _ = list.add(recipe: base)
        try harness.cookingList.save(list)
        var local = base
        local.name = "离线编辑"
        try harness.sync.recordRecipeUpsert(previous: base, updated: local)
        defer { harness.sync.closeAccount() }
        #expect(await harness.sync.syncManually() == .succeeded)
        #expect(await api.pushes.count == 1)
        #expect(try harness.repository.recipe(id: base.id) == nil)
        #expect(try !harness.cookingList.load().contains(recipeID: base.id))
        #expect(harness.queue.isEmpty)
    }

    @Test func localDeleteRetriesAgainstNewerServerRevision() async throws {
        let remote = Self.record(Self.draft(), revision: 3, seq: 12)
        let api = FakeSyncAPI(push: { request, index in
            if index == 0 { return .init(results: [FakeSyncAPI.result(request.mutations[0], .conflict(serverRecord: remote))]) }
            return FakeSyncAPI.applied(request, revision: 4)
        })
        let harness = Harness(api: api)
        try harness.sync.recordRecipeDelete(Self.recipe())
        defer { harness.sync.closeAccount() }
        #expect(await harness.sync.syncManually() == .succeeded)
        let pushes = await api.pushes
        #expect(pushes.map { $0.mutations[0].baseRevision } == [1, 3])
        #expect(pushes.allSatisfy { $0.mutations[0].operation == .delete && $0.mutations[0].payload == nil })
        #expect(pushes.first?.mutations.first?.clientMutationId != pushes.last?.mutations.first?.clientMutationId)
    }

    @Test func conflictRetriesStopAfterThreeAttempts() async throws {
        let api = FakeSyncAPI(push: { request, index in
            let remote = Self.record(Self.draft(), revision: index + 2, seq: Int64(index + 2))
            return .init(results: [FakeSyncAPI.result(request.mutations[0], .conflict(serverRecord: remote))])
        })
        let harness = Harness(api: api)
        try harness.sync.recordRecipeDelete(Self.recipe())
        defer { harness.sync.closeAccount() }
        let outcome = await harness.sync.syncManually()
        if case .succeeded = outcome { Issue.record("持续冲突应进入失败队列") }
        #expect(await api.pushes.count == 4)
        #expect(harness.queue.first?.state == .failed(code: "CONFLICT_RETRY_LIMIT", message: nil))
    }

    @Test func invalidBatchSplitsAndQuarantinesOnlyTheBadRecipe() async throws {
        let recipes = try (0..<3).map { _ in try Self.recipe(revision: 0) }
        let badID = recipes[1].id
        let api = FakeSyncAPI(push: { request, _ in
            if request.mutations.count > 1 || request.mutations.first?.entityId == badID {
                throw BackendAPIError.validationError(message: "字段不合规")
            }
            return FakeSyncAPI.applied(request, revision: 1)
        })
        let harness = Harness(api: api)
        for recipe in recipes { try harness.sync.recordRecipeUpsert(previous: nil, updated: recipe) }
        defer { harness.sync.closeAccount() }

        let outcome = await harness.sync.syncManually()
        if case .succeeded = outcome { Issue.record("失败项应保留为未同步") }
        #expect(await api.pushes.map { $0.mutations.count } == [3, 1, 1, 1])
        #expect(harness.sync.pendingCount == 0)
        #expect(harness.sync.failedCount == 1)
        #expect(harness.queue.first?.entityId == badID)
        #expect(harness.queue.first?.state == .failed(code: "VALIDATION_ERROR", message: "字段不合规"))
        #expect(try harness.repository.recipe(id: recipes[0].id)?.serverRevision == 1)
        #expect(try harness.repository.recipe(id: recipes[2].id)?.serverRevision == 1)
    }

    @Test func rejectedMissingDeleteClearsButRejectedUpsertRemains() async throws {
        let api = FakeSyncAPI(push: { request, _ in
            .init(results: request.mutations.map { FakeSyncAPI.result($0, .rejected(reason: .notFound)) })
        })
        let deleted = try Self.recipe()
        let edited = try Self.recipe()
        let harness = Harness(api: api, recipes: [edited])
        defer { harness.sync.closeAccount() }
        try harness.sync.recordRecipeDelete(deleted)
        try harness.sync.recordRecipeUpsert(previous: edited, updated: edited)
        _ = await harness.sync.syncManually()
        #expect(harness.queue.map(\.entityId) == [edited.id])
        #expect(harness.queue.first?.state == .failed(code: "not_found", message: nil))
    }

    @Test func pullPagesClearMediaAndSkipFailedLocalEdits() async throws {
        var photo = try Self.recipe()
        photo.plateSeedID = UUID()
        photo.imagePath = "封面"
        photo.originalImagePath = "原图"
        photo.croppedImagePath = "裁剪"
        photo.foregroundImagePath = "前景"
        photo.visionStickerImagePath = "贴纸"
        photo.pendingStickerBounds = CGRect(x: 1, y: 2, width: 3, height: 4)
        photo.foodImagePath = "菜品"
        photo.vesselID = "本机器皿"
        photo.platePlacement = .init(foodScale: 1, offsetX: 0.25, offsetY: 0, plateAngle: 0)
        photo.platableAnalysis = .init(isPlatable: true, subjectPoints: nil, imageWidth: 5, imageHeight: 6,
                                      promptVersion: "v1", edible: true, negativePoints: [])
        let photoID = photo.id
        var locallyEdited = try Self.recipe()
        locallyEdited.name = "本机草稿"
        let localID = locallyEdited.id
        let tombstoneRecipe = try Self.recipe()
        let remote = Self.record(Self.draft(name: "云端修改"), revision: 2, seq: 5)
        let protected = Self.record(Self.draft(name: "保持本机修改"), revision: 2, seq: 8)
        let tombstone = Self.record(nil, revision: 2, seq: 9)
        let api = FakeSyncAPI(push: { request, _ in
            .init(results: request.mutations.map { FakeSyncAPI.result($0, .rejected(reason: .entityOwnershipConflict)) })
        }, pull: { cursor, limit in
            #expect(limit == 100)
            if cursor == 0 {
                return .init(changes: [.init(entityType: .recipe, entityId: photoID, record: remote)],
                             nextCursor: 5, hasMore: true)
            }
            return .init(changes: [
                .init(entityType: .recipe, entityId: localID, record: protected),
                .init(entityType: .recipe, entityId: tombstoneRecipe.id, record: tombstone)
            ], nextCursor: 9, hasMore: false)
        })

        let harness = Harness(api: api, recipes: [photo, locallyEdited, tombstoneRecipe])
        var list = CookingList()
        _ = list.add(recipe: tombstoneRecipe)
        try harness.cookingList.save(list)
        try harness.sync.recordRecipeUpsert(previous: locallyEdited, updated: locallyEdited)
        defer { harness.sync.closeAccount() }
        _ = await harness.sync.syncManually()
        #expect(await api.cursors == [0, 5])
        #expect(harness.cursor.loadCursor() == 9 && harness.sync.currentCursor == 9)
        #expect(harness.sync.failedCount == 1)

        let stored = try #require(try harness.repository.recipe(id: photoID))
        #expect(stored.name == "云端修改")
        #expect(stored.serverRevision == 2)
        #expect(stored.createdAt == photo.createdAt && stored.updatedAt == remote.updatedAt)
        #expect(stored.plateSeedID == remote.plateSeedId)
        #expect(stored.imagePaths.isEmpty && stored.syncedImages.isEmpty)
        #expect(stored.pendingStickerBounds == nil && stored.platableAnalysis == nil)
        #expect(stored.platePlacement == nil && stored.vesselID == nil)
        #expect(try harness.repository.recipe(id: localID) == locallyEdited)
        #expect(try harness.repository.recipe(id: tombstoneRecipe.id) == nil)
        #expect(try !harness.cookingList.load().contains(recipeID: tombstoneRecipe.id))
    }

    @Test func localDatabaseFailureKeepsCursorAtPreviousCompletePage() async throws {
        let first = Self.record(Self.draft(), revision: 1, seq: 11)
        let tombstone = Self.record(nil, revision: 2, seq: 12)
        let id = UUID()
        let deleted = try Self.recipe()
        let api = FakeSyncAPI(pull: { cursor, _ in
            if cursor == 9 {
                return .init(changes: [.init(entityType: .recipe, entityId: id, record: first)],
                             nextCursor: 11, hasMore: true)
            }
            return .init(changes: [.init(entityType: .recipe, entityId: deleted.id, record: tombstone)],
                         nextCursor: 12, hasMore: false)
        })
        let repository = InMemoryRecipeRepository(recipes: [deleted], deleteError: .saveFailed)
        let cursor = InMemorySyncCursorStore(cursor: 9)
        let sync = SyncCoordinator(userId: "test", api: api, pendingStore: InMemoryAccountPendingSyncStore(),
                                   cursorStore: cursor, repository: repository,
                                   cookingList: InMemoryCookingListRepository())
        defer { sync.closeAccount() }
        let outcome = await sync.syncManually()
        if case .succeeded = outcome { Issue.record("落库失败应返回失败") }
        #expect(await api.cursors == [9, 11])
        #expect(cursor.loadCursor() == 11 && sync.currentCursor == 11)
        #expect(try repository.recipe(id: id)?.createdAt == first.updatedAt)
        #expect(try repository.recipe(id: deleted.id) != nil)
        #expect(sync.hasUnsyncedChanges)
    }

    @Test func failedPreflightDoesNotWriteRecipeOrQueue() throws {
        let base = try Self.recipe()
        let harness = Harness(recipes: [base])
        defer { harness.sync.closeAccount() }
        var invalid = base
        invalid.ingredients[0].uses[0].at = "不存在的步骤"
        #expect(throws: RecipeDraftValidationError.invalidSyncContent) {
            try harness.sync.recordRecipeUpsert(previous: base, updated: invalid)
        }
        #expect(harness.queue.isEmpty)
        #expect(try harness.repository.recipe(id: base.id) == base)
    }

    @Test(arguments: [false, true])
    func expiredSessionPreservesQueueAndCursorAndDoesNotCrossAccounts(revokedDuringPush: Bool) async throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let layout = AccountStorageLayout(userId: "A", applicationSupport: support)
        let otherLayout = AccountStorageLayout(userId: "B", applicationSupport: support)
        let pending = FileAccountPendingSyncStore(applicationSupport: support)
        let cursor = FileSyncCursorStore(fileURL: layout.syncCursor)
        let otherCursor = FileSyncCursorStore(fileURL: otherLayout.syncCursor)
        try cursor.saveCursor(19)
        let api = FakeSyncAPI(push: { request, _ in
            if revokedDuringPush { throw BackendAPIError.sessionRevoked }
            return FakeSyncAPI.applied(request, revision: 2)
        }, pull: { _, _ in throw BackendAPIError.sessionRevoked })
        let base = try Self.recipe()
        let repository = InMemoryRecipeRepository(recipes: [base])
        var updated = base
        updated.name = "未同步编辑"
        try repository.save(updated)
        let mutation = PendingSyncMutation(
            entityId: base.id, operation: .upsert, baseRevision: 1,
            baseSnapshot: try ServerRecipeMapper.toSnapshot(base),
            latestSnapshot: try ServerRecipeMapper.toSnapshot(updated),
            state: revokedDuringPush ? .queued : .failed(code: "VALIDATION_ERROR", message: nil)
        )
        try pending.save([mutation], for: "A")
        let queueFile = try Data(contentsOf: layout.pendingSync)
        let cursorFile = try Data(contentsOf: layout.syncCursor)
        var invalidations = 0
        let sync = SyncCoordinator(userId: "A", api: api, pendingStore: pending, cursorStore: cursor,
                                   repository: repository, cookingList: InMemoryCookingListRepository(),
                                   onSessionInvalidated: { invalidations += 1 })
        defer { sync.closeAccount() }
        sync.syncOnLaunch()
        for _ in 0..<200 {
            if invalidations != 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(invalidations == 1)
        #expect(try Data(contentsOf: layout.pendingSync) == queueFile)
        #expect(try Data(contentsOf: layout.syncCursor) == cursorFile)
        #expect(await api.cursors == (revokedDuringPush ? [] : [19]))
        #expect(sync.hasUnsyncedChanges)
        #expect(try repository.recipe(id: base.id)?.name == updated.name)

        let otherRepository = InMemoryRecipeRepository()
        let other = SyncCoordinator(userId: "B", api: FakeSyncAPI(), pendingStore: pending, cursorStore: otherCursor,
                                    repository: otherRepository, cookingList: InMemoryCookingListRepository())
        #expect(!other.hasUnsyncedChanges && other.currentCursor == 0)
        #expect(try otherRepository.recipe(id: base.id) == nil)
        #expect(try pending.records(for: "B").isEmpty)
        other.closeAccount()
    }

    @Test func closingDuringPushIgnoresLateResponseAndKeepsTheMutation() async throws {
        let gate = SyncGate()
        let api = FakeSyncAPI(push: { request, _ in
            await gate.wait()
            #expect(Task.isCancelled)
            return FakeSyncAPI.applied(request, revision: 2)
        })
        let base = try Self.recipe()
        let harness = Harness(api: api, recipes: [base])
        var updated = base
        updated.name = "关闭前的编辑"
        try harness.sync.recordRecipeUpsert(previous: base, updated: updated)
        let run = Task { await harness.sync.syncManually() }
        let started = try await Self.waitForFirstPush(api)
        if !started { Issue.record("关闭账号前未发起推送") }
        let queue = harness.queue
        harness.sync.closeAccount()
        await gate.open()
        _ = await run.value
        #expect(!harness.sync.isSyncing)
        #expect(harness.queue == queue)
        #expect(try harness.repository.recipe(id: base.id)?.serverRevision == 1)
        #expect(await api.cursors.isEmpty)
    }

    @Test func recipePresentationBindsOnlyItsSource() throws {
        let roles: [MediaPurpose] = [.original, .display, .edible, .crop, .visionSticker, .foreground]
        for source in [MediaPurpose.original, .display, .edible] {
            var recipe = try Self.recipe()
            recipe.syncedImages = roles.map {
                .init(role: $0.rawValue, assetId: UUID(), sha256: "", mimeType: "image/png",
                      byteSize: 100, width: 10, height: 10)
            }
            recipe.originalImagePath = "original.jpg"
            recipe.imagePath = source == .original ? recipe.originalImagePath : "display.heic"
            recipe.vesselID = source == .edible ? PlateTemplate.options.first?.id : nil
            let payload = try ServerRecipeMapper.toSnapshot(recipe)
            #expect(payload.images.map(\.role) == [source.rawValue])
            #expect(payload.plating?.foregroundRole == nil)
            #expect(payload.plating?.foregroundAssetId == nil)
        }
    }

    @Test func changingRecipePlacementReusesItsEdibleAsset() async throws {
        let fixture = try MediaTestDirectory()
        var recipe = try Self.recipe()
        recipe.vesselID = PlateTemplate.options.first?.id
        recipe.foodImagePath = "food.heic"
        let food = MealSyncImage(role: "edible", assetId: UUID(), sha256: "", mimeType: "image/heic",
            byteSize: 100, width: 10, height: 10)
        recipe.syncedImages = [food]
        let repository = InMemoryRecipeRepository(recipes: [recipe])
        let pending = InMemoryAccountPendingSyncStore()
        let api = FakeSyncAPI()
        let mediaAPI = FakeMediaAPI()
        let upload = MediaUploadCoordinator(layout: fixture.layout, api: mediaAPI, transfer: FakeObjectStorageTransferClient())
        let sync = SyncCoordinator(userId: "test", api: api, pendingStore: pending,
            cursorStore: InMemorySyncCursorStore(), repository: repository, cookingList: InMemoryCookingListRepository())
        sync.recipeBridge = RecipeSyncBridge(layout: fixture.layout, upload: upload,
            index: AccountMediaCacheIndex(layout: fixture.layout), cleanup: { _ in })
        defer { sync.closeAccount(); upload.close() }
        var updated = recipe
        updated.platePlacement = .init(foodScale: 1, offsetX: 0.2, offsetY: 0, plateAngle: 30)
        updated.imagePath = "new-local-composite.png"
        try sync.recordRecipeUpsert(previous: recipe, updated: updated)
        #expect(await sync.syncManually() == .succeeded)
        let pushed = try #require(await api.pushes.first?.mutations.first)
        #expect(pushed.images == [food.binding])
        #expect(pushed.plating?.placement == updated.platePlacement)
        #expect(pushed.plating?.foregroundAssetId == nil)
        #expect(await mediaAPI.uploadRequests.isEmpty)
    }

    @Test func backendUsesExactWireFieldsAndServerDates() async throws {
        let user = AuthUser(userId: "test", account: "test", displayName: "测试")
        let store = InMemoryAuthSessionStore(session: .init(user: user, sessionId: "id", accessToken: "access", refreshToken: "refresh"))
        let id = UUID()
        let seed = UUID()
        let upsert = PendingSyncMutation(
            entityId: id, operation: .upsert, baseRevision: 0,
            latestSnapshot: .init(content: Self.draft(), plateSeedID: seed)
        )
        let delete = PendingSyncMutation(entityId: id, operation: .delete, baseRevision: 1)
        let api = BackendAPIClient(baseURL: URL(string: "https://sync.example.test"), store: store) { request in
            let url = try #require(request.url)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
            let json: String
            if request.httpMethod == "POST" {
                #expect(url.path == "/api/v1/sync/push")
                let body = try #require(request.httpBody)
                let fields = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let mutations = try #require(fields["mutations"] as? [[String: Any]])
                #expect(Set(mutations[0].keys) == ["clientMutationId", "entityType", "entityId", "operation", "baseRevision", "payload", "plateSeedId",
                                                    "images", "plating", "pendingStickerBounds"])
                #expect(Set(mutations[1].keys) == ["clientMutationId", "entityType", "entityId", "operation", "baseRevision"])
                #expect(mutations[0]["clientMutationId"] as? String == upsert.clientMutationId.uuidString.lowercased())
                #expect(mutations[0]["entityId"] as? String == id.uuidString.lowercased())
                #expect(mutations[0]["plateSeedId"] as? String == seed.uuidString.lowercased())
                let payload = try #require(mutations[0]["payload"] as? [String: Any])
                let ingredients = try #require(payload["ingredients"] as? [[String: Any]])
                let tools = try #require(payload["tools"] as? [[String: Any]])
                let uses = try #require(tools.first?["uses"] as? [[String: Any]])
                #expect(ingredients.first?["emoji"] is NSNull)
                #expect(uses.first?["anchor"] is NSNull)
                #expect(payload["cuisine_tags"] != nil && payload["cooking_methods"] != nil)
                let identity = id.uuidString.lowercased()
                json = """
                {"results":[
                  {"clientMutationId":"\(upsert.clientMutationId.uuidString.lowercased())","entityType":"recipe","entityId":"\(identity)","status":"applied","revision":1,"syncSeq":3000000000},
                  {"clientMutationId":"\(delete.clientMutationId.uuidString.lowercased())","entityType":"recipe","entityId":"\(identity)","status":"rejected","reason":"not_found"}
                ]}
                """
            } else {
                #expect(url.path == "/api/v1/sync/pull")
                #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
                    URLQueryItem(name: "cursor", value: "3000000000"), URLQueryItem(name: "limit", value: "100")
                ])
                json = """
                {"changes":[{"entityType":"recipe","entityId":"\(id.uuidString.lowercased())","revision":2,"syncSeq":3000000001,
                "updatedAt":"2026-12-09T06:07:08.123Z","deletedAt":"2026-12-09T06:07:08.123Z","plateSeedId":null,"images":[],"plating":null,"pendingStickerBounds":null,"data":null}],
                "nextCursor":3000000001,"hasMore":false}
                """
            }
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let response = try await api.push(.init(mutations: [upsert.dto, delete.dto]))
        #expect(response.results.count == 2)
        if case .applied(let revision, let seq) = response.results.first?.status {
            #expect(revision == 1 && seq == 3_000_000_000)
        } else {
            Issue.record("未解码 applied")
        }
        let pulled = try await api.pull(cursor: 3_000_000_000, limit: 100)
        #expect(pulled.nextCursor == 3_000_000_001)
        let tombstone = try #require(pulled.changes.first?.record)
        #expect(tombstone.deletedAt == tombstone.updatedAt && tombstone.data == nil)
    }

    @Test func recipeDraftRoundTripPreservesServerContentAndLocalPayloadRevision() throws {
        let draft = Self.draft()
        let record = BackendRecipeRecord(id: UUID(), title: draft.name, schemaVersion: "v1", content: draft, plateSeedId: nil,
                                         revision: 7, createdAt: .distantPast, updatedAt: .now)
        let seed = UUID()
        let recipe = try ServerRecipeMapper.recipe(from: record, plateSeedID: seed)
        let data = try JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))
        let stored = try JSONDecoder().decode(RecipePersistencePayload.self, from: data).recipe()
        #expect(stored.serverRevision == 7)
        #expect(try ServerRecipeMapper.toSnapshot(stored) == .init(content: draft, plateSeedID: seed))
        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "serverRevision")
        let oldData = try JSONSerialization.data(withJSONObject: legacy)
        #expect(try JSONDecoder().decode(RecipePersistencePayload.self, from: oldData).recipe().serverRevision == nil)
    }

}
