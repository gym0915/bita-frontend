/**
 * [INPUT]: 依赖账号路径、同步操作、食谱快照和食记载荷。
 * [OUTPUT]: 提供队列变更、队尾合并及原子文件读写。
 * [POS]: 同步协调器以账号为边界持久化待推变更和幂等键。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum PendingSyncMutationState: Codable, Equatable, Sendable {
    case queued
    case failed(code: String, message: String?)
}

struct PendingSyncMutation: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var clientMutationId = UUID()
    var entityType: SyncEntityType = .recipe
    let entityId: UUID
    var operation: SyncOperation
    var baseRevision: Int
    var baseSnapshot: RecipeSyncSnapshot? = nil
    var latestSnapshot: RecipeSyncSnapshot? = nil
    var mealPayload: MealSyncPayloadDTO? = nil
    var state: PendingSyncMutationState = .queued
    var conflictRetryCount = 0
    var awaitingAcknowledgment = false

    var dto: SyncPushMutationDTO {
        .init(clientMutationId: clientMutationId, entityType: entityType, entityId: entityId,
              operation: operation, baseRevision: baseRevision,
              payload: latestSnapshot?.content, plateSeedId: latestSnapshot?.plateSeedID,
              mealPayload: mealPayload)
    }
}

extension Array where Element == PendingSyncMutation {
    mutating func enqueue(_ incoming: PendingSyncMutation, inFlightIDs: Set<UUID>) {
        let last = lastIndex { $0.entityId == incoming.entityId }
        guard let last, !inFlightIDs.contains(self[last].id) else {
            if incoming.operation == .upsert || incoming.baseRevision > 0 || last != nil {
                append(incoming)
            }
            return
        }

        let original = self[last]
        if original.operation == .delete, incoming.operation == .delete { return }

        // 仅当离线新建且从未尝试发包时，删除直接抵消；若曾发包结果未知则保留删除发给服务端收口。
        if incoming.operation == .delete, original.baseRevision == 0,
           !original.awaitingAcknowledgment,
           !prefix(last).contains(where: { $0.entityId == incoming.entityId }) {
            remove(at: last)
            return
        }

        var merged = incoming
        merged.id = original.id
        merged.baseRevision = original.baseRevision
        merged.baseSnapshot = incoming.operation == .upsert ? original.baseSnapshot : nil
        merged.awaitingAcknowledgment = original.awaitingAcknowledgment && original.baseRevision == 0
        self[last] = merged
    }

    /// 请求失败或断网取消后，将在途期间拆出的同实体相邻待发项重新折叠为一条最新快照。
    mutating func compactQueuedMutations(inFlightIDs: Set<UUID>) {
        var compacted: [PendingSyncMutation] = []
        compacted.reserveCapacity(count)
        for item in self {
            if item.state == .queued, !inFlightIDs.contains(item.id) {
                compacted.enqueue(item, inFlightIDs: inFlightIDs)
            } else {
                compacted.append(item)
            }
        }
        self = compacted
    }
}

@MainActor
protocol AccountPendingSyncStoring {
    func records(for userId: String) throws -> [PendingSyncMutation]
    func save(_ records: [PendingSyncMutation], for userId: String) throws
}

@MainActor
struct FileAccountPendingSyncStore: AccountPendingSyncStoring {
    var applicationSupport: URL = .applicationSupportDirectory

    private struct Envelope: Codable {
        var schemaVersion = 2
        let mutations: [PendingSyncMutation]
    }

    private struct LegacyPlaceholder: Decodable {
        let id: UUID
        let createdAt: Date
    }

    func records(for userId: String) throws -> [PendingSyncMutation] {
        let url = AccountStorageLayout(userId: userId, applicationSupport: applicationSupport).pendingSync
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            if (try? decoder.decode([LegacyPlaceholder].self, from: data)) != nil { return [] }
            let envelope = try decoder.decode(Envelope.self, from: data)
            guard envelope.schemaVersion == 2 else { throw CocoaError(.coderReadCorrupt) }
            return envelope.mutations
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    func save(_ records: [PendingSyncMutation], for userId: String) throws {
        let layout = AccountStorageLayout(userId: userId, applicationSupport: applicationSupport)
        try FileManager.default.createDirectory(at: layout.directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(Envelope(mutations: records)).write(to: layout.pendingSync, options: .atomic)
    }
}

@MainActor
final class InMemoryAccountPendingSyncStore: AccountPendingSyncStoring {
    private var queues: [Data: [PendingSyncMutation]] = [:]

    func records(for userId: String) -> [PendingSyncMutation] {
        queues[Data(userId.utf8), default: []]
    }

    func save(_ records: [PendingSyncMutation], for userId: String) {
        queues[Data(userId.utf8)] = records
    }
}
