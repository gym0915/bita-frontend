/**
 * [INPUT]: 依赖账号图片路径和下载元数据。
 * [OUTPUT]: 复用本机媒体，记录访问时间，按配额删除已同步冷图和派生成品。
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
    private struct IndexedFile: Codable, Equatable {
        let assetId: UUID
        let entry: CachedMediaEntry
    }

    private struct Index: Codable, Equatable {
        var byAssetId: [UUID: CachedMediaEntry] = [:]
        var bySha256: [String: String] = [:]
        var unavailableAssets: Set<UUID>?
        var lastAccess: [String: Date]?
        var files: [String: IndexedFile]?
    }

    static let diskBudget = 300_000_000

    private let layout: AccountStorageLayout
    private var index: Index

    init(layout: AccountStorageLayout) {
        self.layout = layout
        index = (try? JSONDecoder().decode(Index.self, from: Data(contentsOf: layout.mediaCacheIndex))) ?? Index()
        if index.files == nil {
            index.files = Dictionary(index.byAssetId.map {
                ($0.value.fileName, IndexedFile(assetId: $0.key, entry: $0.value))
            }, uniquingKeysWith: { first, _ in first })
        }
    }

    func lookup(_ descriptor: MediaDownloadDescriptor) throws -> URL? {
        guard !isUnavailable(descriptor.assetId) else { return nil }
        if let fileName = descriptor.preferredFileName,
           let url = existingFile(named: fileName, byteSize: descriptor.expectedByteSize),
           (index.byAssetId[descriptor.assetId].map {
               $0.fileName == fileName && matches($0, descriptor)
           } ?? false) || descriptor.expectedSha256 == nil ||
                (try? MediaFileDigest.sha256(of: url)) == descriptor.expectedSha256 {
            touch(fileName)
            return url
        }

        if let entry = index.byAssetId[descriptor.assetId] {
            if let url = existingFile(named: entry.fileName, byteSize: entry.byteSize) {
                if matches(entry, descriptor) { touch(entry.fileName); return url }
            } else {
                try removeIndexEntries(for: entry.fileName)
            }
        }

        if let alias = index.files?.values.first(where: {
            $0.assetId == descriptor.assetId && matches($0.entry, descriptor) &&
                existingFile(named: $0.entry.fileName, byteSize: $0.entry.byteSize) != nil
        }), let url = layout.mediaFileURL(named: alias.entry.fileName) {
            try record(assetId: descriptor.assetId, entry: alias.entry)
            return url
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

    func isUnavailable(_ id: UUID) -> Bool {
        index.unavailableAssets?.contains(id) == true
    }

    func markUnavailable(_ id: UUID) throws {
        var unavailable = index.unavailableAssets ?? []
        guard unavailable.insert(id).inserted else { return }
        try save(index.byAssetId.filter { $0.key != id }, unavailableAssets: unavailable,
                 files: index.files?.filter { $0.value.assetId != id })
    }

    func uploadedAsset(for file: NormalizedMediaFile) -> UUID? {
        index.byAssetId.first { _, entry in
            entry.sha256 == file.sha256 && entry.byteSize == file.byteSize && entry.mimeType == file.mimeType &&
                existingFile(named: entry.fileName, byteSize: entry.byteSize) != nil
        }?.key
    }

    func forgetAssets(_ ids: Set<UUID>) throws {
        let files = index.files?.filter { !ids.contains($0.value.assetId) }
        try save(index.byAssetId.filter { !ids.contains($0.key) }, files: files)
    }

    func record(assetId: UUID, entry: CachedMediaEntry) throws {
        guard layout.mediaFileURL(named: entry.fileName) != nil else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        var entries = index.byAssetId.filter {
            $0.value.fileName.lowercased() != entry.fileName.lowercased() || $0.value == entry
        }
        entries[assetId] = entry
        var unavailable = index.unavailableAssets ?? []
        unavailable.remove(assetId)
        var files = index.files ?? [:]
        files[entry.fileName] = IndexedFile(assetId: assetId, entry: entry)
        try save(entries, unavailableAssets: unavailable, files: files)
        touch(entry.fileName)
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

    func touch(_ fileName: String, at date: Date = .now) {
        guard let access = index.lastAccess?[fileName] else {
            index.lastAccess = (index.lastAccess ?? [:]).merging([fileName: date]) { _, new in new }
            return
        }
        if date > access { index.lastAccess?[fileName] = date }
    }

    func evictColdFiles(userId: String, protectedFileNames: Set<String>,
                        byteLimit: Int = diskBudget) throws {
        let uploads = try AccountPendingMediaUploadStore(layout: layout).load()
        let pending = try FileAccountPendingSyncStore(applicationSupport: layout.applicationSupport).records(for: userId)
        var protected = protectedFileNames.union(uploads.map(\.localFileName))
        var pendingAssets = Set(uploads.compactMap(\.assetId))
        for mutation in pending {
            let recipeImages = (mutation.latestSnapshot?.images ?? []) + (mutation.baseSnapshot?.images ?? [])
            let mealImages = (mutation.mealPayload?.images ?? []) + (mutation.mealImages ?? []).map(\.binding)
            pendingAssets.formUnion((recipeImages + mealImages).map(\.assetId))
            pendingAssets.formUnion(mutation.mealRestageAssetIDs ?? [])
            pendingAssets.formUnion((mutation.baseMealSnapshot?.mediaPlatingBlock.images ?? []).map(\.assetId))
            protected.formUnion((mutation.recipeMediaPaths ?? [:]).values.compactMap(RecipeImageReference.sharedMediaFileName))
        }
        let indexed = index.files ?? [:]
        protected.formUnion(indexed.filter { pendingAssets.contains($0.value.assetId) }.keys)
        protected.formUnion(index.byAssetId.filter { pendingAssets.contains($0.key) }.values.map(\.fileName))
        let names = Set(protected.map { $0.lowercased() })
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        var candidates: [(url: URL, size: Int, date: Date, isSource: Bool, canRemove: Bool)] = []
        for (name, file) in indexed {
            guard let url = existingFile(named: name, byteSize: file.entry.byteSize),
                  let values = try? url.resourceValues(forKeys: keys), let size = values.fileSize else { continue }
            candidates.append((url, size, index.lastAccess?[name] ?? values.contentModificationDate ?? .distantPast,
                               true, !names.contains(name.lowercased())))
        }
        let derived = (try? manager.contentsOfDirectory(at: layout.derivedDisplayDirectory,
            includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        for url in derived where url.pathExtension == "png" {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  values.isSymbolicLink != true, let size = values.fileSize else { continue }
            candidates.append((url, size, values.contentModificationDate ?? .distantPast, false, true))
        }
        var total = candidates.reduce(0) { $0 + $1.size }
        var evicted: Set<String> = []
        for candidate in candidates.sorted(by: { ($0.date, $0.url.path) < ($1.date, $1.url.path) }) {
            if total <= byteLimit { break }
            guard candidate.canRemove else { continue }
            try manager.removeItem(at: candidate.url)
            total -= candidate.size
            if candidate.isSource {
                evicted.insert(candidate.url.lastPathComponent)
                QiShiImagePipeline.shared.invalidate(url: candidate.url)
            }
        }
        try save(index.byAssetId.filter { !evicted.contains($0.value.fileName) },
                 files: indexed.filter { !evicted.contains($0.key) }, force: true)
    }

    private func matches(_ entry: CachedMediaEntry, _ descriptor: MediaDownloadDescriptor) -> Bool {
        entry.mimeType == descriptor.mimeType
            && (descriptor.expectedSha256 == nil || entry.sha256 == descriptor.expectedSha256)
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
        let matches: (String) -> Bool = { $0.lowercased() == fileName.lowercased() }
        try save(index.byAssetId.filter { !matches($0.value.fileName) },
                 files: index.files?.filter { !matches($0.key) })
    }

    private func save(_ entries: [UUID: CachedMediaEntry], unavailableAssets: Set<UUID>? = nil,
                      files: [String: IndexedFile]? = nil, force: Bool = false) throws {
        let bySha256 = Dictionary(
            entries.values.sorted { $0.fileName < $1.fileName }.map { ($0.sha256, $0.fileName) },
            uniquingKeysWith: { first, _ in first }
        )
        let files = files ?? index.files ?? [:]
        let next = Index(byAssetId: entries, bySha256: bySha256,
                         unavailableAssets: unavailableAssets ?? index.unavailableAssets,
                         lastAccess: index.lastAccess?.filter { files[$0.key] != nil }, files: files)
        guard force || next != index else { return }
        try FileManager.default.createDirectory(at: layout.directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: layout.mediaCacheIndex, options: .atomic)
        index = next
    }
}
