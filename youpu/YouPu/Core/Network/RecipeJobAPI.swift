/**
 * [INPUT]: 依赖受保护请求、食谱草稿与食记任务结果契约。
 * [OUTPUT]: 提供带盘面种子的食谱任务提交和通用任务详情。
 * [POS]: 入谱和食记任务共用任务标识、状态、查询和结果解码。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

protocol RecipeJobAPIProviding: Sendable {
    func submitRecipeGenerate(
        _ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary

    func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse
}

struct CreateRecipeGenerateJobRequest: Encodable, Equatable, Sendable {
    let sourceText: String
    let clientRequestId: UUID
    let retryOfJobId: UUID?
    let plateSeedId: UUID?

    enum CodingKeys: String, CodingKey { case sourceText, clientRequestId, retryOfJobId, plateSeedId }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sourceText, forKey: .sourceText)
        try container.encode(clientRequestId.uuidString.lowercased(), forKey: .clientRequestId)
        try container.encodeIfPresent(retryOfJobId?.uuidString.lowercased(), forKey: .retryOfJobId)
        try container.encodeIfPresent(plateSeedId?.uuidString.lowercased(), forKey: .plateSeedId)
    }
}

enum BackendJobStatus: String, Codable, Sendable {
    case queued, processing, succeeded, failed
}

struct BackendJobSummary: Decodable, Sendable {
    let id: UUID
    let type: String
    let status: BackendJobStatus
    let clientRequestId: UUID
    let retryOfJobId: UUID?
    let resultRecipeId: UUID?
    let errorCode: String?
    let errorMessage: String?
    let attemptCount: Int
    let maxAttempts: Int
    let startedAt: Date?
    let completedAt: Date?
    let createdAt: Date
    let updatedAt: Date
    var targetEntityType: String? = nil
    var targetEntityId: UUID? = nil
    var result: BackendJobResult? = nil

    enum CodingKeys: String, CodingKey {
        case id, type, status, clientRequestId, retryOfJobId, resultRecipeId
        case errorCode, errorMessage, attemptCount, maxAttempts
        case startedAt, completedAt, createdAt, updatedAt, targetEntityType, targetEntityId
    }
}

struct BackendRecipeRecord: Decodable, Sendable {
    let id: UUID
    let title: String
    let schemaVersion: String
    let content: RecipeDraft
    let plateSeedId: UUID?
    let revision: Int
    let createdAt: Date
    let updatedAt: Date
}

struct BackendJobDetailResponse: Decodable, Sendable {
    let job: BackendJobSummary
    let recipe: BackendRecipeRecord?
    var result: BackendJobResult? = nil
}

extension BackendJobDetailResponse {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        job = try fields.decode(BackendJobSummary.self, forKey: .job)
        recipe = try fields.decodeIfPresent(BackendRecipeRecord.self, forKey: .recipe)
        result = try BackendJobResult.decode(jobType: job.type, from: fields, forKey: .result)
    }

    private enum CodingKeys: String, CodingKey { case job, recipe, result }
}

extension BackendAPIClient: RecipeJobAPIProviding {
    func submitRecipeGenerate(
        _ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary {
        let response: Submission = try await authorized(
            "jobs/recipe-generate", method: "POST", body: request, deadline: deadline
        )
        return response.job
    }

    func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse {
        try await authorized("jobs/\(id.uuidString.lowercased())", deadline: deadline)
    }

    private struct Submission: Decodable, Sendable {
        let job: BackendJobSummary
    }
}
