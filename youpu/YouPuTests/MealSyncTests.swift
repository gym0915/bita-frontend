/**
 * [INPUT]: 依赖食记仓储、SwiftData 模型和本地图片文件。
 * [OUTPUT]: 验证食记共享图片的引用保护。
 * [POS]: 食记同步的文件清理测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UIKit
@testable import YouPu

struct MealSyncTests {
    @Test("删除食记时保留其他食记引用的图片")
    @MainActor
    func deletingMealPreservesSharedImage() throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let name = "shared.display"
        let url = store.imageDirectory.appending(path: name)
        try Data([1, 2, 3]).write(to: url)
        let first = MealRecord(mealDate: .now)
        let second = MealRecord(mealDate: .now)
        first.images.append(MealImageRecord(role: "display", fileName: name))
        second.images.append(MealImageRecord(role: "display", fileName: name))
        store.context.insert(first)
        store.context.insert(second)
        try store.context.save()

        try store.delete(id: first.id)
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
        try store.delete(id: second.id)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("食记角色在本机和服务端之间转换")
    func roleMapping() {
        #expect(ServerMealMapper.serverRole("platingForeground") == "plating_foreground")
        #expect(ServerMealMapper.localRole("plating_foreground") == "platingForeground")
        #expect(ServerMealMapper.localRole("foreground") == "foreground")
    }

    @Test("远端食记重绑前景并保留本机营养和编辑")
    @MainActor
    func applyRemoteMealPreservesLocalRecords() throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let id = UUID()
        let meal = MealRecord(id: id, mealDate: .now)
        let nutrition = MealNutritionAnalysisRecord(version: 1, previousSnapshotID: nil,
            payload: Data(), provider: nil, modelName: nil, promptVersion: nil)
        let edit = MealEditRecord(text: "调整", baseSnapshotID: nutrition.id, requestID: UUID())
        meal.nutritionAnalyses.append(nutrition); meal.currentSnapshotID = nutrition.id
        meal.edits.append(edit)
        store.context.insert(meal)
        try store.context.save()
        let asset = UUID()
        let placement = PlatePlacement(foodScale: 1.15, offsetX: 0.1, offsetY: -0.2, plateAngle: 0.3)
        let data = MealSyncServerDataDTO(mealDate: .now, sourceKind: "image", title: "晚餐",
            recognitionInputRole: "foreground", images: [MealSyncImage(role: "plating_foreground",
                assetId: asset, sha256: String(repeating: "a", count: 64), mimeType: "image/png",
                byteSize: 100, width: 30, height: 40)],
            plating: MealSyncPlating(disabled: false, vesselId: "plate", placement: placement,
                foregroundRole: "plating_foreground", foregroundAssetId: asset, recognition: nil),
            pendingStickerBounds: nil)
        try store.applySyncedMeal(entityId: id, revision: 2, data: data)
        let updated = try #require(try store.mealRecord(for: id))
        let image = try #require(updated.images.first)
        let plating = try #require(try store.platingRecord(for: id))
        #expect(image.role == "platingForeground")
        #expect(plating.foregroundID == image.id)
        #expect(plating.vesselID == "plate")
        #expect(plating.placement == placement)
        #expect(updated.currentSnapshotID == nutrition.id)
        #expect(updated.nutritionAnalyses.count == 1)
        #expect(updated.edits.count == 1)
    }


    @Test("食记请求不包含食谱盘面字段")
    func mealWirePayload() throws {
        let id = UUID(), asset = UUID()
        let payload = MealSyncPayloadDTO(mealDate: Date(timeIntervalSince1970: 0), sourceKind: "image",
            title: nil, recognitionInputRole: "foreground",
            images: [.init(role: "plating_foreground", assetId: asset)],
            plating: .init(disabled: false, vesselId: nil, placement: nil,
                foregroundRole: "plating_foreground", foregroundAssetId: asset, recognition: nil),
            pendingStickerBounds: nil)
        let mutation = SyncPushMutationDTO(clientMutationId: UUID(), entityType: .meal, entityId: id,
            operation: .upsert, baseRevision: 0, payload: nil, plateSeedId: nil, mealPayload: payload)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let object = try #require(try JSONSerialization.jsonObject(with: encoder.encode(mutation)) as? [String: Any])
        #expect(object["plateSeedId"] == nil)
        let data = try #require(object["payload"] as? [String: Any])
        let plating = try #require(data["plating"] as? [String: Any])
        #expect(plating["vesselId"] is NSNull)
        #expect(plating["placement"] is NSNull)
        #expect(plating["recognition"] is NSNull)
        #expect(plating["foregroundRole"] as? String == "plating_foreground")
    }

    @Test("未推送的食记删除可抵消待推变更")
    func unsentMealDeletionCancelsMutation() {
        let id = UUID()
        var queue = [PendingSyncMutation]()
        queue.enqueue(.init(entityType: .meal, entityId: id, operation: .upsert, baseRevision: 0), inFlightIDs: [])
        queue.enqueue(.init(entityType: .meal, entityId: id, operation: .delete, baseRevision: 0), inFlightIDs: [])
        #expect(queue.isEmpty)
    }


    @Test("食记冲突采用服务端版本或墓碑", arguments: [false, true])
    @MainActor
    func mealConflictUsesServer(tombstone: Bool) async throws {
        let id = UUID()
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let meal = MealRecord(id: id, mealDate: .now)
        meal.serverRevision = 1; meal.syncedTitle = "本机"
        store.context.insert(meal)
        try store.context.save()
        let data = MealSyncServerDataDTO(mealDate: .now, sourceKind: "image", title: "服务端",
            recognitionInputRole: nil, images: [], plating: nil, pendingStickerBounds: nil)
        let record = SyncServerMealRecord(revision: 2, syncSeq: 2, updatedAt: .now,
                                          deletedAt: tombstone ? .now : nil, data: tombstone ? nil : data)
        let queue = InMemoryAccountPendingSyncStore()
        let sync = SyncCoordinator(userId: "meal-test", api: MealConflictAPI(record: record),
            pendingStore: queue, cursorStore: InMemorySyncCursorStore(),
            repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository())
        sync.mealStore = store
        defer { sync.closeAccount() }
        let payload = try #require(try store.mealSyncPayload(for: id))
        try sync.recordMealUpsert(entityId: id, baseRevision: 1, payload: payload)
        #expect(await sync.syncManually() == .succeeded)
        #expect(try queue.records(for: "meal-test").isEmpty)
        if tombstone {
            #expect(try store.mealRecord(for: id) == nil)
        } else {
            #expect(try store.mealRecord(for: id)?.syncedTitle == "服务端")
            #expect(try store.mealRecord(for: id)?.serverRevision == 2)
        }
    }


    @Test("离线立即加入展示图，在线等待贴纸或超时", arguments: [false, true])
    @MainActor
    func stickerDelayQueuesCurrentDisplay(networkAvailable: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "sticker", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData())
        let meal = MealRecord(mealDate: .now)
        meal.pendingStickerBounds = try JSONEncoder().encode(CGRect(x: 0, y: 0, width: 1, height: 1))
        for role in ["original", "foreground", "display"] {
            let name = "\(role).png"
            try png.write(to: layout.mealImages.appending(path: name))
            meal.images.append(MealImageRecord(role: role, fileName: name))
        }
        store.context.insert(meal); try store.context.save()
        let queue = InMemoryAccountPendingSyncStore()
        let conflict = SyncServerMealRecord(revision: 1, syncSeq: 1, updatedAt: .now, deletedAt: .now, data: nil)
        let sync = SyncCoordinator(userId: "sticker", api: MealConflictAPI(record: conflict),
            pendingStore: queue, cursorStore: InMemorySyncCursorStore(),
            repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository(),
            isNetworkAvailable: { false })
        let upload = MediaUploadCoordinator(layout: layout, api: OfflineMealMediaAPI(),
            transfer: ObjectStorageTransferClient.shared, isNetworkAvailable: { networkAvailable })
        let bridge = MealSyncBridge(store: store, upload: upload, sync: sync)
        defer { bridge.close(); upload.close(); sync.closeAccount() }
        bridge.scheduleMealSync(meal.id)
        if networkAvailable {
            #expect(Set(upload.items.map(\.role)) == Set([.original, .foreground]))
            try await Task.sleep(for: .milliseconds(3200))
        }
        #expect(Set(upload.items.map(\.role)) == Set([.original, .foreground, .display]))
        #expect(try queue.records(for: "sticker").isEmpty)
        #expect(sync.hasAnyUnsyncedChanges)
    }


    @Test("贴纸完成后先上传最终展示图再入队食记")
    @MainActor
    func stickerCompletionQueuesOnlyReadyImages() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "ready", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData())
        let meal = MealRecord(mealDate: .now)
        meal.pendingStickerBounds = try JSONEncoder().encode(CGRect(x: 0, y: 0, width: 1, height: 1))
        for role in ["original", "foreground", "display"] {
            let name = "\(role).png"
            try png.write(to: layout.mealImages.appending(path: name))
            meal.images.append(MealImageRecord(role: role, fileName: name))
        }
        store.context.insert(meal); try store.context.save()
        let queue = InMemoryAccountPendingSyncStore()
        let network = MealNetworkFlag()
        let sync = SyncCoordinator(userId: "ready", api: MealAppliedAPI(),
            pendingStore: queue, cursorStore: InMemorySyncCursorStore(),
            repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository(),
            isNetworkAvailable: { network.isAvailable })
        let upload = MediaUploadCoordinator(layout: layout, api: ReusedMealMediaAPI(),
            transfer: ObjectStorageTransferClient.shared)
        let bridge = MealSyncBridge(store: store, upload: upload, sync: sync)
        defer { bridge.close(); upload.close(); sync.closeAccount() }
        bridge.scheduleMealSync(meal.id)
        for _ in 0..<250 where upload.entityUploadState(for: meal.id) != .completed {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(upload.entityUploadState(for: meal.id) == .completed)
        #expect(try queue.records(for: "ready").isEmpty)
        try await store.saveSticker(png, for: meal.id)
        for _ in 0..<250 where (try queue.records(for: "ready")).isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        let queued = try queue.records(for: "ready")
        #expect(queued.count == 1)
        #expect(queued.first?.mealPayload?.images.count == 3)
        #expect(try store.mealRecord(for: meal.id)?.images.first(where: { $0.role == "display" })?.mediaAssetID != nil)
        #expect(sync.hasAnyUnsyncedChanges)
        network.isAvailable = true
        #expect(await sync.syncManually() == .succeeded)
        #expect(!sync.hasAnyUnsyncedChanges)
        #expect(upload.items.isEmpty)
    }


    @Test("图片上传失败阻止食记推送，重试成功后入队")
    @MainActor
    func uploadFailureBlocksMealUntilRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "retry", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData())
        try png.write(to: layout.mealImages.appending(path: "display.png"))
        let meal = MealRecord(mealDate: .now)
        meal.images.append(MealImageRecord(role: "display", fileName: "display.png"))
        store.context.insert(meal); try store.context.save()
        let queue = InMemoryAccountPendingSyncStore()
        let conflict = SyncServerMealRecord(revision: 1, syncSeq: 1, updatedAt: .now, deletedAt: .now, data: nil)
        let sync = SyncCoordinator(userId: "retry", api: MealConflictAPI(record: conflict),
            pendingStore: queue, cursorStore: InMemorySyncCursorStore(),
            repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository(),
            isNetworkAvailable: { false })
        let api = ReusedMealMediaAPI(failFirst: true)
        let upload = MediaUploadCoordinator(layout: layout, api: api, transfer: ObjectStorageTransferClient.shared)
        let bridge = MealSyncBridge(store: store, upload: upload, sync: sync)
        defer { bridge.close(); upload.close(); sync.closeAccount() }
        bridge.scheduleMealSync(meal.id)
        for _ in 0..<250 {
            if case .failed = upload.entityUploadState(for: meal.id) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard case .failed = upload.entityUploadState(for: meal.id) else {
            Issue.record("上传应进入失败状态"); return
        }
        #expect(try queue.records(for: "retry").isEmpty)
        upload.retryFailed()
        for _ in 0..<250 where (try queue.records(for: "retry")).isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try queue.records(for: "retry").count == 1)
    }


    @Test("远端摆盘按需下载食物图并恢复选盘参数")
    @MainActor
    func downloadsEdibleAndRestoresPlacement() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "plating", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData())
        let id = UUID(), displayID = UUID(), edibleID = UUID()
        let displayFile = layout.mealImages.appending(path: "\(id.uuidString)-\(displayID.uuidString).png")
        try png.write(to: displayFile)
        let hash = try MediaFileDigest.sha256(of: displayFile)
        let vessel = try #require(PlateTemplate.options.first)
        let placement = PlatePlacement(foodScale: 1.15, offsetX: 0.1, offsetY: -0.2, plateAngle: 0.3)
        let recognition = MealSyncRecognition(name: "餐", edible: true, language: nil, isPlatable: true,
            subjectPoints: [], negativePoints: [], foregroundCoordinates: nil)
        let data = MealSyncServerDataDTO(mealDate: .now, sourceKind: "image", title: "餐", recognitionInputRole: nil,
            images: [MealSyncImage(role: "display", assetId: displayID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 2, height: 2),
                MealSyncImage(role: "edible", assetId: edibleID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 2, height: 2)],
            plating: MealSyncPlating(disabled: false, vesselId: vessel.id, placement: placement,
                foregroundRole: nil, foregroundAssetId: nil, recognition: recognition), pendingStickerBounds: nil)
        try store.applySyncedMeal(entityId: id, revision: 1, data: data)
        let download = MediaDownloadCoordinator(layout: layout,
            api: DownloadMealMediaAPI(data: png, hash: hash), transfer: DownloadMealTransfer(data: png))
        defer { download.close() }
        let viewModel = MealArchiveViewModel(store: store, mediaDownload: download)
        let result = try #require(try await viewModel.loadSavedPlating(id: id))
        #expect(result.2.template.id == vessel.id)
        #expect(result.2.placement == placement)
        #expect(result.0.editableFoodImage == png)
        #expect(try store.mealRecord(for: id)?.images.first(where: { $0.role == "edible" })?.localFileReady == true)
    }


    @Test("拉取墓碑删除待推食记并保留共享图片")
    @MainActor
    func pulledTombstoneOverridesPendingMeal() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let name = "shared.png", url = store.imageDirectory.appending(path: "shared.png")
        try Data([1, 2, 3]).write(to: url)
        let first = MealRecord(mealDate: .now), second = MealRecord(mealDate: .now)
        first.serverRevision = 1
        first.images.append(MealImageRecord(role: "display", fileName: name))
        second.images.append(MealImageRecord(role: "display", fileName: name))
        store.context.insert(first); store.context.insert(second); try store.context.save()
        let record = SyncServerMealRecord(revision: 2, syncSeq: 2, updatedAt: .now, deletedAt: .now, data: nil)
        let queue = InMemoryAccountPendingSyncStore()
        let sync = SyncCoordinator(userId: "tombstone", api: MealTombstoneAPI(id: first.id, record: record),
            pendingStore: queue, cursorStore: InMemorySyncCursorStore(),
            repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository())
        sync.mealStore = store
        defer { sync.closeAccount() }
        let payload = MealSyncPayloadDTO(mealDate: .now, sourceKind: "image", title: nil,
            recognitionInputRole: nil, images: [], plating: nil, pendingStickerBounds: nil)
        try sync.recordMealUpsert(entityId: first.id, baseRevision: 1, payload: payload)
        #expect(await sync.syncManually() == .succeeded)
        #expect(try store.mealRecord(for: first.id) == nil)
        #expect(try store.mealRecord(for: second.id) != nil)
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
        #expect(try queue.records(for: "tombstone").isEmpty)
    }


    @Test("摆盘前景按需下载后校验像素尺寸")
    @MainActor
    func downloadedForegroundMustMatchSavedCoordinates() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "foreground", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData())
        let id = UUID(), displayID = UUID(), foregroundID = UUID()
        let displayFile = layout.mealImages.appending(path: "\(id.uuidString)-\(displayID.uuidString).png")
        try png.write(to: displayFile)
        let hash = try MediaFileDigest.sha256(of: displayFile)
        let points = [MealSyncPoint(x: 0, y: 0), MealSyncPoint(x: 2, y: 0),
                      MealSyncPoint(x: 2, y: 2), MealSyncPoint(x: 0, y: 2)]
        let recognition = MealSyncRecognition(name: "餐", edible: true, language: nil, isPlatable: true,
            subjectPoints: [], negativePoints: [], foregroundCoordinates:
                .init(imageWidth: 3, imageHeight: 3, subjectPoints: points))
        let data = MealSyncServerDataDTO(mealDate: .now, sourceKind: "image", title: "餐", recognitionInputRole: nil,
            images: [MealSyncImage(role: "display", assetId: displayID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 2, height: 2),
                MealSyncImage(role: "plating_foreground", assetId: foregroundID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 2, height: 2)],
            plating: MealSyncPlating(disabled: false, vesselId: nil, placement: nil,
                foregroundRole: "plating_foreground", foregroundAssetId: foregroundID, recognition: recognition),
            pendingStickerBounds: nil)
        try store.applySyncedMeal(entityId: id, revision: 1, data: data)
        let download = MediaDownloadCoordinator(layout: layout,
            api: DownloadMealMediaAPI(data: png, hash: hash), transfer: DownloadMealTransfer(data: png))
        defer { download.close() }
        let viewModel = MealArchiveViewModel(store: store, mediaDownload: download)
        if let _ = try await viewModel.loadSavedPlating(id: id) {
            Issue.record("缺少食物图时不能直接恢复")
        }
        #expect(try store.mealRecord(for: id)?.images.first(where: { $0.role == "platingForeground" })?.localFileReady == true)
        do {
            _ = try await viewModel.preparePlating(id: id)
            Issue.record("尺寸不一致时不能进入摆盘")
        } catch let error as CocoaError {
            #expect(error.code == .fileReadCorruptFile)
        }
    }

    @Test("展示图与前景共享同一资产 ID 时仍精确重绑前景记录并加载远端摆盘入口")
    @MainActor
    func sharedAssetForegroundRebindingAndRemotePlatingLoad() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "shared-fg", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let id = UUID(), sharedAssetID = UUID()
        let hash = String(repeating: "a", count: 64)
        let recognition = MealSyncRecognition(name: "番茄蛋", edible: true, language: "zh-Hans", isPlatable: true,
            subjectPoints: [MealSyncPoint(x: 0.5, y: 0.5)], negativePoints: [], foregroundCoordinates: nil)
        let mealDate = Date(timeIntervalSince1970: 1_765_350_000)
        let data = MealSyncServerDataDTO(mealDate: mealDate, sourceKind: "image", title: "番茄蛋",
            recognitionInputRole: "foreground",
            images: [
                MealSyncImage(role: "display", assetId: sharedAssetID, sha256: hash, mimeType: "image/png",
                              byteSize: 128, width: 100, height: 100),
                MealSyncImage(role: "foreground", assetId: sharedAssetID, sha256: hash, mimeType: "image/png",
                              byteSize: 128, width: 100, height: 100)
            ],
            plating: MealSyncPlating(disabled: false, vesselId: "ceramic-round-white", placement: nil,
                foregroundRole: "foreground", foregroundAssetId: sharedAssetID, recognition: recognition),
            pendingStickerBounds: nil)
        try store.applySyncedMeal(entityId: id, revision: 1, data: data)
        let meal = try #require(try store.mealRecord(for: id))
        let foregroundImage = try #require(meal.images.first(where: { $0.role == "foreground" }))
        let plating = try #require(try store.platingRecord(for: id))
        #expect(plating.foregroundID == foregroundImage.id)
        #expect(meal.createdAt == mealDate)

        let viewModel = MealArchiveViewModel(store: store)
        await viewModel.load(date: mealDate)
        viewModel.startPlatingRecognition(id: id)
        #expect(viewModel.platingRecords[id]?.recognition?.isPlatable == true)
        #expect(viewModel.platingRecords[id]?.vesselID == "ceramic-round-white")
    }

    @Test("分页和详情按需下载远端展示图", arguments: [false, true])
    @MainActor
    func downloadsMissingDisplayImage(throughPagination: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "display", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let size = CGSize(width: 2, height: 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = try #require(UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }.pngData())
        let fixtureURL = root.appending(path: "fixture.png")
        try png.write(to: fixtureURL)
        let hash = try MediaFileDigest.sha256(of: fixtureURL)
        let date = Calendar.current.startOfDay(for: .now).addingTimeInterval(43_200)
        let id = UUID()
        let image = MealSyncImage(role: "display", assetId: UUID(), sha256: hash, mimeType: "image/png",
                                  byteSize: png.count, width: 2, height: 2)
        let remote = MealSyncServerDataDTO(mealDate: date, sourceKind: "image", title: "餐",
                                          recognitionInputRole: nil, images: [image],
                                          plating: nil, pendingStickerBounds: nil)
        try store.applySyncedMeal(entityId: id, revision: 1, data: remote)
        if throughPagination {
            for newer in 1...12 {
                let meal = MealSyncServerDataDTO(mealDate: date.addingTimeInterval(Double(newer)),
                                                sourceKind: "image", title: nil, recognitionInputRole: nil,
                                                images: [], plating: nil, pendingStickerBounds: nil)
                try store.applySyncedMeal(entityId: UUID(), revision: 1, data: meal)
            }
        }
        let download = MediaDownloadCoordinator(layout: layout,
            api: DownloadMealMediaAPI(data: png, hash: hash), transfer: DownloadMealTransfer(data: png))
        defer { download.close() }
        let viewModel = MealArchiveViewModel(store: store, mediaDownload: download)
        await viewModel.load(date: date)

        if throughPagination {
            #expect(!viewModel.photos.contains { $0.id == id })
            #expect(await viewModel.loadMore(after: viewModel.photos.last?.id))
        } else {
            let photo = try #require(viewModel.photos.first { $0.id == id })
            #expect(!photo.isDisplayLocalReady)
            #expect(await viewModel.downloadDisplayImage(for: photo))
        }
        let downloaded = try #require(viewModel.photos.first { $0.id == id })
        let url = try #require(downloaded.displayImageURL)
        #expect(downloaded.isDisplayLocalReady)
        #expect(try Data(contentsOf: url) == png)
    }

    @Test("后端请求编码器将食记 mealDate 编码为带时区 ISO-8601 字符串")
    func requestEncoderFormatsMealDateAsISO8601() throws {
        let date = Date(timeIntervalSince1970: 1_765_350_000.125)
        let payload = MealSyncPayloadDTO(
            mealDate: date, sourceKind: "image", title: "测试",
            recognitionInputRole: "foreground",
            images: [MealSyncImageBinding(role: "display", assetId: UUID())],
            plating: nil, pendingStickerBounds: nil
        )
        let dto = SyncPushMutationDTO(
            clientMutationId: UUID(), entityType: .meal, entityId: UUID(),
            operation: .upsert, baseRevision: 0, payload: nil, plateSeedId: nil, mealPayload: payload
        )
        let data = try BackendAPIClient.requestEncoder().encode(SyncPushRequest(mutations: [dto]))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let mutations = try #require(json["mutations"] as? [[String: Any]])
        let encodedPayload = try #require(mutations.first?["payload"] as? [String: Any])
        let mealDate = try #require(encodedPayload["mealDate"] as? String)
        #expect(mealDate.hasSuffix("Z"))
        #expect(mealDate.contains("T"))
    }

}


private actor MealConflictAPI: SyncAPIProviding {
    let record: SyncServerMealRecord
    init(record: SyncServerMealRecord) { self.record = record }
    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        .init(results: request.mutations.map { item in
            SyncPushResultItem(clientMutationId: item.clientMutationId, entityType: item.entityType,
                entityId: item.entityId, status: .mealConflict(serverRecord: record))
        })
    }
    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
        .init(changes: [], nextCursor: cursor, hasMore: false)
    }
}


private actor OfflineMealMediaAPI: MediaAPIProviding {
    func requestUpload(_ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant) async throws -> MediaUploadResponseDTO { throw BackendAPIError.networkUnavailable }
    func completeUpload(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaCompleteResponseDTO { throw BackendAPIError.networkUnavailable }
    func fetchDownloadURLs(assetIds: [UUID], deadline: ContinuousClock.Instant) async throws -> MediaDownloadURLsResponseDTO { throw BackendAPIError.networkUnavailable }
    func deleteMedia(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaDeleteResponseDTO { throw BackendAPIError.networkUnavailable }
}


private actor ReusedMealMediaAPI: MediaAPIProviding {
    private var failFirst: Bool
    init(failFirst: Bool = false) { self.failFirst = failFirst }
    func requestUpload(_ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant) async throws -> MediaUploadResponseDTO {
        if failFirst { failFirst = false; throw BackendAPIError.validationError(message: "test") }
        let asset = MediaAssetDTO(id: UUID(), sha256: request.sha256, mimeType: request.mimeType,
            byteSize: request.byteSize, width: request.width, height: request.height,
            purpose: request.purpose, status: .ready, verifiedAt: .now, createdAt: .now)
        return .init(status: .reused, asset: asset, upload: nil)
    }
    func completeUpload(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaCompleteResponseDTO { throw BackendAPIError.networkUnavailable }
    func fetchDownloadURLs(assetIds: [UUID], deadline: ContinuousClock.Instant) async throws -> MediaDownloadURLsResponseDTO { throw BackendAPIError.networkUnavailable }
    func deleteMedia(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaDeleteResponseDTO { throw BackendAPIError.networkUnavailable }
}


private actor DownloadMealMediaAPI: MediaAPIProviding {
    let data: Data
    let hash: String
    init(data: Data, hash: String) { self.data = data; self.hash = hash }
    func requestUpload(_ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant) async throws -> MediaUploadResponseDTO { throw BackendAPIError.networkUnavailable }
    func completeUpload(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaCompleteResponseDTO { throw BackendAPIError.networkUnavailable }
    func fetchDownloadURLs(assetIds: [UUID], deadline: ContinuousClock.Instant) async throws -> MediaDownloadURLsResponseDTO {
        .init(items: assetIds.map { .ok(assetId: $0, url: URL(string: "https://example.com/media")!,
            expiresAt: .now.addingTimeInterval(600), mimeType: .png, byteSize: data.count,
            width: 2, height: 2, sha256: hash) })
    }
    func deleteMedia(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaDeleteResponseDTO { throw BackendAPIError.networkUnavailable }
}

private actor DownloadMealTransfer: ObjectStorageTransferring {
    let data: Data
    init(data: Data) { self.data = data }
    func uploadFile(fileURL: URL, to presignedURL: URL, method: String, headers: [String: String], timeout: TimeInterval) async throws { throw BackendAPIError.networkUnavailable }
    func downloadFile(from presignedURL: URL, toTemporaryURL destinationURL: URL, timeout: TimeInterval) async throws {
        try data.write(to: destinationURL)
    }
}


private actor MealTombstoneAPI: SyncAPIProviding {
    let id: UUID
    let record: SyncServerMealRecord
    init(id: UUID, record: SyncServerMealRecord) { self.id = id; self.record = record }
    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        .init(results: request.mutations.map {
            SyncPushResultItem(clientMutationId: $0.clientMutationId, entityType: $0.entityType,
                entityId: $0.entityId, status: .rejected(reason: .invalidMediaReference))
        })
    }
    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
        .init(changes: [SyncPullChange(entityId: id, mealRecord: record)], nextCursor: 2, hasMore: false)
    }
}


@MainActor
private final class MealNetworkFlag {
    var isAvailable = false
}

private actor MealAppliedAPI: SyncAPIProviding {
    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        .init(results: request.mutations.map {
            SyncPushResultItem(clientMutationId: $0.clientMutationId, entityType: $0.entityType,
                entityId: $0.entityId, status: .applied(revision: 1, syncSeq: 1))
        })
    }
    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
        .init(changes: [], nextCursor: cursor, hasMore: false)
    }
}
