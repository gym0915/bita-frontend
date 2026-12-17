/**
 * [INPUT]: 依赖食谱同步快照、账号图片目录和媒体上传队列。
 * [OUTPUT]: 准备主展示资产，确认后回填文件路径和媒体元数据。
 * [POS]: 使用独立上传副本，保留食谱与食记引用的原文件。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CryptoKit
import Foundation

@MainActor
final class RecipeSyncBridge {
    private let layout: AccountStorageLayout
    private let upload: MediaUploadCoordinator
    private let index: AccountMediaCacheIndex
    private let cleanup: (Set<String>) -> Void

    init(layout: AccountStorageLayout, upload: MediaUploadCoordinator, index: AccountMediaCacheIndex,
         cleanup: @escaping (Set<String>) -> Void) {
        self.layout = layout
        self.upload = upload
        self.index = index
        self.cleanup = cleanup
    }

    func prepare(_ mutation: PendingSyncMutation) throws -> RecipeSyncSnapshot? {
        guard var snapshot = mutation.latestSnapshot, let paths = mutation.recipeMediaPaths else {
            return mutation.latestSnapshot
        }
        let id = mutation.entityId
        // 同一源图可绑定多个角色。每个角色使用独立上传副本。
        let files = Dictionary(uniqueKeysWithValues: paths.map { role, path in
            (role, stagedName(id: id, role: role, path: path))
        })
        let obsolete = items(for: id).filter { files[$0.role] != $0.localFileName }
        upload.discardObsolete(for: id, ownerEntityType: .recipe, filesByRole: files)
        cleanupCopies(obsolete)

        for (role, path) in paths {
            guard let name = files[role], let target = layout.mediaFileURL(named: name) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }
            if items(for: id).contains(where: { $0.role == role && $0.localFileName == name }) { continue }
            let created = try stageCopy(from: path, to: target)
            do {
                try upload.enqueue(ownerEntityType: .recipe, ownerEntityId: id, role: role, localFileName: name)
            } catch {
                if created { try? FileManager.default.removeItem(at: target) }
                throw error
            }
        }
        for (role, name) in files {
            guard let item = items(for: id).first(where: { $0.role == role && $0.localFileName == name }),
                  item.state == .ready, let asset = item.assetId else { return nil }
            snapshot.images.append(.init(role: role.rawValue, assetId: asset))
        }
        snapshot.images.sort { $0.role < $1.role }
        if snapshot.images.contains(where: { $0.role == MediaPurpose.edible.rawValue }) {
            snapshot.plating?.foregroundRole = nil
            snapshot.plating?.foregroundAssetId = nil
        }
        return snapshot
    }

    func withUploadedMetadata(_ recipe: Recipe, bindings: [MealSyncImageBinding]) -> Recipe {
        var recipe = recipe
        for item in items(for: recipe.id) where item.state == .ready {
            guard let id = item.assetId, bindings.contains(.init(role: item.role.rawValue, assetId: id)),
                  let mime = item.mimeType, let bytes = item.byteSize, let sha = item.sha256,
                  let width = item.width, let height = item.height else { continue }
            recipe.syncedImages.removeAll { $0.role == item.role.rawValue }
            recipe.syncedImages.append(.init(role: item.role.rawValue, assetId: id, sha256: sha,
                mimeType: mime.rawValue, byteSize: bytes, width: width, height: height))
            let path = RecipeImageReference.sharedMediaPath(for: item.localFileName)
            let showsOriginal = item.role == .original && recipe.imagePath == recipe.originalImagePath
            ServerRecipeMapper.setImagePath(path, for: item.role, in: &recipe)
            if showsOriginal { recipe.imagePath = path }
        }
        return recipe
    }

    func discardUploads(for id: UUID) {
        let copies = items(for: id)
        upload.cancelAndPurge(for: id, ownerEntityType: .recipe)
        cleanupCopies(copies)
    }

    func resetRejectedUploads(for id: UUID, assets: [MealSyncImageBinding]) throws {
        try index.forgetAssets(Set(assets.map(\.assetId)))
        discardUploads(for: id)
    }

    func retryFailed() { upload.retryFailed() }

    func uploadedDisplayPath(for recipe: Recipe, assetId: UUID) -> String? {
        guard let path = recipe.imagePath else { return nil }
        let name = stagedName(id: recipe.id, role: .display, path: path)
        return items(for: recipe.id).contains {
            $0.role == .display && $0.localFileName == name && $0.state == .ready && $0.assetId == assetId
        } ? path : nil
    }

    private func items(for id: UUID) -> [PendingMediaUploadItem] {
        upload.items.filter { $0.ownerEntityType == .recipe && $0.ownerEntityId == id }
    }

    private func stageCopy(from path: String, to target: URL) throws -> Bool {
        let files = FileManager.default
        guard !files.fileExists(atPath: target.path) else { return false }
        let source = RecipeImageReference.url(for: path, directory: layout.recipeImages)
        let part = layout.mediaTempDirectory.appending(path: "\(UUID().uuidString).part")
        try files.createDirectory(at: layout.mealImages, withIntermediateDirectories: true)
        try files.createDirectory(at: layout.mediaTempDirectory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: part) }
        try files.copyItem(at: source, to: part)
        try files.moveItem(at: part, to: target)
        return true
    }

    private func stagedName(id: UUID, role: MediaPurpose, path: String) -> String {
        let hash = SHA256.hash(data: Data("\(id.uuidString)/\(role.rawValue)/\(path)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "recipe-\(hash).\(URL(fileURLWithPath: path).pathExtension)"
    }

    private func cleanupCopies(_ items: [PendingMediaUploadItem]) {
        cleanup(Set(items.map { RecipeImageReference.sharedMediaPath(for: $0.localFileName) }))
    }
}
