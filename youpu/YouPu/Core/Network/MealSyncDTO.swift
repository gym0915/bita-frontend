/**
 * [INPUT]: 依赖 Foundation 和食记摆盘值。
 * [OUTPUT]: 定义食记同步图片、摆盘和服务端记录。
 * [POS]: 与后端食记同步契约保持相同字段和图片角色。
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
}

struct MealSyncPayloadDTO: Codable, Equatable, Sendable {
    var mealDate: Date
    var sourceKind: String
    var title: String?
    var recognitionInputRole: String?
    var images: [MealSyncImageBinding]
    var plating: MealSyncPlating?
    var pendingStickerBounds: MealSyncRect?
}

struct MealSyncServerDataDTO: Codable, Equatable, Sendable {
    var mealDate: Date
    var sourceKind: String
    var title: String?
    var recognitionInputRole: String?
    var images: [MealSyncImage]
    var plating: MealSyncPlating?
    var pendingStickerBounds: MealSyncRect?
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
        try c.encode(vesselId, forKey: .vesselId)
        try c.encode(placement, forKey: .placement)
        try c.encode(foregroundRole, forKey: .foregroundRole)
        try c.encode(foregroundAssetId?.uuidString.lowercased(), forKey: .foregroundAssetId)
        try c.encode(recognition, forKey: .recognition)
    }
}
