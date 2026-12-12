/**
 * [INPUT]: 依赖食记仓储、服务端食记正文和图片元数据。
 * [OUTPUT]: 导出食记可写字段，回写服务端时间、营养、对话和摆盘。
 * [POS]: 用服务端编辑 ID 就地更新对话。在同一事务中写入食记及其子记录，保留已有营养快照。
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
            let role = try platingForegroundRole(for: id)
            let foreground = meal.images.first { $0.role == role && $0.mediaAssetID != nil }
            plating = MealSyncPlating(disabled: state.disabled, vesselId: state.vesselID,
                placement: state.placement, foregroundRole: foreground.map { ServerMealMapper.serverRole($0.role) },
                foregroundAssetId: foreground?.mediaAssetID,
                recognition: state.recognition.map(ServerMealMapper.recognition))
        }
        let recipe = try meal.initialInputs.first(where: { $0.sourceKind == "recipe" }).map {
            try JSONDecoder().decode(MealSnapshot.self, from: $0.payload)
        }
        let initialInput = try meal.sourceKind == "recipe" ? recipe.map(ServerMealMapper.initialInput) : nil
        let bounds = meal.pendingStickerBounds.flatMap { try? JSONDecoder().decode(CGRect.self, from: $0) }
        return MealSyncPayloadDTO(mealDate: meal.mealDate, mealLocalDate: meal.mealLocalDate,
            mealTimezone: meal.mealTimezone, photoTakenAt: meal.photoTakenAt, sourceKind: meal.sourceKind,
            title: (meal.syncedTitle ?? recipe?.name).map(Self.syncTitle),
            recognitionInputRole: meal.recognitionInputRole, images: bindings, plating: plating,
            pendingStickerBounds: bounds.map { MealSyncRect(
                x: ServerMealMapper.clampUnit($0.origin.x),
                y: ServerMealMapper.clampUnit($0.origin.y),
                width: ServerMealMapper.clampUnit($0.width),
                height: ServerMealMapper.clampUnit($0.height)
            ) }, initialInput: initialInput)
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
        let meal = existing ?? MealRecord(id: entityId, mealDate: data.mealDate, sourceKind: data.sourceKind,
            createdAt: data.mealDate, mealLocalDate: data.mealLocalDate, mealTimezone: data.mealTimezone,
            photoTakenAt: data.photoTakenAt)
        if existing == nil { context.insert(meal); meal.isSyncedFromRemote = true }
        let oldImages = meal.images
        var used: Set<UUID> = []
        do {
            meal.mealDate = data.mealDate; meal.sourceKind = data.sourceKind
            meal.mealLocalDate = data.mealLocalDate
            meal.mealTimezone = data.mealTimezone
            meal.photoTakenAt = data.photoTakenAt
            meal.edible = data.edible
            meal.initialSummary = data.initialSummary
            let hasLocalAttempt = meal.blocksAutomaticAnalysisSync &&
                (meal.imageRecognitionStatus == "analyzing" || meal.imageRecognitionStatus == "failed")
            let isServerPending = data.imageRecognitionStatus == nil || data.imageRecognitionStatus == "pending"
            if !(hasLocalAttempt && isServerPending) {
                meal.imageRecognitionStatus = data.imageRecognitionStatus
            }
            if data.currentSnapshotId != nil || data.edible == false {
                meal.blocksAutomaticAnalysisSync = false
            }
            meal.currentSnapshotID = data.currentSnapshotId
            try replaceSyncedNutrition(in: meal, with: data.nutritionAnalyses)
            try replaceSyncedEdits(in: meal, with: data.edits, analyses: data.nutritionAnalyses)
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
                let foreground: MealImageRecord?
                if remote.foregroundRole != nil || remote.foregroundAssetId != nil {
                    foreground = foregroundCandidates.first { image in
                        (remote.foregroundRole == nil || ServerMealMapper.serverRole(image.role) == remote.foregroundRole)
                            && (remote.foregroundAssetId == nil || image.mediaAssetID == remote.foregroundAssetId)
                    }
                } else if let coordinates = remote.recognition?.foregroundCoordinates {
                    let matching = foregroundCandidates.filter {
                        $0.width == coordinates.imageWidth && $0.height == coordinates.imageHeight
                    }
                    foreground = matching.count == 1 ? matching.first : nil
                } else {
                    foreground = nil
                }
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

    private func replaceSyncedNutrition(in meal: MealRecord, with analyses: [MealSyncedNutritionAnalysisDTO]) throws {
        let local = Dictionary(uniqueKeysWithValues: meal.nutritionAnalyses.map { ($0.id, $0) })
        let remoteIDs = Set(analyses.map(\.id))
        let removed = meal.nutritionAnalyses.filter { !remoteIDs.contains($0.id) }
        meal.nutritionAnalyses.removeAll { !remoteIDs.contains($0.id) }
        for analysis in removed { context.delete(analysis) }

        let encoder = JSONEncoder()
        for remote in analyses.sorted(by: { $0.version < $1.version }) where local[remote.id] == nil {
            let payload = try encoder.encode(remote.snapshot)
            let analysis = MealNutritionAnalysisRecord(version: remote.version,
                previousSnapshotID: remote.previousSnapshotId, payload: payload, provider: remote.provider,
                modelName: remote.modelName, promptVersion: remote.promptVersion)
            analysis.id = remote.id
            analysis.formatVersion = remote.formatVersion
            analysis.totalsPayload = try encoder.encode(remote.totals)
            analysis.createdAt = remote.createdAt
            meal.nutritionAnalyses.append(analysis)
        }
    }

    private func replaceSyncedEdits(in meal: MealRecord, with edits: [MealSyncedEditDTO],
                                    analyses: [MealSyncedNutritionAnalysisDTO]) throws {
        let local = Dictionary(uniqueKeysWithValues: meal.edits.map { ($0.serverEditID ?? $0.id, $0) })
        let remoteIDs = Set(edits.map(\.id))
        let removed = meal.edits.filter { $0.isSyncedFromRemote && !remoteIDs.contains($0.serverEditID ?? $0.id) }
        meal.edits.removeAll { $0.isSyncedFromRemote && !remoteIDs.contains($0.serverEditID ?? $0.id) }
        for edit in removed { context.delete(edit) }

        let snapshots = Dictionary(uniqueKeysWithValues: analyses.map { ($0.id, $0.snapshot) })
        let encoder = JSONEncoder()
        for remote in edits {
            let edit = local[remote.id] ?? MealEditRecord(text: remote.instructionText,
                baseSnapshotID: remote.baseSnapshotId, requestID: nil)
            let snapshot = remote.resultSnapshotId.flatMap { snapshots[$0] }
            if local[remote.id] == nil { edit.id = remote.id }
            edit.serverEditID = remote.id
            edit.text = remote.instructionText
            edit.status = remote.status
            edit.baseSnapshotID = remote.baseSnapshotId
            edit.resultSnapshotID = remote.resultSnapshotId
            edit.response = try remote.response.map {
                try encoder.encode(MealEditResult(snapshot: snapshot, changes: $0.changes,
                    unresolved: $0.unresolved, summary: $0.summary))
            }
            edit.requestID = nil
            edit.errorCode = nil
            edit.failureMessage = nil
            edit.createdAt = remote.createdAt
            edit.updatedAt = remote.updatedAt
            edit.isSyncedFromRemote = true
            if local[remote.id] == nil { meal.edits.append(edit) }
        }
    }
}
