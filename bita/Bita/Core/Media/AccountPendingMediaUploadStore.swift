/**
 * [INPUT]: 依赖账号路径和媒体请求契约。
 * [OUTPUT]: 提供版本化上传队列、持久化阶段和原子保存。
 * [POS]: 分开保存食谱同步、食记同步和临时识别上传项。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum MediaOwnerEntityType: String, Codable, Sendable {
    case meal, recipe, recipeAnalysis
}

enum MediaUploadItemState: Codable, Equatable, Sendable {
    case pending, uploading, confirming, ready
    case failed(retryable: Bool, code: String, message: String)
}

struct PendingMediaUploadItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let ownerEntityType: MediaOwnerEntityType
    let ownerEntityId: UUID
    let role: MediaPurpose
    let localFileName: String
    var sha256: String?
    var mimeType: MediaMimeType?
    var byteSize: Int?
    var width: Int?
    var height: Int?
    var assetId: UUID?
    var state: MediaUploadItemState = .pending
    var attemptCount = 0
    let createdAt: Date
    var updatedAt: Date

    init(ownerEntityType: MediaOwnerEntityType, ownerEntityId: UUID, role: MediaPurpose,
         localFileName: String, createdAt: Date = .now) {
        id = UUID()
        self.ownerEntityType = ownerEntityType
        self.ownerEntityId = ownerEntityId
        self.role = role
        self.localFileName = localFileName
        self.createdAt = createdAt
        updatedAt = .now
    }
}

private struct PendingMediaUploadEnvelope: Codable {
    var schemaVersion = 1
    let items: [PendingMediaUploadItem]
}

struct AccountPendingMediaUploadStore {
    let layout: AccountStorageLayout

    func load() throws -> [PendingMediaUploadItem] {
        let data: Data
        do {
            data = try Data(contentsOf: layout.pendingMediaUploads)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
        let envelope = try JSONDecoder().decode(PendingMediaUploadEnvelope.self, from: data)
        guard envelope.schemaVersion == 1 else { throw CocoaError(.fileReadCorruptFile) }
        var items: [PendingMediaUploadItem] = []
        for item in envelope.items {
            guard layout.mediaFileURL(named: item.localFileName) != nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
            Self.merge(item, into: &items)
        }
        return items
    }

    func save(_ items: [PendingMediaUploadItem]) throws {
        var merged: [PendingMediaUploadItem] = []
        for item in items {
            guard layout.mediaFileURL(named: item.localFileName) != nil else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            Self.merge(item, into: &merged)
        }
        try FileManager.default.createDirectory(at: layout.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(PendingMediaUploadEnvelope(items: merged))
            .write(to: layout.pendingMediaUploads, options: .atomic)
    }

    static func merge(_ item: PendingMediaUploadItem, into items: inout [PendingMediaUploadItem]) {
        if let index = items.firstIndex(where: {
            $0.ownerEntityType == item.ownerEntityType && $0.ownerEntityId == item.ownerEntityId && $0.role == item.role
        }) {
            items[index] = item
        } else {
            items.append(item)
        }
    }
}
