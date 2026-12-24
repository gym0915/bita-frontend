/**
 * [INPUT]: 依赖当前账号的任务文件路径。
 * [OUTPUT]: 提供分诊、确认和食谱任务记录与文件、内存存储。
 * [POS]: 原子保存任务快照、菜名和进度阶段。旧快照缺少尝试次数时按首次尝试恢复。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum ActiveRecipeJobStatus: String, Codable, Sendable {
    case submitting, queued, processing, failed, awaitingSelection, rejected

    var isPollable: Bool { self == .queued || self == .processing }
}

enum ActiveRecipeJobFailureKind: String, Codable, Sendable {
    case submitOffline, submitTimeout, submitFailed, serverFailed
}

struct ActiveRecipeJobRecord: Codable, Equatable, Sendable {
    let localID: UUID
    var clientRequestId: UUID
    var serverJobId: UUID?
    var retryOfJobId: UUID?
    let plateSeedID: UUID
    let sourceText: String
    var status: ActiveRecipeJobStatus
    var failureKind: ActiveRecipeJobFailureKind?
    var errorCode: String?
    var errorMessage: String?
    let createdAt: Date
    var startedAt: Date
    var processingStartedAt: Date?
    var updatedAt: Date
    var attemptCount: Int = 1
    var isTriage: Bool = false
    var triageResult: RecipeTriageResult? = nil
    var confirmation: ConfirmRecipeTriageRequest? = nil
    var requiresTriageRetry: Bool = false
    var displayTitle: String? = nil
    var inkStartedAt: Date? = nil
    var colorStartedAt: Date? = nil
    var progressStage: String? = nil
}

extension ActiveRecipeJobRecord {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        localID = try fields.decode(UUID.self, forKey: .localID)
        clientRequestId = try fields.decode(UUID.self, forKey: .clientRequestId)
        serverJobId = try fields.decodeIfPresent(UUID.self, forKey: .serverJobId)
        retryOfJobId = try fields.decodeIfPresent(UUID.self, forKey: .retryOfJobId)
        plateSeedID = try fields.decode(UUID.self, forKey: .plateSeedID)
        sourceText = try fields.decode(String.self, forKey: .sourceText)
        status = try fields.decode(ActiveRecipeJobStatus.self, forKey: .status)
        failureKind = try fields.decodeIfPresent(ActiveRecipeJobFailureKind.self, forKey: .failureKind)
        errorCode = try fields.decodeIfPresent(String.self, forKey: .errorCode)
        errorMessage = try fields.decodeIfPresent(String.self, forKey: .errorMessage)
        createdAt = try fields.decode(Date.self, forKey: .createdAt)
        startedAt = try fields.decode(Date.self, forKey: .startedAt)
        processingStartedAt = try fields.decodeIfPresent(Date.self, forKey: .processingStartedAt)
        updatedAt = try fields.decode(Date.self, forKey: .updatedAt)
        attemptCount = try fields.decodeIfPresent(Int.self, forKey: .attemptCount) ?? 1
        isTriage = try fields.decodeIfPresent(Bool.self, forKey: .isTriage) ?? false
        triageResult = try fields.decodeIfPresent(RecipeTriageResult.self, forKey: .triageResult)
        confirmation = try fields.decodeIfPresent(ConfirmRecipeTriageRequest.self, forKey: .confirmation)
        requiresTriageRetry = try fields.decodeIfPresent(Bool.self, forKey: .requiresTriageRetry) ?? false
        displayTitle = try fields.decodeIfPresent(String.self, forKey: .displayTitle)
        inkStartedAt = try fields.decodeIfPresent(Date.self, forKey: .inkStartedAt)
        colorStartedAt = try fields.decodeIfPresent(Date.self, forKey: .colorStartedAt)
        progressStage = try fields.decodeIfPresent(String.self, forKey: .progressStage)
    }
}

@MainActor
protocol ActiveRecipeJobStoring {
    func loadAll() throws -> [ActiveRecipeJobRecord]
    func saveAll(_ records: [ActiveRecipeJobRecord]) throws
    func deleteAll() throws
}

struct FileActiveRecipeJobStore: ActiveRecipeJobStoring {
    let fileURL: URL

    func loadAll() throws -> [ActiveRecipeJobRecord] {
        do {
            return try JSONDecoder().decode([ActiveRecipeJobRecord].self, from: Data(contentsOf: fileURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func saveAll(_ records: [ActiveRecipeJobRecord]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(records).write(to: fileURL, options: .atomic)
    }

    func deleteAll() throws {
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
        }
    }
}

final class InMemoryActiveRecipeJobStore: ActiveRecipeJobStoring {
    private var records: [ActiveRecipeJobRecord]

    init(records: [ActiveRecipeJobRecord] = []) { self.records = records }

    func loadAll() throws -> [ActiveRecipeJobRecord] { records }
    func saveAll(_ records: [ActiveRecipeJobRecord]) throws { self.records = records }
    func deleteAll() throws { records = [] }
}
