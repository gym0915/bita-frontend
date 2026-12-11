/**
 * [INPUT]: 依赖 StickerBackingCache、QiShiImagePipeline、SwiftDataMealPhotoStore 与 MealArchiveViewModel。
 * [OUTPUT]: 验证贴纸渲染、图像缓存、食记分页和按日缓存。验证刷新取消后保留照片。
 * [POS]: 食记列表性能和读取状态测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
import Foundation
import os
import Testing
import UIKit
@testable import YouPu

@Suite(.serialized)
struct MealArchivePerformanceTests {
    private static func makeSolidCGImage(width: Int, height: Int, color: UIColor = .systemOrange) -> CGImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
        let image = renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return image.cgImage!
    }

    private static func makePNGData(width: Int, height: Int, color: UIColor = .systemOrange) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    // MARK: - 1. 贴纸异步渲染、后台线程执行、并发去重与内存警告清理

    @Test("贴纸底图缓存命中同步返回，未命中走后台线程并发去重，内存警告清空缓存")
    @MainActor
    func stickerBackingCacheHitDeduplicatesAndClearsOnMemoryWarning() async {
        let cache = StickerBackingCache(totalCostLimit: 4 * 1024 * 1024, countLimit: 32)
        let key = "meal-label-test|120x48"
        #expect(cache.cachedBacking(forKey: key) == nil)

        let source = Self.makeSolidCGImage(width: 60, height: 24)
        let stats = OSAllocatedUnfairLock(initialState: (renderCount: 0, ranOnMainThread: false))

        let renderStub: @Sendable (CGImage, CGFloat, StickerAppearance) throws -> CGImage = { input, _, _ in
            let isMain = Thread.isMainThread
            stats.withLock { state in
                state.renderCount += 1
                state.ranOnMainThread = state.ranOnMainThread || isMain
            }
            Thread.sleep(forTimeInterval: 0.04)
            return input
        }

        async let first = cache.backing(forKey: key, scale: 2, appearance: .labelDieCut, makeSource: { source }, render: renderStub)
        async let second = cache.backing(forKey: key, scale: 2, appearance: .labelDieCut, makeSource: { source }, render: renderStub)
        async let third = cache.backing(forKey: key, scale: 2, appearance: .labelDieCut, makeSource: { source }, render: renderStub)
        async let fourth = cache.backing(forKey: key, scale: 2, appearance: .labelDieCut, makeSource: { source }, render: renderStub)

        let results = await [first, second, third, fourth]
        #expect(results.allSatisfy { $0 != nil })

        let snapshot = stats.withLock { $0 }
        #expect(snapshot.renderCount == 1)
        #expect(snapshot.ranOnMainThread == false)
        #expect(cache.cachedBacking(forKey: key) != nil)

        // 命中缓存后不再触发 render。
        let cachedAgain = await cache.backing(forKey: key, scale: 2, appearance: .labelDieCut, makeSource: { source }, render: renderStub)
        #expect(cachedAgain != nil)
        #expect(stats.withLock { $0.renderCount } == 1)

        // 收到内存警告时清理底图缓存。
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        await Task.yield()
        #expect(cache.cachedBacking(forKey: key) == nil)
    }

    // MARK: - 2. 列表 640px / 详情 1024px 分档与双日 44 张图缓存容量

    @Test("列表 640px 档位下 44 张图全部留存于 80MB 缓存不淘汰，详情档位对齐 1024px")
    func listAndDetailImageBucketsAnd44PhotoCacheCapacity() async throws {
        #expect(QiShiImagePipeline.bucketedPixelDimension(for: SwiftDataMealPhotoStore.mealListMaxPixelDimension) == 640)
        #expect(QiShiImagePipeline.bucketedPixelDimension(for: SwiftDataMealPhotoStore.mealDetailMaxPixelDimension) == 1024)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("MealPerf44-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let samplePNG = Self.makePNGData(width: 1200, height: 900)
        var urls: [URL] = []
        for index in 0..<44 {
            let url = tempDir.appendingPathComponent("meal-\(index).png")
            try samplePNG.write(to: url)
            urls.append(url)
        }

        let pipeline = QiShiImagePipeline(totalCostLimit: 80 * 1024 * 1024, countLimit: 160)
        for url in urls {
            let decoded = await pipeline.load(url: url, maxPixelDimension: SwiftDataMealPhotoStore.mealListMaxPixelDimension)
            let image = try #require(decoded?.image)
            let cgImage = try #require(image.cgImage)
            #expect(max(cgImage.width, cgImage.height) <= 640)
        }

        // 44 张图在 80MB 上限内应保持 100% 同步缓存命中。
        var hitCount = 0
        for url in urls {
            if pipeline.cachedImage(for: url, maxPixelDimension: SwiftDataMealPhotoStore.mealListMaxPixelDimension) != nil {
                hitCount += 1
            }
        }
        #expect(hitCount == 44)
    }

    // MARK: - 3. 列表分页跳过详情修订全量查询、精准投影最新餐名与失败态、切日不重复扫 recordedDates

    @Test("列表分页不调用详情修订接口，且单纯切日不重复全表查询 recordedDates")
    @MainActor
    func paginationSkipsRevisionQueriesAndAvoidsRedundantRecordedDates() async {
        let calendar = Calendar(identifier: .gregorian)
        let day1 = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
        let day2 = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        let store = CountingMealStore(day1: day1, day2: day2, calendar: calendar)
        let viewModel = MealArchiveViewModel(store: store)

        await viewModel.load(date: day1, calendar: calendar)
        #expect(viewModel.photos.count == 12)
        #expect(store.recordedDatesCalls == 1)
        #expect(store.currentRevisionCalls == 0)
        #expect(store.initialRevisionCalls == 0)
        #expect(store.editsCalls == 0)
        #expect(viewModel.analyses[store.day1Photos[0].id]?.name == "修订后的番茄炒蛋")
        #expect(viewModel.analyses[store.day1Photos[1].id]?.failed == true)

        await viewModel.loadMore(after: viewModel.photos.last?.id)
        #expect(viewModel.photos.count == 22)
        #expect(store.currentRevisionCalls == 0)
        #expect(store.initialRevisionCalls == 0)
        #expect(store.editsCalls == 0)

        // 切换到第二天与切回第一天均不再重复扫描 recordedDates。
        await viewModel.load(date: day2, calendar: calendar)
        await viewModel.load(date: day1, calendar: calendar)
        #expect(store.recordedDatesCalls == 1)
        #expect(store.currentRevisionCalls == 0)
        #expect(store.initialRevisionCalls == 0)
        #expect(store.editsCalls == 0)
    }

    @Test("SwiftDataMealPhotoStore.photoPage 投影修订餐名、displayImageURL 与识别失败态且不预加载详情快照")
    @MainActor
    func swiftDataPhotoPageProjectsRevisedNameAndFailedStatus() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 12))!
        let png = Self.makePNGData(width: 900, height: 900)

        // 记录 1：存在修订版本（改名后的餐名应直接出现在列表投影中）
        let revisedID = UUID()
        let subject1 = PhotoSubject(image: png, mask: Data(), bounds: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
        var capture1 = PhotoCaptureResult(id: revisedID, originalData: png, workingImage: png, subject: subject1)
        capture1.selectedOriginalSticker = png
        try await store.save(capture1, on: day)
        let initialSnapshot = MealSnapshot(
            name: "原名烤鸡", source: .image,
            recognition: ObjectRecognition(name: "原名烤鸡", edible: true, language: "zh-CN"),
            ingredients: [], recipeServingsText: nil, recipeEstimatedPeople: nil,
            consumedAmountText: nil, consumedMultiplier: nil,
            sourceRecipeID: nil, sourceRecipeName: nil, sourceRecipeUpdatedAt: nil
        )
        try store.saveSnapshot(initialSnapshot, for: revisedID)
        let editRequest = try store.beginEdit(mealID: revisedID, text: "改名叫香草烤鸡胸")
        var editedSnapshot = try JSONDecoder().decode(MealNutritionSnapshot.self, from: editRequest.base.payload)
        editedSnapshot.name = "香草烤鸡胸"
        let editResult = MealEditResult(
            snapshot: editedSnapshot,
            changes: [MealEditChange(foodID: UUID(), ingredientID: nil, before: "原名烤鸡", after: "香草烤鸡胸", displayText: "修改餐名", status: "modify")],
            unresolved: [],
            summary: "已修改餐名"
        )
        let committed = try store.finishEdit(
            mealID: revisedID, editID: editRequest.editID, requestID: editRequest.requestID,
            baseSnapshotID: editRequest.base.id,
            response: try JSONEncoder().encode(editResult),
            snapshot: try JSONEncoder().encode(editedSnapshot),
            provider: "test", model: "test", promptVersion: "v1"
        )
        #expect(committed == true)

        // 记录 2：识别失败态
        let failedID = UUID()
        let subject2 = PhotoSubject(image: png, mask: Data(), bounds: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8))
        var capture2 = PhotoCaptureResult(id: failedID, originalData: png, workingImage: png, subject: subject2)
        capture2.selectedOriginalSticker = png
        try await store.save(capture2, on: day)
        try store.setRecognitionStatus("failed", for: failedID)

        let viewModel = MealArchiveViewModel(store: store)
        await viewModel.load(date: day, calendar: calendar)

        let revisedPhoto = try #require(viewModel.photos.first(where: { $0.id == revisedID }))
        #expect(revisedPhoto.name == "香草烤鸡胸")
        #expect(revisedPhoto.revisedName == "香草烤鸡胸")
        #expect(revisedPhoto.displayImageURL != nil)
        #expect(viewModel.analyses[revisedID]?.name == "香草烤鸡胸")
        // 列表加载阶段不应预加载详情专用数据。
        #expect(viewModel.nutritionSnapshots[revisedID] == nil)
        #expect(viewModel.editChats[revisedID] == nil)

        let failedPhoto = try #require(viewModel.photos.first(where: { $0.id == failedID }))
        #expect(failedPhoto.recognitionFailed == true)
        #expect(viewModel.analyses[failedID]?.failed == true)

        // 进入详情页按需调用 refreshMealRevision 后完整加载。
        viewModel.refreshMealRevision(id: revisedID)
        #expect(viewModel.nutritionSnapshots[revisedID]?.name == "香草烤鸡胸")
        #expect(viewModel.editChats[revisedID]?.count == 1)
    }

    // MARK: - 4. 按日 LRU 缓存、静默校准、120ms 防闪烁门限、写操作失效与快速切日竞态

    @Test("食记刷新取消后保留照片并清除加载状态")
    @MainActor
    func cancelledReloadPreservesPhotosWithoutLoadError() async {
        let calendar = Calendar(identifier: .gregorian)
        let date = Date()
        let store = MultiDayControllableStore(calendar: calendar, baseDate: date, daysCount: 1)
        let viewModel = MealArchiveViewModel(store: store)
        await viewModel.load(date: date, calendar: calendar)

        store.nextFetchError = CancellationError()
        _ = await viewModel.reloadSyncedMeals(date: date)

        #expect(viewModel.photos.map(\.id) == [store.photoID(offset: 0)])
        #expect(!viewModel.hasLoadError)
        #expect(!viewModel.isLoading)
        #expect(!viewModel.showsLoadingIndicator)
    }

    @Test("按日缓存命中零白屏秒切、超出上限按 LRU 淘汰、内存警告仅保留当前日")
    @MainActor
    func dailyLRUCacheInstantSwitchEvictionAndMemoryWarning() async {
        let calendar = Calendar(identifier: .gregorian)
        let baseDate = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12))!
        let store = MultiDayControllableStore(calendar: calendar, baseDate: baseDate, daysCount: 10)
        let viewModel = MealArchiveViewModel(store: store, dayCacheLimit: 7, loadingIndicatorDelay: .milliseconds(80))

        let day0 = store.date(offset: 0)
        let day1 = store.date(offset: 1)
        await viewModel.load(date: day0, calendar: calendar)
        await viewModel.load(date: day1, calendar: calendar)
        #expect(viewModel.cachedDayCount == 2)

        // 切回已缓存的 day0 时，挂起后台静默校验，验证切日瞬间即展示 day0 数据且不显示转圈。
        store.holdNextRequest = true
        let switchTask = Task { await viewModel.load(date: day0, calendar: calendar) }
        await store.waitUntilHeld()
        #expect(viewModel.photos.first?.id == store.photoID(offset: 0))
        #expect(viewModel.isLoading == false)
        #expect(viewModel.showsLoadingIndicator == false)
        store.resumeHeld()
        await switchTask.value

        // 连续访问 9 天（超过 7 天上限），缓存条目维持在 7。
        for offset in 2..<9 {
            await viewModel.load(date: store.date(offset: offset), calendar: calendar)
        }
        #expect(viewModel.cachedDayCount == 7)

        // 收到内存警告后仅保留当前选中日期缓存。
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        await Task.yield()
        #expect(viewModel.cachedDayCount == 1)
    }

    @Test("写操作失效缓存、120ms 加载门限防闪烁与快速连续切日竞态保护")
    @MainActor
    func dailyCacheMutationsLoadingThresholdAndFastSwitchRace() async throws {
        let calendar = Calendar(identifier: .gregorian)
        let baseDate = calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 12))!
        let store = MultiDayControllableStore(calendar: calendar, baseDate: baseDate, daysCount: 4)
        let viewModel = MealArchiveViewModel(store: store, dayCacheLimit: 7, loadingIndicatorDelay: .milliseconds(80))

        let day0 = store.date(offset: 0)
        let day1 = store.date(offset: 1)
        let day2 = store.date(offset: 2)
        let day3 = store.date(offset: 3)

        // 1. 极速本地加载（< 80ms）不应闪烁 showsLoadingIndicator。
        await viewModel.load(date: day0, calendar: calendar)
        #expect(viewModel.showsLoadingIndicator == false)
        #expect(viewModel.photos.count == 1)

        // 2. 删除食记后切日再切回，已删记录不复活且刷新 recordedDates。
        let initialRecordedCalls = store.recordedDatesCalls
        let deletedID = store.photoID(offset: 0)
        try viewModel.deleteAnalysis(deletedID)
        #expect(viewModel.photos.isEmpty)
        #expect(store.recordedDatesCalls == initialRecordedCalls + 1)
        await viewModel.load(date: day1, calendar: calendar)
        await viewModel.load(date: day0, calendar: calendar)
        #expect(viewModel.photos.isEmpty)

        // 3. 慢加载超过门限时显示 showsLoadingIndicator，结束后自动关闭。
        store.holdNextRequest = true
        let slowLoadTask = Task { await viewModel.load(date: day2, calendar: calendar) }
        await store.waitUntilHeld()
        #expect(viewModel.isLoading == true)
        #expect(viewModel.showsLoadingIndicator == false)
        try await Task.sleep(for: .milliseconds(110))
        #expect(viewModel.showsLoadingIndicator == true)
        store.resumeHeld()
        await slowLoadTask.value
        #expect(viewModel.isLoading == false)
        #expect(viewModel.showsLoadingIndicator == false)
        #expect(viewModel.photos.first?.id == store.photoID(offset: 2))

        // 4. 快速连续切日（慢日期 day3 -> 快日期 day1），后发先至不被过期结果覆盖。
        store.holdNextRequest = true
        let slowDay3 = Task { await viewModel.load(date: day3, calendar: calendar) }
        await store.waitUntilHeld()
        store.holdNextRequest = false
        await viewModel.load(date: day1, calendar: calendar)
        #expect(viewModel.photos.first?.id == store.photoID(offset: 1))
        store.resumeHeld()
        await slowDay3.value
        #expect(viewModel.photos.first?.id == store.photoID(offset: 1))
    }
}

// MARK: - 测试辅助桩

@MainActor
private final class CountingMealStore: MealPhotoStoring, MealRevisionStoring {
    let day1: Date
    let day2: Date
    let calendar: Calendar
    let day1Photos: [MealPhoto]
    let day2Photos: [MealPhoto]
    private(set) var recordedDatesCalls = 0
    private(set) var currentRevisionCalls = 0
    private(set) var initialRevisionCalls = 0
    private(set) var editsCalls = 0

    init(day1: Date, day2: Date, calendar: Calendar) {
        self.day1 = day1
        self.day2 = day2
        self.calendar = calendar
        self.day1Photos = (0..<22).map { index in
            MealPhoto(
                id: UUID(),
                savedAt: day1,
                image: UIImage(),
                name: index == 0 ? "修订后的番茄炒蛋" : "食记-\(index)",
                imageVersion: "v-\(index)",
                revisedName: index == 0 ? "修订后的番茄炒蛋" : nil,
                recognitionFailed: index == 1
            )
        }
        self.day2Photos = (0..<22).map { index in
            MealPhoto(id: UUID(), savedAt: day2, image: UIImage(), name: "次日-\(index)", imageVersion: "d2-\(index)")
        }
    }

    func save(_ photo: PhotoCaptureResult, on date: Date) async throws {}
    func delete(id: UUID) throws {}
    func recordedDates() throws -> [Date] {
        recordedDatesCalls += 1
        return [day1, day2]
    }
    func photos(on date: Date, calendar: Calendar) async throws -> [MealPhoto] {
        calendar.isDate(date, inSameDayAs: day1) ? day1Photos : day2Photos
    }
    func photoPage(on date: Date, calendar: Calendar, offset: Int, limit: Int) async throws -> MealPhotoPage {
        let source = calendar.isDate(date, inSameDayAs: day1) ? day1Photos : day2Photos
        let end = min(offset + limit, source.count)
        let slice = offset < end ? Array(source[offset..<end]) : []
        return MealPhotoPage(photos: slice, nextOffset: end < source.count ? end : nil)
    }

    func currentRevision(for mealID: UUID) throws -> MealStoredRevision? {
        currentRevisionCalls += 1
        return nil
    }
    func initialRevision(for mealID: UUID) throws -> MealStoredRevision? {
        initialRevisionCalls += 1
        return nil
    }
    func revision(for mealID: UUID, id: UUID) throws -> MealStoredRevision? { nil }
    func edits(for mealID: UUID) throws -> [MealStoredEdit] {
        editsCalls += 1
        return []
    }
    func resetMeal(mealID: UUID) throws -> Bool { false }
    func beginEdit(mealID: UUID, text: String) throws -> MealEditRequest { throw CocoaError(.fileWriteUnknown) }
    func retryEdit(mealID: UUID, editID: UUID) throws -> MealEditRequest { throw CocoaError(.fileWriteUnknown) }
    func finishEdit(mealID: UUID, editID: UUID, requestID: UUID, baseSnapshotID: UUID, response: Data, snapshot: Data?, provider: String?, model: String?, promptVersion: String?) throws -> Bool { false }
    func failEdit(mealID: UUID, editID: UUID, requestID: UUID, baseSnapshotID: UUID, errorCode: String) throws -> Bool { false }
    func saveInitialRevision(mealID: UUID, payload: Data, provider: String?, model: String?, promptVersion: String?) throws -> Bool { false }
}

@MainActor
private final class MultiDayControllableStore: MealPhotoStoring {
    let calendar: Calendar
    private let dates: [Date]
    private var photosByOffset: [Int: [MealPhoto]] = [:]
    private let idsByOffset: [Int: UUID]
    private(set) var recordedDatesCalls = 0
    var holdNextRequest = false
    var nextFetchError: (any Error)?
    private var heldContinuation: CheckedContinuation<Void, Never>?
    private var heldSignal: CheckedContinuation<Void, Never>?

    init(calendar: Calendar, baseDate: Date, daysCount: Int) {
        self.calendar = calendar
        var dates: [Date] = []
        var ids: [Int: UUID] = [:]
        for offset in 0..<daysCount {
            let date = calendar.date(byAdding: .day, value: offset, to: baseDate)!
            let id = UUID()
            dates.append(date)
            ids[offset] = id
            photosByOffset[offset] = [MealPhoto(id: id, savedAt: date, image: UIImage(), name: "Day\(offset)", imageVersion: "v\(offset)")]
        }
        self.dates = dates
        self.idsByOffset = ids
    }

    func date(offset: Int) -> Date { dates[offset] }
    func photoID(offset: Int) -> UUID { idsByOffset[offset]! }

    func waitUntilHeld() async {
        if heldContinuation != nil { return }
        await withCheckedContinuation { heldSignal = $0 }
    }

    func resumeHeld() {
        heldContinuation?.resume()
        heldContinuation = nil
    }

    func save(_ photo: PhotoCaptureResult, on date: Date) async throws {}
    func delete(id: UUID) throws {
        for key in photosByOffset.keys {
            photosByOffset[key]?.removeAll { $0.id == id }
        }
    }
    func recordedDates() throws -> [Date] {
        recordedDatesCalls += 1
        return dates
    }
    func photos(on date: Date, calendar: Calendar) async throws -> [MealPhoto] {
        if let nextFetchError {
            self.nextFetchError = nil
            throw nextFetchError
        }
        if holdNextRequest {
            holdNextRequest = false
            await withCheckedContinuation { continuation in
                heldContinuation = continuation
                heldSignal?.resume()
                heldSignal = nil
            }
        }
        guard let index = dates.firstIndex(where: { calendar.isDate($0, inSameDayAs: date) }) else { return [] }
        return photosByOffset[index] ?? []
    }
}
