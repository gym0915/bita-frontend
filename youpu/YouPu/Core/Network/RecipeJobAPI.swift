/**
 * [INPUT]: 依赖受保护请求、食谱草稿与食记任务结果契约。
 * [OUTPUT]: 提供分诊、候选确认、食谱任务提交和通用任务详情。
 * [POS]: 入谱请求携带盘面种子。精确重试省略原文。详情读取顶层任务结果、菜名和进度阶段。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

protocol RecipeJobAPIProviding: Sendable {
    func submitRecipeGenerate(
        _ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary

    func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse
    func submitRecipeTriage(_ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant) async throws -> BackendJobSummary
    func confirmRecipeTriage(id: UUID, request: ConfirmRecipeTriageRequest, deadline: ContinuousClock.Instant) async throws -> ConfirmRecipeTriageResponse
}

extension RecipeJobAPIProviding {
    func submitRecipeTriage(_ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
        try await submitRecipeGenerate(request, deadline: deadline)
    }
    func confirmRecipeTriage(id: UUID, request: ConfirmRecipeTriageRequest, deadline: ContinuousClock.Instant) async throws -> ConfirmRecipeTriageResponse {
        throw BackendAPIError.invalidResponse
    }
}

struct RecipeTriageCandidate: Codable, Equatable, Identifiable, Sendable {
    let candidateId: String
    let title: String
    let summary: String
    let relationType: String
    var id: String { candidateId }
}

struct RecipeTriageResult: Codable, Equatable, Sendable {
    let isRecipe: Bool
    let outcome: String
    let rejectReason: String?
    let truncated: Bool
    let autoDispatchedJobId: UUID?
    let confirmedAt: String?
    let confirmedClientRequestId: UUID?
    var remainingSlots: Int
    let candidates: [RecipeTriageCandidate]
}

struct ConfirmRecipeTriageRequest: Codable, Equatable, Sendable {
    struct Selection: Codable, Equatable, Sendable {
        let candidateId: String
        let plateSeedId: UUID
    }
    let clientRequestId: UUID
    let selections: [Selection]
}

struct ConfirmRecipeTriageResponse: Decodable, Sendable {
    struct DispatchedJob: Decodable, Sendable {
        let candidateId: String
        let jobId: UUID
        let title: String
        let plateSeedId: UUID?
        let status: BackendJobStatus
    }
    let triageJobId: UUID
    let dispatchedJobs: [DispatchedJob]
}

struct CreateRecipeGenerateJobRequest: Encodable, Equatable, Sendable {
    let sourceText: String?
    let clientRequestId: UUID
    let retryOfJobId: UUID?
    let plateSeedId: UUID?

    enum CodingKeys: String, CodingKey { case sourceText, clientRequestId, retryOfJobId, plateSeedId }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(sourceText, forKey: .sourceText)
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
    var displayTitle: String? = nil
    var progressStage: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, type, status, clientRequestId, retryOfJobId, resultRecipeId
        case errorCode, errorMessage, attemptCount, maxAttempts
        case startedAt, completedAt, createdAt, updatedAt, targetEntityType, targetEntityId, displayTitle, progressStage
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
    func submitRecipeTriage(_ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
        let response: Submission = try await authorized("jobs/recipe-triage", method: "POST", body: request, deadline: deadline)
        return response.job
    }

    func confirmRecipeTriage(id: UUID, request: ConfirmRecipeTriageRequest, deadline: ContinuousClock.Instant) async throws -> ConfirmRecipeTriageResponse {
        try await authorized("jobs/recipe-triage/\(id.uuidString.lowercased())/confirm", method: "POST", body: request, deadline: deadline)
    }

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
