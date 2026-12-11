/**
 * [INPUT]: 依赖食记仓储、服务端食记和图片元数据。
 * [OUTPUT]: 提供食记同步导出、远端更新和图片状态回写。
 * [POS]: 在同一 SwiftData 事务中更新食记和摆盘前景绑定。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData

@MainActor
extension SwiftDataMealPhotoStore {
    private static func syncTitle(_ title: String) -> String {
        var result = ""
        var length = 0
        for character in title {
            let width = String(character).utf16.count
            guard length + width <= 200 else { break }
            result.append(character)
            length += width
        }
        return result
    }

    func mealSyncExport(for id: UUID) throws -> MealSyncExportRecord? {
        guard let meal = try record(for: id) else { return nil }
        return MealSyncExportRecord(serverRevision: meal.serverRevision,
            pendingSticker: meal.pendingStickerBounds != nil,
            images: meal.images.map { .init(role: $0.role, fileName: $0.fileName,
                                          mediaAssetID: $0.mediaAssetID, localFileReady: $0.localFileReady) },
            payload: try mealSyncPayload(for: id))
    }

    func mealSyncPayload(for id: UUID) throws -> MealSyncPayloadDTO? {
        guard let meal = try record(for: id) else { return nil }
        let images = meal.images.filter {
            guard let role = MediaPurpose(rawValue: ServerMealMapper.serverRole($0.role)) else { return false }
            return role != .visionSticker
        }
        guard images.allSatisfy({ $0.mediaAssetID != nil }) else { return nil }
        let bindings = images.compactMap { image in
            image.mediaAssetID.map { MealSyncImageBinding(role: ServerMealMapper.serverRole(image.role), assetId: $0) }
        }
        var plating: MealSyncPlating?
        if let state = try platingRecord(for: id) {
            let foreground = meal.images.first { $0.id == state.foregroundID &&
                ($0.role == "foreground" || $0.role == "platingForeground") && $0.mediaAssetID != nil }
            plating = MealSyncPlating(disabled: state.disabled, vesselId: state.vesselID,
                placement: state.placement, foregroundRole: foreground.map { ServerMealMapper.serverRole($0.role) },
                foregroundAssetId: foreground?.mediaAssetID,
                recognition: state.recognition.map(ServerMealMapper.recognition))
        }
        let initial = meal.initialInputs.first.flatMap { try? JSONDecoder().decode(MealSnapshot.self, from: $0.payload) }
        let revised = meal.currentSnapshotID.flatMap { id in
            meal.nutritionAnalyses.first(where: { $0.id == id }).flatMap {
                try? JSONDecoder().decode(MealNutritionSnapshot.self, from: $0.payload).name
            }
        }
        let bounds = meal.pendingStickerBounds.flatMap { try? JSONDecoder().decode(CGRect.self, from: $0) }
        return MealSyncPayloadDTO(mealDate: meal.mealDate, sourceKind: meal.sourceKind,
            title: (revised ?? initial?.name ?? meal.syncedTitle).map(Self.syncTitle),
            recognitionInputRole: meal.recognitionInputRole, images: bindings, plating: plating,
            pendingStickerBounds: bounds.map { MealSyncRect(
                x: ServerMealMapper.clampUnit($0.origin.x),
                y: ServerMealMapper.clampUnit($0.origin.y),
                width: ServerMealMapper.clampUnit($0.width),
                height: ServerMealMapper.clampUnit($0.height)
            ) })
    }

    func updateImageMediaMetadata(mealID: UUID, role: String, assetID: UUID,
                                  sha256: String, mimeType: String, byteSize: Int,
                                  width: Int, height: Int) throws {
        guard let meal = try record(for: mealID),
              let image = meal.images.first(where: { $0.role == ServerMealMapper.localRole(role) }) else { return }
        image.mediaAssetID = assetID; image.sha256 = sha256; image.mimeType = mimeType
        image.byteSize = byteSize; image.width = width; image.height = height
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }

    func updateNormalizedImage(mealID: UUID, role: String, file: NormalizedMediaFile) throws {
        guard let image = try record(for: mealID)?.images.first(where: {
            $0.role == ServerMealMapper.localRole(role) && $0.fileName == file.fileURL.lastPathComponent
        }) else { return }
        image.sha256 = file.sha256; image.mimeType = file.mimeType.rawValue
        image.byteSize = file.byteSize; image.width = file.width; image.height = file.height
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }

    func markImageLocalReady(mealID: UUID, role: String, fileName: String) throws {
        guard let image = try record(for: mealID)?.images.first(where: { $0.role == ServerMealMapper.localRole(role) }) else { return }
        image.fileName = fileName; image.localFileReady = true
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }

    func applySyncedMealDeletion(entityId: UUID) throws {
        let callback = onMealDeleted
        onMealDeleted = nil
        defer { onMealDeleted = callback }
        try delete(id: entityId)
    }

    func updateMealServerRevision(entityId: UUID, revision: Int) throws {
        guard let meal = try record(for: entityId) else { return }
        meal.serverRevision = revision
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }

    func applySyncedMeal(entityId: UUID, revision: Int, data: MealSyncServerDataDTO) throws {
        let existing = try record(for: entityId)
        if let current = existing?.serverRevision, current > revision { return }
        let meal = existing ?? MealRecord(id: entityId, mealDate: data.mealDate, sourceKind: data.sourceKind, createdAt: data.mealDate)
        if existing == nil { context.insert(meal); meal.isSyncedFromRemote = true }
        let oldImages = meal.images
        var used: Set<UUID> = []
        do {
            meal.mealDate = data.mealDate; meal.sourceKind = data.sourceKind
            if meal.isSyncedFromRemote { meal.createdAt = data.mealDate }
            meal.syncedTitle = data.title; meal.recognitionInputRole = data.recognitionInputRole
            meal.serverRevision = revision
            if let bounds = data.pendingStickerBounds {
                meal.pendingStickerBounds = try JSONEncoder().encode(CGRect(x: bounds.x, y: bounds.y,
                                                                             width: bounds.width, height: bounds.height))
            } else { meal.pendingStickerBounds = nil }
            let allImages = try context.fetch(FetchDescriptor<MealImageRecord>())
            for remote in data.images {
                let role = ServerMealMapper.localRole(remote.role)
                let current = oldImages.first { $0.role == role && $0.mediaAssetID == remote.assetId }
                let shared = allImages.first { $0.sha256 == remote.sha256 && $0.localFileReady &&
                    FileManager.default.fileExists(atPath: imageDirectory.appending(path: $0.fileName).path) }
                let cached: URL?
                if let purpose = MediaPurpose(rawValue: remote.role), let mime = MediaMimeType(rawValue: remote.mimeType) {
                    cached = try cachedMediaFile?(MediaDownloadDescriptor(assetId: remote.assetId, role: purpose,
                        expectedSha256: remote.sha256, expectedByteSize: remote.byteSize,
                        mimeType: mime, preferredFileName: nil))
                } else { cached = nil }
                let image = current ?? MealImageRecord(role: role, fileName: shared?.fileName ?? cached?.lastPathComponent ??
                    "\(entityId.uuidString)-\(remote.assetId.uuidString).\(MediaMimeType(rawValue: remote.mimeType)?.fileExtension ?? "img")")
                if current == nil { meal.images.append(image) }
                if !FileManager.default.fileExists(atPath: imageDirectory.appending(path: image.fileName).path),
                   let replacement = shared?.fileName ?? cached?.lastPathComponent { image.fileName = replacement }
                used.insert(image.id)
                image.mediaAssetID = remote.assetId; image.sha256 = remote.sha256
                image.mimeType = remote.mimeType; image.byteSize = remote.byteSize
                image.width = remote.width; image.height = remote.height
                image.localFileReady = FileManager.default.fileExists(atPath: imageDirectory.appending(path: image.fileName).path)
            }
            let removed = oldImages.filter { !used.contains($0.id) }
            let urls = removed.map { imageDirectory.appending(path: $0.fileName) }
            meal.images.removeAll { !used.contains($0.id) }
            for image in removed { context.delete(image) }
            let previous = meal.recognitions.filter { $0.kind == "mealPhotoPlating" }
            meal.recognitions.removeAll { $0.kind == "mealPhotoPlating" }
            for item in previous { context.delete(item) }
            if let remote = data.plating {
                let foregroundCandidates = meal.images.filter { $0.role == "foreground" || $0.role == "platingForeground" }
                let foreground = foregroundCandidates.first {
                    remote.foregroundRole != nil && ServerMealMapper.serverRole($0.role) == remote.foregroundRole &&
                    (remote.foregroundAssetId == nil || $0.mediaAssetID == remote.foregroundAssetId)
                }
                    ?? foregroundCandidates.first { remote.foregroundAssetId != nil && $0.mediaAssetID == remote.foregroundAssetId }
                    ?? foregroundCandidates.first { remote.foregroundRole != nil && ServerMealMapper.serverRole($0.role) == remote.foregroundRole }
                let state = MealPlatingRecord(recognition: remote.recognition.map(ServerMealMapper.recognition),
                    foregroundID: foreground?.id, disabled: remote.disabled,
                    vesselID: remote.vesselId, placement: remote.placement)
                let item = MealRecognitionRecord(payload: try JSONEncoder().encode(state))
                item.kind = "mealPhotoPlating"; item.imageID = foreground?.id
                meal.recognitions.append(item)
            }
            try saveContext(context)
            removeUnreferenced(urls)
        } catch { rollbackChanges(); throw error }
    }
}
