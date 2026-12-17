/**
 * [INPUT]: 依赖账号状态文件路径与回填游标契约。
 * [OUTPUT]: 提供同步状态值、文件存储和内存存储。
 * [POS]: 同步协调器在业务库提交后保存增量游标和回填进度。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct SyncDateRange: Codable, Equatable, Sendable {
    let fromDate: String
    let toDate: String

    func contains(_ date: String) -> Bool {
        fromDate <= date && date <= toDate
    }
}

struct SyncState: Codable, Equatable, Sendable {
    var deltaCursor: Int64 = 0
    var snapshotSyncSeq: Int64?
    var mealsBackfillCursor: MealBackfillCursor?
    var mealsBackfillDone = false
    var recipesBackfillCursor: RecipeBackfillCursor?
    var recipesBackfillDone = false
    var mealDates: Set<String> = []
    var hydratedDateRanges: [SyncDateRange] = []
    var mealTombstones: [UUID: Int] = [:]
    var recipeTombstones: [UUID: Int] = [:]
}

@MainActor
protocol SyncStateStoring: Sendable {
    func loadState() throws -> SyncState
    func saveState(_ state: SyncState) throws
}

struct FileSyncStateStore: SyncStateStoring {
    let fileURL: URL

    func loadState() throws -> SyncState {
        do {
            return try JSONDecoder().decode(SyncState.self, from: Data(contentsOf: fileURL))
        } catch CocoaError.fileReadNoSuchFile {
            return SyncState()
        }
    }

    func saveState(_ state: SyncState) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: fileURL, options: .atomic)
    }
}

final class InMemorySyncStateStore: SyncStateStoring {
    private var state: SyncState

    init(state: SyncState = .init()) { self.state = state }

    func loadState() -> SyncState { state }
    func saveState(_ state: SyncState) { self.state = state }

    convenience init(cursor: Int64) { self.init(state: SyncState(deltaCursor: cursor)) }
    func loadCursor() -> Int64 { state.deltaCursor }
}

typealias SyncCursorStoring = SyncStateStoring
typealias FileSyncCursorStore = FileSyncStateStore
typealias InMemorySyncCursorStore = InMemorySyncStateStore

extension SyncStateStoring {
    func loadCursor() throws -> Int64 { try loadState().deltaCursor }
    func saveCursor(_ cursor: Int64) throws {
        var state = try loadState()
        state.deltaCursor = cursor
        try saveState(state)
    }
}
