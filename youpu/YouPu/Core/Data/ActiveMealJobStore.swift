/**
 * [INPUT]: 依赖账号任务路径与食记任务类型。
 * [OUTPUT]: 提供食记和食谱摆盘任务记录、文件存储与内存替身。
 * [POS]: 原子保存已受理任务、服务端对话标识与重试来源，供账号恢复轮询。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum ActiveMealJobStatus: String, Codable, Sendable {
    case preparingUpload, submitting, queued, processing, failed
}

struct ActiveMealJobRecord: Codable, Equatable, Sendable {
    var localID: UUID = UUID()
    let jobType: MealJobType
    let targetType: MealJobTargetType
    let targetID: UUID
    var clientRequestId: UUID = UUID()
    var serverJobId: UUID? = nil
    var serverEditId: UUID? = nil
    var retryOfJobId: UUID? = nil
    var status: ActiveMealJobStatus = .preparingUpload
    var foregroundAssetId: UUID? = nil
    var foregroundFileName: String? = nil
    var errorCode: String? = nil
    var errorMessage: String? = nil
    var serverJobFailed: Bool? = nil
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
}

@MainActor
protocol ActiveMealJobStoring {
    func loadAll() throws -> [ActiveMealJobRecord]
    func saveAll(_ records: [ActiveMealJobRecord]) throws
    func deleteAll() throws
}

struct FileActiveMealJobStore: ActiveMealJobStoring {
    let fileURL: URL

    func loadAll() throws -> [ActiveMealJobRecord] {
        do {
            return try JSONDecoder().decode([ActiveMealJobRecord].self, from: Data(contentsOf: fileURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func saveAll(_ records: [ActiveMealJobRecord]) throws {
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

final class InMemoryActiveMealJobStore: ActiveMealJobStoring {
    private var records: [ActiveMealJobRecord]

    init(records: [ActiveMealJobRecord] = []) { self.records = records }

    func loadAll() throws -> [ActiveMealJobRecord] { records }
    func saveAll(_ records: [ActiveMealJobRecord]) throws { self.records = records }
    func deleteAll() throws { records = [] }
}
