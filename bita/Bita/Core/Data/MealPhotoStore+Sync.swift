/**
 * [INPUT]: 依赖食记仓储、服务端食记正文、图片元数据和共用摆盘映射。读取媒体资产版本以构建成品请求。
 * [OUTPUT]: 按角色导出展示图和临时前景。原图模式只导出 original。应用服务端营养、对话、摆盘与洞洞墙摆放参数。为原图和盘图提供下载描述。
 * [POS]: 同步页与手动编辑共用营养快照写入逻辑。服务端编辑 ID 关联本地对话。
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

    func displayImage(in meal: MealRecord) -> MealImageRecord? {
        let original = meal.images.first { $0.role == "original" }
        if meal.recognitionInputRole == "original", let original { return original }
        return meal.images.first { $0.role == "display" } ?? original
    }

    func originalStickerRequest(for image: MealImageRecord) -> OriginalStickerRequest? {
        guard image.role == "original" else { return nil }
        return OriginalStickerRequest(localURL: imageDirectory.appending(path: image.fileName),
                                      assetID: image.mediaAssetID, descriptor: artworkDescriptor(for: image, role: .original))
    }

    private func artworkDescriptor(for image: MealImageRecord, role: MediaPurpose) -> MediaDownloadDescriptor? {
        guard let id = image.mediaAssetID, let mime = image.mimeType.flatMap(MediaMimeType.init(rawValue:)) else {
            return nil
        }
        return MediaDownloadDescriptor(assetId: id, role: role, expectedSha256: image.sha256,
            expectedByteSize: image.byteSize, mimeType: mime, preferredFileName: image.fileName)
    }

    func platedArtwork(for meal: MealRecord) throws -> PlatedArtworkRequest? {
        guard let state = try platingRecord(for: meal.id), !state.disabled,
              let image = meal.images.first(where: { $0.role == "edible" }) else { return nil }
        let descriptor = artworkDescriptor(for: image, role: .edible)
        return PlatedArtworkRequest(id: meal.id, vesselID: state.vesselID, placement: state.placement,
            foodPath: nil, localURL: imageDirectory.appending(path: image.fileName), descriptor: descriptor)
    }

    func protectedImageNames(pendingMealIDs: Set<UUID>) throws -> Set<String> {
        let query = FetchDescriptor<MealImageRecord>(predicate: #Predicate { $0.mediaAssetID == nil })
        var names = Set(try context.fetch(query).map(\.fileName))
        for id in pendingMealIDs {
            if let meal = try record(for: id) { names.formUnion(meal.images.map(\.fileName)) }
        }
        return names
    }

    func syncImages(in meal: MealRecord, forAnalysis: Bool = false) throws -> [MealImageRecord] {
        let state = try platingRecord(for: meal.id)
        let available = Set(meal.images.compactMap { MediaPurpose(rawValue: ServerMealMapper.serverRole($0.role)) })
        let source = MediaPurpose.displaySource(isPlated: state?.vesselID != nil,
            prefersOriginal: meal.recognitionInputRole == "original", available: available)
        var roles = Set([source].compactMap { $0 })
        if source != .edible && source != .original {
            if state?.disabled != true && state?.recognition?.isPlatable != false,
               let role = try platingForegroundRole(for: meal.id),
               let input = meal.images.first(where: { $0.role == role }),
               forAnalysis || input.mediaAssetID != nil,
               let purpose = MediaPurpose(rawValue: ServerMealMapper.serverRole(role)) {
                roles.insert(purpose)
            }
            if forAnalysis, let role = meal.recognitionInputRole, let purpose = MediaPurpose(rawValue: role) {
                roles.insert(purpose)
            }
        }
        return meal.images.filter { image in
            MediaPurpose(rawValue: ServerMealMapper.serverRole(image.role)).map(roles.contains) == true
        }
    }

    func mealSyncPayload(for id: UUID) throws -> MealSyncPayloadDTO? {
        try mealSyncPayload(for: id, forAnalysis: false)
    }

    func mealSyncPayload(for id: UUID, forAnalysis: Bool) throws -> MealSyncPayloadDTO? {
        guard let meal = try record(for: id) else { return nil }
        let images = try syncImages(in: meal, forAnalysis: forAnalysis)
        guard images.allSatisfy({ $0.mediaAssetID != nil }) else { return nil }
        let bindings = images.compactMap { image in
            image.mediaAssetID.map { MealSyncImageBinding(role: ServerMealMapper.serverRole(image.role), assetId: $0) }
        }
        var plating: MealSyncPlating?
        if !bindings.contains(where: { $0.role == "original" }), let state = try platingRecord(for: id) {
            let role = try platingForegroundRole(for: id)
            let foreground = images.first { $0.role == role && $0.mediaAssetID != nil }
            plating = PlatingStateMapper.state(disabled: state.disabled, vesselID: state.vesselID,
                placement: state.placement, foreground: foreground.flatMap { image in
                    image.mediaAssetID.map { .init(role: ServerMealMapper.serverRole(image.role), assetId: $0) }
                }, recognition: state.recognition)
        }
        let recipe = try meal.initialInputs.first(where: { $0.sourceKind == "recipe" }).map {
            try JSONDecoder().decode(MealSnapshot.self, from: $0.payload)
        }
        let initialInput = try meal.sourceKind == "recipe" ? recipe.map(ServerMealMapper.initialInput) : nil
        let bounds = meal.pendingStickerBounds.flatMap { try? JSONDecoder().decode(CGRect.self, from: $0) }
        let wallPlacement = meal.wallPlacementData.flatMap { try? JSONDecoder().decode(MealWallPlacement.self, from: $0) }
        return MealSyncPayloadDTO(mealDate: meal.mealDate, mealLocalDate: meal.mealLocalDate,
            mealTimezone: meal.mealTimezone, photoTakenAt: meal.photoTakenAt, sourceKind: meal.sourceKind,
            title: (meal.syncedTitle ?? recipe?.name).map(Self.syncTitle),
            recognitionInputRole: bindings.contains { $0.role == meal.recognitionInputRole } ? meal.recognitionInputRole : nil, images: bindings, plating: plating,
            pendingStickerBounds: bounds.map(PlatingStateMapper.bounds),
            wallPlacement: wallPlacement, initialInput: initialInput)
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
        guard let meal = try record(for: entityId), (meal.serverRevision ?? -1) < revision else { return }
        meal.serverRevision = revision
        meal.serverSyncSeq = nil
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }

    func syncMealRevision(for id: UUID) throws -> Int? { try record(for: id)?.serverRevision }
    func syncMealDate(for id: UUID) throws -> String? { try record(for: id)?.mealLocalDate }

    func syncMealDates() throws -> Set<String> {
        var query = FetchDescriptor<MealRecord>()
        query.propertiesToFetch = [\.mealLocalDate]
        return Set(try context.fetch(query).map(\.mealLocalDate))
    }

    func applySyncedMeal(entityId: UUID, revision: Int, data: MealSyncServerDataDTO) throws {
        try applyMeal(entityId: entityId, revision: revision, data: data, merging: false)
    }

    func applyMergedMeal(entityId: UUID, revision: Int, data: MealSyncServerDataDTO) throws {
        try applyMeal(entityId: entityId, revision: revision, data: data, merging: true)
    }

    private func applyMeal(entityId: UUID, revision: Int, data: MealSyncServerDataDTO, merging: Bool) throws {
        let existing = try record(for: entityId)
        if let current = existing?.serverRevision {
            if current > revision { return }
            if !merging && current == revision {
                if let meal = existing {
                    do {
                        try replaceSyncedEdits(in: meal, with: data.edits, analyses: data.nutritionAnalyses)
                        try saveContext(context)
                    } catch { rollbackChanges(); throw error }
                }
                return
            }
        }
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
            let hasLocalAttempt = meal.blocksAutomaticAnalysisSync &&
                (meal.imageRecognitionStatus == "analyzing" || meal.imageRecognitionStatus == "failed")
            let isServerPending = data.imageRecognitionStatus == nil || data.imageRecognitionStatus == "pending"
            if merging || !(hasLocalAttempt && isServerPending) {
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
            if meal.serverRevision != revision { meal.serverSyncSeq = nil }
            meal.serverRevision = revision
            if let bounds = data.pendingStickerBounds {
                meal.pendingStickerBounds = try JSONEncoder().encode(PlatingStateMapper.bounds(bounds))
            } else { meal.pendingStickerBounds = nil }
            if let wallPlacement = data.wallPlacement {
                meal.wallPlacementData = try JSONEncoder().encode(wallPlacement.clamped())
            } else { meal.wallPlacementData = nil }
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
            if !meal.isSyncedFromRemote {
                let cloudRoles = Set(data.images.map { ServerMealMapper.localRole($0.role) })
                for image in oldImages where !used.contains(image.id) && !cloudRoles.contains(image.role) {
                    if image.role == "edible" { continue }
                    if image.mediaAssetID != nil { continue }
                    used.insert(image.id)
                }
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
                let state = MealPlatingRecord(recognition: remote.recognition.map(PlatingStateMapper.recognition),
                    foregroundID: foreground?.id, disabled: remote.disabled,
                    vesselID: remote.vesselId.map(PlatingStateMapper.vesselID), placement: remote.placement)
                let item = MealRecognitionRecord(payload: try JSONEncoder().encode(state))
                item.kind = "mealPhotoPlating"; item.imageID = foreground?.id
                meal.recognitions.append(item)
            }
            try saveMealChanges()
            removeUnreferenced(urls)
        } catch { rollbackChanges(); throw error }
    }

    func applyManualEditAnalysis(_ response: MealManualEditResponse, baseSnapshotID: UUID) throws {
        guard let meal = try record(for: response.mealId) else { throw BackendAPIError.mealNotFound }
        let analysis = response.analysis
        guard analysis.formatVersion == MealNutritionSnapshot.formatVersion,
              (response.unchanged ? analysis.id == baseSnapshotID : analysis.previousSnapshotId == baseSnapshotID)
        else { throw BackendAPIError.invalidResponse }
        guard (meal.serverRevision ?? 0) <= response.revision,
              meal.currentSnapshotID == baseSnapshotID || meal.currentSnapshotID == analysis.id
        else { throw BackendAPIError.mealSnapshotConflict }

        do {
            if !meal.nutritionAnalyses.contains(where: { $0.id == analysis.id }) {
                try appendNutrition(analysis, to: meal)
            }
            meal.currentSnapshotID = analysis.id
            meal.serverRevision = response.revision
            meal.serverSyncSeq = response.syncSeq
            if !response.unchanged { meal.updatedAt = max(meal.updatedAt, analysis.createdAt) }
            try saveMealChanges()
        } catch {
            rollbackChanges()
            throw error
        }
    }

    private func replaceSyncedNutrition(in meal: MealRecord, with analyses: [MealSyncedNutritionAnalysisDTO]) throws {
        let local = Dictionary(uniqueKeysWithValues: meal.nutritionAnalyses.map { ($0.id, $0) })
        let remoteIDs = Set(analyses.map(\.id))
        let removed = meal.nutritionAnalyses.filter { !remoteIDs.contains($0.id) }
        meal.nutritionAnalyses.removeAll { !remoteIDs.contains($0.id) }
        for analysis in removed { context.delete(analysis) }

        for remote in analyses.sorted(by: { $0.version < $1.version }) where local[remote.id] == nil {
            try appendNutrition(remote, to: meal)
        }
    }

    private func appendNutrition(_ remote: MealSyncedNutritionAnalysisDTO, to meal: MealRecord) throws {
        let encoder = JSONEncoder()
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
                    unresolved: $0.unresolved))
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

@MainActor
extension MealSyncStoring {
    func withSyncPage(_ write: () throws -> Void, afterCommit: (@escaping () -> Void) -> Void) throws { try write() }
    func syncMealRevision(for id: UUID) throws -> Int? { try mealSyncExport(for: id)?.serverRevision }
    func syncMealDate(for id: UUID) throws -> String? { try mealSyncPayload(for: id)?.mealLocalDate }
    func syncMealDates() throws -> Set<String> { [] }
    func applyMergedMeal(entityId: UUID, revision: Int, data: MealSyncServerDataDTO) throws {
        try applySyncedMeal(entityId: entityId, revision: revision, data: data)
    }
}
