/**
 * [INPUT]: 依赖食记归档状态、账号仓储和任务协调器。
 * [OUTPUT]: 提供按需下载、换图、贴纸和摆盘。换图后更新成品请求。换成原图时取消摆盘任务。
 * [POS]: 复用食记归档模型的状态与生命周期。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftUI
import UIKit

extension MealArchiveViewModel {
    func startPlatingRecognition(id: UUID, force: Bool = false) {
        guard !isAccountClosed else { return }
        if usesServerAnalysis {
            if force { mealJobs?.startReplacementPlating(id) }
            return
        }
        guard platingRecognitionTasks[id] == nil, let platingStore = store as? any MealPlatingStoring else { return }
        do {
            guard let saved = try platingStore.platingRecord(for: id) else { return }
            platingRecords[id] = saved
            let isRemote = photos.first(where: { $0.id == id })?.isSyncedFromRemote == true
            if saved.disabled || saved.recognition != nil || (!force && isRemote) { return }
        } catch { return }
        let token = UUID()
        platingRecognitionTokens[id] = token
        platingRecognitionTasks[id] = Task {
            defer {
                if platingRecognitionTokens[id] == token {
                    platingRecognitionTasks[id] = nil
                    platingRecognitionTokens[id] = nil
                }
            }
            do {
                let (foregroundID, image) = try await platingStore.platingForeground(for: id)
                let result = try await recognizer.recognizeForeground(image, language: "zh-CN", source: "食记", recordID: id)
                try Task.checkCancellation()
                guard try platingStore.savePlatingRecognition(result, foregroundID: foregroundID, for: id) else { return }
                platingRecords[id] = try platingStore.platingRecord(for: id)
            } catch {
                if !Task.isCancelled { QiShiLogger.error(.plating, "食记摆盘识别失败 id=\(id) error=\(QiShiLogger.describe(error))") }
            }
        }
    }

    func reloadSyncedMeals(date: Date, calendar: Calendar? = nil) async {
        guard !isAccountClosed, !Task.isCancelled else { return }
        dayCache.removeAll()
        recordedDatesDirty = true
        await load(date: date, calendar: calendar ?? selectedCalendar)
    }

    func downloadMissingDisplayImages(for date: Date, retryFailed: Bool = false) async -> Bool {
        await downloadDisplayImages(photos, for: date, retryFailed: retryFailed)
    }

    func downloadDisplayImage(for photo: MealPhoto, retryFailed: Bool = false) async -> Bool {
        guard let date = selectedDate else { return true }
        return await downloadDisplayImages([photo], for: date, retryFailed: retryFailed)
    }

    func downloadDisplayImages(_ candidates: [MealPhoto], for date: Date, retryFailed: Bool = false) async -> Bool {
        guard isActiveDate(date) else { return true }
        let missing = candidates.filter { photo in
            guard let assetID = photo.displayAssetID,
                  !photo.isDisplayLocalReady || photo.image.size == .zero else { return false }
            let state = mediaDownload?.downloadState(for: assetID)
            if state == .unavailable { return false }
            if !retryFailed, case .failed? = state { return false }
            return true
        }
        guard !missing.isEmpty else { return true }
        var succeeded = true
        var downloadedIDs: Set<UUID> = []
        for photo in missing {
            guard isActiveDate(date) else { return true }
            do {
                try await ensureMealImage(id: photo.id, roles: ["display", "original"])
                downloadedIDs.insert(photo.id)
            } catch MediaDownloadError.deleted {
                continue
            } catch is CancellationError {
                continue
            } catch {
                succeeded = false
            }
        }
        guard isActiveDate(date) else { return true }
        if !downloadedIDs.isEmpty {
            dayCache.removeAll()
            await load(date: date, calendar: selectedCalendar)
            if photos.contains(where: { downloadedIDs.contains($0.id) && $0.image.size == .zero }) {
                succeeded = false
            }
        }
        return !isActiveDate(date) || succeeded
    }

    private func isActiveDate(_ date: Date) -> Bool {
        guard !isAccountClosed, !Task.isCancelled, let selectedDate else { return false }
        return selectedCalendar.isDate(date, inSameDayAs: selectedDate)
    }

    private func ensureMealImage(id: UUID, roles: [String]) async throws {
        guard let localStore = store as? SwiftDataMealPhotoStore,
              let meal = try localStore.record(for: id),
              let image = (roles == ["display", "original"] ? localStore.displayImage(in: meal) :
                roles.lazy.compactMap({ role in meal.images.first { $0.role == role } }).first) else { return }
        let localURL = localStore.imageDirectory.appending(path: image.fileName)
        guard !image.localFileReady || !FileManager.default.fileExists(atPath: localURL.path) else { return }
        guard let mediaDownload, let asset = image.mediaAssetID,
              let mimeString = image.mimeType, let mime = MediaMimeType(rawValue: mimeString),
              let purpose = MediaPurpose(rawValue: ServerMealMapper.serverRole(image.role)) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let role = image.role
        let descriptor = MediaDownloadDescriptor(assetId: asset, role: purpose,
            expectedSha256: image.sha256, expectedByteSize: image.byteSize,
            mimeType: mime, preferredFileName: image.fileName)
        let url = try await mediaDownload.ensureLocalFile(for: descriptor, priority: .high)
        try Task.checkCancellation()
        guard !isAccountClosed, let latest = try localStore.record(for: id)?.images.first(where: { $0.role == role }),
              latest.mediaAssetID == asset else { throw CancellationError() }
        try localStore.markImageLocalReady(mealID: id, role: role, fileName: url.lastPathComponent)
    }

    private func savedPlatingSelection(_ state: MealPlatingRecord) -> PlateSelection {
        if let vesselID = state.vesselID, let vessel = PlateTemplate.options.first(where: { $0.id == vesselID }) {
            return state.placement.map { PlateSelection(template: vessel, placement: $0) } ?? PlateSelection(template: vessel)
        }
        return PlateSelection()
    }

    func loadSavedPlating(id: UUID) async throws -> (PhotoCaptureResult, String, PlateSelection)? {
        guard let store = store as? any MealPlatingStoring,
              let state = try store.platingRecord(for: id), state.recognition?.isPlatable == true else { return nil }
        do {
            try await ensureMealImage(id: id, roles: ["edible"])
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            QiShiLogger.warning(.plating, "摆盘成品下载失败，改用前景图 meal=\(id) error=\(QiShiLogger.describe(error))")
            return nil
        }
        let (display, food) = try await store.platingAssets(for: id)
        guard let food, UIImage(data: food) != nil else { return nil }
        try Task.checkCancellation()
        let (latestDisplay, _) = try await store.platingAssets(for: id)
        guard latestDisplay == display else { throw CocoaError(.fileReadUnknown) }
        var photo = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        photo.editableFoodImage = food
        return (photo, display, savedPlatingSelection(state))
    }

    func preparePlating(id: UUID, onForegroundReady: (URL, ObjectRecognition) -> Void = { _, _ in }) async throws
        -> (PhotoCaptureResult, String, PlateSelection) {
        guard let store = store as? any MealPlatingStoring,
              let state = try store.platingRecord(for: id), let recognition = state.recognition,
              recognition.isPlatable == true, let coordinates = recognition.foregroundCoordinates,
              let points = coordinates.subjectPoints, points.count == 4,
              points.allSatisfy({ $0.count == 2 }) else { throw CocoaError(.fileReadUnknown) }
        let (display, savedFood) = try await store.platingAssets(for: id)
        var photo = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        if let savedFood, UIImage(data: savedFood) != nil { photo.editableFoodImage = savedFood }
        if photo.editableFoodImage == nil {
            if let localStore = store as? SwiftDataMealPhotoStore,
               let role = try localStore.platingForegroundRole(for: id) {
                try await ensureMealImage(id: id, roles: [role])
            }
            let (foregroundID, data) = try await store.platingForeground(for: id)
            guard foregroundID == state.foregroundID else { throw CocoaError(.fileReadUnknown) }
            let prepared = try await Task.detached { try PhotoSubjectExtractor.prepareImage(data) }.value
            guard prepared.pixelWidth == coordinates.imageWidth, prepared.pixelHeight == coordinates.imageHeight else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            guard try store.platingRecord(for: id)?.foregroundID == foregroundID else {
                throw CocoaError(.fileReadUnknown)
            }
            let path = try store.platingForegroundPath(for: id)
            onForegroundReady(URL(fileURLWithPath: path), recognition)
            let box = MobileSAMBox(x0: points[0][0], y0: points[0][1], x1: points[2][0], y1: points[2][1])
            let segmentation = try await segmenter.segment(prepared, box: box, id: photo.id, negativePoints: recognition.negativePoints)
            let subject = try await Task.detached { try PhotoSubjectBuilder.build(photo: prepared, segmentation: segmentation) }.value
            guard let food = PlateImageComposer.croppedFood(subject)?.pngData() else { throw CocoaError(.fileReadCorruptFile) }
            photo.editableFoodImage = food
        }
        try Task.checkCancellation()
        let (latest, _) = try await store.platingAssets(for: id)
        guard latest == display else { throw CocoaError(.fileReadUnknown) }
        return (photo, display, savedPlatingSelection(state))
    }

    func savePlating(id: UUID, result: PhotoCaptureResult, expectedDisplay: String,
                     derivedCache: DerivedDisplayCache? = nil) async throws {
        guard let store = store as? any MealPlatingStoring else { throw CocoaError(.fileWriteUnknown) }
        try await store.savePlating(result, expectedDisplay: expectedDisplay, for: id)
        stickerTasks[id]?.cancel(); stickerTasks[id] = nil
        setStickerState(.completed, for: id)
        platingRecords[id] = try store.platingRecord(for: id)
        if let index = photos.firstIndex(where: { $0.id == id }),
           let local = store as? SwiftDataMealPhotoStore, let meal = try local.record(for: id) {
            let artwork = try local.platedArtwork(for: meal)
            if let artwork, let composite = result.compositedImage {
                await derivedCache?.seed(composite, for: artwork)
            }
            photos[index].platedArtwork = artwork
            updateCachedPhoto(id: id) { $0.platedArtwork = artwork }
        }
        if let selectedDate {
            invalidateDayCache(for: selectedDate, calendar: selectedCalendar)
            await load(date: selectedDate, calendar: selectedCalendar)
        }
    }

    private func storedOriginalSticker(for id: UUID) -> OriginalStickerRequest? {
        guard let local = store as? SwiftDataMealPhotoStore, let meal = try? local.record(for: id),
              let image = local.displayImage(in: meal) else { return nil }
        return local.originalStickerRequest(for: image)
    }

    private func photoReplacingDisplay(_ photo: MealPhoto, with image: UIImage,
                                       originalSticker: OriginalStickerRequest?) -> MealPhoto {
        var updated = photo
        updated.image = image
        updated.imageVersion = UUID().uuidString
        updated.stickerPending = false
        updated.displayImageURL = nil
        updated.displayAssetID = nil
        updated.platedArtwork = nil
        updated.showsOriginalSticker = originalSticker != nil
        updated.originalStickerRequest = originalSticker
        updated.isDisplayLocalReady = true
        return updated
    }

    func saveImmediately(_ photo: PhotoCaptureResult, date: Date) async throws {
        try await store.save(photo, on: date)
        invalidateDayCache(for: date)
        refreshRecordedDates(force: true)
        savedDates[photo.id] = date
        if let result = results[photo.id] {
            try persistRecognition(result, id: photo.id)
        } else if analyses[photo.id]?.isAnalyzing == true {
            try (store as? any MealSnapshotStoring)?.setRecognitionStatus("analyzing", for: photo.id)
        } else if analyses[photo.id]?.failed == true {
            try (store as? any MealSnapshotStoring)?.setRecognitionStatus("failed", for: photo.id)
        }
        if let selectedDate, selectedCalendar.isDate(date, inSameDayAs: selectedDate) {
            await load(date: selectedDate, calendar: selectedCalendar)
        }
    }

    func replaceDisplayPhoto(id: UUID, result: PhotoCaptureResult) async throws {
        guard let images = store as? any MealPlatingStoring else { throw CocoaError(.fileReadCorruptFile) }
        let usesOriginal = result.usesOriginalDisplay
        let data: Data
        let foreground: Data?
        if usesOriginal {
            data = result.originalData
            foreground = nil
        } else {
            guard let landing = PhotoLanding(result), let subject = result.subject,
                  let sticker = result.confirmedSubjectSticker ?? (landing.sticker ?? landing.subject).pngData()
            else { throw CocoaError(.fileReadCorruptFile) }
            data = sticker
            foreground = subject.image
        }
        try await images.replacePlatingPhoto(display: data, foreground: foreground, for: id)
        platingRecognitionTasks[id]?.cancel()
        platingRecognitionTasks[id] = nil
        platingRecognitionTokens[id] = nil
        platingRecords[id] = nil
        stickerTasks[id]?.cancel()
        stickerTasks[id] = nil
        setStickerState(.completed, for: id)
        if let index = photos.firstIndex(where: { $0.id == id }), let image = UIImage(data: data) {
            let originalSticker = usesOriginal ? (storedOriginalSticker(for: id) ?? OriginalStickerRequest(captureData: data)) : nil
            let updated = photoReplacingDisplay(photos[index], with: image, originalSticker: originalSticker)
            photos[index] = updated
            updateCachedPhoto(id: id) { $0 = updated }
        }
        if let selectedDate {
            invalidateDayCache(for: selectedDate, calendar: selectedCalendar)
        }
        if usesServerAnalysis, photos.first(where: { $0.id == id })?.edible == false {
            mealJobs?.cancel(targetID: id, targetType: .meal, jobType: .platingRecognition)
            mealJobs?.startMeal(id)
        } else if usesOriginal {
            mealJobs?.cancel(targetID: id, targetType: .meal, jobType: .platingRecognition)
        } else {
            startPlatingRecognition(id: id, force: true)
        }
    }

    func ensureVisiblePhoto(_ result: PhotoCaptureResult) {
        guard let landing = PhotoLanding(result) else { return }
        if let index = photos.firstIndex(where: { $0.id == result.id }) {
            if let sticker = landing.sticker {
                var updated = photos[index]
                updated.image = sticker
                photos[index] = updated
                updateCachedPhoto(id: result.id) { $0 = updated }
            }
        } else {
            let meal = try? (store as? SwiftDataMealPhotoStore)?.record(for: result.id)
            let recordedAt = meal?.mealDate ?? .now
            let day = savedDates[result.id] ?? recordedAt
            photos.insert(MealPhoto(id: result.id, savedAt: recordedAt, image: landing.sticker ?? landing.subject,
                name: meal?.syncedTitle,
                mealLocalDate: meal?.mealLocalDate ?? MealLocalDateFormatter.localDateString(from: day, in: selectedCalendar),
                mealTimezone: meal?.mealTimezone ?? MealLocalDateFormatter.recordingTimezoneIdentifier(),
                photoTakenAt: meal?.photoTakenAt ?? result.photoTakenAt,
                edible: meal?.edible,
                imageRecognitionStatus: meal?.imageRecognitionStatus, showsOriginalSticker: result.usesOriginalDisplay,
                originalStickerRequest: storedOriginalSticker(for: result.id) ?? landing.originalStickerRequest), at: 0)
        }
    }

    func startStickerIfNeeded(id: UUID) {
        guard !isAccountClosed else { return }
        guard stickerTasks[id] == nil, photos.first(where: { $0.id == id })?.stickerPending == true,
              let stickers = store as? any MealStickerStoring else { return }
        setStickerState(.generating, for: id)
        stickerTasks[id] = Task {
            defer { stickerTasks[id] = nil }
            do {
                guard let (image, bounds) = try await stickers.pendingSticker(for: id) else {
                    setStickerState(.completed, for: id)
                    return
                }
                let sticker = try await VisionStickerStore.shared.save(image, bounds: bounds)
                let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: sticker.url) }.value
                try await stickers.saveSticker(data, for: id)
                setStickerState(.completed, for: id)
                if let selectedDate {
                    invalidateDayCache(for: selectedDate, calendar: selectedCalendar)
                    await load(date: selectedDate, calendar: selectedCalendar)
                }
            } catch {
                if !Task.isCancelled {
                    setStickerState(.failed, for: id)
                    QiShiLogger.error(.mealArchive, "sticker.failed mealID=\(id) error=\(QiShiLogger.describe(error))")
                }
            }
        }
    }

    func persistRecognition(_ recognition: ObjectRecognition, id: UUID) throws {
        guard let snapshots = store as? any MealSnapshotStoring else { return }
        let snapshot = MealSnapshot(name: recognition.name, source: .image, recognition: recognition, ingredients: [],
            recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: nil, sourceRecipeName: nil, sourceRecipeUpdatedAt: nil)
        try snapshots.saveSnapshot(snapshot, for: id)
        refreshMealRevision(id: id)
    }

    func save(_ result: PhotoCaptureResult, date: Date, language: String) async throws {
        let calendar = Calendar.autoupdatingCurrent
        QiShiLogger.info(.mealArchive, "确认保存 id=\(result.id) 食记日期=\(QiShiLogger.dateDescription(date, calendar: calendar)) 时区=\(calendar.timeZone.identifier)")
        if result.usesOriginalDisplay {
            try await saveImmediately(result, date: date)
            startAnalysis(result)
            return
        }
        guard let image = result.recognitionImage else { throw QiShiAIError.validationFailed }
        var recognizedPhoto = result
        do {
            let recognition = try await recognizer.recognizeForeground(image, language: language, source: "食记", recordID: result.id)
            recognizedPhoto.recognition = recognition
        } catch is CancellationError {
            QiShiLogger.info(.mealArchive, "食记主体识别取消 id=\(result.id)")
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            QiShiLogger.error(.mealArchive, "食记主体识别失败，显示失败提示 id=\(result.id) 错误=\(QiShiLogger.describe(error))")
            throw MealRecognitionError.failed
        }
        try Task.checkCancellation()
        try await store.save(recognizedPhoto, on: date)
        invalidateDayCache(for: date)
        refreshRecordedDates(force: true)
        await load(date: date)
    }

}
