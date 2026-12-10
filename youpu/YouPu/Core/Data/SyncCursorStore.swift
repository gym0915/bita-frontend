/**
 * [INPUT]: 依赖账号游标文件路径。
 * [OUTPUT]: 提供拉取游标的文件和内存存储。
 * [POS]: 同步协调器在整页写入业务库后提交游标。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
protocol SyncCursorStoring: Sendable {
    func loadCursor() throws -> Int64
    func saveCursor(_ cursor: Int64) throws
#if DEBUG
    func resetCursor() throws
#endif
}

struct FileSyncCursorStore: SyncCursorStoring {
    let fileURL: URL

    func loadCursor() throws -> Int64 {
        do {
            return try JSONDecoder().decode(Int64.self, from: Data(contentsOf: fileURL))
        } catch CocoaError.fileReadNoSuchFile {
            return 0
        }
    }

    func saveCursor(_ cursor: Int64) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(cursor).write(to: fileURL, options: .atomic)
    }

#if DEBUG
    func resetCursor() throws { try saveCursor(0) }
#endif
}

final class InMemorySyncCursorStore: SyncCursorStoring {
    private var cursor: Int64

    init(cursor: Int64 = 0) { self.cursor = cursor }

    func loadCursor() -> Int64 { cursor }
    func saveCursor(_ cursor: Int64) { self.cursor = cursor }
#if DEBUG
    func resetCursor() { cursor = 0 }
#endif
}
