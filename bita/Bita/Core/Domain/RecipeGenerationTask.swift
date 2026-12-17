import Foundation

enum RecipeGenerationTaskStatus: String, Codable, CaseIterable, Sendable {
    case pending
    case running
    case interrupted
    case completed
    case failed
    case cancelled

    var isRecoverable: Bool {
        switch self {
        case .pending, .running, .interrupted, .failed:
            true
        case .completed, .cancelled:
            false
        }
    }
}

/// 记录本次尝试的可重放输入，不包含 API Key 等敏感信息。
struct RecipeGenerationRequestSnapshot: Codable, Equatable, Sendable {
    let sourceText: String
    let provider: String
    let modelName: String
    let promptVersion: String
    let temperature: Double
    let topP: Double
    let maximumOutputTokens: Int
    let thinkingEnabled: Bool
    let reasoningEffort: String?
    let streaming: Bool?
    let baseURL: String?

    init(
        sourceText: String,
        provider: String,
        modelName: String,
        promptVersion: String,
        temperature: Double,
        topP: Double = 1.0,
        maximumOutputTokens: Int,
        thinkingEnabled: Bool = false,
        reasoningEffort: String? = nil,
        streaming: Bool? = nil,
        baseURL: String? = nil
    ) {
        self.sourceText = sourceText
        self.provider = provider
        self.modelName = modelName
        self.promptVersion = promptVersion
        self.temperature = temperature
        self.topP = topP
        self.maximumOutputTokens = maximumOutputTokens
        self.thinkingEnabled = thinkingEnabled
        self.reasoningEffort = reasoningEffort
        self.streaming = streaming
        self.baseURL = baseURL
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceText = try container.decode(String.self, forKey: .sourceText)
        provider = try container.decode(String.self, forKey: .provider)
        modelName = try container.decode(String.self, forKey: .modelName)
        promptVersion = try container.decode(String.self, forKey: .promptVersion)
        temperature = try container.decode(Double.self, forKey: .temperature)
        topP = try container.decodeIfPresent(Double.self, forKey: .topP) ?? 1.0
        maximumOutputTokens = try container.decode(Int.self, forKey: .maximumOutputTokens)
        thinkingEnabled = try container.decodeIfPresent(Bool.self, forKey: .thinkingEnabled) ?? false
        reasoningEffort = try container.decodeIfPresent(String.self, forKey: .reasoningEffort)
        streaming = try container.decodeIfPresent(Bool.self, forKey: .streaming)
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL)
    }
}

struct RecipeGenerationTaskRecord: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let recipeID: UUID
    var sessionID: UUID?
    var request: RecipeGenerationRequestSnapshot
    var status: RecipeGenerationTaskStatus
    var attemptCount: Int
    var lastErrorKey: String?
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        recipeID: UUID = UUID(),
        sessionID: UUID? = nil,
        request: RecipeGenerationRequestSnapshot,
        status: RecipeGenerationTaskStatus = .pending,
        attemptCount: Int = 0,
        lastErrorKey: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.recipeID = recipeID
        self.sessionID = sessionID
        self.request = request
        self.status = status
        self.attemptCount = attemptCount
        self.lastErrorKey = lastErrorKey
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var sourcePreview: String {
        let source = request.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard source.count > 48 else { return source }
        return String(source.prefix(48)) + "…"
    }
}
