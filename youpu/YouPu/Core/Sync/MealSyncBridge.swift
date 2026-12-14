/**
 * [INPUT]: 依赖食记仓储、媒体上传队列和同步协调器。
 * [OUTPUT]: 提供食记同步、分析前骨架确认与隔离的食谱识别上传。
 * [POS]: 初始分析上传由单次请求授权。普通摆盘编辑保留原同步路径。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
final class MealSyncBridge {
    private let store: SwiftDataMealPhotoStore
    private let upload: MediaUploadCoordinator
    private let sync: SyncCoordinator
    private var explicitPreparations: Set<UUID> = []
    private var recipeUploadFiles: [UUID: String] = [:]
    private var stickerTimers: [UUID: Task<Void, Never>] = [:]
    private var timedOut: Set<UUID> = []
    private var lastPayload: [UUID: MealSyncPayloadDTO] = [:]

    init(store: SwiftDataMealPhotoStore, upload: MediaUploadCoordinator, sync: SyncCoordinator) {
        self.store = store; self.upload = upload; self.sync = sync
        sync.mealStore = store; sync.mealUpload = upload
        sync.canPushMeal = { [weak self] id in self?.canSync(id) == true }
        upload.canUploadItem = { [weak self] item in
            if item.ownerEntityType == .meal { return self?.canSync(item.ownerEntityId) == true }
            return item.ownerEntityType == .recipe || self?.recipeUploadFiles[item.ownerEntityId] == item.localFileName
        }
        upload.failsImmediately = { [weak self] item in
            item.ownerEntityType == .recipeAnalysis ||
                (item.ownerEntityType == .meal && self?.explicitPreparations.contains(item.ownerEntityId) == true)
        }
        sync.onMealConflictResolved = { [weak self] id in
            guard let self else { return }
            self.lastPayload[id] = try? self.store.mealSyncPayload(for: id)
            self.sync.endMealStaging(id)
        }
        store.onMealChanged = { [weak self] id in self?.scheduleMealSync(id) }
        store.onMealDeleted = { [weak self] id, revision in
            guard let self else { return }
            self.stickerTimers.removeValue(forKey: id)?.cancel()
            self.timedOut.remove(id); self.lastPayload.removeValue(forKey: id)
            self.sync.endMealStaging(id)
            do { try self.sync.recordMealDelete(entityId: id, baseRevision: revision) }
            catch { QiShiLogger.error(.recipeSync, "meal.deleteEnqueueFailed error=\(QiShiLogger.describe(error))") }
        }
        upload.onEntityReadyForSync = { [weak self] id in self?.scheduleMealSync(id) }
        upload.onLocalFileNormalized = { [weak self] id, role, file in
            guard let self else { return }
            do { try self.store.updateNormalizedImage(mealID: id, role: role.rawValue, file: file) }
            catch { QiShiLogger.error(.recipeSync, "meal.normalizationSaveFailed error=\(QiShiLogger.describe(error))") }
        }
        for id in Set(upload.items.filter { $0.ownerEntityType == .recipeAnalysis }.map(\.ownerEntityId)) {
            upload.cancelAndPurge(for: id, ownerEntityType: .recipeAnalysis)
        }
        for id in Set(upload.items.filter { $0.ownerEntityType == .meal }.map(\.ownerEntityId)) {
            timedOut.insert(id)
            scheduleMealSync(id)
        }
    }

    private func canSync(_ id: UUID) -> Bool {
        if explicitPreparations.contains(id) { return true }
        do { return try store.record(for: id)?.blocksAutomaticAnalysisSync != true }
        catch { return false }
    }

    func scheduleMealSync(_ id: UUID) {
        guard canSync(id), !explicitPreparations.contains(id) else { return }
        do { _ = try stage(id, waitsForSticker: true) }
        catch { QiShiLogger.error(.recipeSync, "meal.enqueueFailed error=\(QiShiLogger.describe(error))") }
    }

    private func stage(_ id: UUID, waitsForSticker: Bool) throws -> MealSyncPayloadDTO? {
        sync.beginMealStaging(id)
        guard let meal = try store.record(for: id) else { sync.endMealStaging(id); return nil }
        let pendingSticker = waitsForSticker && meal.pendingStickerBounds != nil
        if pendingSticker && !upload.networkAvailable { timedOut.insert(id) }
        if pendingSticker && !timedOut.contains(id) && stickerTimers[id] == nil {
            stickerTimers[id] = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self else { return }
                self.stickerTimers[id] = nil; self.timedOut.insert(id)
                self.scheduleMealSync(id)
            }
        } else if !pendingSticker {
            stickerTimers.removeValue(forKey: id)?.cancel()
            timedOut.remove(id)
        }
        let filesByRole = Dictionary(meal.images.compactMap { image -> (MediaPurpose, String)? in
            guard let role = MediaPurpose(rawValue: ServerMealMapper.serverRole(image.role)), role != .visionSticker else { return nil }
            return (role, image.fileName)
        }, uniquingKeysWith: { first, _ in first })
        upload.discardObsolete(for: id, filesByRole: filesByRole)
        for image in meal.images {
            let role = ServerMealMapper.serverRole(image.role)
            guard let purpose = MediaPurpose(rawValue: role), purpose != .visionSticker else { continue }
            if image.mediaAssetID != nil { continue }
            if role == "display" && pendingSticker && !timedOut.contains(id) { continue }
            if !waitsForSticker && upload.items.contains(where: {
                $0.ownerEntityType == .meal && $0.ownerEntityId == id && $0.role == purpose && $0.localFileName == image.fileName
            }) { continue }
            try upload.enqueue(ownerEntityType: .meal, ownerEntityId: id, role: purpose, localFileName: image.fileName)
        }
        if pendingSticker && !timedOut.contains(id) { return nil }
        for item in upload.items where item.ownerEntityType == .meal && item.ownerEntityId == id {
            guard item.state == .ready, let assetID = item.assetId, let sha = item.sha256,
                  let mime = item.mimeType, let bytes = item.byteSize,
                  let width = item.width, let height = item.height,
                  meal.images.contains(where: { ServerMealMapper.serverRole($0.role) == item.role.rawValue && $0.fileName == item.localFileName }) else { return nil }
            try store.updateImageMediaMetadata(mealID: id, role: item.role.rawValue, assetID: assetID,
                sha256: sha, mimeType: mime.rawValue, byteSize: bytes, width: width, height: height)
        }
        guard let payload = try store.mealSyncPayload(for: id) else { return nil }
        if payload != lastPayload[id] {
            try sync.recordMealUpsert(entityId: id, baseRevision: meal.serverRevision ?? 0, payload: payload)
            lastPayload[id] = payload
        }
        sync.endMealStaging(id)
        return payload
    }

    func prepareForAnalysis(_ id: UUID) async throws -> MealSyncPayloadDTO {
        guard upload.networkAvailable else { throw BackendAPIError.networkUnavailable }
        explicitPreparations.insert(id)
        var prepared = false
        defer {
            explicitPreparations.remove(id)
            if !prepared {
                upload.cancelAndPurge(for: id, ownerEntityType: .meal)
                sync.endMealStaging(id)
                lastPayload[id] = nil
            }
        }

        upload.retryFailed(for: id)
        try sync.prepareMealJobPush(id: id)
        let deadline = ContinuousClock.now + .seconds(90)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            guard upload.networkAvailable else { throw BackendAPIError.networkUnavailable }
            if case .failed = upload.entityUploadState(for: id) {
                throw BackendAPIError.invalidResponse
            }
            if let payload = try stage(id, waitsForSticker: false) {
                if sync.hasPendingMealPush(id: id) { try await sync.syncNow() }
                try Task.checkCancellation()
                guard !sync.hasPendingMealPush(id: id),
                      try store.record(for: id)?.serverRevision != nil,
                      let synced = try store.mealSyncPayload(for: id),
                      synced.images.sorted(by: { $0.role < $1.role }) ==
                        payload.images.sorted(by: { $0.role < $1.role }) else { throw BackendAPIError.invalidResponse }
                prepared = true
                return payload
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw BackendAPIError.timeout
    }

    func prepareRecipeForeground(_ id: UUID, path: String, recipes: any RecipeRepository,
                                 images: any RecipeImageStoring = LocalRecipeImageStore()) async throws -> UUID {
        guard upload.networkAvailable else { throw BackendAPIError.networkUnavailable }
        let data = try await images.read(path)
        try Task.checkCancellation()
        guard upload.networkAvailable else { throw BackendAPIError.networkUnavailable }
        let file = "\(id.uuidString)-\(UUID().uuidString).foreground"
        let url = store.imageDirectory.appending(path: file)
        try data.write(to: url, options: .atomic)
        SwiftDataMealPhotoStore.activeImagePaths.insert(url.path)
        recipeUploadFiles[id] = file
        defer {
            if recipeUploadFiles[id] == file {
                recipeUploadFiles[id] = nil
                upload.cancelAndPurge(for: id, ownerEntityType: .recipeAnalysis)
            }
            SwiftDataMealPhotoStore.activeImagePaths.remove(url.path)
            try? FileManager.default.removeItem(at: url)
        }
        try upload.enqueue(ownerEntityType: .recipeAnalysis, ownerEntityId: id, role: .foreground, localFileName: file)
        let deadline = ContinuousClock.now + .seconds(90)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            guard upload.networkAvailable else { throw BackendAPIError.networkUnavailable }
            guard let item = upload.items.first(where: {
               $0.ownerEntityType == .recipeAnalysis && $0.ownerEntityId == id && $0.localFileName == file
            }) else { throw CancellationError() }
            if case .failed = item.state { throw BackendAPIError.invalidResponse }
            if item.state == .ready, let asset = item.assetId {
                if try recipes.recipe(id: id)?.serverRevision == nil { try await sync.syncNow() }
                guard let recipe = try recipes.recipe(id: id), recipe.serverRevision != nil,
                      recipe.foregroundImagePath == path || recipe.syncedImages.contains(where: {
                          $0.assetId == asset && $0.role == "foreground"
                      }) else { throw BackendAPIError.invalidResponse }
                return asset
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw BackendAPIError.timeout
    }

    func networkLost() {
        let meals = explicitPreparations
        explicitPreparations.removeAll()
        for id in meals { upload.cancelAndPurge(for: id, ownerEntityType: .meal) }
        let recipes = Array(recipeUploadFiles.keys)
        recipeUploadFiles.removeAll()
        for id in recipes { upload.cancelAndPurge(for: id, ownerEntityType: .recipeAnalysis) }
    }

    func retryPending() {
        let uploadIDs = upload.items.filter { $0.ownerEntityType == .meal }.map(\.ownerEntityId)
        for id in sync.mealStagingIDs.union(uploadIDs) {
            scheduleMealSync(id)
        }
    }

    func close() {
        for timer in stickerTimers.values { timer.cancel() }
        stickerTimers.removeAll()
        store.onMealChanged = nil; store.onMealDeleted = nil
        sync.onMealConflictResolved = nil
        sync.canPushMeal = nil
        upload.canUploadItem = nil
        upload.failsImmediately = nil
    }
}
