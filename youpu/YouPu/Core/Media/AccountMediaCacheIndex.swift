/**
 * [INPUT]: 依赖账号图片路径和下载元数据。
 * [OUTPUT]: 查找可复用上传资产和已下载文件，清理无引用文件。
 * [POS]: 将下载记录指向 MealImages 内的相对文件名。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct CachedMediaEntry: Codable, Equatable, Sendable {
    let fileName: String
    let sha256: String
    let byteSize: Int
    let mimeType: MediaMimeType
}

@MainActor
final class AccountMediaCacheIndex {
    private struct Index: Codable, Equatable {
        var byAssetId: [UUID: CachedMediaEntry] = [:]
        var bySha256: [String: String] = [:]
    }

    private let layout: AccountStorageLayout
    private var index: Index

    init(layout: AccountStorageLayout) {
        self.layout = layout
        index = (try? JSONDecoder().decode(Index.self, from: Data(contentsOf: layout.mediaCacheIndex))) ?? Index()
    }

    func lookup(_ descriptor: MediaDownloadDescriptor) throws -> URL? {
        if let fileName = descriptor.preferredFileName,
           let url = existingFile(named: fileName, byteSize: descriptor.expectedByteSize) {
            return url
        }

        if let entry = index.byAssetId[descriptor.assetId] {
            if let url = existingFile(named: entry.fileName, byteSize: entry.byteSize) {
                if matches(entry, descriptor) { return url }
            } else {
                try removeIndexEntries(for: entry.fileName)
            }
        }

        if let sha = descriptor.expectedSha256 {
            while let fileName = index.bySha256[sha],
                  let entry = index.byAssetId.values.first(where: { $0.fileName == fileName && $0.sha256 == sha }) {
                if let url = existingFile(named: fileName, byteSize: entry.byteSize) {
                    guard matches(entry, descriptor) else { return nil }
                    try record(assetId: descriptor.assetId, entry: entry)
                    return url
                }
                try removeIndexEntries(for: fileName)
            }
        }
        return nil
    }

    func uploadedAsset(for file: NormalizedMediaFile) -> UUID? {
        index.byAssetId.first { _, entry in
            entry.sha256 == file.sha256 && entry.byteSize == file.byteSize && entry.mimeType == file.mimeType &&
                existingFile(named: entry.fileName, byteSize: entry.byteSize) != nil
        }?.key
    }

    func forgetAssets(_ ids: Set<UUID>) throws {
        try save(index.byAssetId.filter { !ids.contains($0.key) })
    }

    func record(assetId: UUID, entry: CachedMediaEntry) throws {
        guard layout.mediaFileURL(named: entry.fileName) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var entries = index.byAssetId.filter {
            $0.value.fileName.lowercased() != entry.fileName.lowercased() || $0.value == entry
        }
        entries[assetId] = entry
        try save(entries)
    }

    func removeUnusedFiles(_ candidateFileNames: [String], referencedFileNames: Set<String>) throws {
        let references = Set(referencedFileNames.map { $0.lowercased() })
        for fileName in Set(candidateFileNames) where !references.contains(fileName.lowercased()) {
            guard let url = layout.mediaFileURL(named: fileName) else { continue }
            do {
                try FileManager.default.removeItem(at: url)
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                // 文件已被清理，仍需移除索引。
            }
            QiShiImagePipeline.shared.invalidate(url: url)
            try removeIndexEntries(for: fileName)
        }
    }

    private func matches(_ entry: CachedMediaEntry, _ descriptor: MediaDownloadDescriptor) -> Bool {
        (descriptor.expectedSha256 == nil || entry.sha256 == descriptor.expectedSha256)
            && (descriptor.expectedByteSize == nil || entry.byteSize == descriptor.expectedByteSize)
    }

    private func existingFile(named fileName: String, byteSize: Int?) -> URL? {
        guard let url = layout.mediaFileURL(named: fileName),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, byteSize == nil || size == byteSize else { return nil }
        return url
    }

    private func removeIndexEntries(for fileName: String) throws {
        try save(index.byAssetId.filter { $0.value.fileName.lowercased() != fileName.lowercased() })
    }

    private func save(_ entries: [UUID: CachedMediaEntry]) throws {
        let bySha256 = Dictionary(
            entries.values.sorted { $0.fileName < $1.fileName }.map { ($0.sha256, $0.fileName) },
            uniquingKeysWith: { first, _ in first }
        )
        let next = Index(byAssetId: entries, bySha256: bySha256)
        guard next != index else { return }
        try FileManager.default.createDirectory(at: layout.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: layout.mediaCacheIndex, options: .atomic)
        index = next
    }
}
