/**
 * [INPUT]: 使用食记仓储、媒体队列、同步协调器、贴纸渲染器和服务端接口替身。
 * [OUTPUT]: 验证原图上传角色、原图模切暖纸和任务提交。覆盖食记任务关闭分流与恢复。
 * [POS]: 覆盖拍照、食谱营养和食谱摆盘的账号任务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Bita

@MainActor
struct ServerMealAnalysisJobTests {
    @Test func closePreservesAcceptedJobsAndFailsUnacceptedSubmission() throws {
        let fixture = try Fixture(online: false)
        defer { fixture.close() }
        var submitting = ActiveMealJobRecord(jobType: .mealImageAnalysis, targetType: .meal, targetID: UUID())
        submitting.status = .submitting
        var accepted = ActiveMealJobRecord(jobType: .mealImageAnalysis, targetType: .meal, targetID: UUID())
        accepted.status = .processing
        accepted.serverJobId = UUID()
        try fixture.jobs.saveAll([submitting, accepted])
        fixture.coordinator.close()
        let records = try fixture.jobs.loadAll()
        #expect(records.first { $0.localID == submitting.localID }?.status == .failed)
        #expect(records.first { $0.localID == submitting.localID }?.errorCode == "sessionInvalidated")
        #expect(records.first { $0.localID == accepted.localID } == accepted)
    }

    @Test("离线落失败，恢复网络保持静默，手动重试先上传和推送再并行提交")
    func offlineRequiresExplicitRetry() async throws {
        let fixture = try Fixture(online: false)
        defer { fixture.close() }
        let id = try await fixture.capture()
        fixture.coordinator.startMeal(id)
        #expect(try fixture.store.recognitionStatus(for: id) == "failed")
        fixture.online = true
        fixture.coordinator.networkChanged()
        fixture.upload.handleNetworkRestored()
        fixture.bridge.retryPending()
        try await fixture.sync.syncNow()
        #expect(await fixture.backend.events.filter { $0 != "pull" }.isEmpty)

        let viewModel = MealArchiveViewModel(store: fixture.store, mealJobs: fixture.coordinator)
        await viewModel.retryAnalysis(id: id)
        try await eventually {
            try fixture.store.record(for: id)?.edible == false &&
            fixture.jobs.loadAll().isEmpty
        }
        let events = await fixture.backend.events
        let push = try #require(events.firstIndex(of: "push"))
        let uploads = events.indices.filter { events[$0] == "upload" }
        #expect(uploads.count == 2 && uploads.allSatisfy { $0 < push })
        #expect(try #require(events.firstIndex(of: "image")) > push)
        #expect(try #require(events.firstIndex(of: "plating:meal")) > push)

        #expect(try fixture.store.record(for: id)?.images.count == 3)
    }

    @Test("原图可在主体提取前确认")
    func originalReviewSkipsExtraction() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let extractor = CountingExtractor()
        let model = PhotoCaptureViewModel(selectionLimit: 1, service: FixturePhotoCaptureService(), extractor: extractor)
        let data = try fixture.png()
        await model.selectPhoto { data }
        #expect(model.reviewPhase == .extracting)
        model.setOriginalReview(true)
        model.previewPresented()
        let photo = try #require(model.confirm(useOriginal: true))
        #expect(photo.usesOriginalDisplay)
        #expect(photo.subject == nil)
        #expect(await extractor.calls == 0)
        await model.close()
    }

    @Test("食记原图只上传 JPEG 并提交原图营养分析")
    func originalMealSubmitsOnlyNutrition() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let id = try await fixture.capture(usesOriginal: true)
        #expect(try fixture.store.record(for: id)?.images.map(\.role) == ["original"])
        fixture.coordinator.startMeal(id)
        try await eventually {
            try fixture.store.recognitionStatus(for: id) == "succeeded" && fixture.jobs.loadAll().isEmpty
        }

        let pushed = try #require(await fixture.backend.pushes.first?.mealPayload)
        let binding = try #require(pushed.images.first)
        #expect(pushed.images.map(\.role) == ["original"])
        #expect(pushed.recognitionInputRole == "original")
        #expect(pushed.plating == nil)
        #expect(await fixture.backend.imageRequests.map(\.imageAssetId) == [binding.assetId])
        #expect(await fixture.backend.mediaRequest(for: binding.assetId)?.mimeType == .jpeg)
        let events = await fixture.backend.events
        #expect(events.filter { $0 == "upload" }.count == 1)
        #expect(!events.contains("plating:meal"))
        let photo = try #require(try await fixture.store.photos(on: .now, calendar: .current).first)
        #expect(photo.showsOriginalSticker)
    }

    @Test("食记换成原图后移除旧前景并跳过摆盘任务")
    func replacingMealWithOriginalRemovesPlating() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let id = try await fixture.capture()
        let viewModel = MealArchiveViewModel(store: fixture.store, mealJobs: fixture.coordinator)
        let data = try fixture.png()
        let photo = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: data,
            selectedOriginalSticker: data, subject: nil)
        try await viewModel.replaceDisplayPhoto(id: id, result: photo)
        #expect(try fixture.store.record(for: id)?.images.map(\.role) == ["original"])
        #expect(try fixture.store.platingRecord(for: id) == nil)
        #expect(try fixture.jobs.loadAll().isEmpty)
        #expect(await fixture.backend.events.contains("plating:meal") == false)
    }

    @Test("食谱原图只同步 JPEG 且不提交摆盘识别", arguments: [true, false])
    func originalRecipeSyncsOnlyOriginal(usesServerAnalysis: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        fixture.sync.recipeBridge = RecipeSyncBridge(layout: fixture.layout, upload: fixture.upload,
            index: AccountMediaCacheIndex(layout: fixture.layout), cleanup: { _ in })
        let recipe = try RecipeSyncTests.recipe()
        try fixture.recipes.save(recipe)
        let recognizer = CountingRecognizer()
        let store = LocalRecipeImageStore(directory: fixture.layout.recipeImages)
        let model = RecipeDetailViewModel(recipeID: recipe.id, repository: fixture.recipes,
            cookingListRepository: InMemoryCookingListRepository(), imageStore: store,
            objectRecognizer: recognizer, recipeSync: fixture.sync, mealJobs: usesServerAnalysis ? fixture.coordinator : nil)
        let data = try fixture.png()
        let result = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: data,
            selectedOriginalSticker: data,
            subject: PhotoSubject(image: data, mask: Data(), bounds: CGRect(x: 0, y: 0, width: 1, height: 1)))
        try await model.savePhoto(result)
        let saved = try #require(try fixture.recipes.recipe(id: recipe.id))
        let path = try #require(saved.originalImagePath)
        #expect(saved.imagePaths == Set([path]))
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.layout.recipeImages.path) == [path])
        #expect(!saved.canEditPlating)
        #expect(RecipeArtworkView(recipe: saved, variant: .card).showsOriginalSticker)

        try await fixture.sync.syncNow()
        try await eventually {
            fixture.upload.items.contains { $0.ownerEntityId == recipe.id && $0.state == .ready }
        }
        try await fixture.sync.syncNow()
        let pushed = try #require(await fixture.backend.pushes.first { $0.entityType == .recipe })
        let binding = try #require(pushed.images.first)
        #expect(pushed.images.map(\.role) == ["original"])
        #expect(pushed.plating == nil)
        #expect(await fixture.backend.mediaRequest(for: binding.assetId)?.mimeType == .jpeg)
        #expect(await fixture.backend.events.filter { $0 == "upload" || $0 == "plating:recipe" } == ["upload"])
        #expect(try fixture.jobs.loadAll().isEmpty)
        #expect(await recognizer.calls == 0)
    }

    @Test("圆角原图沿轮廓生成暖纸边")
    func originalStickerRendersWarmPaperBorder() throws {
        let size = CGSize(width: 100, height: 100)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.blue.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
        }
        let renderer = ImageRenderer(content: StickerView.photo(photo).frame(width: 100, height: 100))
        let foreground = try #require(renderer.cgImage)
        let image = try StickerImageRenderer.render(foreground)
        func pixel(in image: CGImage, x: CGFloat, y: CGFloat) throws -> [UInt8] {
            let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            var bytes = [UInt8](repeating: 0, count: 4)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try #require(CGContext(data: buffer.baseAddress, width: 1, height: 1,
                    bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return bytes
        }
        let pad = Int((size.width * StickerStyle.paddingFraction).rounded())
        #expect(try pixel(in: foreground, x: CGFloat(pad + 1), y: CGFloat(pad + 1))[3] == 0)
        let paper = try pixel(in: image, x: CGFloat(max(1, pad - 2)), y: 50)
        #expect(paper[0] >= 250 && paper[1] >= 250 && paper[2] >= 250 && paper[3] == 255)
        #expect(try pixel(in: image, x: 50, y: 50) == [0, 0, 255, 255])
    }

    @Test("上传失败终止本轮，重连不会后台补传")
    func uploadFailureIsManual() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        await fixture.backend.setUploadFailure(true)
        let id = try await fixture.capture()
        fixture.coordinator.startMeal(id)
        try await eventually { try fixture.store.recognitionStatus(for: id) == "failed" }
        let count = await fixture.backend.events.filter { $0 == "upload" }.count
        #expect(count > 0)
        await fixture.backend.setUploadFailure(false)
        fixture.upload.handleNetworkRestored()
        fixture.bridge.retryPending()
        try await fixture.sync.syncNow()
        #expect(await fixture.backend.events.filter { $0 == "upload" }.count == count)
        #expect(await fixture.backend.events.contains("image") == false)
        fixture.coordinator.startMeal(id, retry: true)
        try await eventually { try fixture.store.record(for: id)?.edible == false }
    }

    @Test("推送或提交失败后只接受手动重试", arguments: [true, false])
    func requestFailureIsManual(pushFails: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        await fixture.backend.setRequestFailure(push: pushFails, submit: !pushFails)
        let id = try await fixture.capture()
        fixture.coordinator.startMeal(id)
        try await eventually { try fixture.store.recognitionStatus(for: id) == "failed" }

        await fixture.backend.setRequestFailure(push: false, submit: false)
        let requestsBeforeReconnect = await fixture.backend.events.filter { ["push", "upload", "image"].contains($0) }
        fixture.coordinator.networkChanged()
        fixture.upload.handleNetworkRestored()
        fixture.bridge.retryPending()
        try await fixture.sync.syncNow()
        #expect(await fixture.backend.events.filter { ["push", "upload", "image"].contains($0) } == requestsBeforeReconnect)

        fixture.coordinator.startMeal(id, retry: true)
        try await eventually { try fixture.store.recognitionStatus(for: id) == "succeeded" }
        #expect(try fixture.store.record(for: id)?.images.count == 3)
    }

    @Test("重开应用从任务文件恢复轮询并落库")
    func reopenedCoordinatorCompletesAcceptedJob() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        await fixture.backend.setOutcome(.processing)
        let id = try await fixture.capture()
        fixture.coordinator.startMeal(id)
        try await eventually {
            let records = try fixture.jobs.loadAll()
            return records.contains { $0.jobType == .mealImageAnalysis && $0.serverJobId != nil } &&
                records.allSatisfy { $0.serverJobId != nil }
        }
        let accepted = try #require(try fixture.jobs.loadAll().first { $0.jobType == .mealImageAnalysis })
        fixture.coordinator.close()
        try await fixture.backend.completeAcceptedImage(mealID: id, serverID: #require(accepted.serverJobId))
        fixture.coordinator = fixture.makeCoordinator()
        fixture.coordinator.restoreOnLaunch()

        try await eventually {
            try fixture.store.recognitionStatus(for: id) == "succeeded" &&
            fixture.jobs.loadAll().isEmpty
        }
        #expect(await fixture.backend.imageRequests.count == 1)
        #expect(try fixture.store.record(for: id)?.edible == false)
    }

    @Test("模型失败保留原图，重试换请求 ID 并引用失败任务", arguments: ["AI_OUTPUT_INVALID", "AI_TIMEOUT"])
    func retryReferencesFailedJob(serverCode: String) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        await fixture.backend.setOutcome(.modelFailure(serverCode))
        let id = try await fixture.capture()
        fixture.coordinator.startMeal(id)
        try await eventually { try fixture.store.recognitionStatus(for: id) == "failed" }
        let first = try #require(try fixture.jobs.loadAll().first { $0.jobType == .mealImageAnalysis })
        let imageNames = try #require(try fixture.store.record(for: id)?.images.map(\.fileName))
        #expect(first.errorCode == serverCode)
        await fixture.backend.setOutcome(.success)
        fixture.coordinator.startMeal(id, retry: true)
        try await eventually { try fixture.store.record(for: id)?.edible == false }
        let requests = await fixture.backend.imageRequests
        let last = try #require(requests.last)
        #expect(requests.count == 2)
        #expect(last.clientRequestId != first.clientRequestId)
        #expect(last.retryOfJobId == first.serverJobId)
        #expect(try fixture.store.record(for: id)?.images.map(\.fileName).sorted() == imageNames.sorted())
    }

    @Test("食谱转食记提交冻结输入，食谱本身的前景任务回写像素坐标")
    func recipeNutritionAndPlating() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let snapshot = MealSnapshot(name: "米饭", source: .recipe, ingredients: [])
        let id = try await fixture.store.createRecipe(snapshot: snapshot, images: [:], on: .now)
        fixture.coordinator.startMeal(id)
        try await eventually { try fixture.store.currentRevision(for: id) != nil }
        #expect(await fixture.backend.recipeRequests.first?.mealSnapshot.foods.first?.name == "米饭")

        var recipe = Recipe.fixtureLibrary[0]
        recipe.serverRevision = 1
        let images = LocalRecipeImageStore(directory: fixture.root)
        let png = try fixture.png()
        let photo = PhotoCaptureResult(id: UUID(), originalData: png, workingImage: png,
            subject: PhotoSubject(image: png, mask: Data(), bounds: CGRect(x: 0, y: 0, width: 1, height: 1)))
        let paths = try await images.savePhoto(photo)
        let path = try #require(paths.foreground)
        recipe.foregroundImagePath = path
        try fixture.recipes.save(recipe)
        fixture.coordinator.startRecipePlating(id: recipe.id, foregroundFileName: path, language: "zh-CN")
        try await eventually { try fixture.recipes.recipe(id: recipe.id)?.platableAnalysis != nil }
        let analysis = try #require(try fixture.recipes.recipe(id: recipe.id)?.platableAnalysis)
        #expect(analysis.subjectPoints == [[1, 2], [7, 2], [7, 6], [1, 6]])
        #expect(await fixture.backend.events.contains("plating:recipe"))
    }

    @Test("冷启动只恢复已受理的服务端任务")
    func recoversOnlyAcceptedJobs() async throws {
        let fixture = try Fixture(online: false)
        defer { fixture.close() }
        let accepted = try await fixture.capture()
        let orphan = try await fixture.capture()
        let preparing = try await fixture.capture()
        for id in [accepted, orphan, preparing] {
            try fixture.store.setServerAnalysisState("analyzing", blocksSync: true, for: id)
        }
        let serverID = UUID()
        try fixture.jobs.saveAll([
            .init(jobType: .mealImageAnalysis, targetType: .meal, targetID: accepted,
                  serverJobId: serverID, status: .processing),
            .init(jobType: .mealImageAnalysis, targetType: .meal, targetID: preparing)
        ])
        fixture.coordinator.restoreOnLaunch()
        #expect(try fixture.store.recognitionStatus(for: accepted) == "analyzing")
        #expect(try fixture.store.recognitionStatus(for: orphan) == "failed")
        #expect(try fixture.store.recognitionStatus(for: preparing) == "failed")
        #expect(await fixture.backend.events.isEmpty)
        await fixture.backend.setOutcome(.revoked)
        fixture.online = true
        fixture.coordinator.networkChanged()
        try await eventually { fixture.revocations == 1 }
        #expect(await fixture.backend.polled == [serverID])
        #expect(await fixture.backend.imageRequests.isEmpty)
        #expect(try fixture.jobs.loadAll().first { $0.targetID == accepted }?.serverJobId == serverID)
    }

    @Test("已有分析返回冲突时拉取结果，不显示失败")
    func alreadyAnalyzedPullsExistingResult() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        await fixture.backend.setOutcome(.alreadyAnalyzed)
        let id = try await fixture.capture()
        fixture.coordinator.startMeal(id)
        try await eventually { try fixture.store.recognitionStatus(for: id) == "succeeded" }
        #expect(try fixture.store.record(for: id)?.edible == false)
    }

    private func eventually(_ condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while try !condition() {
            if ContinuousClock.now >= deadline { throw BackendAPIError.timeout }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @MainActor
    private final class Fixture {
        let root: URL
        let store: SwiftDataMealPhotoStore
        let recipes = InMemoryRecipeRepository()
        let backend = Backend()
        let jobs: FileActiveMealJobStore
        var online: Bool
        var revocations = 0

        lazy var upload = MediaUploadCoordinator(layout: layout, api: backend,
            transfer: ObjectStorageTransferClient.shared, isNetworkAvailable: { [weak self] in self?.online == true })
        lazy var sync = SyncCoordinator(userId: "test", api: backend,
            pendingStore: InMemoryAccountPendingSyncStore(), cursorStore: InMemorySyncCursorStore(),
            repository: recipes, cookingList: InMemoryCookingListRepository(),
            isNetworkAvailable: { [weak self] in self?.online == true })
        lazy var bridge = MealSyncBridge(store: store, upload: upload, sync: sync)
        let layout: AccountStorageLayout
        lazy var coordinator = makeCoordinator()

        func makeCoordinator() -> MealAnalysisJobCoordinator {
            MealAnalysisJobCoordinator(api: backend, jobs: jobs, store: store,
            recipes: recipes, prepareMeal: { [unowned self] in try await self.bridge.prepareForAnalysis($0) },
            prepareRecipe: { [unowned self] id, path in
                try await self.bridge.prepareRecipeForeground(id, path: path, recipes: self.recipes,
                    images: LocalRecipeImageStore(directory: self.root))
            }, pull: { [unowned self] in try await self.sync.syncNow() },
            online: { [weak self] in self?.online == true },
            onSessionInvalidated: { [weak self] in self?.revocations += 1 },
            sleep: { _ in try await Task.sleep(for: .milliseconds(20)) })
        }

        init(online: Bool = true) throws {
            self.online = online
            root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            layout = AccountStorageLayout(userId: "test", applicationSupport: root)
            store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
            jobs = FileActiveMealJobStore(fileURL: layout.activeMealJobs)
            _ = bridge
        }

        func png() throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return try #require(UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format)
                .image { context in
                    UIColor.green.setFill()
                    context.fill(CGRect(x: 1, y: 2, width: 6, height: 4))
                }.pngData())
        }

        func capture(usesOriginal: Bool = false) async throws -> UUID {
            let data = try png()
            let result = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: data,
                useOriginalForRecognition: usesOriginal, subject: PhotoSubject(image: data, mask: Data(), bounds: CGRect(x: 0, y: 0, width: 1, height: 1)))
            try await store.save(result, on: .now)
            return result.id
        }

        func close() {
            coordinator.close()
            bridge.close()
            sync.closeAccount()
            upload.close()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private actor CountingExtractor: FoodSubjectExtracting {
        private let vision = VisionStickerExtractor()
        private(set) var calls = 0

        func prepare(_ originalData: Data) async throws -> PreparedPhoto {
            try await vision.prepare(originalData)
        }

        func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction {
            calls += 1
            throw FoodSubjectExtractionError.noVisionForeground
        }

        func discard() async { await vision.discard() }
    }

    private actor CountingRecognizer: ObjectRecognizing {
        private(set) var calls = 0

        func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
            calls += 1
            throw BackendAPIError.invalidResponse
        }

        func streamMealAnalysis(in image: Data) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error> {
            throw BackendAPIError.invalidResponse
        }
    }

    private actor Backend: MealJobAPIProviding, SyncAPIProviding, MediaAPIProviding {
        enum Outcome: Equatable {
            case success, processing, modelFailure(String), alreadyAnalyzed, revoked
        }
        private var outcome: Outcome = .success
        private var uploadFailure = false
        private var pushFailure = false
        private var submitFailure = false
        private var assets: [UUID: MediaUploadRequestDTO] = [:]
        private var meals: [UUID: MealSyncServerDataDTO] = [:]
        private var changes: [UUID: SyncPullChange] = [:]
        private var jobDetails: [UUID: BackendJobDetailResponse] = [:]
        private var cursor: Int64 = 0
        private(set) var events: [String] = []
        private(set) var pushes: [SyncPushMutationDTO] = []

        func mediaRequest(for id: UUID) -> MediaUploadRequestDTO? { assets[id] }
        private(set) var polled: [UUID] = []
        private(set) var imageRequests: [CreateMealImageAnalysisJobRequest] = []
        private(set) var recipeRequests: [CreateRecipeNutritionJobRequest] = []

        func setOutcome(_ value: Outcome) { outcome = value }
        func setUploadFailure(_ value: Bool) { uploadFailure = value }
        func setRequestFailure(push: Bool, submit: Bool) {
            pushFailure = push
            submitFailure = submit
        }

        func completeAcceptedImage(mealID: UUID, serverID: UUID) throws {
            let request = try #require(imageRequests.last)
            var meal = try #require(meals[mealID])
            meal.edible = false

            meal.imageRecognitionStatus = "succeeded"
            publish(meal, id: mealID)
            _ = finish(.mealImageAnalysis, client: request.clientRequestId, result: .mealImageAnalysis(
                .init(mealId: mealID, snapshotId: nil, edible: false, title: nil)), id: serverID)
        }

        func requestUpload(_ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant) async throws -> MediaUploadResponseDTO {
            events.append("upload")
            if uploadFailure { throw BackendAPIError.timeout }
            let id = UUID()
            assets[id] = request
            return .init(status: .reused, asset: .init(id: id, sha256: request.sha256, mimeType: request.mimeType,
                byteSize: request.byteSize, width: request.width, height: request.height, purpose: request.purpose,
                status: .ready, verifiedAt: .now, createdAt: .now), upload: nil)
        }

        func completeUpload(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaCompleteResponseDTO {
            throw BackendAPIError.invalidResponse
        }
        func fetchDownloadURLs(assetIds: [UUID], deadline: ContinuousClock.Instant) async throws -> MediaDownloadURLsResponseDTO {
            throw BackendAPIError.invalidResponse
        }
        func deleteMedia(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaDeleteResponseDTO {
            throw BackendAPIError.invalidResponse
        }

        func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
            events.append("push")
            if pushFailure { throw BackendAPIError.timeout }
            pushes.append(contentsOf: request.mutations)
            var results: [SyncPushResultItem] = []
            for mutation in request.mutations {
                if mutation.entityType == .recipe {
                    results.append(.init(clientMutationId: mutation.clientMutationId, entityType: .recipe,
                        entityId: mutation.entityId, status: .applied(revision: mutation.baseRevision + 1, syncSeq: cursor)))
                    continue
                }
                let payload = try #require(mutation.mealPayload)
                let images = try payload.images.map { binding in
                    let request = try #require(assets[binding.assetId])
                    return MealSyncImage(role: binding.role, assetId: binding.assetId, sha256: request.sha256,
                        mimeType: request.mimeType.rawValue, byteSize: request.byteSize, width: request.width, height: request.height)
                }
                if meals[mutation.entityId] == nil {
                    let meal = MealSyncServerDataDTO(mealDate: payload.mealDate, mealLocalDate: payload.mealLocalDate,
                        mealTimezone: payload.mealTimezone, photoTakenAt: payload.photoTakenAt, sourceKind: payload.sourceKind,
                        title: payload.title, recognitionInputRole: payload.recognitionInputRole, images: images,
                        plating: payload.plating, pendingStickerBounds: payload.pendingStickerBounds, edible: nil, imageRecognitionStatus: "pending", currentSnapshotId: nil,
                        nutritionAnalyses: [], edits: [])
                    publish(meal, id: mutation.entityId)
                }
                results.append(.init(clientMutationId: mutation.clientMutationId, entityType: .meal,
                    entityId: mutation.entityId, status: .applied(revision: Int(cursor), syncSeq: cursor)))
            }
            return .init(results: results)
        }

        func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
            events.append("pull")
            return .init(changes: changes.values.filter { ($0.mealRecord?.syncSeq ?? 0) > cursor },
                nextCursor: self.cursor, hasMore: false)
        }

        private func publish(_ meal: MealSyncServerDataDTO, id: UUID) {
            cursor += 1
            meals[id] = meal
            changes[id] = .init(entityId: id, mealRecord: .init(revision: Int(cursor), syncSeq: cursor,
                updatedAt: .now, deletedAt: nil, data: meal))
        }

        func submitMealImageAnalysis(_ request: CreateMealImageAnalysisJobRequest,
                                     deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
            events.append("image")
            imageRequests.append(request)
            if submitFailure { throw BackendAPIError.timeout }
            var meal = try #require(meals[request.mealId])
            _ = try #require(meal.images.first { $0.assetId == request.imageAssetId })
            if outcome == .processing {
                return finish(.mealImageAnalysis, client: request.clientRequestId, result: nil, status: .processing)
            }
            if case .modelFailure(let code) = outcome {
                return finish(.mealImageAnalysis, client: request.clientRequestId, result: nil, error: code)
            }
            meal.edible = false

            meal.imageRecognitionStatus = "succeeded"
            publish(meal, id: request.mealId)
            if outcome == .alreadyAnalyzed { throw BackendAPIError.mealAlreadyAnalyzed }
            return finish(.mealImageAnalysis, client: request.clientRequestId, result: .mealImageAnalysis(
                .init(mealId: request.mealId, snapshotId: nil, edible: false, title: nil)))
        }

        func submitManualEdit(mealID: UUID, request: MealManualEditRequest,
                              deadline: ContinuousClock.Instant) async throws -> MealManualEditResponse {
            throw BackendAPIError.invalidResponse
        }

        func submitMealEdit(_ request: CreateMealEditJobRequest,
                            deadline: ContinuousClock.Instant) async throws -> MealEditSubmissionResponse {
            throw BackendAPIError.invalidResponse
        }

        func submitRecipeNutrition(_ request: CreateRecipeNutritionJobRequest,
                                   deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
            events.append("nutrition")
            recipeRequests.append(request)
            var meal = try #require(meals[request.mealId])
            let id = UUID()
            let snapshot = MealNutritionSnapshot(name: "米饭", foods: [])
            meal.nutritionAnalyses = [.init(id: id, version: 1, previousSnapshotId: nil, formatVersion: MealNutritionSnapshot.formatVersion,
                snapshot: snapshot, totals: .init(energyKcal: 0, proteinG: 0, fatG: 0, carbsG: 0, fiberG: 0), provider: nil, modelName: nil, promptVersion: nil, createdAt: .now)]
            meal.currentSnapshotId = id
            meal.edible = true
            meal.imageRecognitionStatus = "succeeded"
            publish(meal, id: request.mealId)
            return finish(.recipeNutrition, client: request.clientRequestId, result: .recipeNutrition(
                .init(mealId: request.mealId, snapshotId: id, title: "米饭")))
        }

        func submitPlatingRecognition(_ request: CreatePlatingRecognitionJobRequest,
                                      deadline: ContinuousClock.Instant) async throws -> BackendJobSummary {
            events.append("plating:\(request.targetType.rawValue)")
            _ = try #require(assets[request.imageAssetId])
            let recognition = MealSyncRecognition(name: "米饭", edible: true, language: "zh-CN", isPlatable: true,
                subjectPoints: [.init(x: 0.125, y: 0.25), .init(x: 0.875, y: 0.75)], negativePoints: [],
                foregroundCoordinates: .init(imageWidth: 8, imageHeight: 8,
                    subjectPoints: [.init(x: 1, y: 2), .init(x: 7, y: 6)]))
            if request.targetType == .meal {
                var meal = try #require(meals[request.targetId])
                meal.plating = .init(disabled: false, vesselId: nil, placement: nil, foregroundRole: request.foregroundRole,
                    foregroundAssetId: request.imageAssetId, recognition: recognition)
                publish(meal, id: request.targetId)
            }
            return finish(.platingRecognition, client: request.clientRequestId, result: .platingRecognition(.init(
                targetType: request.targetType, targetId: request.targetId, imageAssetId: request.imageAssetId, recognition: recognition)))
        }

        func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse {
            polled.append(id)
            if outcome == .revoked { throw BackendAPIError.sessionRevoked }
            return try #require(jobDetails[id])
        }

        func listJobs(query: ListJobsQuery, deadline: ContinuousClock.Instant) async throws -> [BackendJobSummary] { [] }

        private func finish(_ type: MealJobType, client: UUID, result: BackendJobResult?, error: String? = nil,
                            id: UUID = UUID(), status: BackendJobStatus = .succeeded) -> BackendJobSummary {
            let summary = BackendJobSummary(id: id, type: type.rawValue, status: error == nil ? status : .failed,
                clientRequestId: client, retryOfJobId: nil, resultRecipeId: nil, errorCode: error, errorMessage: nil,
                attemptCount: 1, maxAttempts: 2, startedAt: .now, completedAt: .now, createdAt: .now, updatedAt: .now)
            jobDetails[id] = .init(job: summary, recipe: nil, result: result)
            return summary
        }
    }
}
