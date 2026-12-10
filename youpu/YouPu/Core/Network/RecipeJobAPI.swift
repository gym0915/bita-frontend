/**
 * [INPUT]: 依赖受保护请求与食谱草稿契约。
 * [OUTPUT]: 提供食谱任务提交和单任务查询接口。
 * [POS]: 状态协调器通过此接口访问后端或测试夹具。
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

    enum CodingKeys: String, CodingKey { case sourceText, clientRequestId, retryOfJobId }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sourceText, forKey: .sourceText)
        try container.encode(clientRequestId.uuidString.lowercased(), forKey: .clientRequestId)
        try container.encodeIfPresent(retryOfJobId?.uuidString.lowercased(), forKey: .retryOfJobId)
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
}

struct BackendRecipeRecord: Decodable, Sendable {
    let id: UUID
    let title: String
    let schemaVersion: String
    let content: RecipeDraft
    let revision: Int
    let createdAt: Date
    let updatedAt: Date
}

struct BackendJobDetailResponse: Decodable, Sendable {
    let job: BackendJobSummary
    let recipe: BackendRecipeRecord?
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
