/**
 * [INPUT]: 依赖食记仓储、待推队列、媒体上传和同步 API 替身。
 * [OUTPUT]: 验证食记冲突后的图片就绪、重推、删除和落库。
 * [POS]: 从本机编辑触发完整冲突流程。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UIKit
@testable import YouPu

@MainActor
struct MealSyncConflictIntegrationTests {
    @Test("离线替换食记图片，冲突重推就绪资产并保留营养", arguments: [false, true])
    func mergeAndPushReadyMedia(rejectsRebasedAsset: Bool) async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = AccountStorageLayout(userId: "conflict", applicationSupport: root)
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: layout.mealImages)
        let id = UUID()
        let oldAsset = MealConflictFixture.image(role: "display")
        let base = MealConflictFixture.meal(images: [oldAsset])
        let oldFile = layout.mealImages.appending(path: "\(id.uuidString)-\(oldAsset.assetId.uuidString).png")
        try Data([0]).write(to: oldFile)
        try store.applySyncedMeal(entityId: id, revision: 1, data: base)
        var server = base
        server.title = "更新后的标题"
        let nutrition = MealConflictFixture.analysis()
        server.edible = true
        server.currentSnapshotId = nutrition.id
        server.nutritionAnalyses = [nutrition]
        server.imageRecognitionStatus = "succeeded"

        let api = MealReconciliationAPI(server: server, rejectsRebasedAsset: rejectsRebasedAsset)
        let queue = FileAccountPendingSyncStore(applicationSupport: root)
        let network = ConflictNetwork()
        let sync = SyncCoordinator(userId: "conflict", api: api, pendingStore: queue,
            stateStore: InMemorySyncStateStore(state: .init(deltaCursor: 1)),
            repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository(),
            isNetworkAvailable: { network.sync })
        let upload = MediaUploadCoordinator(layout: layout, api: api, transfer: ObjectStorageTransferClient.shared,
                                            isNetworkAvailable: { network.media })
        let bridge = MealSyncBridge(store: store, upload: upload, sync: sync)
        defer { bridge.close(); upload.close(); sync.closeAccount() }

        let png = try #require(UIGraphicsImageRenderer(size: .init(width: 2, height: 2)).image { context in
            UIColor.red.setFill()
            context.fill(.init(x: 0, y: 0, width: 2, height: 2))
        }.pngData())
        try await store.replaceDisplayPhoto(png, for: id)
        let pending = try #require(queue.records(for: "conflict").first)
        #expect(pending.baseMealSnapshot == MealMergeSnapshot(base))
        #expect(pending.waitsForMealMedia == true)
        #expect(await api.pushes.isEmpty)

        network.media = true
        upload.retryFailed()
        try await waitForMealMedia(sync, id: id)
        network.sync = true
        if rejectsRebasedAsset {
            _ = await sync.syncManually()
            try await waitForMealMedia(sync, id: id)
        }
        #expect(await sync.syncManually() == .succeeded)

        let pushes = await api.pushes
        #expect(pushes.map(\.baseRevision) == (rejectsRebasedAsset ? [1, 2, 2] : [1, 2]))
        #expect(Set(pushes.map(\.clientMutationId)).count == pushes.count)
        let accepted = try #require(pushes.last?.mealPayload)
        #expect(accepted.images.first?.assetId == (rejectsRebasedAsset ? api.restagedAssetId : api.assetId))
        #expect(accepted.title == server.title)
        #expect(accepted.plating?.disabled == true)
        let meal = try #require(try store.mealRecord(for: id))
        #expect(meal.serverRevision == 3)
        #expect(meal.currentSnapshotID == nutrition.id)
        #expect(meal.nutritionAnalyses.map(\.id) == [nutrition.id])
        #expect(meal.edible == true)
        #expect(try store.mealSyncPayload(for: id) == accepted)
        #expect(!FileManager.default.fileExists(atPath: oldFile.path))
        let localName = try #require(meal.images.first?.fileName)
        #expect(FileManager.default.fileExists(atPath: layout.mealImages.appending(path: localName).path))
        #expect(try queue.records(for: "conflict").isEmpty)
        #expect(upload.items.isEmpty)
    }

    private func waitForMealMedia(_ sync: SyncCoordinator, id: UUID) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while sync.stagedMealMutationIDs.contains(id), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(!sync.stagedMealMutationIDs.contains(id))
    }

    @Test("本机删除遇到服务端活跃记录后以最新版本重推删除")
    func rebaseDelete() async throws {
        let id = UUID()
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let data = MealConflictFixture.meal()
        let api = MealReconciliationAPI(server: data)
        let queue = InMemoryAccountPendingSyncStore()
        let sync = SyncCoordinator(userId: "delete", api: api, pendingStore: queue,
            stateStore: InMemorySyncStateStore(state: .init(deltaCursor: 1)),
            repository: InMemoryRecipeRepository(), cookingList: InMemoryCookingListRepository())
        sync.mealStore = store
        defer { sync.closeAccount() }
        try sync.recordMealDelete(entityId: id, baseRevision: 1)
        #expect(await sync.syncManually() == .succeeded)
        let pushes = await api.pushes
        #expect(pushes.map(\.baseRevision) == [1, 2])
        #expect(pushes.map(\.operation) == [.delete, .delete])
        #expect(Set(pushes.map(\.clientMutationId)).count == 2)
        #expect(try store.mealRecord(for: id) == nil)
        #expect(queue.records(for: "delete").isEmpty)
    }
}

@MainActor
private final class ConflictNetwork {
    var media = false
    var sync = false
}

private actor MealReconciliationAPI: SyncAPIProviding, MediaAPIProviding {
    nonisolated let assetId = UUID()
    nonisolated let restagedAssetId = UUID()
    let server: MealSyncServerDataDTO
    let rejectsRebasedAsset: Bool
    private(set) var pushes: [SyncPushMutationDTO] = []
    private var uploads = 0

    init(server: MealSyncServerDataDTO, rejectsRebasedAsset: Bool = false) {
        self.server = server
        self.rejectsRebasedAsset = rejectsRebasedAsset
    }

    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse {
        var results: [SyncPushResultItem] = []
        for item in request.mutations {
            if item.operation == .upsert {
                let expected = uploads > 1 ? restagedAssetId : assetId
                guard uploads > 0, item.mealPayload?.images.contains(where: { $0.assetId == expected }) == true else {
                    throw BackendAPIError.invalidResponse
                }
            }
            pushes.append(item)
            let status: SyncPushResultItem.Status
            if pushes.count == 1 {
                status = .mealConflict(serverRecord: .init(revision: 2, syncSeq: 2, updatedAt: .now,
                                                           deletedAt: nil, data: server))
            } else if pushes.count == 2 && rejectsRebasedAsset {
                status = .rejected(reason: .invalidMediaReference)
            } else {
                status = .applied(revision: 3, syncSeq: 3)
            }
            results.append(.init(clientMutationId: item.clientMutationId, entityType: item.entityType,
                                 entityId: item.entityId, status: status))
        }
        return .init(results: results)
    }

    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse {
        .init(changes: [], nextCursor: 3, hasMore: false)
    }

    func requestUpload(_ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant) async throws -> MediaUploadResponseDTO {
        uploads += 1
        let asset = MediaAssetDTO(id: uploads > 1 ? restagedAssetId : assetId, sha256: request.sha256, mimeType: request.mimeType,
                                  byteSize: request.byteSize, width: request.width, height: request.height,
                                  purpose: request.purpose, status: .ready, verifiedAt: .now, createdAt: .now)
        return .init(status: .reused, asset: asset, upload: nil)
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
}
