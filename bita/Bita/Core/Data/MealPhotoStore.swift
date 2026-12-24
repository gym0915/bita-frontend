/**
 * [INPUT]: 依赖 SwiftData 食记记录、公历日期键、图片归一化、合并基准和食谱图片引用。
 * [OUTPUT]: 保存食记、按归属日期分页、更新洞洞墙摆放位置和汇总营养。恢复时保留已受理任务，并将孤儿对话标为失败。
 * [POS]: 原图模式只写原图。主体模式保留临时前景。按展示角色构建成品请求。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData
import UIKit

@MainActor
final class SwiftDataMealPhotoStore: MealPhotoStoring, MealSnapshotStoring, MealStickerStoring, MealRecipeStoring, MealRecipeNutritionStoring, MealProcessLogging, MealRevisionStoring, MealDisplayPhotoStoring, MealPlatingStoring, MealBalanceStoring, MealWallPlacementStoring, MealSyncStoring {
    static let modelTypes: [any PersistentModel.Type] = [
        MealRecord.self, MealInitialInputRecord.self, MealImageRecord.self,
        MealRecognitionRecord.self, MealNutritionAnalysisRecord.self, MealEditRecord.self
    ]

    private let container: ModelContainer
    private let sharesRecipeContext: Bool
    var context: ModelContext
    let saveContext: @MainActor (ModelContext) throws -> Void
    private var pageCleanup: [URL]?
    let imageDirectory: URL
    private let removesImageDirectoryOnDeinit: Bool
    private var hasCompletedStartupMaintenance = false
    static var activeImagePaths: Set<String> = []
    var onMediaAccess: ((URL) -> Void)?
    var onMealChanged: ((UUID, MealMergeSnapshot?) -> Void)?
    var onMealDeleted: ((UUID, Int?) -> Void)?
    var removeUnusedMedia: (([String], Set<String>) throws -> Void)?
    var cachedMediaFile: ((MediaDownloadDescriptor) throws -> URL?)?
    var referencedRecipeMediaFileNames: (() throws -> Set<String>)?

    init(inMemory: Bool = false, storeName: String = "MealRecords-v5.store", resetsStore: Bool = false,
         defersStartupMaintenance: Bool = false, defersTaskRecovery: Bool = false,
         baseDirectory: URL? = nil, imageDirectory: URL? = nil,
         referencedRecipeMediaFileNames: (() throws -> Set<String>)? = nil,
         accountPersistence: (container: ModelContainer, context: ModelContext)? = nil,
         saveContext: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }) throws {
        self.saveContext = saveContext
        self.referencedRecipeMediaFileNames = referencedRecipeMediaFileNames
        let base = baseDirectory ?? URL.applicationSupportDirectory
        let directoryName = inMemory ? "MealRecordsPreview-\(UUID().uuidString)" : "MealRecords-\(storeName)"
        self.imageDirectory = imageDirectory ?? base.appending(path: directoryName, directoryHint: .isDirectory)
        removesImageDirectoryOnDeinit = inMemory && imageDirectory == nil
        try FileManager.default.createDirectory(at: self.imageDirectory, withIntermediateDirectories: true)
        if !inMemory {
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        }
        if resetsStore {
            for suffix in ["", "-wal", "-shm"] {
                let url = base.appending(path: storeName + suffix)
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            }
            for url in try FileManager.default.contentsOfDirectory(at: self.imageDirectory, includingPropertiesForKeys: nil) {
                try FileManager.default.removeItem(at: url)
            }
        }
        sharesRecipeContext = accountPersistence != nil
        if let accountPersistence {
            container = accountPersistence.container
            context = accountPersistence.context
        } else {
            let schema = Schema(Self.modelTypes)
            let configuration = inMemory ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true) :
                ModelConfiguration("MealRecords", schema: schema, url: base.appending(path: storeName), allowsSave: true, cloudKitDatabase: .none)
            container = try ModelContainer(for: schema, configurations: configuration)
            context = ModelContext(container)
        }
        context.autosaveEnabled = false
        // 仅按条件精准扫描中断中的任务，避免冷启动时全表遍历 MealRecord。
        if !defersTaskRecovery { try recoverInterruptedTasks() }
        if !defersStartupMaintenance {
            hasCompletedStartupMaintenance = true
            if let referenced = try? referencedImageFileNames() {
                retryPendingCleanup(referenced: referenced)
                cleanupOrphanedImages(referenced: referenced)
            }
        }
    }

    func recoverInterruptedTasks(keepingActiveMealIDs: Set<UUID> = [], keepingActiveEditIDs: Set<UUID> = []) throws {
        let analyzingStatus: String? = "analyzing"
        let mealDescriptor = FetchDescriptor<MealRecord>(predicate: #Predicate { $0.imageRecognitionStatus == analyzingStatus })
        for meal in try context.fetch(mealDescriptor) {
            if keepingActiveMealIDs.contains(meal.id) {
                meal.blocksAutomaticAnalysisSync = false
            } else {
                meal.imageRecognitionStatus = "failed"
            }
        }
        let inputDescriptor = FetchDescriptor<MealInitialInputRecord>(predicate: #Predicate { $0.status == "analyzing" })
        for input in try context.fetch(inputDescriptor) {
            input.status = "failed"; input.requestID = nil; input.errorCode = "interrupted"
        }
        let editDescriptor = FetchDescriptor<MealEditRecord>(predicate: #Predicate { $0.status == "running" })
        for edit in try context.fetch(editDescriptor) where !keepingActiveEditIDs.contains(edit.id) {
            edit.status = "failed"; edit.requestID = nil; edit.errorCode = "interrupted"; edit.updatedAt = .now
        }
        if context.hasChanges { try saveContext(context) }
    }

    func setServerAnalysisState(_ status: String, blocksSync: Bool, for id: UUID) throws {
        guard let meal = try record(for: id) else { return }
        if meal.currentSnapshotID == nil && meal.edible != false {
            meal.imageRecognitionStatus = status
            meal.blocksAutomaticAnalysisSync = blocksSync
        } else {
            meal.blocksAutomaticAnalysisSync = false
        }
        do { try saveContext(context) } catch { rollbackChanges(); throw error }
    }

    /// 首屏渲染后异步清理待删记录与孤儿图片，将磁盘目录遍历和正则匹配移出主线程。
    func performDeferredMaintenance() async {
        guard !hasCompletedStartupMaintenance else { return }
        hasCompletedStartupMaintenance = true
        guard let referenced = try? referencedImageFileNames() else { return }
        let activePaths = Self.activeImagePaths
        let directory = imageDirectory
        let pendingURL = cleanupURL
        let urlsToRemove: [URL] = await Task.detached(priority: .utility) {
            var targets: [URL] = []
            if let data = try? Data(contentsOf: pendingURL),
               let names = try? JSONDecoder().decode([String].self, from: data) {
                try? FileManager.default.removeItem(at: pendingURL)
                targets.append(contentsOf: names.filter { !referenced.contains($0) }.map { directory.appending(path: $0) })
            }
            if let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                let pattern = "^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}-[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\.(display|original|foreground|platingForeground|edible|mask|crop)$"
                if let expression = try? NSRegularExpression(pattern: pattern) {
                    let orphans = files.filter { url in
                        let name = url.lastPathComponent
                        return !referenced.contains(name) && !activePaths.contains(url.path)
                            && expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
                    }
                    targets.append(contentsOf: orphans)
                }
            }
            return targets
        }.value
        guard !urlsToRemove.isEmpty else { return }
        // 清理前再次核对当前活跃路径与最新引用，防止清理并发写入的新图片。
        removeUnreferenced(urlsToRemove)
    }

    deinit {
        if removesImageDirectoryOnDeinit { try? FileManager.default.removeItem(at: imageDirectory) }
    }

    func save(_ photo: PhotoCaptureResult, on date: Date) async throws {
        if try record(for: photo.id) != nil { return }
        let usesOriginal = photo.usesOriginalDisplay
        let subject = usesOriginal ? nil : photo.subject
        var data = ["original": photo.originalData]
        if usesOriginal {
            guard UIImage(data: photo.originalData) != nil else { throw CocoaError(.fileReadCorruptFile) }
        } else {
            guard let subject else { throw CocoaError(.fileReadCorruptFile) }
            let image: Data
            if let sticker = photo.visionSticker { image = try Data(contentsOf: sticker.url) }
            else { image = photo.confirmedSubjectSticker ?? photo.landingImage ?? subject.image }
            guard UIImage(data: image) != nil else { throw CocoaError(.fileReadCorruptFile) }
            data["display"] = image
            data["foreground"] = subject.image
        }
        let localDate = MealLocalDateFormatter.localDateString(for: date, timeZone: .current)
        let meal = MealRecord(id: photo.id, mealDate: .now, mealLocalDate: localDate, photoTakenAt: photo.photoTakenAt)
        meal.blocksAutomaticAnalysisSync = true
        meal.imageRecognitionStatus = "pending"
        meal.recognitionInputRole = usesOriginal ? "original" : "foreground"
        if let subject, photo.visionSticker == nil {
            meal.pendingStickerBounds = try JSONEncoder().encode(subject.bounds)
        }
        var written: [URL] = []
        defer { Self.activeImagePaths.subtract(written.map(\.path)) }
        do {
            written = try await writeImages(data, meal: meal)
            try Task.checkCancellation()
            guard try record(for: photo.id) == nil else { remove(written); return }
            let initial = MealSnapshot(name: nil, source: .image, ingredients: [],
                recipeServingsText: nil, recipeEstimatedPeople: nil, consumedAmountText: nil,
                consumedMultiplier: nil, sourceRecipeID: nil, sourceRecipeName: nil, sourceRecipeUpdatedAt: nil)
            let input = MealInitialInputRecord(sourceKind: "image", payload: try JSONEncoder().encode(initial))
            input.imageID = meal.images.first(where: { $0.role == meal.recognitionInputRole })?.id
            meal.initialInputs.append(input)
            if subject != nil {
                let pendingPlating = MealRecognitionRecord(payload: try JSONEncoder().encode(MealPlatingRecord()))
                pendingPlating.kind = "mealPhotoPlating"
                meal.recognitions.append(pendingPlating)
            }
            context.insert(meal)
            if subject != nil, let recognition = photo.recognition {
                let result = MealRecognitionRecord(payload: try JSONEncoder().encode(recognition))
                result.kind = "objectPlating"
                result.imageID = meal.images.first(where: { $0.role == "foreground" })?.id
                meal.recognitions.append(result)
            }
            try saveContext(context)
            onMealChanged?(photo.id, nil)
        } catch { rollbackChanges(); remove(written); throw error }
    }

    func saveRecipe(snapshot: MealSnapshot, images: [String: Data], on date: Date,
                    platingPayload: Data? = nil, promptVersion: String? = nil) async throws {
        _ = try await createRecipe(snapshot: snapshot, images: images, on: date,
                                   platingPayload: platingPayload, promptVersion: promptVersion)
    }

    func hasRecipe(sourceRecipeID: UUID, on date: Date, calendar: Calendar) throws -> Bool {
        let localDate = MealLocalDateFormatter.localDateString(from: date, in: calendar)
        let descriptor = FetchDescriptor<MealRecord>(predicate: #Predicate { $0.mealLocalDate == localDate })
        return try context.fetch(descriptor).contains { meal in
            guard let data = meal.initialInputs.first?.payload,
                  let source = try? JSONDecoder().decode(MealSnapshot.self, from: data) else { return false }
            return source.source == .recipe && source.sourceRecipeID == sourceRecipeID
        }
    }

    func createRecipe(snapshot: MealSnapshot, images: [String: Data], on date: Date,
                      platingPayload: Data? = nil, promptVersion: String? = nil,
                      vesselID: String? = nil, platePlacement: PlatePlacement? = nil) async throws -> UUID {
        let localDate = MealLocalDateFormatter.localDateString(for: date, timeZone: .current)
        let meal = MealRecord(mealDate: .now, sourceKind: "recipe", mealLocalDate: localDate)
        meal.blocksAutomaticAnalysisSync = true
        var written: [URL] = []
        defer { Self.activeImagePaths.subtract(written.map(\.path)) }
        do {
            written = try await writeImages(images, meal: meal)
            try Task.checkCancellation()
            var initial = snapshot
            for index in initial.ingredients.indices {
                for amountIndex in initial.ingredients[index].amounts.indices {
                    if initial.ingredients[index].amounts[amountIndex].id == nil {
                        initial.ingredients[index].amounts[amountIndex].id = UUID()
                    }
                }
            }
            meal.initialInputs.append(MealInitialInputRecord(sourceKind: "recipe", payload: try JSONEncoder().encode(initial)))
            let foregroundID = meal.images.first(where: { $0.role == "foreground" })?.id
            var platingRecognition: ObjectRecognition?
            if let payload = platingPayload {
                let recognition = MealRecognitionRecord(payload: payload)
                recognition.kind = "objectPlating"; recognition.promptVersion = promptVersion
                recognition.imageID = foregroundID
                meal.recognitions.append(recognition)
                let analysis = try JSONDecoder().decode(Recipe.PlatableAnalysis.self, from: payload)
                var result = ObjectRecognition(
                    name: analysis.name ?? snapshot.name ?? "",
                    edible: analysis.edible,
                    language: analysis.language,
                    isPlatable: analysis.isPlatable,
                    subjectPoints: analysis.normalizedSubjectPoints,
                    negativePoints: analysis.negativePoints
                )
                if analysis.coordinateSpace == "foreground_pixels_v1",
                   let foreground = meal.images.first(where: { $0.role == "foreground" }) {
                    let normalized = try MediaImageNormalizer().readCoordinateLockedFile(
                        at: imageDirectory.appending(path: foreground.fileName)
                    )
                    guard analysis.imageWidth > 0, analysis.imageHeight > 0 else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let points = analysis.subjectPoints?.map { point in
                        guard point.count == 2 else { return point }
                        return [Int((Double(point[0]) * Double(normalized.width) / Double(analysis.imageWidth)).rounded()),
                                Int((Double(point[1]) * Double(normalized.height) / Double(analysis.imageHeight)).rounded())]
                    }
                    result.foregroundCoordinates = .init(imageWidth: normalized.width,
                        imageHeight: normalized.height, subjectPoints: points)
                } else if foregroundID == nil {
                    result.isPlatable = false
                }
                platingRecognition = result
            }
            if platingRecognition != nil || vesselID != nil || platePlacement != nil {
                let state = MealPlatingRecord(recognition: platingRecognition, foregroundID: foregroundID,
                                              vesselID: vesselID, placement: platePlacement)
                let copied = MealRecognitionRecord(payload: try JSONEncoder().encode(state))
                copied.kind = "mealPhotoPlating"
                copied.imageID = foregroundID
                copied.promptVersion = promptVersion
                meal.recognitions.append(copied)
            }
            context.insert(meal)
            try saveContext(context)
        } catch { rollbackChanges(); remove(written); throw error }
        onMealChanged?(meal.id, nil)
        return meal.id
    }

    func logPreparationAndCooking(for id: UUID) {
        guard QiShiLogger.isEnabled, let input = try? snapshot(for: id) else { return }
        QiShiLogger.info(.mealArchive, "食记详情 mealID=\(id) 食材=\(input.ingredients.count) 步骤=\(input.steps.count)")
    }

    func writeImages(_ images: [String: Data], meal: MealRecord) async throws -> [URL] {
        let entries = images.map { role, data in
            (role, data, imageDirectory.appending(path: "\(meal.id.uuidString)-\(UUID().uuidString).\(role)"))
        }
        let paths = entries.map { $0.2.path }
        Self.activeImagePaths.formUnion(paths)
        let written: [URL]
        do {
            written = try await Task.detached(priority: .userInitiated) {
            var files: [URL] = []
            do {
                for (role, data, url) in entries {
                    try data.write(to: url, options: .atomic)
                    files.append(url)
                    if role == "foreground" || role == "platingForeground" {
                        _ = try MediaImageNormalizer().normalizeForegroundForStorage(at: url)
                    }
                }
                return files
            } catch {
                for file in files { try? FileManager.default.removeItem(at: file) }
                throw error
            }
            }.value
        } catch {
            Self.activeImagePaths.subtract(paths)
            throw error
        }
        for (role, _, url) in entries { meal.images.append(MealImageRecord(role: role, fileName: url.lastPathComponent)) }
        return written
    }

    private var cleanupURL: URL { imageDirectory.appending(path: "pending-cleanup.json") }
    func remove(_ urls: [URL]) {
        var pending = (try? Data(contentsOf: cleanupURL)).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        for url in urls where url.deletingLastPathComponent().standardizedFileURL.path == imageDirectory.standardizedFileURL.path {
            QiShiImagePipeline.shared.invalidate(url: url)
            do { try FileManager.default.removeItem(at: url) }
            catch where (error as NSError).code == NSFileNoSuchFileError { }
            catch { pending.append(url.lastPathComponent) }
        }
        if pending.isEmpty { try? FileManager.default.removeItem(at: cleanupURL) }
        else if let data = try? JSONEncoder().encode(Array(Set(pending))) { try? data.write(to: cleanupURL, options: .atomic) }
    }
    func saveMealChanges() throws {
        if pageCleanup == nil { try saveContext(context) }
    }

    func withSyncPage(_ write: () throws -> Void, afterCommit: (@escaping () -> Void) -> Void) throws {
        pageCleanup = []
        do {
            try write()
            if !sharesRecipeContext, context.hasChanges { try saveContext(context) }
            let urls = pageCleanup ?? []
            pageCleanup = nil
            afterCommit { [weak self] in self?.removeUnreferenced(urls) }
        } catch {
            pageCleanup = nil
            rollbackChanges()
            throw error
        }
    }

    func removeUnreferenced(_ urls: [URL]) {
        if pageCleanup != nil { pageCleanup?.append(contentsOf: urls); return }
        guard !urls.isEmpty, let referenced = try? referencedImageFileNames() else { return }
        let candidates = urls.filter {
            $0.deletingLastPathComponent().standardizedFileURL.path == imageDirectory.standardizedFileURL.path
                && !Self.activeImagePaths.contains($0.path)
        }
        if let removeUnusedMedia {
            try? removeUnusedMedia(candidates.map(\.lastPathComponent), referenced)
        } else {
            let names = Set(referenced.map { $0.lowercased() })
            remove(candidates.filter { !names.contains($0.lastPathComponent.lowercased()) })
        }
    }

    private func referencedImageFileNames() throws -> Set<String> {
        let images = try context.fetch(FetchDescriptor<MealImageRecord>())
        let recipes = try referencedRecipeMediaFileNames?() ?? []
        return Set(images.map(\.fileName)).union(recipes)
    }

    private func retryPendingCleanup(referenced: Set<String>) {
        guard let data = try? Data(contentsOf: cleanupURL), let names = try? JSONDecoder().decode([String].self, from: data) else { return }
        try? FileManager.default.removeItem(at: cleanupURL)
        remove(names.filter { !referenced.contains($0) }.map { imageDirectory.appending(path: $0) })
    }
    private func cleanupOrphanedImages(referenced: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: imageDirectory, includingPropertiesForKeys: nil) else { return }
        let pattern = "^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}-[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\.(display|original|foreground|platingForeground|edible|mask|crop)$"
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return }
        let orphans = files.filter { url in
            let name = url.lastPathComponent
            return !referenced.contains(name) && !Self.activeImagePaths.contains(url.path)
                && expression.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
        }
        remove(orphans)
    }
    func record(for id: UUID) throws -> MealRecord? {
        var descriptor = FetchDescriptor<MealRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
    func mealRecord(for id: UUID) throws -> MealRecord? { try record(for: id) }

    func rollbackChanges() {
        if sharesRecipeContext {
            context.rollback()
            return
        }
        // 独立仓库换用只读取已提交数据的上下文。
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    func imageName(_ role: String, in meal: MealRecord) -> String? {
        meal.images.first { $0.role == role }?.fileName
    }
    func recordedDates() throws -> [Date] {
        try recordedDates(in: .autoupdatingCurrent)
    }

    func recordedDates(in calendar: Calendar) throws -> [Date] {
        var descriptor = FetchDescriptor<MealRecord>()
        descriptor.propertiesToFetch = [\.mealLocalDate]
        let localDates = Set(try context.fetch(descriptor).map(\.mealLocalDate))
        return localDates.sorted().compactMap { MealLocalDateFormatter.date(fromLocalDate: $0, in: calendar) }
    }
    func delete(id: UUID) throws {
        guard let meal = try record(for: id) else { return }
        let files = meal.images.map { imageDirectory.appending(path: $0.fileName) }
        let revision = meal.serverRevision
        do { context.delete(meal); try saveMealChanges() } catch { rollbackChanges(); throw error }
        removeUnreferenced(files)
        onMealDeleted?(id, revision)
    }

    func photos(on date: Date, calendar: Calendar) async throws -> [MealPhoto] {
        var result: [MealPhoto] = []; var offset: Int? = 0
        while let index = offset { let page = try await photoPage(on: date, calendar: calendar, offset: index, limit: 50); result += page.photos; offset = page.nextOffset }
        return result
    }
    private static let recipePlateStickers: [String: UIImage] = {
        RecipeOrganizingPlateCatalog.assetNames.reduce(into: [:]) { stickers, name in
            guard let plate = UIImage(named: name) else { return }
            if let source = plate.cgImage,
               let sticker = try? DieCutStickerRenderer.renderTightlyTrimmedSticker(source, appearance: .foodDieCut) {
                stickers[name] = UIImage(cgImage: sticker)
            } else {
                stickers[name] = plate
            }
        }
    }()

    private static func placeholder() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160)).image { context in
            UIColor.secondarySystemBackground.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
            let symbol = UIImage(systemName: "photo")?.withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
            symbol?.draw(in: CGRect(x: 56, y: 56, width: 48, height: 48))
        }
    }
    /// 列表页轻量解码当前修订版本餐名，跳过完整营养明细树反序列化。
    private struct MealRevisionNameOnly: Decodable {
        let name: String
    }

    /// 食记列表双列卡片降采样上限（对齐 QiShiImagePipeline 640 档位，覆盖 170pt @3x 清晰度且将缓存容量提升 ~2.5 倍）。
    nonisolated static let mealListMaxPixelDimension: CGFloat = 640
    /// 食记详情页大图降采样上限（对齐 QiShiImagePipeline 1024 档位，满足详情 255pt @3x 清晰度）。
    nonisolated static let mealDetailMaxPixelDimension: CGFloat = 1024

    func photoPage(on date: Date, calendar: Calendar, offset: Int, limit: Int) async throws -> MealPhotoPage {
        guard offset >= 0, limit > 0 else { throw CocoaError(.fileReadUnknown) }
        let localDate = MealLocalDateFormatter.localDateString(from: date, in: calendar)
        var descriptor = FetchDescriptor<MealRecord>(
            predicate: #Predicate { $0.mealLocalDate == localDate },
            sortBy: [SortDescriptor(\.mealDate, order: .reverse), SortDescriptor(\.createdAt, order: .reverse),
                     SortDescriptor(\.id, order: .reverse)]
        )
        descriptor.fetchOffset = offset; descriptor.fetchLimit = limit + 1
        let fetched = try context.fetch(descriptor)
        let entries = try fetched.prefix(limit).map { meal -> (photo: MealPhoto, isRecipe: Bool) in
            let initialInput = meal.initialInputs.first
            let decodedSnapshot = try initialInput.map { try JSONDecoder().decode(MealSnapshot.self, from: $0.payload) }
            let revisedName: String? = meal.currentSnapshotID.flatMap { currentID in
                guard let revision = meal.nutritionAnalyses.first(where: { $0.id == currentID }),
                      let decoded = try? JSONDecoder().decode(MealRevisionNameOnly.self, from: revision.payload),
                      !decoded.name.isEmpty else { return nil }
                return decoded.name
            }
            let isRecipe = meal.sourceKind == "recipe"
            let status = meal.imageRecognitionStatus ?? (isRecipe ? initialInput?.status : nil)
            let recognitionFailed = revisedName == nil && meal.edible != false && status == "failed"
            let plated = try platedArtwork(for: meal)
            let display = plated == nil ? displayImage(in: meal) : nil
            let fileName = display?.fileName
            let photo = MealPhoto(id: meal.id, savedAt: meal.mealDate, image: UIImage(),
                                  name: revisedName ?? meal.syncedTitle ?? decodedSnapshot?.name,
                                  snapshot: decodedSnapshot, imageVersion: fileName ?? "",
                                  stickerPending: meal.pendingStickerBounds != nil,
                                  displayImageURL: fileName.map { imageDirectory.appending(path: $0) },
                                  revisedName: revisedName, recognitionFailed: recognitionFailed,
                                  displayAssetID: display?.mediaAssetID, isDisplayLocalReady: fileName.map { FileManager.default.fileExists(atPath: imageDirectory.appending(path: $0).path) } ?? true,
                                  isSyncedFromRemote: meal.isSyncedFromRemote, mealLocalDate: meal.mealLocalDate,
                                  mealTimezone: meal.mealTimezone, photoTakenAt: meal.photoTakenAt, edible: meal.edible,
                                  imageRecognitionStatus: status, platedArtwork: plated,
                                  showsOriginalSticker: display?.role == "original",
                                  originalStickerRequest: display.flatMap { originalStickerRequest(for: $0) },
                                  wallPlacement: meal.wallPlacementData.flatMap { try? JSONDecoder().decode(MealWallPlacement.self, from: $0) })
            return (photo, isRecipe)
        }

        // 并发走统一 ImageIO 降采样 + NSCache 管线，消除串行读盘与主线程原图解码。
        let maxPixels = Self.mealListMaxPixelDimension
        let decodedByIndex: [Int: UIImage?] = try await withThrowingTaskGroup(of: (Int, UIImage?).self) { group in
            for (index, entry) in entries.enumerated() {
                guard let url = entry.photo.displayImageURL else { continue }
                onMediaAccess?(url)
                group.addTask {
                    try Task.checkCancellation()
                    let decoded = await QiShiImagePipeline.shared.load(url: url, maxPixelDimension: maxPixels)
                    return (index, decoded?.image)
                }
            }
            var images: [Int: UIImage?] = [:]
            for try await (index, image) in group {
                images[index] = image
            }
            return images
        }
        try Task.checkCancellation()

        // 单次批量查询校验记录是否被并发删除，将 2N 次 SQLite 查询压缩为 1 次。
        let candidateIDs = entries.map(\.photo.id)
        let survivingIDs: Set<UUID>
        if candidateIDs.isEmpty {
            survivingIDs = []
        } else {
            let checkDescriptor = FetchDescriptor<MealRecord>(predicate: #Predicate { candidateIDs.contains($0.id) })
            survivingIDs = Set(try context.fetch(checkDescriptor).map(\.id))
        }

        var photos: [MealPhoto] = []
        photos.reserveCapacity(entries.count)
        for (index, entry) in entries.enumerated() where survivingIDs.contains(entry.photo.id) {
            var photo = entry.photo
            let plateID = photo.snapshot?.sourceRecipeID ?? photo.id
            photo.image = (decodedByIndex[index] ?? nil)
                ?? (entry.isRecipe
                    ? Self.recipePlateStickers[RecipeOrganizingPlateCatalog.assetName(for: plateID)]
                    : nil)
                ?? (photo.isSyncedFromRemote && !photo.isDisplayLocalReady
                    ? UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
                    : Self.placeholder())
            photos.append(photo)
        }
        return MealPhotoPage(photos: photos, nextOffset: fetched.count > limit ? offset + limit : nil)
    }

    func balanceSources(fromLocalDate start: String, toExclusiveLocalDate end: String) throws -> [MealBalanceSource] {
        let descriptor = FetchDescriptor<MealRecord>(
            predicate: #Predicate { $0.mealLocalDate >= start && $0.mealLocalDate < end },
            sortBy: [SortDescriptor(\.mealLocalDate, order: .reverse), SortDescriptor(\.mealDate, order: .reverse)]
        )
        let records = try context.fetch(descriptor)
        let decoder = JSONDecoder()
        return records.compactMap { meal in
            let revision: MealNutritionAnalysisRecord? = if let currentID = meal.currentSnapshotID {
                meal.nutritionAnalyses.first(where: { $0.id == currentID })
            } else {
                meal.nutritionAnalyses.max(by: { $0.version < $1.version })
            }
            guard let revision,
                  let snapshot = try? decoder.decode(MealNutritionSnapshot.self, from: revision.payload) else {
                return nil
            }
            return MealBalanceSource(mealID: meal.id, mealDate: meal.mealDate, mealLocalDate: meal.mealLocalDate, snapshot: snapshot)
        }
    }

    func updateWallPlacement(_ placement: MealWallPlacement, for id: UUID) throws {
        guard let meal = try record(for: id) else { return }
        let clamped = placement.clamped()
        let base = try mealSyncPayload(for: id).map(MealMergeSnapshot.init)
        do {
            meal.wallPlacementData = try JSONEncoder().encode(clamped)
            meal.updatedAt = .now
            try saveContext(context)
            onMealChanged?(id, base)
        } catch {
            rollbackChanges()
            throw error
        }
    }
}
