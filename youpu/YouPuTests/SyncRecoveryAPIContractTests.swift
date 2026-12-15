/**
 * [INPUT]: 依赖同步客户端、账号路径、状态文件和模拟 HTTP 响应。
 * [OUTPUT]: 验证首屏与回填的查询参数、响应字段和状态隔离。
 * [POS]: 通过鉴权客户端解码后端契约。按账号重开状态文件。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import YouPu

struct SyncRecoveryAPIContractTests {
    @Test func bootstrapAndBackfillMatchWireContract() async throws {
        let entityId = try #require(UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"))
        let id = entityId.uuidString.lowercased()
        let recipeContent = String(decoding: try CurrentRecipeFixture.data(), as: UTF8.self)
        let meal = """
        {"entityId":"\(id)","revision":2,"syncSeq":5,"updatedAt":"2026-12-08T00:00:00.000Z",
        "deletedAt":null,"data":{"mealDate":"2026-12-08T00:00:00.000Z","mealLocalDate":"2026-12-08",
        "mealTimezone":"Asia/Shanghai","photoTakenAt":null,"sourceKind":"recipe","title":"午餐",
        "recognitionInputRole":null,"images":[],"plating":null,"pendingStickerBounds":null,"edible":null,
        "initialSummary":null,"imageRecognitionStatus":null,"currentSnapshotId":null,
        "nutritionAnalyses":[],"edits":[]}}
        """
        let recipe = """
        {"entityId":"\(id)","revision":3,"syncSeq":6,"updatedAt":"2026-12-10T08:15:00.000Z","deletedAt":null,
        "plateSeedId":null,"images":[],"plating":null,"pendingStickerBounds":null,"data":\(recipeContent)}
        """
        let exactTime = "2026-12-10T08:15:00.123456Z"
        let store = InMemoryAuthSessionStore(session: .init(
            user: .init(userId: "a", account: "a", displayName: "A"),
            sessionId: "fixture", accessToken: "fixture-access", refreshToken: "fixture-refresh"
        ))
        let client: any SyncAPIProviding = BackendAPIClient(
            baseURL: URL(string: "https://sync.example.test"), store: store
        ) { request in
            let url = try #require(request.url)
            let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access")
            let json: String
            switch url.path {
            case "/api/v1/sync/bootstrap":
                #expect(query == ["localDate": "2026-12-14", "mealDays": "7", "recipeLimit": "30"])
                json = """
                {"snapshotSyncSeq":8,"mealDates":["2026-12-08","2026-11-28"],"meals":[\(meal)],
                "mealsBackfill":{"hasMore":true,"nextCursor":{"beforeLocalDate":"2026-12-08"}},
                "recipes":[\(recipe)],"recipesBackfill":{"hasMore":true,"nextCursor":{
                "beforeUpdatedAt":"\(exactTime)","beforeId":"\(id)"}}}
                """
            case "/api/v1/sync/backfill/meals":
                if query["fromDate"] != nil {
                    #expect(query == ["snapshotSyncSeq": "8", "fromDate": "2026-11-01", "toDate": "2026-11-30"])
                    json = #"{"meals":[],"hasMore":false,"nextCursor":null}"#
                } else if query["beforeId"] != nil {
                    #expect(query == ["snapshotSyncSeq": "8", "beforeLocalDate": "2026-12-10",
                                      "beforeMealDate": exactTime, "beforeId": id, "limit": "50"])
                    json = #"{"meals":[],"hasMore":false,"nextCursor":null}"#
                } else {
                    #expect(query == ["snapshotSyncSeq": "8", "beforeLocalDate": "2026-12-08", "limit": "50"])
                    json = """
                    {"meals":[\(meal)],"hasMore":true,"nextCursor":{"beforeLocalDate":"2026-12-10",
                    "beforeMealDate":"\(exactTime)","beforeId":"\(id)"}}
                    """
                }
            case "/api/v1/sync/backfill/recipes":
                #expect(query == ["snapshotSyncSeq": "8", "beforeUpdatedAt": exactTime, "beforeId": id, "limit": "50"])
                json = """
                {"recipes":[\(recipe)],"hasMore":false,"nextCursor":null}
                """
            default:
                throw BackendAPIError.invalidResponse
            }
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(json.utf8), response)
        }

        let deadline = ContinuousClock.now + .seconds(3)
        let snapshot = try await client.bootstrap(localDate: "2026-12-14", deadline: deadline)
        #expect(snapshot.snapshotSyncSeq == 8)
        #expect(snapshot.mealDates == ["2026-12-08", "2026-11-28"])
        #expect(snapshot.meals.first?.entityId == entityId)
        #expect(snapshot.meals.first?.record.data?.title == "午餐")
        #expect(snapshot.recipes.first?.entityId == entityId)
        #expect(snapshot.recipes.first?.record.data?.name == "潮汕海鲜粥")
        #expect(snapshot.recipesBackfill.nextCursor?.beforeUpdatedAt == exactTime)

        let mealCursor = try #require(snapshot.mealsBackfill.nextCursor)
        let meals = try await client.backfillMeals(snapshotSyncSeq: 8, query: .page(cursor: mealCursor, limit: 50),
                                                   deadline: deadline)
        #expect(meals.meals.first?.entityId == entityId)
        #expect(meals.nextCursor?.beforeMealDate == exactTime)
        #expect(meals.nextCursor?.beforeId == entityId)

        let nextMealCursor = try #require(meals.nextCursor)
        let finalMealPage = try await client.backfillMeals(snapshotSyncSeq: 8,
            query: .page(cursor: nextMealCursor, limit: 50), deadline: deadline)
        #expect(!finalMealPage.hasMore && finalMealPage.nextCursor == nil)

        let range = try await client.backfillMeals(snapshotSyncSeq: 8,
            query: .range(fromDate: "2026-11-01", toDate: "2026-11-30"), deadline: deadline)
        #expect(!range.hasMore && range.nextCursor == nil)

        let recipes = try await client.backfillRecipes(snapshotSyncSeq: 8,
            cursor: snapshot.recipesBackfill.nextCursor, limit: 50, deadline: deadline)
        #expect(recipes.recipes.first?.entityId == entityId)
        #expect(!recipes.hasMore && recipes.nextCursor == nil)
    }

    @MainActor
    @Test func stateReopensForItsAccountAndIgnoresLegacyCursor() throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let first = AccountStorageLayout(userId: "first", applicationSupport: support)
        let second = AccountStorageLayout(userId: "second", applicationSupport: support)
        try FileManager.default.createDirectory(at: first.directory, withIntermediateDirectories: true)
        let legacy = first.directory.appending(path: "sync-cursor.json")
        let prior = Data("23".utf8)
        try prior.write(to: legacy)

        let store = FileSyncStateStore(fileURL: first.syncState)
        #expect(try store.loadState() == SyncState())
        var state = SyncState(deltaCursor: 42, snapshotSyncSeq: 39)
        state.mealsBackfillCursor = .init(beforeLocalDate: "2026-11-28")
        state.recipesBackfillDone = true
        state.mealDates = ["2026-11-28"]
        state.hydratedDateRanges = [.init(fromDate: "2026-11-01", toDate: "2026-11-30")]
        state.mealTombstones[UUID()] = 5
        try store.saveState(state)
        #expect(first.syncState.lastPathComponent == "sync-state.json")
        #expect(try FileSyncStateStore(fileURL: first.syncState).loadState() == state)
        #expect(try FileSyncStateStore(fileURL: second.syncState).loadState() == SyncState())
        #expect(try Data(contentsOf: legacy) == prior)
    }
}
