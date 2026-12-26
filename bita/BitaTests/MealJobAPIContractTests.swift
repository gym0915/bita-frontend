/**
 * [INPUT]: 依赖后端任务客户端、账号任务文件与本地传输替身。
 * [OUTPUT]: 验证任务请求、结果、业务错误和活跃任务账号隔离。
 * [POS]: 固定食记任务与后端共用的请求与响应形状。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import Bita

struct MealJobAPIContractTests {
    @Test func skippedPhotoCanBeCorrected() throws {
        let snapshot = try JSONDecoder().decode(MealNutritionSnapshot.self, from: Data("""
            {"name":"包装盒","foods":[],"exclusionReason":"uncertain","imageSummary":"我看到一个黄色盒子。"}
            """.utf8))
        #expect(snapshot.isValid)
        #expect(snapshot.imageSummary == "我看到一个黄色盒子。")
        #expect(snapshot.exclusionReason == "uncertain")
        let base = UUID()
        let request = CreateMealImageAnalysisJobRequest(mealId: UUID(), imageAssetId: UUID(),
            clientRequestId: UUID(), retryOfJobId: nil, replaceSnapshotId: base)
        let values = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(request))
        #expect(values["replaceSnapshotId"] == base.uuidString.lowercased())
    }

    @Test func submissionRoutesEncodeExactFieldsAndLowercaseIds() async throws {
        let mealId = UUID()
        let recipeId = UUID()
        let assetId = UUID()
        let requestId = UUID()
        let retryOfJobId = UUID()
        let frozenInput = try JSONDecoder().decode(MealInitialInputDTO.self, from: Data("""
            {"foods":[{"name":"炒蛋","sourceKind":"recipe","ingredients":[],"steps":[]}]}
            """.utf8))
        let client = makeClient { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access")
            let data = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(fields["clientRequestId"] as? String == requestId.uuidString.lowercased())
            let type: String
            switch url.path {
            case "/api/v1/jobs/meal-image-analysis":
                type = "meal_image_analysis"
                #expect(Set(fields.keys) == ["mealId", "imageAssetId", "clientRequestId", "retryOfJobId"])
                #expect(fields["mealId"] as? String == mealId.uuidString.lowercased())
                #expect(fields["imageAssetId"] as? String == assetId.uuidString.lowercased())
                #expect(fields["retryOfJobId"] as? String == retryOfJobId.uuidString.lowercased())
            case "/api/v1/jobs/plating-recognition":
                type = "plating_recognition"
                #expect(Set(fields.keys) == ["targetType", "targetId", "imageAssetId", "foregroundRole",
                                            "language", "clientRequestId"])
                #expect(fields["targetType"] as? String == "recipe")
                #expect(fields["targetId"] as? String == recipeId.uuidString.lowercased())
                #expect(fields["imageAssetId"] as? String == assetId.uuidString.lowercased())
                #expect(fields["foregroundRole"] as? String == "foreground")
                #expect(fields["language"] as? String == "zh-CN")
            default:
                type = "recipe_nutrition"
                #expect(url.path == "/api/v1/jobs/recipe-nutrition")
                #expect(Set(fields.keys) == ["mealId", "mealSnapshot", "clientRequestId"])
                #expect(fields["mealId"] as? String == mealId.uuidString.lowercased())
                let snapshot = try #require(fields["mealSnapshot"] as? [String: Any])
                let foods = try #require(snapshot["foods"] as? [[String: Any]])
                #expect(foods.count == 1)
                #expect(foods.first?["sourceKind"] as? String == "recipe")
            }
            let job = Self.jobJSON(id: UUID(), type: type, clientRequestId: requestId, status: "queued")
            return try Self.respond(url, status: 202, json: "{\"job\":\(job)}")
        }

        let deadline = ContinuousClock.now + .seconds(3)
        let image = try await client.submitMealImageAnalysis(
            .init(mealId: mealId, imageAssetId: assetId, clientRequestId: requestId, retryOfJobId: retryOfJobId),
            deadline: deadline
        )
        let plating = try await client.submitPlatingRecognition(
            .init(targetType: .recipe, targetId: recipeId, imageAssetId: assetId, foregroundRole: "foreground",
                  clientRequestId: requestId, retryOfJobId: nil),
            deadline: deadline
        )
        let nutrition = try await client.submitRecipeNutrition(
            .init(mealId: mealId, mealSnapshot: frozenInput, clientRequestId: requestId, retryOfJobId: nil),
            deadline: deadline
        )
        #expect([image, plating, nutrition].map(\.type) == [
            "meal_image_analysis", "plating_recognition", "recipe_nutrition"
        ])
        #expect([image, plating, nutrition].allSatisfy { $0.status == .queued && $0.clientRequestId == requestId })
    }

    @Test func jobDetailAndListDecodeTypedResults() async throws {
        let jobId = UUID()
        let platingId = UUID()
        let mealId = UUID()
        let assetId = UUID()
        let requestId = UUID()
        let image = Self.jobJSON(id: jobId, type: "meal_image_analysis", clientRequestId: requestId,
                                 status: "succeeded", targetId: mealId)
        let plating = Self.jobJSON(id: platingId, type: "plating_recognition", clientRequestId: requestId,
                                   status: "succeeded", targetId: mealId)
        let imageResult = """
            {"mealId":"\(mealId)","snapshotId":null,"edible":false,"title":null}
            """
        let platingResult = """
            {"targetType":"meal","targetId":"\(mealId)","imageAssetId":"\(assetId)","recognition":{
            "name":"炒蛋","edible":true,"language":"zh-CN","isPlatable":true,"subjectPoints":[],
            "negativePoints":[],"foregroundCoordinates":{"imageWidth":100,"imageHeight":80,"subjectPoints":[
            {"x":10,"y":20},{"x":90,"y":70}]}}}
            """
        let client = makeClient { request in
            let url = try #require(request.url)
            #expect(request.httpMethod == "GET")
            if url.path == "/api/v1/jobs" {
                let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
                #expect(query == [
                    .init(name: "status", value: "succeeded,failed"),
                    .init(name: "type", value: "meal_image_analysis,plating_recognition"),
                    .init(name: "targetEntityType", value: "meal"),
                    .init(name: "targetEntityId", value: mealId.uuidString.lowercased()),
                    .init(name: "limit", value: "2")
                ])
                let listItem = "\(plating.dropLast()),\"result\":\(platingResult)}"
                return try Self.respond(url, status: 200, json: "{\"jobs\":[\(listItem)]}")
            }
            #expect(url.path == "/api/v1/jobs/\(jobId.uuidString.lowercased())")
            return try Self.respond(url, status: 200, json: "{\"job\":\(image),\"result\":\(imageResult)}")
        }

        let result = try await client.fetchJobDetail(id: jobId, deadline: .now + .seconds(3))
        let list = try await client.listJobs(
            query: .init(statuses: [.succeeded, .failed], types: ["meal_image_analysis", "plating_recognition"],
                         targetEntityType: .meal, targetEntityId: mealId, limit: 2),
            deadline: .now + .seconds(3)
        )
        #expect(result.job.targetEntityId == mealId)
        #expect(result.job.targetEntityType == "meal")
        guard case let .mealImageAnalysis(imageResult) = result.result,
              case let .platingRecognition(platingResult) = list.first?.result else {
            Issue.record("任务结果类型不匹配")
            return
        }
        #expect(imageResult.edible == false)
        #expect(imageResult.snapshotId == nil)
        #expect(platingResult.targetType == .meal)
        #expect(platingResult.imageAssetId == assetId)
        #expect(platingResult.recognition.foregroundCoordinates?.subjectPoints.last?.x == 90)
    }

    @Test func mealEditSubmissionOmitsFollowUpAndDecodesServerEditID() async throws {
        let mealID = UUID()
        let snapshotID = UUID()
        let editID = UUID()
        let jobID = UUID()
        let requestID = UUID()
        let failedJobID = UUID()
        let client = makeClient { request in
            let url = try #require(request.url)
            #expect(url.path == "/api/v1/jobs/meal-edit")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access")
            let data = try #require(request.httpBody)
            let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(Set(fields.keys) == ["mealId", "baseSnapshotId", "message", "clientRequestId", "retryOfJobId"])
            #expect(fields["mealId"] as? String == mealID.uuidString.lowercased())
            #expect(fields["baseSnapshotId"] as? String == snapshotID.uuidString.lowercased())
            #expect(fields["message"] as? String == "半碗")
            #expect(fields["clientRequestId"] as? String == requestID.uuidString.lowercased())
            #expect(fields["retryOfJobId"] as? String == failedJobID.uuidString.lowercased())
            #expect(fields["followUp"] == nil)
            let job = Self.jobJSON(id: jobID, type: "meal_edit", clientRequestId: requestID, status: "queued")
            return try Self.respond(url, status: 202, json: "{\"job\":\(job),\"editId\":\"\(editID)\"}")
        }

        let result = try await client.submitMealEdit(
            .init(mealId: mealID, baseSnapshotId: snapshotID, message: "半碗",
                  followUp: .init(previousMessage: "我少吃了饭", question: "吃了多少？"),
                  clientRequestId: requestID, retryOfJobId: failedJobID),
            deadline: .now + .seconds(3)
        )
        #expect(result.job.id == jobID)
        #expect(result.job.status == .queued)
        #expect(result.editId == editID)
    }

    @Test func mealEditJobDetailDecodesUnchangedResult() async throws {
        let mealID = UUID()
        let editID = UUID()
        let jobID = UUID()
        let snapshotID = UUID()
        let job = Self.jobJSON(id: jobID, type: "meal_edit", clientRequestId: UUID(),
                               status: "succeeded", targetId: mealID)
        let resultJSON = """
            {"mealId":"\(mealID)","editId":"\(editID)","editStatus":"unchanged",
            "baseSnapshotId":"\(snapshotID)","resultSnapshotId":null,
            "response":{"changes":[],"unresolved":["吃了多少？"]}}
            """
        let client = makeClient { request in
            let url = try #require(request.url)
            #expect(url.path == "/api/v1/jobs/\(jobID.uuidString.lowercased())")
            return try Self.respond(url, status: 200, json: "{\"job\":\(job),\"result\":\(resultJSON)}")
        }

        let detail = try await client.fetchJobDetail(id: jobID, deadline: .now + .seconds(3))
        guard case .mealEdit(let result) = detail.result else {
            Issue.record("食记编辑任务没有返回编辑结果")
            return
        }
        #expect(result.mealId == mealID)
        #expect(result.editId == editID)
        #expect(result.editStatus == "unchanged")
        #expect(result.baseSnapshotId == snapshotID)
        #expect(result.resultSnapshotId == nil)
        #expect(result.response.unresolved == ["吃了多少？"])
    }

    @Test(arguments: [
        (409, "MEAL_ALREADY_ANALYZED", BackendAPIError.mealAlreadyAnalyzed),
        (409, "MEAL_SNAPSHOT_CONFLICT", BackendAPIError.mealSnapshotConflict),
        (409, "MEAL_EDIT_IN_PROGRESS", BackendAPIError.mealEditInProgress),
        (409, "MEAL_NO_NUTRITION_SNAPSHOT", BackendAPIError.mealNoNutritionSnapshot),
        (401, "SESSION_REVOKED", BackendAPIError.sessionRevoked)
    ])
    func jobErrorsKeepBusinessCode(status: Int, code: String, error: BackendAPIError) async {
        let client = makeClient { request in
            let url = try #require(request.url)
            return try Self.respond(url, status: status, json: "{\"code\":\"\(code)\"}")
        }
        await #expect(throws: error) {
            try await client.fetchJobDetail(id: UUID(), deadline: .now + .seconds(3))
        }
    }

    @Test @MainActor func jobFileRestoresAcceptedTasksWithinEachAccount() throws {
        let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let layoutA = AccountStorageLayout(userId: "a", applicationSupport: support)
        let layoutB = AccountStorageLayout(userId: "b", applicationSupport: support)
        let storeA = FileActiveMealJobStore(fileURL: layoutA.activeMealJobs)
        let storeB = FileActiveMealJobStore(fileURL: layoutB.activeMealJobs)
        let job = ActiveMealJobRecord(
            jobType: .platingRecognition, targetType: .recipe, targetID: UUID(),
            serverJobId: UUID(), retryOfJobId: UUID(), status: .processing,
            foregroundAssetId: UUID(), foregroundFileName: "foreground.png"
        )

        #expect(try storeA.loadAll().isEmpty)
        try storeA.saveAll([job])
        #expect(try storeB.loadAll().isEmpty)
        #expect(try FileActiveMealJobStore(fileURL: layoutA.activeMealJobs).loadAll() == [job])
        #expect(layoutA.activeMealJobs.lastPathComponent == "active-meal-jobs.json")
        #expect(layoutA.mealStore.lastPathComponent == "MealRecords-v5.store")
    }

    private func makeClient(transport: @escaping BackendAPIClient.Transport) -> BackendAPIClient {
        let store = InMemoryAuthSessionStore(session: .init(
            user: .init(userId: "a", account: "a", displayName: "A"),
            sessionId: "fixture", accessToken: "fixture-access", refreshToken: "fixture-refresh"
        ))
        return BackendAPIClient(baseURL: URL(string: "https://jobs.example.test"), store: store, transport: transport)
    }

    private static func respond(_ url: URL, status: Int, json: String) throws -> (Data, URLResponse) {
        let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(json.utf8), response)
    }

    private static func jobJSON(
        id: UUID, type: String, clientRequestId: UUID, status: String, targetId: UUID? = nil
    ) -> String {
        let target = targetId.map { ",\"targetEntityType\":\"meal\",\"targetEntityId\":\"\($0)\"" } ?? ""
        return """
            {"id":"\(id)","type":"\(type)","status":"\(status)","clientRequestId":"\(clientRequestId)",
            "attemptCount":0,"maxAttempts":2,"createdAt":"2026-12-11T01:00:00Z","updatedAt":"2026-12-11T01:00:00Z"\(target)}
            """
    }
}
