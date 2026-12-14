/**
 * [INPUT]: 依赖食谱仓库、食记图片引用和账号媒体下载。
 * [OUTPUT]: 提供远端图片落库、分级下载和跨库清理。
 * [POS]: 保留已匹配的本机展示图，其余路径从账号缓存回填。换图落库后清理旧文件。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
final class RecipeSharedMediaStore {
    private let repository: any RecipeRepository
    private let mealStore: SwiftDataMealPhotoStore?
    private let download: MediaDownloadCoordinator
    private let layout: AccountStorageLayout
    private var displayTasks: [UUID: DisplayTask] = [:]
    private var closed = false
    var onChange: (() -> Void)?

    private struct DisplayTask {
        let assetId: UUID
        let token: UUID
        let task: Task<Void, Never>
    }

    init(repository: any RecipeRepository, mealStore: SwiftDataMealPhotoStore?,
         download: MediaDownloadCoordinator, layout: AccountStorageLayout) {
        self.repository = repository
        self.mealStore = mealStore
        self.download = download
        self.layout = layout
        if let mealStore, mealStore.referencedRecipeMediaFileNames == nil {
            mealStore.referencedRecipeMediaFileNames = { [weak repository] in
                guard let repository else { throw RecipeRepositoryError.unavailable }
                return try repository.referencedSharedMediaFileNames()
            }
        }
    }

    func save(_ recipe: Recipe, replacing previous: Recipe?) throws {
        var recipe = recipe
        for image in recipe.syncedImages {
            if image.role == MediaPurpose.display.rawValue, hasFile(at: recipe.imagePath) { continue }
            guard let descriptor = descriptor(for: image, in: recipe),
                  let file = try? download.cachedFile(for: descriptor) else { continue }
            ServerRecipeMapper.setImagePath(RecipeImageReference.sharedMediaPath(for: file.lastPathComponent),
                                            for: descriptor.role, in: &recipe)
        }
        try repository.save(recipe)
        if let previous {
            cleanup(previous.imagePaths.subtracting(recipe.imagePaths))
        }
        requestDisplay(for: recipe)
    }

    func requestDisplay(for recipe: Recipe) {
        guard !closed else { return }
        guard let display = recipe.syncedImages.first(where: { $0.role == MediaPurpose.display.rawValue }),
              !hasFile(at: recipe.imagePath) else {
            displayTasks.removeValue(forKey: recipe.id)?.task.cancel()
            return
        }
        let id = recipe.id
        guard displayTasks[id]?.assetId != display.assetId else { return }
        displayTasks[id]?.task.cancel()
        let token = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            _ = try? await self.hydrate(id: id, includeDetail: false)
            if self.displayTasks[id]?.token == token { self.displayTasks[id] = nil }
        }
        displayTasks[id] = DisplayTask(assetId: display.assetId, token: token, task: task)
    }

    func retryDisplays() {
        guard !closed, let recipes = try? repository.recipes() else { return }
        for recipe in recipes { requestDisplay(for: recipe) }
    }

    func hydrate(id: UUID, includeDetail: Bool = true) async throws -> Recipe? {
        guard !closed else { throw MediaDownloadError.closed }
        guard let snapshot = try repository.recipe(id: id) else { return nil }
        let paths = ServerRecipeMapper.imagePaths(snapshot)
        let missing = snapshot.syncedImages.compactMap { image -> (MealSyncImage, MediaDownloadDescriptor)? in
            guard let descriptor = descriptor(for: image, in: snapshot),
                  includeDetail || descriptor.role == .display,
                  !hasFile(at: paths[descriptor.role]) else { return nil }
            return (image, descriptor)
        }
        if missing.isEmpty { return snapshot }

        return try await withThrowingTaskGroup(of: HydrationResult.self) { group in
            for (image, descriptor) in missing {
                group.addTask { [download] in
                    let priority: MediaDownloadPriority = descriptor.role == .display ? .high : .normal
                    do {
                        let file = try await download.ensureLocalFile(for: descriptor, priority: priority)
                        return HydrationResult(image: image, role: descriptor.role, file: .success(file))
                    } catch {
                        return HydrationResult(image: image, role: descriptor.role, file: .failure(error))
                    }
                }
            }
            var firstError: (any Error)?
            var changed = false
            defer { if changed && !closed { onChange?() } }
            for try await result in group {
                try Task.checkCancellation()
                guard !closed else { throw MediaDownloadError.closed }
                guard var current = try repository.recipe(id: id),
                      current.syncedImages.contains(result.image),
                      descriptor(for: result.image, in: current) != nil,
                      ServerRecipeMapper.imagePaths(current)[result.role] == paths[result.role] else { continue }
                switch result.file {
                case let .success(url):
                    let path = RecipeImageReference.sharedMediaPath(for: url.lastPathComponent)
                    guard hasFile(at: path) else {
                        firstError = firstError ?? MediaDownloadError.unavailable
                        continue
                    }
                    ServerRecipeMapper.setImagePath(path, for: result.role, in: &current)
                    try repository.save(current)
                    changed = true
                case let .failure(error):
                    firstError = firstError ?? error
                }
            }
            if let firstError { throw firstError }
            return try repository.recipe(id: id)
        }
    }

    func cleanup(_ paths: Set<String>) {
        guard !closed, !paths.isEmpty,
              let referenced = try? repository.referencedRecipeImagePaths() else { return }
        let referencedLocalURLs = Set(referenced.map { localURL(for: $0).path.lowercased() })
        var sharedFiles: [URL] = []
        for path in paths {
            if let name = RecipeImageReference.sharedMediaFileName(for: path),
               let url = layout.mediaFileURL(named: name) {
                sharedFiles.append(url)
            } else if !referencedLocalURLs.contains(localURL(for: path).path.lowercased()) {
                RecipeImageReference.removeLocalImage(path, directory: layout.recipeImages)
            }
        }
        mealStore?.removeUnreferenced(sharedFiles)
    }

    func close() {
        closed = true
        for job in displayTasks.values { job.task.cancel() }
        displayTasks.removeAll()
        onChange = nil
    }

    private struct HydrationResult: Sendable {
        let image: MealSyncImage
        let role: MediaPurpose
        let file: Result<URL, any Error>
    }

    private func localURL(for path: String) -> URL {
        RecipeImageReference.url(for: path, directory: layout.recipeImages).standardizedFileURL
    }

    private func hasFile(at path: String?) -> Bool {
        guard let path else { return false }
        return FileManager.default.fileExists(atPath: localURL(for: path).path)
    }

    private func descriptor(for image: MealSyncImage, in recipe: Recipe) -> MediaDownloadDescriptor? {
        guard let role = MediaPurpose(rawValue: image.role),
              let mimeType = MediaMimeType(rawValue: image.mimeType) else { return nil }
        if role == .foreground || role == .platingForeground {
            let preferred = recipe.foregroundRole
                ?? (recipe.syncedImages.contains { $0.role == MediaPurpose.foreground.rawValue }
                    ? .foreground : .platingForeground)
            guard role == preferred else { return nil }
        }
        return MediaDownloadDescriptor(assetId: image.assetId, role: role, expectedSha256: image.sha256,
                                       expectedByteSize: image.byteSize, mimeType: mimeType, preferredFileName: nil)
    }
}
