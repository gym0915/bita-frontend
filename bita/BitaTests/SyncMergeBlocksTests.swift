/**
 * [INPUT]: 依赖同步合并块与食谱测试样本。
 * [OUTPUT]: 验证跨块合并、同块优先级和队列基准。
 * [POS]: 用纯值验证版本冲突规则。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
@testable import Bita

struct SyncMergeBlocksTests {
    @Test("食记跨块保留本机摆盘与服务端标题和营养")
    func mealDifferentBlocks() throws {
        let base = MealConflictFixture.meal()
        let newImage = MealConflictFixture.image(role: "display")
        var local = MealConflictFixture.payload(base)
        local.images = [newImage.binding]
        local.plating = MealConflictFixture.plating("local")
        var server = base
        server.title = "服务端标题"
        server.edible = true

        server.imageRecognitionStatus = "succeeded"
        let analysis = MealConflictFixture.analysis()
        server.currentSnapshotId = analysis.id
        server.nutritionAnalyses = [analysis]
        server.edits = [.init(id: UUID(), instructionText: "增加鸡蛋", status: "succeeded",
                              baseSnapshotId: analysis.id, resultSnapshotId: analysis.id, response: nil,
                              createdAt: base.mealDate, updatedAt: base.mealDate)]

        let result = SyncMergeBlocks.mergeMeal(base: .init(base), local: local, server: server)
        let data = try result.serverData(localImages: [newImage], server: server)
        #expect(result.localConflictBlocks.isEmpty)
        #expect(data.title == server.title)
        #expect(data.plating == local.plating)
        #expect(data.images == [newImage])
        #expect(data.edible == server.edible)

        #expect(data.imageRecognitionStatus == server.imageRecognitionStatus)
        #expect(data.currentSnapshotId == server.currentSnapshotId)
        #expect(data.nutritionAnalyses == server.nutritionAnalyses)
        #expect(data.edits == server.edits)
    }

    @Test("食记同块冲突保留整组本机值，缺少基准时同样采用本机")
    func mealSameBlockAndMissingBase() throws {
        let base = MealConflictFixture.meal()
        var local = MealConflictFixture.payload(base)
        local.plating = MealConflictFixture.plating("local")
        var server = base
        server.plating = MealConflictFixture.plating("server")
        server.title = "服务端标题"
        server.recognitionInputRole = "original"
        server.mealLocalDate = "2026-12-15"
        server.mealDate = base.mealDate.addingTimeInterval(86_400)
        server.mealTimezone = "Asia/Shanghai"
        server.photoTakenAt = server.mealDate
        let result = SyncMergeBlocks.mergeMeal(base: .init(base), local: local, server: server)
        #expect(result.localConflictBlocks == ["mediaPlating"])
        #expect(result.payload.plating == local.plating)
        #expect(result.payload.recognitionInputRole == local.recognitionInputRole)
        #expect(result.payload.mealLocalDate == server.mealLocalDate)
        #expect(result.payload.mealDate == server.mealDate)
        #expect(result.payload.mealTimezone == server.mealTimezone)
        #expect(result.payload.photoTakenAt == server.photoTakenAt)
        #expect(result.payload.title == server.title)

        let fallback = SyncMergeBlocks.mergeMeal(base: nil, local: local, server: server)
        #expect(fallback.payload == local)
    }

    @Test("食谱文本与服务端摆盘可合并，同块冲突保留本机整组")
    func recipeMediaIsAtomic() throws {
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        let base = RecipeSyncSnapshot(content: draft, plateSeedID: UUID())
        var local = base
        local.content.name = "本机食谱"
        var server = base
        server.plateSeedID = UUID()
        server.plating = MealConflictFixture.plating("server")
        server.images = [MealConflictFixture.image(role: "vision_sticker").binding]
        let merged = SyncMergeBlocks.mergeRecipe(base: base, baseMedia: .init(base),
                                                local: local, server: server, entityId: UUID())
        #expect(merged.snapshot.content.name == local.content.name)
        #expect(RecipeMediaPlatingBlock(merged.snapshot) == RecipeMediaPlatingBlock(server))
        #expect(merged.usesServerMedia)

        local.plating = MealConflictFixture.plating("local")
        let conflict = SyncMergeBlocks.mergeRecipe(base: base, baseMedia: .init(base),
                                                  local: local, server: server, entityId: UUID())
        #expect(conflict.localConflictBlocks == ["mediaPlating"])
        #expect(RecipeMediaPlatingBlock(conflict.snapshot) == RecipeMediaPlatingBlock(local))

        let fallback = SyncMergeBlocks.mergeRecipe(base: base, baseMedia: nil,
                                                  local: local, server: server, entityId: UUID())
        #expect(RecipeMediaPlatingBlock(fallback.snapshot) == RecipeMediaPlatingBlock(local))
    }

    @Test("队尾合并保留首条基准，删除后丢弃更新")
    func queuePreservesEarliestBase() throws {
        let id = UUID()
        let base = MealConflictFixture.meal()
        var edited = MealConflictFixture.payload(base)
        edited.plating = MealConflictFixture.plating("first")
        var queue: [PendingSyncMutation] = []
        let first = PendingSyncMutation(entityType: .meal, entityId: id, operation: .upsert,
                                        baseRevision: 4, baseMealSnapshot: .init(base), mealPayload: edited)
        queue.enqueue(first, inFlightIDs: [])
        let nextBase = MealMergeSnapshot(edited)
        edited.plating = MealConflictFixture.plating("second")
        let next = PendingSyncMutation(entityType: .meal, entityId: id, operation: .upsert,
                                       baseRevision: 5, baseMealSnapshot: nextBase, mealPayload: edited)
        queue.enqueue(next, inFlightIDs: [])
        let merged = try #require(queue.first)
        #expect(queue.count == 1)
        #expect(merged.baseRevision == 4)
        #expect(merged.baseMealSnapshot == first.baseMealSnapshot)
        #expect(merged.clientMutationId == next.clientMutationId)
        #expect(merged.mealPayload == edited)

        queue.enqueue(.init(entityType: .meal, entityId: id, operation: .delete, baseRevision: 5), inFlightIDs: [])
        queue.enqueue(next, inFlightIDs: [])
        #expect(queue.count == 1)
        #expect(queue.first?.operation == .delete)
    }

    @Test("洞洞墙只修改层级时，编码和重新加载保留置顶结果")
    func mealStackOrderRoundTrip() throws {
        let decoder = JSONDecoder()
        let original = try decoder.decode(MealWallPlacement.self, from: Data(#"{"x":0.25,"y":0.45,"angle":8.5}"#.utf8))
        #expect(original.zIndex == nil)
        var raised = original
        raised.zIndex = 42
        let data = try JSONEncoder().encode(raised.clamped())
        #expect(try decoder.decode(MealWallPlacement.self, from: data) == raised)
        var base = MealConflictFixture.meal()
        base.wallPlacement = original
        var local = MealConflictFixture.payload(base)
        local.wallPlacement = raised
        let merged = SyncMergeBlocks.mergeMeal(base: .init(base), local: local, server: base)
        #expect(merged.payload.wallPlacement == raised)
    }

    @Test("洞洞墙位置块与标题、营养块独立无损合并，同块冲突保留本机")
    func mealWallPlacementMergesIndependently() throws {
        let base = MealConflictFixture.meal()
        let localPlacement = MealWallPlacement(x: 0.25, y: 0.45, angle: 8.5, zIndex: 42)
        let serverPlacement = MealWallPlacement(x: 0.72, y: 0.62, angle: -4.0)

        var local = MealConflictFixture.payload(base)
        local.wallPlacement = localPlacement
        var server = base
        server.title = "服务端新标题"

        let merged = SyncMergeBlocks.mergeMeal(base: .init(base), local: local, server: server)
        #expect(merged.localConflictBlocks.isEmpty)
        #expect(merged.payload.title == "服务端新标题")
        #expect(merged.payload.wallPlacement == localPlacement)

        server.wallPlacement = serverPlacement
        let conflict = SyncMergeBlocks.mergeMeal(base: .init(base), local: local, server: server)
        #expect(conflict.localConflictBlocks == ["wallPlacement"])
        #expect(conflict.payload.wallPlacement == localPlacement)
    }
}

enum MealConflictFixture {
    static func meal(images: [MealSyncImage] = []) -> MealSyncServerDataDTO {
        let date = Date(timeIntervalSince1970: 1_797_206_400)
        return .init(mealDate: date, mealLocalDate: "2026-12-14", mealTimezone: "UTC", photoTakenAt: nil,
                     sourceKind: "image", title: "原始标题", recognitionInputRole: nil, images: images,
                     plating: nil, pendingStickerBounds: nil, edible: nil,
                     imageRecognitionStatus: nil, currentSnapshotId: nil, nutritionAnalyses: [], edits: [])
    }

    static func payload(_ data: MealSyncServerDataDTO) -> MealSyncPayloadDTO {
        .init(mealDate: data.mealDate, mealLocalDate: data.mealLocalDate, mealTimezone: data.mealTimezone,
              photoTakenAt: data.photoTakenAt, sourceKind: data.sourceKind, title: data.title,
              recognitionInputRole: data.recognitionInputRole, images: data.images.map(\.binding),
              plating: data.plating, pendingStickerBounds: data.pendingStickerBounds)
    }

    static func plating(_ vessel: String) -> MealSyncPlating {
        .init(disabled: false, vesselId: vessel, placement: nil, foregroundRole: nil,
              foregroundAssetId: nil, recognition: nil)
    }

    static func image(role: String) -> MealSyncImage {
        .init(role: role, assetId: UUID(), sha256: String(repeating: "a", count: 64),
              mimeType: "image/png", byteSize: 120, width: 2, height: 2)
    }

    static func analysis() -> MealSyncedNutritionAnalysisDTO {
        let totals = MealNutritionSnapshot.Nutrition(energyKcal: 120, proteinG: 4, fatG: 2, carbsG: 20, fiberG: 4)
        let snapshot = MealNutritionSnapshot(name: "营养快照", foods: [])
        return .init(id: UUID(), version: 1, previousSnapshotId: nil, formatVersion: 1, snapshot: snapshot,
                     totals: totals, provider: nil, modelName: nil, promptVersion: nil, createdAt: meal().mealDate)
    }
}
