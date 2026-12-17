/**
 * [INPUT]: 依赖食记仓储、媒体上传队列和同步协调器。
 * [OUTPUT]: 提供食记同步、分析前骨架确认与隔离的食谱识别上传。
 * [POS]: 按展示形态同步图片。显式分析暂时加入识别图，等待上传与推送确认。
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
        sync.restageRejectedMealMedia = { [weak self] mutation in
            try self?.restageRejectedMedia(mutation) == true
        }
        store.onMealChanged = { [weak self] id, base in
            self?.scheduleMealSync(id, base: base, isLocalChange: true)
        }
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
        for id in sync.stagedMealMutationIDs.union(upload.items.filter { $0.ownerEntityType == .meal }.map(\.ownerEntityId)) {
            timedOut.insert(id)
            scheduleMealSync(id)
        }
    }

    private func canSync(_ id: UUID) -> Bool {
        if explicitPreparations.contains(id) { return true }
        do { return try store.record(for: id)?.blocksAutomaticAnalysisSync != true }
        catch { return false }
    }

    func scheduleMealSync(_ id: UUID, base: MealMergeSnapshot? = nil, isLocalChange: Bool = false) {
        guard canSync(id), !explicitPreparations.contains(id) else { return }
        do { _ = try stage(id, waitsForSticker: true, base: base, isLocalChange: isLocalChange) }
        catch { QiShiLogger.error(.recipeSync, "meal.enqueueFailed error=\(QiShiLogger.describe(error))") }
    }

    private func stage(_ id: UUID, waitsForSticker: Bool, base: MealMergeSnapshot? = nil,
                       isLocalChange: Bool = false) throws -> MealSyncPayloadDTO? {
        sync.beginMealStaging(id)
        guard let meal = try store.record(for: id) else { sync.endMealStaging(id); return nil }
        try store.resetMealAssetBindings(in: meal, assets: sync.queuedMealRestageAssets(for: id))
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
        let selected = try store.syncImages(in: meal, forAnalysis: !waitsForSticker)
        let filesByRole = Dictionary(selected.compactMap { image -> (MediaPurpose, String)? in
            guard let role = MediaPurpose(rawValue: ServerMealMapper.serverRole(image.role)) else { return nil }
            return (role, image.fileName)
        }, uniquingKeysWith: { first, _ in first })
        let waitsForMedia = (pendingSticker && !timedOut.contains(id)) || selected.contains { $0.mediaAssetID == nil }
        if waitsForMedia && (isLocalChange || !sync.stagedMealMutationIDs.contains(id)) {
            try sync.recordMealUpsert(entityId: id, baseRevision: meal.serverRevision ?? 0,
                                      payload: nil, base: base, waitsForMedia: true)
        }
        upload.discardObsolete(for: id, filesByRole: filesByRole)
        for image in selected {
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
        guard let payload = try store.mealSyncPayload(for: id, forAnalysis: !waitsForSticker) else { return nil }
        if sync.stagedMealMutationIDs.contains(id) || (payload != lastPayload[id] && payload != sync.queuedMealPayload(for: id)) {
            let images = try store.syncedMealImageMetadata(for: id).filter { payload.images.contains($0.binding) }
            try sync.recordMealUpsert(entityId: id, baseRevision: meal.serverRevision ?? 0,
                                      payload: payload, base: base, images: images)
        }
        lastPayload[id] = payload
        sync.endMealStaging(id)
        return payload
    }

    func restageRejectedMedia(_ mutation: PendingSyncMutation) throws -> Bool {
        guard mutation.operation == .upsert, mutation.didResetRejectedMealMedia != true,
              let payload = mutation.mealPayload, let meal = try store.record(for: mutation.entityId) else {
            return false
        }
        let bindings = Set(payload.images.map(\.assetId))
        let localAssets = Set(meal.images.compactMap { image -> UUID? in
            guard let id = image.mediaAssetID, bindings.contains(id),
                  FileManager.default.fileExists(atPath: store.imageDirectory.appending(path: image.fileName).path) else {
                return nil
            }
            return id
        })
        guard !localAssets.isEmpty else { return false }
        try upload.resetRejectedMealUploads(ownerEntityId: mutation.entityId, assets: localAssets)
        var retry = mutation
        retry.clientMutationId = UUID()
        retry.awaitingAcknowledgment = false
        retry.mealPayload = nil
        retry.mealImages = nil
        retry.waitsForMealMedia = true
        retry.didResetRejectedMealMedia = true
        retry.mealRestageAssetIDs = localAssets
        try sync.replace(retry)
        scheduleMealSync(mutation.entityId)
        return true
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
                      let synced = try store.mealSyncPayload(for: id, forAnalysis: true),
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
        for id in sync.mealStagingIDs.union(sync.stagedMealMutationIDs).union(uploadIDs) {
            scheduleMealSync(id)
        }
    }

    func close() {
        for timer in stickerTimers.values { timer.cancel() }
        stickerTimers.removeAll()
        store.onMealChanged = nil; store.onMealDeleted = nil
        sync.onMealConflictResolved = nil
        sync.restageRejectedMealMedia = nil
        sync.canPushMeal = nil
        upload.canUploadItem = nil
        upload.failsImmediately = nil
        upload.onEntityReadyForSync = nil
        upload.onLocalFileNormalized = nil
        explicitPreparations.removeAll()
        recipeUploadFiles.removeAll()
        timedOut.removeAll()
        lastPayload.removeAll()
    }
}

@MainActor
extension SwiftDataMealPhotoStore {
    fileprivate func resetMealAssetBindings(in meal: MealRecord, assets: Set<UUID>) throws {
        guard !assets.isEmpty else { return }
        let images = meal.images.filter { image in
            guard let assetId = image.mediaAssetID, assets.contains(assetId) else { return false }
            return FileManager.default.fileExists(atPath: imageDirectory.appending(path: image.fileName).path)
        }
        guard !images.isEmpty else { return }
        for image in images { image.mediaAssetID = nil }
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }

    func syncedMealImageMetadata(for id: UUID) throws -> [MealSyncImage] {
        guard let meal = try record(for: id) else { return [] }
        return meal.images.compactMap { image in
            guard let assetId = image.mediaAssetID, let sha256 = image.sha256,
                  let mimeType = image.mimeType, let byteSize = image.byteSize,
                  let width = image.width, let height = image.height else { return nil }
            return .init(role: ServerMealMapper.serverRole(image.role), assetId: assetId, sha256: sha256,
                         mimeType: mimeType, byteSize: byteSize, width: width, height: height)
        }
    }
}
