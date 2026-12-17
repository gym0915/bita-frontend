/**
 * [INPUT]: 依赖同步实体类型和冲突处理结果。
 * [OUTPUT]: 在 Debug 诊断区提供当前账号最近 20 条冲突。
 * [POS]: 每个同步协调器持有独立的内存缓冲。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation
import Observation

@MainActor @Observable
final class SyncConflictLogStore {
    struct Entry: Identifiable {
        let id = UUID()
        let date: Date
        let entityType: SyncEntityType
        let entityId: UUID
        let blocks: [String]
        let outcome: String
    }

    private static let capacity = 20
    private(set) var entries: [Entry] = []

    func record(entityType: SyncEntityType, entityId: UUID, blocks: [String] = [], outcome: String) {
        entries.append(.init(date: .now, entityType: entityType, entityId: entityId, blocks: blocks, outcome: outcome))
        if entries.count > Self.capacity { entries.removeFirst() }
    }

    func clear() { entries.removeAll() }
}
#endif
