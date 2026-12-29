/**
 * [INPUT]: 依赖摆盘映射、食记仓储、同步契约、媒体传输与分割替身。
 * [OUTPUT]: 验证食谱保存食记、食记同步、营养版本、图片引用与跨设备摆盘。
 * [POS]: 覆盖从服务端食记正文到列表、详情与摆盘编辑的路径。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UIKit
@testable import Bita

struct MealSyncTests {
    private func remoteMeal(mealDate: Date, sourceKind: String, title: String?, recognitionInputRole: String?,
                            images: [MealSyncImage], plating: MealSyncPlating?,
                            pendingStickerBounds: MealSyncRect?) -> MealSyncServerDataDTO {
        .init(mealDate: mealDate, mealLocalDate: MealLocalDateFormatter.localDateString(from: mealDate, in: .current),
              mealTimezone: TimeZone.current.identifier, photoTakenAt: nil, sourceKind: sourceKind, title: title,
              recognitionInputRole: recognitionInputRole, images: images, plating: plating,
              pendingStickerBounds: pendingStickerBounds, edible: nil,
              imageRecognitionStatus: nil, currentSnapshotId: nil, nutritionAnalyses: [], edits: [])
    }

    @MainActor
    private func recipeForeground() throws -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
            UIColor.red.setFill()
            context.fill(bounds)
        }
        return try #require(image.pngData())
    }

    @Test("食谱有前景图但无像素坐标时保留识别结果", arguments: [false, true])
    @MainActor
    func savesRecipeWithoutForegroundCoordinates(cached: Bool) async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let source = MealSyncRecognition(name: "米饭", edible: true, language: "zh", isPlatable: false,
            subjectPoints: [], negativePoints: [], foregroundCoordinates: nil)
        var analysis = PlatingStateMapper.recipeAnalysis(source)
        #expect(analysis.coordinateSpace != "foreground_pixels_v1")
        if cached {
            analysis.coordinateSpace = "foreground_pixels_v1"
            analysis.imageWidth = 0
            analysis.imageHeight = 0
        }
        let snapshot = MealSnapshot(name: "午餐", source: .recipe, ingredients: [])
        let id = try await store.createRecipe(snapshot: snapshot, images: ["foreground": recipeForeground()],
            on: .now, platingPayload: JSONEncoder().encode(analysis))
        let state = try #require(try store.platingRecord(for: id))
        let recognition = try #require(state.recognition)
        #expect(state.foregroundID != nil)
        #expect(recognition.name == source.name)
        #expect(recognition.edible == true)
        #expect(recognition.isPlatable == false)
        #expect(recognition.foregroundCoordinates == nil)
    }

    @Test("可摆盘食谱仅在有像素点时拒绝零尺寸", arguments: [false, true])
    @MainActor
    func validatesRecipePixelDimensions(hasPoints: Bool) async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let analysis = Recipe.PlatableAnalysis(isPlatable: true, subjectPoints: hasPoints ? [[1, 1]] : [],
            imageWidth: 0, imageHeight: 0, promptVersion: "test", coordinateSpace: "foreground_pixels_v1",
            edible: true, negativePoints: [])
        let snapshot = MealSnapshot(name: "米饭", source: .recipe, ingredients: [])
        let png = try recipeForeground()
        do {
            _ = try await store.createRecipe(snapshot: snapshot, images: ["foreground": png],
                on: .now, platingPayload: JSONEncoder().encode(analysis))
            #expect(!hasPoints)
        } catch let error as CocoaError {
            #expect(hasPoints)
            #expect(error.code == .fileReadCorruptFile)
        }
    }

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

    @Test("远端食记重绑前景，替换营养历史并保留本机草稿")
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
        let data = remoteMeal(mealDate: .now, sourceKind: "image", title: "晚餐",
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
        #expect(updated.currentSnapshotID == nil)
        #expect(updated.nutritionAnalyses.isEmpty)
        #expect(updated.edits.count == 1)
    }

    @Test("拉取多版本营养与对话，刷新详情和饮食均衡")
    @MainActor
    func pullsNutritionRevisionsEditsAndBalance() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let date = Date(timeIntervalSince1970: 1_765_350_000)
        let takenAt = date.addingTimeInterval(-600)
        let id = UUID(), firstID = UUID(), secondID = UUID(), editID = UUID()
        let totals = MealNutritionSnapshot.Nutrition(energyKcal: 120, proteinG: 4, fatG: 2, carbsG: 20, fiberG: 4)
        let ingredient = MealNutritionSnapshot.Ingredient(id: UUID(), name: "西兰花", category: "vegetables",
            emoji: nil, estimatedRetainedGrams: 90, estimatedEatenGrams: 80, eaten: true, isDeleted: false,
            nutrition: totals, assumption: nil)
        let food = MealNutritionSnapshot.Food(id: UUID(), name: "清炒西兰花", emoji: nil,
            quantityText: nil, estimatedGrams: 90, estimatedEatenGrams: 80, eaten: true, isDeleted: false,
            ingredients: [ingredient], nutrition: totals, assumption: nil)
        let initial = MealNutritionSnapshot(name: food.name, foods: [food])
        var revised = initial
        revised.name = "按实际摄入量调整"
        let first = MealSyncedNutritionAnalysisDTO(id: firstID, version: 1, previousSnapshotId: nil,
            formatVersion: MealNutritionSnapshot.formatVersion, snapshot: initial, totals: totals, provider: "provider", modelName: "model",
            promptVersion: "v1", createdAt: date)
        let second = MealSyncedNutritionAnalysisDTO(id: secondID, version: 2, previousSnapshotId: firstID,
            formatVersion: MealNutritionSnapshot.formatVersion, snapshot: revised, totals: totals, provider: "provider", modelName: "model",
            promptVersion: "v2", createdAt: date)
        let change = MealEditChange(foodID: food.id, ingredientID: ingredient.id, before: "90克", after: "80克",
                                    displayText: "吃了80克", status: "modify")
        let edit = MealSyncedEditDTO(id: editID, instructionText: change.displayText, status: "succeeded",
            baseSnapshotId: firstID, resultSnapshotId: secondID,
            response: .init(changes: [change], unresolved: []),
            createdAt: date, updatedAt: date)
        var remote = remoteMeal(mealDate: date, sourceKind: "image", title: food.name, recognitionInputRole: nil,
                                images: [], plating: nil, pendingStickerBounds: nil)
        remote.photoTakenAt = takenAt
        remote.currentSnapshotId = secondID
        remote.imageRecognitionStatus = "succeeded"
        remote.edible = true

        remote.nutritionAnalyses = [second, first]
        remote.edits = [edit]
        let data = try BackendAPIClient.requestEncoder().encode(remote)
        let decoded = try BackendAPIClient.responseDecoder().decode(MealSyncServerDataDTO.self, from: data)
        try store.applySyncedMeal(entityId: id, revision: 4, data: decoded)
        try store.applySyncedMeal(entityId: id, revision: 4, data: decoded)

        let row = try #require(try store.mealRecord(for: id))
        #expect(row.edible == true)
        #expect(row.photoTakenAt == takenAt)
        #expect(row.mealLocalDate == remote.mealLocalDate)
        #expect(row.mealTimezone == remote.mealTimezone)

        #expect(row.imageRecognitionStatus == "succeeded")
        #expect(Set(row.nutritionAnalyses.map(\.id)) == [firstID, secondID])
        let current = try #require(row.nutritionAnalyses.first { $0.id == secondID })
        #expect(current.previousSnapshotID == firstID)
        let storedTotals = try #require(current.totalsPayload)
        #expect(try JSONDecoder().decode(MealNutritionSnapshot.Nutrition.self, from: storedTotals) == totals)
        let storedEdits = try store.edits(for: id)
        #expect(storedEdits.count == 1)
        let storedEdit = try #require(storedEdits.first)
        let response = try #require(storedEdit.response)
        #expect(try JSONDecoder().decode(MealEditResult.self, from: response).snapshot == revised)

        let viewModel = MealArchiveViewModel(store: store)
        await viewModel.load(date: date)
        viewModel.refreshMealRevision(id: id)
        #expect(viewModel.nutritionSnapshots[id] == revised)
        #expect(viewModel.dailyBalance.mealCount == 1)

        remote.currentSnapshotId = nil
        remote.edible = false

        remote.nutritionAnalyses = []
        remote.edits = []
        try store.applySyncedMeal(entityId: id, revision: 5, data: remote)
        #expect(row.edible == false)

        #expect(row.nutritionAnalyses.isEmpty)
        #expect(row.edits.isEmpty)
        viewModel.refreshMealRevision(id: id)
        #expect(viewModel.nutritionSnapshots[id] == nil)
        #expect(viewModel.dailyBalance.isEmpty)
    }


    @Test("食记请求不包含食谱盘面字段")
    func mealWirePayload() throws {
        let id = UUID(), asset = UUID()
        let payload = MealSyncPayloadDTO(mealDate: Date(timeIntervalSince1970: 0),
            mealLocalDate: "1970-01-01", mealTimezone: "UTC", sourceKind: "image",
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


    @Test("食记缺少基准时以本机重推，服务端墓碑优先", arguments: [false, true])
    @MainActor
    func mealConflictWithoutBase(tombstone: Bool) async throws {
        let id = UUID()
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let meal = MealRecord(id: id, mealDate: .now)
        meal.serverRevision = 1; meal.syncedTitle = "本机"
        store.context.insert(meal)
        try store.context.save()
        let data = remoteMeal(mealDate: .now, sourceKind: "image", title: "服务端",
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
            #expect(try store.mealRecord(for: id)?.syncedTitle == "本机")
            #expect(try store.mealRecord(for: id)?.serverRevision == 3)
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
            #expect(upload.items.isEmpty)
            try await Task.sleep(for: .milliseconds(3200))
        }
        #expect(Set(upload.items.map(\.role)) == Set([.display]))
        #expect(try queue.records(for: "sticker").first?.waitsForMealMedia == true)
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
        let pendingPlating = MealRecognitionRecord(payload: try JSONEncoder().encode(MealPlatingRecord()))
        pendingPlating.kind = "mealPhotoPlating"
        meal.recognitions.append(pendingPlating)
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
        #expect(upload.items.isEmpty)
        #expect(try queue.records(for: "ready").first?.waitsForMealMedia == true)
        try await store.saveSticker(png, for: meal.id)
        for _ in 0..<250 where (try queue.records(for: "ready")).first?.mealPayload == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let queued = try queue.records(for: "ready")
        #expect(queued.count == 1)
        #expect(queued.first?.mealPayload?.images.map(\.role) == ["display"])
        let body = try #require(queued.first?.mealPayload)
        #expect(body.plating?.foregroundRole == nil)
        #expect(body.plating?.foregroundAssetId == nil)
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
        #expect(try queue.records(for: "retry").first?.waitsForMealMedia == true)
        upload.retryFailed()
        for _ in 0..<250 where (try queue.records(for: "retry")).first?.mealPayload == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(try queue.records(for: "retry").first?.mealPayload?.images.count == 1)
    }


    @Test("远端摆盘恢复保存参数并为二次编辑导出新图片")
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
        var data = remoteMeal(mealDate: .now, sourceKind: "image", title: "餐", recognitionInputRole: nil,
            images: [MealSyncImage(role: "display", assetId: displayID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 2, height: 2),
                MealSyncImage(role: "edible", assetId: edibleID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 2, height: 2)],
            plating: MealSyncPlating(disabled: false, vesselId: vessel.id, placement: placement,
                foregroundRole: nil, foregroundAssetId: nil, recognition: recognition), pendingStickerBounds: nil)
        data.photoTakenAt = data.mealDate.addingTimeInterval(-600)
        data.imageRecognitionStatus = "succeeded"
        data.edible = true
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
        let newPlacement = PlatePlacement(foodScale: 1.4, offsetX: -0.08, offsetY: 0.04, plateAngle: 0.6)
        var edited = result.0
        edited.compositedImage = png
        edited.vesselID = vessel.id
        edited.platePlacement = newPlacement
        try await viewModel.savePlating(id: id, result: edited, expectedDisplay: result.1)
        let beforeUpload = try #require(try store.mealSyncExport(for: id))
        #expect(beforeUpload.images.count == 1)
        #expect(beforeUpload.images.first?.mediaAssetID == edibleID)
        let outgoing = try #require(try store.mealSyncPayload(for: id))
        #expect(outgoing.images == [.init(role: "edible", assetId: edibleID)])
        #expect(outgoing.plating?.placement == newPlacement)
        #expect(outgoing.mealLocalDate == data.mealLocalDate)
        #expect(outgoing.mealTimezone == data.mealTimezone)
        #expect(outgoing.photoTakenAt == data.photoTakenAt)
        #expect(try store.mealRecord(for: id)?.imageRecognitionStatus == "succeeded")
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
        let payload = MealSyncPayloadDTO(mealDate: .now, mealLocalDate: "2025-12-10", mealTimezone: "Asia/Shanghai", sourceKind: "image", title: nil,
            recognitionInputRole: nil, images: [], plating: nil, pendingStickerBounds: nil)
        try sync.recordMealUpsert(entityId: first.id, baseRevision: 1, payload: payload)
        #expect(await sync.syncManually() == .succeeded)
        #expect(try store.mealRecord(for: first.id) == nil)
        #expect(try store.mealRecord(for: second.id) != nil)
        #expect(try Data(contentsOf: url) == Data([1, 2, 3]))
        #expect(try queue.records(for: "tombstone").isEmpty)
    }


    @Test("下载绑定前景后按服务端像素坐标分割", arguments: [true, false])
    @MainActor
    func downloadedForegroundMustMatchSavedCoordinates(dimensionsMatch: Bool) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "foreground", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 24, height: 24)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let png = try #require(renderer.image { context in
            UIColor.red.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }.pngData())
        let mask = try #require(renderer.image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }.pngData())
        let id = UUID(), displayID = UUID(), foregroundID = UUID()
        let displayFile = layout.mealImages.appending(path: "\(id.uuidString)-\(displayID.uuidString).png")
        try png.write(to: displayFile)
        let hash = try MediaFileDigest.sha256(of: displayFile)
        let points = [MealSyncPoint(x: 2, y: 3), MealSyncPoint(x: 21, y: 20)]
        let recognition = MealSyncRecognition(name: "餐", edible: true, language: nil, isPlatable: true,
            subjectPoints: [], negativePoints: [], foregroundCoordinates:
                .init(imageWidth: dimensionsMatch ? 24 : 25, imageHeight: 24, subjectPoints: points))
        let data = remoteMeal(mealDate: .now, sourceKind: "image", title: "餐", recognitionInputRole: nil,
            images: [MealSyncImage(role: "display", assetId: displayID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 24, height: 24),
                MealSyncImage(role: "plating_foreground", assetId: foregroundID, sha256: hash, mimeType: "image/png",
                byteSize: png.count, width: 24, height: 24)],
            plating: MealSyncPlating(disabled: false, vesselId: nil, placement: nil,
                foregroundRole: "plating_foreground", foregroundAssetId: foregroundID, recognition: recognition),
            pendingStickerBounds: nil)
        try store.applySyncedMeal(entityId: id, revision: 1, data: data)
        let download = MediaDownloadCoordinator(layout: layout,
            api: DownloadMealMediaAPI(data: png, hash: hash), transfer: DownloadMealTransfer(data: png))
        defer { download.close() }
        let segmenter = RecordingMealBoxSegmenter(mask: mask)
        let viewModel = MealArchiveViewModel(store: store, segmenter: segmenter, mediaDownload: download)
        if let _ = try await viewModel.loadSavedPlating(id: id) {
            Issue.record("缺少食物图时不能直接恢复")
        }
        let pendingForeground = try #require(try store.mealRecord(for: id)?.images.first(where: { $0.role == "platingForeground" }))
        #expect(!pendingForeground.localFileReady)
        if dimensionsMatch {
            var previewURL: URL?
            let prepared = try await viewModel.preparePlating(id: id) { url, preview in
                previewURL = url
                #expect(preview.foregroundCoordinates?.imageWidth == 24)
                #expect(FileManager.default.fileExists(atPath: url.path))
            }
            let url = try #require(previewURL)
            #expect(url.deletingLastPathComponent().standardizedFileURL.path == layout.mealImages.standardizedFileURL.path)
            #expect(RecipeImageReference.url(for: url.path, directory: layout.recipeImages).path != url.path)
            let imageView = LocalImageView(imagePath: nil, placeholderImageName: "", fileURL: url)
            #expect(imageView.requestedImageURL == url)
            #expect(prepared.0.editableFoodImage != nil)
            #expect(await segmenter.box == MobileSAMBox(x0: 2, y0: 3, x1: 21, y1: 20))
        } else {
            do {
                _ = try await viewModel.preparePlating(id: id) { _, _ in
                    Issue.record("尺寸不一致时不能显示提取画布")
                }
                Issue.record("尺寸不一致时不能进入摆盘")
            } catch let error as CocoaError {
                #expect(error.code == .fileReadCorruptFile)
            }
            #expect(await segmenter.box == nil)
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
        let data = remoteMeal(mealDate: mealDate, sourceKind: "image", title: "番茄蛋",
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
        let remote = remoteMeal(mealDate: date, sourceKind: "image", title: "餐",
                                          recognitionInputRole: nil, images: [image],
                                          plating: nil, pendingStickerBounds: nil)
        try store.applySyncedMeal(entityId: id, revision: 1, data: remote)
        if throughPagination {
            for newer in 1...12 {
                let meal = remoteMeal(mealDate: date.addingTimeInterval(Double(newer)),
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

    @Test("推送冻结食谱与四个时间字段，省略服务端权威字段")
    @MainActor
    func pushesFrozenRecipeAndReadOnlyNutrition() async throws {
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let date = Date(timeIntervalSince1970: 1_765_350_000.125)
        let ingredientID = UUID(), amountID = UUID(), stepID = UUID()
        let ingredient = MealSnapshot.Ingredient(id: ingredientID, name: "米", category: nil,
            amounts: [.init(value: 90, unit: "g", modifier: nil, stepID: stepID, id: amountID)],
            sourceRecipeIngredientID: UUID())
        let snapshot = MealSnapshot(name: "米饭", source: .recipe, ingredients: [ingredient],
            steps: [.init(id: stepID, phase: "cook", sortOrder: 0, sourceStepID: UUID(),
                          sourceStepCode: nil, details: "蒸煮")])
        let id = try await store.createRecipe(snapshot: snapshot, images: [:], on: date)
        let row = try #require(try store.mealRecord(for: id))
        row.mealLocalDate = "2025-12-10"
        row.mealTimezone = "Asia/Shanghai"
        row.photoTakenAt = date.addingTimeInterval(-600)
        row.edible = true

        row.imageRecognitionStatus = "succeeded"
        row.currentSnapshotID = UUID()
        try store.context.save()
        let payload = try #require(try store.mealSyncPayload(for: id))
        let dto = SyncPushMutationDTO(
            clientMutationId: UUID(), entityType: .meal, entityId: id,
            operation: .upsert, baseRevision: 0, payload: nil, plateSeedId: nil, mealPayload: payload
        )
        let data = try BackendAPIClient.requestEncoder().encode(SyncPushRequest(mutations: [dto]))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let mutations = try #require(json["mutations"] as? [[String: Any]])
        let encodedPayload = try #require(mutations.first?["payload"] as? [String: Any])
        let mealDate = try #require(encodedPayload["mealDate"] as? String)
        #expect(mealDate.hasSuffix("Z"))
        #expect(mealDate.contains("T"))
        #expect(encodedPayload["mealLocalDate"] as? String == row.mealLocalDate)
        #expect(encodedPayload["mealTimezone"] as? String == row.mealTimezone)
        #expect((encodedPayload["photoTakenAt"] as? String)?.hasSuffix("Z") == true)
        let initial = try #require(encodedPayload["initialInput"] as? [String: Any])
        let foods = try #require(initial["foods"] as? [[String: Any]])
        #expect(foods.count == 1)
        let food = try #require(foods.first)
        #expect(food["sourceKind"] as? String == "recipe")
        let ingredients = try #require(food["ingredients"] as? [[String: Any]])
        #expect(ingredients.first?["id"] as? String == ingredientID.uuidString.lowercased())
        #expect(ingredients.first?["sourceRecipeIngredientID"] == nil)
        let amounts = try #require(ingredients.first?["amounts"] as? [[String: Any]])
        #expect(amounts.first?["id"] as? String == amountID.uuidString.lowercased())
        #expect(amounts.first?["stepID"] as? String == stepID.uuidString.lowercased())
        let forbidden = ["nutritionAnalyses", "edits", "edible", "initialSummary", "imageRecognitionStatus", "currentSnapshotId"]
        #expect(forbidden.allSatisfy { encodedPayload[$0] == nil })
    }

}

private actor RecordingMealBoxSegmenter: BoxPromptSegmenting {
    let mask: Data
    private(set) var box: MobileSAMBox?

    init(mask: Data) { self.mask = mask }

    func segment(_ photo: PreparedPhoto, box: MobileSAMBox, id: UUID,
                 negativePoints: [[Int]]) async throws -> MobileSAMSegmentation {
        self.box = box
        return .init(mask: mask, pixelSize: photo.pixelSize, selectedScore: 1, candidateScores: [1])
    }

    func discard() async {}
}


private actor MealConflictAPI: SyncAPIProviding {
    let record: SyncServerMealRecord
    init(record: SyncServerMealRecord) { self.record = record }
    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        .init(results: request.mutations.map { item in
            let status: SyncPushResultItem.Status = record.deletedAt != nil || item.baseRevision < record.revision
                ? .mealConflict(serverRecord: record)
                : .applied(revision: record.revision + 1, syncSeq: record.syncSeq + 1)
            return SyncPushResultItem(clientMutationId: item.clientMutationId, entityType: item.entityType,
                                      entityId: item.entityId, status: status)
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
