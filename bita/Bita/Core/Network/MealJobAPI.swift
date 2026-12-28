/**
 * [INPUT]: 依赖受保护请求、任务摘要、食谱冻结输入和食记摆盘契约。
 * [OUTPUT]: 提供手动分量编辑、食记任务接口、查询条件和食记及食谱分诊结果解码。
 * [POS]: 食记任务协调器通过此接口提交任务并轮询服务端状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

protocol MealJobAPIProviding: Sendable {
    func submitMealImageAnalysis(
        _ request: CreateMealImageAnalysisJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary

    func submitPlatingRecognition(
        _ request: CreatePlatingRecognitionJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary

    func submitRecipeNutrition(
        _ request: CreateRecipeNutritionJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary

    func submitMealEdit(
        _ request: CreateMealEditJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> MealEditSubmissionResponse

    func submitManualEdit(
        mealID: UUID, request: MealManualEditRequest, deadline: ContinuousClock.Instant
    ) async throws -> MealManualEditResponse

    func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse
    func listJobs(query: ListJobsQuery, deadline: ContinuousClock.Instant) async throws -> [BackendJobSummary]
}

enum MealJobType: String, Codable, Sendable {
    case mealImageAnalysis = "meal_image_analysis"
    case platingRecognition = "plating_recognition"
    case recipeNutrition = "recipe_nutrition"
    case mealEdit = "meal_edit"

    var producesInitialNutrition: Bool {
        self == .mealImageAnalysis || self == .recipeNutrition
    }
}

enum MealJobTargetType: String, Codable, Sendable {
    case meal, recipe
}

struct CreateMealImageAnalysisJobRequest: Encodable, Equatable, Sendable {
    let mealId: UUID
    let imageAssetId: UUID
    let clientRequestId: UUID
    let retryOfJobId: UUID?

    var replaceSnapshotId: UUID? = nil
    private enum CodingKeys: String, CodingKey { case mealId, imageAssetId, clientRequestId, retryOfJobId, replaceSnapshotId }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(mealId.uuidString.lowercased(), forKey: .mealId)
        try fields.encodeIfPresent(replaceSnapshotId?.uuidString.lowercased(), forKey: .replaceSnapshotId)
        try fields.encode(imageAssetId.uuidString.lowercased(), forKey: .imageAssetId)
        try fields.encode(clientRequestId.uuidString.lowercased(), forKey: .clientRequestId)
        try fields.encodeIfPresent(retryOfJobId?.uuidString.lowercased(), forKey: .retryOfJobId)
    }
}

struct CreatePlatingRecognitionJobRequest: Encodable, Equatable, Sendable {
    let targetType: MealJobTargetType
    let targetId: UUID
    let imageAssetId: UUID
    var foregroundRole: String? = nil
    var language = "zh-CN"
    let clientRequestId: UUID
    let retryOfJobId: UUID?

    private enum CodingKeys: String, CodingKey {
        case targetType, targetId, imageAssetId, foregroundRole, language, clientRequestId, retryOfJobId
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(targetType, forKey: .targetType)
        try fields.encode(targetId.uuidString.lowercased(), forKey: .targetId)
        try fields.encode(imageAssetId.uuidString.lowercased(), forKey: .imageAssetId)
        try fields.encode(foregroundRole, forKey: .foregroundRole)
        try fields.encode(language, forKey: .language)
        try fields.encode(clientRequestId.uuidString.lowercased(), forKey: .clientRequestId)
        try fields.encodeIfPresent(retryOfJobId?.uuidString.lowercased(), forKey: .retryOfJobId)
    }
}

struct CreateRecipeNutritionJobRequest: Encodable, Equatable, Sendable {
    let mealId: UUID
    let mealSnapshot: MealInitialInputDTO
    let clientRequestId: UUID
    let retryOfJobId: UUID?

    private enum CodingKeys: String, CodingKey { case mealId, mealSnapshot, clientRequestId, retryOfJobId }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(mealId.uuidString.lowercased(), forKey: .mealId)
        try fields.encode(mealSnapshot, forKey: .mealSnapshot)
        try fields.encode(clientRequestId.uuidString.lowercased(), forKey: .clientRequestId)
        try fields.encodeIfPresent(retryOfJobId?.uuidString.lowercased(), forKey: .retryOfJobId)
    }
}

struct MealEditFollowUpContextDTO: Codable, Equatable, Sendable {
    let previousMessage: String
    let question: String
}

struct MealManualEditRequest: Encodable, Equatable, Sendable {
    let clientRequestId: UUID
    let baseSnapshotId: UUID
    let edits: [MealManualEdit]
}

struct MealManualEditResponse: Decodable, Sendable {
    let mealId: UUID
    let unchanged: Bool
    let revision: Int
    let syncSeq: Int64
    let analysis: MealSyncedNutritionAnalysisDTO
}

struct CreateMealEditJobRequest: Encodable, Equatable, Sendable {
    let mealId: UUID
    let baseSnapshotId: UUID
    let message: String
    let followUp: MealEditFollowUpContextDTO?
    let clientRequestId: UUID
    let retryOfJobId: UUID?

    private enum CodingKeys: String, CodingKey {
        case mealId, baseSnapshotId, message, followUp, clientRequestId, retryOfJobId
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(mealId.uuidString.lowercased(), forKey: .mealId)
        try fields.encode(baseSnapshotId.uuidString.lowercased(), forKey: .baseSnapshotId)
        try fields.encode(message, forKey: .message)
        try fields.encode(clientRequestId.uuidString.lowercased(), forKey: .clientRequestId)
        try fields.encodeIfPresent(retryOfJobId?.uuidString.lowercased(), forKey: .retryOfJobId)
    }
}

struct MealEditSubmissionResponse: Decodable, Sendable {
    let job: BackendJobSummary
    let editId: UUID
}

struct ListJobsQuery: Sendable {
    var statuses: [BackendJobStatus] = []
    var types: [String] = []
    var targetEntityType: MealJobTargetType? = nil
    var targetEntityId: UUID? = nil
    var limit: Int? = nil

    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if !statuses.isEmpty {
            items.append(.init(name: "status", value: statuses.map(\.rawValue).joined(separator: ",")))
        }
        if !types.isEmpty {
            items.append(.init(name: "type", value: types.joined(separator: ",")))
        }
        if let targetEntityType {
            items.append(.init(name: "targetEntityType", value: targetEntityType.rawValue))
        }
        if let targetEntityId {
            items.append(.init(name: "targetEntityId", value: targetEntityId.uuidString.lowercased()))
        }
        if let limit {
            items.append(.init(name: "limit", value: String(limit)))
        }
        return items
    }
}

struct MealImageAnalysisJobResult: Decodable, Sendable {
    let mealId: UUID
    let snapshotId: UUID?
    let edible: Bool
    let title: String?
}

struct RecipeNutritionJobResult: Decodable, Sendable {
    let mealId: UUID
    let snapshotId: UUID
    let title: String
}

struct PlatingRecognitionJobResult: Decodable, Sendable {
    let targetType: MealJobTargetType
    let targetId: UUID
    let imageAssetId: UUID
    let recognition: MealSyncRecognition
}

struct MealEditJobResult: Decodable, Sendable {
    let mealId: UUID
    let editId: UUID
    let editStatus: String
    let baseSnapshotId: UUID
    let resultSnapshotId: UUID?
    let response: MealEditResponsePayloadDTO
}

enum BackendJobResult: Sendable {
    case mealImageAnalysis(MealImageAnalysisJobResult)
    case recipeNutrition(RecipeNutritionJobResult)
    case platingRecognition(PlatingRecognitionJobResult)
    case mealEdit(MealEditJobResult)
    case recipeTriage(RecipeTriageResult)

    static func decode<Key: CodingKey>(
        jobType: String, from fields: KeyedDecodingContainer<Key>, forKey key: Key
    ) throws -> Self? {
        switch jobType {
        case "recipe_triage":
            try fields.decodeIfPresent(RecipeTriageResult.self, forKey: key).map(Self.recipeTriage)
        case MealJobType.mealImageAnalysis.rawValue:
            try fields.decodeIfPresent(MealImageAnalysisJobResult.self, forKey: key).map(Self.mealImageAnalysis)
        case MealJobType.recipeNutrition.rawValue:
            try fields.decodeIfPresent(RecipeNutritionJobResult.self, forKey: key).map(Self.recipeNutrition)
        case MealJobType.platingRecognition.rawValue:
            try fields.decodeIfPresent(PlatingRecognitionJobResult.self, forKey: key).map(Self.platingRecognition)
        case MealJobType.mealEdit.rawValue:
            try fields.decodeIfPresent(MealEditJobResult.self, forKey: key).map(Self.mealEdit)
        default:
            nil
        }
    }
}

extension BackendAPIClient: MealJobAPIProviding {
    func submitMealImageAnalysis(
        _ request: CreateMealImageAnalysisJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary {
        try await submitMealJob("meal-image-analysis", request, deadline: deadline)
    }

    func submitPlatingRecognition(
        _ request: CreatePlatingRecognitionJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary {
        try await submitMealJob("plating-recognition", request, deadline: deadline)
    }

    func submitRecipeNutrition(
        _ request: CreateRecipeNutritionJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary {
        try await submitMealJob("recipe-nutrition", request, deadline: deadline)
    }

    func submitMealEdit(
        _ request: CreateMealEditJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> MealEditSubmissionResponse {
        try await authorized("jobs/meal-edit", method: "POST", body: request, deadline: deadline)
    }

    func submitManualEdit(
        mealID: UUID, request: MealManualEditRequest, deadline: ContinuousClock.Instant
    ) async throws -> MealManualEditResponse {
        try await authorized("meals/\(mealID.uuidString.lowercased())/manual-edit",
                             method: "POST", body: request, deadline: deadline)
    }

    func listJobs(query: ListJobsQuery, deadline: ContinuousClock.Instant) async throws -> [BackendJobSummary] {
        let response: JobList = try await authorized(
            "jobs", body: Optional<String>.none, query: query.queryItems, deadline: deadline
        )
        return response.jobs.map(\.summary)
    }

    private func submitMealJob(
        _ type: String, _ request: some Encodable & Sendable, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary {
        let response: MealJobSubmission = try await authorized(
            "jobs/\(type)", method: "POST", body: request, deadline: deadline
        )
        return response.job
    }

    private struct MealJobSubmission: Decodable, Sendable {
        let job: BackendJobSummary
    }

    private struct JobList: Decodable, Sendable {
        let jobs: [ListItem]
    }

    private struct ListItem: Decodable, Sendable {
        let summary: BackendJobSummary

        private enum CodingKeys: String, CodingKey { case result }

        init(from decoder: Decoder) throws {
            var job = try BackendJobSummary(from: decoder)
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            job.result = try BackendJobResult.decode(jobType: job.type, from: fields, forKey: .result)
            summary = job
        }
    }
}
