/**
 * [INPUT]: 依赖摆盘值、食记营养快照和对话变更。
 * [OUTPUT]: 提供共用摆盘、洞洞墙摆放参数和媒体契约、食记同步正文与食谱冻结输入。
 * [POS]: 任务提交和食记推送共用冻结输入。拉取和冲突共用服务端食记正文。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct MealSyncPoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
}

struct MealSyncRect: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

struct MealSyncCoordinates: Codable, Equatable, Sendable {
    var imageWidth: Int
    var imageHeight: Int
    var subjectPoints: [MealSyncPoint]
}

struct MealSyncRecognition: Codable, Equatable, Sendable {
    var name: String?
    var edible: Bool
    var language: String?
    var isPlatable: Bool
    var subjectPoints: [MealSyncPoint]
    var negativePoints: [MealSyncPoint]
    var foregroundCoordinates: MealSyncCoordinates?
}

struct MealSyncPlating: Codable, Equatable, Sendable {
    var disabled: Bool
    var vesselId: String?
    var placement: PlatePlacement?
    var foregroundRole: String?
    var foregroundAssetId: UUID?
    var recognition: MealSyncRecognition?
}

struct MealSyncImageBinding: Codable, Equatable, Sendable {
    var role: String
    var assetId: UUID
}

struct MealSyncImage: Codable, Equatable, Sendable {
    var role: String
    var assetId: UUID
    var sha256: String
    var mimeType: String
    var byteSize: Int
    var width: Int
    var height: Int

    var binding: MealSyncImageBinding { .init(role: role, assetId: assetId) }
}

struct MealInitialInputDTO: Codable, Equatable, Sendable {
    struct Food: Codable, Equatable, Sendable {
        let name: String?
        let category: String?
        var sourceKind = "recipe"
        let cookingMethods: [String]?
        let ingredients: [Ingredient]
        let steps: [Step]
    }

    struct Ingredient: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let category: String?
        let isEstimated: Bool?
        let amounts: [Amount]
    }

    struct Amount: Codable, Equatable, Sendable {
        let id: String?
        let value: Double?
        let unit: String?
        let modifier: String?
        let sourceStepCode: String?
        let sourceAnchor: String?
        let stepID: String?
    }

    struct Step: Codable, Equatable, Sendable {
        let id: String
        let phase: String
        let sortOrder: Int
        let sourceStepCode: String?
        let details: String
    }

    let foods: [Food]
}

struct MealSyncPayloadDTO: Codable, Equatable, Sendable {
    var mealDate: Date
    var mealLocalDate: String
    var mealTimezone: String
    var photoTakenAt: Date? = nil
    var sourceKind: String
    var title: String?
    var recognitionInputRole: String?
    var images: [MealSyncImageBinding]
    var plating: MealSyncPlating?
    var pendingStickerBounds: MealSyncRect?
    var wallPlacement: MealWallPlacement? = nil
    var initialInput: MealInitialInputDTO? = nil

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(mealDate, forKey: .mealDate)
        try fields.encode(mealLocalDate, forKey: .mealLocalDate)
        try fields.encode(mealTimezone, forKey: .mealTimezone)
        try fields.encode(photoTakenAt, forKey: .photoTakenAt)
        try fields.encode(sourceKind, forKey: .sourceKind)
        try fields.encodeIfPresent(title, forKey: .title)
        try fields.encodeIfPresent(recognitionInputRole, forKey: .recognitionInputRole)
        try fields.encode(images, forKey: .images)
        try fields.encodeIfPresent(plating, forKey: .plating)
        try fields.encodeIfPresent(pendingStickerBounds, forKey: .pendingStickerBounds)
        try fields.encodeIfPresent(wallPlacement, forKey: .wallPlacement)
        try fields.encodeIfPresent(initialInput, forKey: .initialInput)
    }
}

struct MealSyncServerDataDTO: Codable, Equatable, Sendable {
    var mealDate: Date
    var mealLocalDate: String
    var mealTimezone: String
    var photoTakenAt: Date?
    var sourceKind: String
    var title: String?
    var recognitionInputRole: String?
    var images: [MealSyncImage]
    var plating: MealSyncPlating?
    var pendingStickerBounds: MealSyncRect?
    var wallPlacement: MealWallPlacement? = nil
    var edible: Bool?
    var imageRecognitionStatus: String?
    var currentSnapshotId: UUID?
    var nutritionAnalyses: [MealSyncedNutritionAnalysisDTO]
    var edits: [MealSyncedEditDTO]
}

struct MealSyncedNutritionAnalysisDTO: Codable, Equatable, Sendable {
    let id: UUID
    let version: Int
    let previousSnapshotId: UUID?
    let formatVersion: Int
    let snapshot: MealNutritionSnapshot
    let totals: MealNutritionSnapshot.Nutrition
    let provider: String?
    let modelName: String?
    let promptVersion: String?
    let createdAt: Date
}

struct MealEditResponsePayloadDTO: Codable, Equatable, Sendable {
    let changes: [MealEditChange]
    let unresolved: [String]
}

struct MealSyncedEditDTO: Codable, Equatable, Sendable {
    let id: UUID
    let instructionText: String
    let status: String
    let baseSnapshotId: UUID
    let resultSnapshotId: UUID?
    let response: MealEditResponsePayloadDTO?
    let createdAt: Date
    let updatedAt: Date
}

struct SyncServerMealRecord: Decodable, Sendable {
    let revision: Int
    let syncSeq: Int64
    let updatedAt: Date
    let deletedAt: Date?
    let data: MealSyncServerDataDTO?
}

extension MealSyncRecognition {
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(edible, forKey: .edible)
        try c.encode(language, forKey: .language)
        try c.encode(isPlatable, forKey: .isPlatable)
        try c.encode(subjectPoints, forKey: .subjectPoints)
        try c.encode(negativePoints, forKey: .negativePoints)
        try c.encode(foregroundCoordinates, forKey: .foregroundCoordinates)
    }
}

extension MealSyncImageBinding {
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(role, forKey: .role)
        try c.encode(assetId.uuidString.lowercased(), forKey: .assetId)
    }
}

extension MealSyncPlating {
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(disabled, forKey: .disabled)
        try c.encode(vesselId.map { UUID(uuidString: $0)?.uuidString.lowercased() ?? $0 }, forKey: .vesselId)
        try c.encode(placement, forKey: .placement)
        try c.encode(foregroundRole, forKey: .foregroundRole)
        try c.encode(foregroundAssetId?.uuidString.lowercased(), forKey: .foregroundAssetId)
        try c.encode(recognition, forKey: .recognition)
    }
}
