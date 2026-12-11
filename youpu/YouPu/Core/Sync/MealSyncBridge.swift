/**
 * [INPUT]: 依赖食记仓储、媒体上传队列和同步协调器。
 * [OUTPUT]: 将食记变更转为图片上传与业务同步。
 * [POS]: 等待全部图片就绪后推送食记。重试暂存与上传未完成的食记。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
final class MealSyncBridge {
    private let store: SwiftDataMealPhotoStore
    private let upload: MediaUploadCoordinator
    private let sync: SyncCoordinator
    private var stickerTimers: [UUID: Task<Void, Never>] = [:]
    private var timedOut: Set<UUID> = []
    private var lastPayload: [UUID: MealSyncPayloadDTO] = [:]

    init(store: SwiftDataMealPhotoStore, upload: MediaUploadCoordinator, sync: SyncCoordinator) {
        self.store = store; self.upload = upload; self.sync = sync
        sync.mealStore = store; sync.mealUpload = upload
        sync.onMealConflictResolved = { [weak self] id in
            _ = self?.lastPayload.removeValue(forKey: id)
            self?.sync.endMealStaging(id)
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
        for id in Set(upload.items.filter { $0.ownerEntityType == .meal }.map(\.ownerEntityId)) {
            timedOut.insert(id)
            scheduleMealSync(id)
        }
    }

    func scheduleMealSync(_ id: UUID) {
        sync.beginMealStaging(id)
        do {
            guard let meal = try store.record(for: id) else { sync.endMealStaging(id); return }
            let pendingSticker = meal.pendingStickerBounds != nil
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
                try upload.enqueue(ownerEntityType: .meal, ownerEntityId: id, role: purpose, localFileName: image.fileName)
            }
            if pendingSticker && !timedOut.contains(id) { return }
            for item in upload.items where item.ownerEntityType == .meal && item.ownerEntityId == id {
                guard item.state == .ready, let assetID = item.assetId, let sha = item.sha256,
                      let mime = item.mimeType, let bytes = item.byteSize,
                      let width = item.width, let height = item.height,
                      meal.images.contains(where: { ServerMealMapper.serverRole($0.role) == item.role.rawValue && $0.fileName == item.localFileName }) else { return }
                try store.updateImageMediaMetadata(mealID: id, role: item.role.rawValue, assetID: assetID,
                    sha256: sha, mimeType: mime.rawValue, byteSize: bytes, width: width, height: height)
            }
            guard let payload = try store.mealSyncPayload(for: id) else { return }
            guard payload != lastPayload[id] else { sync.endMealStaging(id); return }
            try sync.recordMealUpsert(entityId: id, baseRevision: meal.serverRevision ?? 0, payload: payload)
            lastPayload[id] = payload
            sync.endMealStaging(id)
        } catch {
            QiShiLogger.error(.recipeSync, "meal.enqueueFailed error=\(QiShiLogger.describe(error))")
        }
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
    }
}
