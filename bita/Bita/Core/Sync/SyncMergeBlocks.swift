/**
 * [INPUT]: 依赖同步载荷、服务端食记与食谱正文合并器。
 * [OUTPUT]: 提供可持久化的合并块（含独立的洞洞墙位置块），以及本机和服务端的三路合并结果。
 * [POS]: 待推队列保存基准块。同步协调器在版本冲突时合并并重推。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct MealDateBlock: Codable, Equatable, Sendable {
    let mealDate: Date
    let mealLocalDate: String
    let mealTimezone: String
    let photoTakenAt: Date?
}

struct MealTitleBlock: Codable, Equatable, Sendable {
    let title: String?
}

struct MealMediaPlatingBlock: Codable, Equatable, Sendable {
    let images: [MealSyncImageBinding]
    let plating: MealSyncPlating?
    let recognitionInputRole: String?
    let pendingStickerBounds: MealSyncRect?

    init(images: [MealSyncImageBinding], plating: MealSyncPlating?, recognitionInputRole: String?,
         pendingStickerBounds: MealSyncRect?) {
        self.images = images.sortedByBinding
        self.plating = plating
        self.recognitionInputRole = recognitionInputRole
        self.pendingStickerBounds = pendingStickerBounds
    }
}

struct MealWallPlacementBlock: Codable, Equatable, Sendable {
    let wallPlacement: MealWallPlacement?
}

struct MealMergeSnapshot: Codable, Equatable, Sendable {
    let dateBlock: MealDateBlock
    let titleBlock: MealTitleBlock
    let mediaPlatingBlock: MealMediaPlatingBlock
    let wallPlacementBlock: MealWallPlacementBlock

    enum CodingKeys: String, CodingKey {
        case dateBlock, titleBlock, mediaPlatingBlock, wallPlacementBlock
    }

    init(_ payload: MealSyncPayloadDTO) {
        dateBlock = .init(mealDate: payload.mealDate, mealLocalDate: payload.mealLocalDate,
                          mealTimezone: payload.mealTimezone, photoTakenAt: payload.photoTakenAt)
        titleBlock = .init(title: payload.title)
        mediaPlatingBlock = .init(images: payload.images, plating: payload.plating,
                                  recognitionInputRole: payload.recognitionInputRole,
                                  pendingStickerBounds: payload.pendingStickerBounds)
        wallPlacementBlock = .init(wallPlacement: payload.wallPlacement)
    }

    init(_ server: MealSyncServerDataDTO) {
        self.init(.init(mealDate: server.mealDate, mealLocalDate: server.mealLocalDate,
                        mealTimezone: server.mealTimezone, photoTakenAt: server.photoTakenAt,
                        sourceKind: server.sourceKind, title: server.title,
                        recognitionInputRole: server.recognitionInputRole,
                        images: server.images.map(\.binding), plating: server.plating,
                        pendingStickerBounds: server.pendingStickerBounds,
                        wallPlacement: server.wallPlacement))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        dateBlock = try container.decode(MealDateBlock.self, forKey: .dateBlock)
        titleBlock = try container.decode(MealTitleBlock.self, forKey: .titleBlock)
        mediaPlatingBlock = try container.decode(MealMediaPlatingBlock.self, forKey: .mediaPlatingBlock)
        wallPlacementBlock = try container.decodeIfPresent(MealWallPlacementBlock.self, forKey: .wallPlacementBlock)
            ?? .init(wallPlacement: nil)
    }
}

struct RecipeMediaPlatingBlock: Codable, Equatable, Sendable {
    let images: [MealSyncImageBinding]
    let plating: MealSyncPlating?
    let pendingStickerBounds: MealSyncRect?
    let plateSeedId: UUID?

    init(_ snapshot: RecipeSyncSnapshot) {
        images = snapshot.images.sortedByBinding
        plating = snapshot.plating
        pendingStickerBounds = snapshot.pendingStickerBounds
        plateSeedId = snapshot.plateSeedID
    }

    func apply(to snapshot: inout RecipeSyncSnapshot) {
        snapshot.images = images
        snapshot.plating = plating
        snapshot.pendingStickerBounds = pendingStickerBounds
        snapshot.plateSeedID = plateSeedId
    }
}

struct MealMergeResult {
    let payload: MealSyncPayloadDTO
    let localConflictBlocks: [String]

    func serverData(localImages: [MealSyncImage], server: MealSyncServerDataDTO) throws -> MealSyncServerDataDTO {
        var result = server
        result.mealDate = payload.mealDate
        result.mealLocalDate = payload.mealLocalDate
        result.mealTimezone = payload.mealTimezone
        result.photoTakenAt = payload.photoTakenAt
        result.title = payload.title
        result.plating = payload.plating
        result.recognitionInputRole = payload.recognitionInputRole
        result.pendingStickerBounds = payload.pendingStickerBounds
        result.wallPlacement = payload.wallPlacement
        let available = server.images + localImages
        result.images = try payload.images.map { binding in
            guard let image = available.first(where: { $0.binding == binding }) else {
                throw BackendAPIError.invalidResponse
            }
            return image
        }
        return result
    }
}

struct RecipeMergeResult {
    let snapshot: RecipeSyncSnapshot
    let localConflictBlocks: [String]
    let usesServerMedia: Bool
}

enum SyncMergeBlocks {
    static func mergeMeal(base: MealMergeSnapshot?, local: MealSyncPayloadDTO,
                          server: MealSyncServerDataDTO) -> MealMergeResult {
        mergeMeal(base: base, local: local, server: MealMergeSnapshot(server))
    }

    static func mergeMeal(base: MealMergeSnapshot?, local: MealSyncPayloadDTO,
                          server: MealMergeSnapshot) -> MealMergeResult {
        let current = MealMergeSnapshot(local)
        var conflicts: [String] = []
        let date = merge(base?.dateBlock, current.dateBlock, server.dateBlock, block: "date", into: &conflicts)
        let title = merge(base?.titleBlock, current.titleBlock, server.titleBlock, block: "title", into: &conflicts)
        let media = merge(base?.mediaPlatingBlock, current.mediaPlatingBlock, server.mediaPlatingBlock,
                          block: "mediaPlating", into: &conflicts)
        let wallPlacement = merge(base?.wallPlacementBlock, current.wallPlacementBlock, server.wallPlacementBlock,
                                  block: "wallPlacement", into: &conflicts)
        var payload = local
        payload.mealDate = date.mealDate
        payload.mealLocalDate = date.mealLocalDate
        payload.mealTimezone = date.mealTimezone
        payload.photoTakenAt = date.photoTakenAt
        payload.title = title.title
        payload.images = media.images
        payload.plating = media.plating
        payload.recognitionInputRole = media.recognitionInputRole
        payload.pendingStickerBounds = media.pendingStickerBounds
        payload.wallPlacement = wallPlacement.wallPlacement
        return .init(payload: payload, localConflictBlocks: conflicts)
    }

    static func mergeRecipe(base: RecipeSyncSnapshot?, baseMedia: RecipeMediaPlatingBlock?,
                            local: RecipeSyncSnapshot, server: RecipeSyncSnapshot, entityId: UUID) -> RecipeMergeResult {
        var snapshot = RecipeThreeWayMerger.merge(base: base, local: local, server: server, entityId: entityId)
        let localMedia = RecipeMediaPlatingBlock(local)
        let serverMedia = RecipeMediaPlatingBlock(server)
        var conflicts: [String] = []
        let media = merge(baseMedia, localMedia, serverMedia, block: "mediaPlating", into: &conflicts)
        media.apply(to: &snapshot)
        return .init(snapshot: snapshot, localConflictBlocks: conflicts,
                     usesServerMedia: media == serverMedia && media != localMedia)
    }

    private static func merge<Block: Equatable>(_ base: Block?, _ local: Block, _ server: Block,
                                                block: String, into conflicts: inout [String]) -> Block {
        guard let base else { return local }
        if local == base || local == server { return server }
        if server != base { conflicts.append(block) }
        return local
    }
}

private extension Array where Element == MealSyncImageBinding {
    var sortedByBinding: Self {
        sorted { ($0.role, $0.assetId.uuidString) < ($1.role, $1.assetId.uuidString) }
    }
}
