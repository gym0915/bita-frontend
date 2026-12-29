/**
 * [INPUT]: 依赖 SwiftData、食记日期键、食记快照和摆盘值。
 * [OUTPUT]: 定义食记同步版本与手动编辑序号、洞洞墙摆放参数、图片角色、原图贴纸标记、派生成品请求及仓储接口。
 * [POS]: 食记数据层共享的持久化与视图契约。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData
import UIKit

/// 食记盘图在洞洞墙上的归一化空间坐标、旋转角度与摆放层级（以墙宽为统一标尺，跨机型等比同构）。
struct MealWallPlacement: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var angle: Double
    var zIndex: Int? = nil

    /// 将坐标与角度约束到服务端契约合法范围内（x: 0...1, y: 0...20, angle: -180...180）。
    func clamped() -> MealWallPlacement {
        let safeX = x.isFinite ? min(1, max(0, x)) : 0.5
        let safeY = y.isFinite ? min(20, max(0, y)) : 0.35
        var safeAngle = angle.isFinite ? angle.truncatingRemainder(dividingBy: 360) : 0
        if safeAngle > 180 { safeAngle -= 360 }
        if safeAngle < -180 { safeAngle += 360 }
        return MealWallPlacement(x: safeX, y: safeY, angle: safeAngle, zIndex: zIndex)
    }
}

struct MealPhoto: Identifiable {
    let id: UUID
    let savedAt: Date
    var image: UIImage
    var name: String? = nil
    var snapshot: MealSnapshot? = nil
    var imageVersion: String = ""
    var stickerPending: Bool = false
    /// 本地展示图文件 URL，供详情页按需加载 1024px 高清图。
    var displayImageURL: URL? = nil
    /// 来自当前营养修订版本的最新餐名（仅存在修订版本时填充）。
    var revisedName: String? = nil
    /// 列表投影的识别失败或挂起标记，避免列表页逐条查询详情修订记录。
    var recognitionFailed: Bool = false
    var displayAssetID: UUID? = nil
    var isDisplayLocalReady: Bool = true
    var isSyncedFromRemote: Bool = false
    var mealLocalDate: String = ""
    var mealTimezone: String = MealLocalDateFormatter.recordingTimezoneIdentifier()
    var photoTakenAt: Date? = nil
    var edible: Bool? = nil
    var imageRecognitionStatus: String? = nil
    var platedArtwork: PlatedArtworkRequest? = nil
    var showsOriginalSticker = false
    var originalStickerRequest: OriginalStickerRequest?
    var wallPlacement: MealWallPlacement? = nil

    var derivedArtworkRequest: (any DerivedArtworkRequest)? {
        if let platedArtwork { return platedArtwork }
        return originalStickerRequest
    }
}

struct MealPhotoPage {
    let photos: [MealPhoto]
    let nextOffset: Int?
}

@Model
final class MealRecord {
    #Index<MealRecord>([\.mealLocalDate])
    @Attribute(.unique) var id: UUID
    var mealDate: Date
    var mealLocalDate: String
    var mealTimezone: String
    var photoTakenAt: Date?
    var edible: Bool?
    var blocksAutomaticAnalysisSync: Bool = false
    var createdAt: Date
    var updatedAt: Date
    var sourceKind: String
    var currentSnapshotID: UUID?
    var imageRecognitionStatus: String?
    var recognitionInputRole: String?
    var pendingStickerBounds: Data?
    var wallPlacementData: Data?
    var serverRevision: Int?
    var serverSyncSeq: Int64?
    var syncedTitle: String?
    var isSyncedFromRemote: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \MealInitialInputRecord.meal) var initialInputs: [MealInitialInputRecord] = []
    @Relationship(deleteRule: .cascade, inverse: \MealImageRecord.meal) var images: [MealImageRecord] = []
    @Relationship(deleteRule: .cascade, inverse: \MealRecognitionRecord.meal) var recognitions: [MealRecognitionRecord] = []
    @Relationship(deleteRule: .cascade, inverse: \MealNutritionAnalysisRecord.meal) var nutritionAnalyses: [MealNutritionAnalysisRecord] = []
    @Relationship(deleteRule: .cascade, inverse: \MealEditRecord.meal) var edits: [MealEditRecord] = []
    init(id: UUID = UUID(), mealDate: Date, sourceKind: String = "image", createdAt: Date = .now,
         mealLocalDate: String? = nil,
         mealTimezone: String = MealLocalDateFormatter.recordingTimezoneIdentifier(), photoTakenAt: Date? = nil) {
        self.id = id; self.mealDate = mealDate; self.sourceKind = sourceKind
        self.createdAt = createdAt; self.updatedAt = createdAt
        let timeZone = TimeZone(identifier: mealTimezone) ?? .autoupdatingCurrent
        self.mealLocalDate = mealLocalDate ?? MealLocalDateFormatter.localDateString(for: mealDate, timeZone: timeZone)
        self.mealTimezone = mealTimezone
        self.photoTakenAt = photoTakenAt
    }
}

@Model
final class MealInitialInputRecord {
    @Attribute(.unique) var id: UUID
    var meal: MealRecord?
    var sourceKind: String
    var imageID: UUID?
    var payload: Data
    var formatVersion: Int
    var status: String
    var requestID: UUID?
    var errorCode: String?
    var createdAt: Date
    init(sourceKind: String, payload: Data) {
        id = UUID(); self.sourceKind = sourceKind; self.payload = payload
        formatVersion = 1; status = "pending"; createdAt = .now
    }
}

@Model
final class MealImageRecord {
    @Attribute(.unique) var id: UUID
    var meal: MealRecord?
    var role: String
    var fileName: String
    var mediaAssetID: UUID?
    var sha256: String?
    var mimeType: String?
    var byteSize: Int?
    var width: Int?
    var height: Int?
    var localFileReady: Bool = true
    var createdAt: Date
    init(role: String, fileName: String) {
        id = UUID(); self.role = role; self.fileName = fileName; createdAt = .now
    }
}

@Model
final class MealRecognitionRecord {
    @Attribute(.unique) var id: UUID
    var meal: MealRecord?
    var imageID: UUID?
    var kind: String
    var payload: Data
    var payloadVersion: String
    var promptVersion: String?
    var createdAt: Date
    init(payload: Data) {
        id = UUID(); kind = "objectPlating"; self.payload = payload; payloadVersion = "1"; createdAt = .now
    }
}

@Model
final class MealNutritionAnalysisRecord {
    @Attribute(.unique) var id: UUID
    var meal: MealRecord?
    var version: Int
    var previousSnapshotID: UUID?
    var formatVersion: Int
    var payload: Data
    var totalsPayload: Data?
    var provider: String?
    var modelName: String?
    var promptVersion: String?
    var createdAt: Date
    init(version: Int, previousSnapshotID: UUID?, payload: Data, provider: String?, modelName: String?, promptVersion: String?) {
        id = UUID(); self.version = version; self.previousSnapshotID = previousSnapshotID
        formatVersion = MealNutritionSnapshot.formatVersion; self.payload = payload; self.provider = provider
        self.modelName = modelName; self.promptVersion = promptVersion; createdAt = .now
    }
}

@Model
final class MealEditRecord {
    @Attribute(.unique) var id: UUID
    var meal: MealRecord?
    var text: String
    var status: String
    var baseSnapshotID: UUID
    var resultSnapshotID: UUID?
    var requestID: UUID?
    var response: Data?
    var errorCode: String?
    var createdAt: Date
    var updatedAt: Date
    var isSyncedFromRemote: Bool = false
    var serverEditID: UUID?
    var serverJobID: UUID?
    var failureMessage: String?
    init(text: String, baseSnapshotID: UUID, requestID: UUID?) {
        id = UUID(); self.text = text; status = "running"; self.baseSnapshotID = baseSnapshotID
        self.requestID = requestID; let now = Date(); createdAt = now; updatedAt = now
    }
}

struct MealStoredRevision: Equatable {
    let id: UUID
    let version: Int
    let payload: Data
    let createdAt: Date
}

struct MealStoredEdit: Identifiable {
    let id: UUID
    let text: String
    let status: String
    let baseSnapshotID: UUID
    let resultSnapshotID: UUID?
    let requestID: UUID?
    let response: Data?
    let errorCode: String?
    let failureMessage: String?
    let createdAt: Date
    let updatedAt: Date
}

struct MealEditRequest {
    let editID: UUID
    let requestID: UUID
    let base: MealStoredRevision
    let text: String
}

@MainActor
protocol MealRevisionStoring {
    func currentRevision(for mealID: UUID) throws -> MealStoredRevision?
    func initialRevision(for mealID: UUID) throws -> MealStoredRevision?
    func revision(for mealID: UUID, id: UUID) throws -> MealStoredRevision?
    func edits(for mealID: UUID) throws -> [MealStoredEdit]
    func beginEdit(mealID: UUID, text: String) throws -> MealEditRequest
    func retryEdit(mealID: UUID, editID: UUID) throws -> MealEditRequest
    func finishEdit(mealID: UUID, editID: UUID, requestID: UUID, baseSnapshotID: UUID,
                    response: Data, snapshot: Data?, provider: String?, model: String?, promptVersion: String?) throws -> Bool
    func failEdit(mealID: UUID, editID: UUID, requestID: UUID, baseSnapshotID: UUID, errorCode: String) throws -> Bool
    func saveInitialRevision(mealID: UUID, payload: Data, provider: String?, model: String?, promptVersion: String?) throws -> Bool
}

@MainActor
protocol MealPhotoStoring {
    func save(_ photo: PhotoCaptureResult, on date: Date) async throws
    func delete(id: UUID) throws
    func photos(on date: Date, calendar: Calendar) async throws -> [MealPhoto]
    func photoPage(on date: Date, calendar: Calendar, offset: Int, limit: Int) async throws -> MealPhotoPage
    func recordedDates() throws -> [Date]
    func recordedDates(in calendar: Calendar) throws -> [Date]
    func performDeferredMaintenance() async
}

extension MealPhotoStoring {
    func recordedDates() throws -> [Date] { [] }
    func recordedDates(in calendar: Calendar) throws -> [Date] { try recordedDates() }
    func performDeferredMaintenance() async {}

    func photoPage(on date: Date, calendar: Calendar, offset: Int, limit: Int) async throws -> MealPhotoPage {
        let all = try await photos(on: date, calendar: calendar)
        let start = min(max(offset, 0), all.count)
        let end = min(start + max(limit, 1), all.count)
        return MealPhotoPage(photos: Array(all[start..<end]), nextOffset: end < all.count ? end : nil)
    }
}

/// 食记内容独立于来源食谱；读写始终使用本地快照。
@MainActor
protocol MealSnapshotStoring {
    func snapshot(for id: UUID) throws -> MealSnapshot?
    func saveSnapshot(_ snapshot: MealSnapshot, for id: UUID) throws
    func foregroundData(for id: UUID) async throws -> Data
    func recognitionData(for id: UUID) async throws -> Data
    func recognitionStatus(for id: UUID) throws -> String?
    func setRecognitionStatus(_ status: String, for id: UUID) throws
}

extension MealSnapshotStoring {
    func foregroundData(for id: UUID) async throws -> Data { throw CocoaError(.fileNoSuchFile) }
    func recognitionData(for id: UUID) async throws -> Data { try await foregroundData(for: id) }
    func recognitionStatus(for id: UUID) throws -> String? { nil }
    func setRecognitionStatus(_ status: String, for id: UUID) throws {}
}

struct MealPlatingRecord: Codable, Sendable {
    var recognition: ObjectRecognition? = nil
    var foregroundID: UUID? = nil
    var disabled: Bool = false
    var vesselID: String? = nil
    var placement: PlatePlacement? = nil
}

@MainActor
protocol MealPlatingStoring {
    func platingRecord(for id: UUID) throws -> MealPlatingRecord?
    func platingForeground(for id: UUID) async throws -> (UUID, Data)
    func platingForegroundPath(for id: UUID) throws -> String
    func savePlatingRecognition(_ recognition: ObjectRecognition, foregroundID: UUID, for id: UUID) throws -> Bool
    func replacePlatingPhoto(display: Data, foreground: Data?, for id: UUID) async throws
    func platingAssets(for id: UUID) async throws -> (String, Data?)
    func savePlating(_ result: PhotoCaptureResult, expectedDisplay: String, for id: UUID) async throws
}

@MainActor
protocol MealDisplayPhotoStoring {
    func replaceDisplayPhoto(_ data: Data, for id: UUID) async throws
}

/// 贴纸加工状态随已确认食记保存，重启后可继续生成。
@MainActor
protocol MealStickerStoring {
    func pendingSticker(for id: UUID) async throws -> (Data, CGRect)?
    func saveSticker(_ data: Data, for id: UUID) async throws
}

@MainActor
struct UnavailableMealPhotoStore: MealPhotoStoring {
    func save(_ photo: PhotoCaptureResult, on date: Date) async throws {
        throw CocoaError(.fileWriteUnknown)
    }

    func photos(on date: Date, calendar: Calendar) async throws -> [MealPhoto] {
        throw CocoaError(.fileReadUnknown)
    }

    func delete(id: UUID) throws { throw CocoaError(.fileWriteUnknown) }
}

@MainActor
protocol MealRecipeStoring {
    func saveRecipe(snapshot: MealSnapshot, images: [String: Data], on date: Date,
                    platingPayload: Data?, promptVersion: String?) async throws
    func createRecipe(snapshot: MealSnapshot, images: [String: Data], on date: Date,
                      platingPayload: Data?, promptVersion: String?,
                      vesselID: String?, platePlacement: PlatePlacement?) async throws -> UUID
    func hasRecipe(sourceRecipeID: UUID, on date: Date, calendar: Calendar) throws -> Bool
}

struct RecipeMealAnalysis {
    let status: String
    let inputJSON: String
    let inputRevision: Int
    let requestID: UUID?
    let resultJSON: String?
    let promptVersion: String?
    let provider: String?
    let model: String?
}

@MainActor
protocol MealRecipeNutritionStoring {
    func recipeNutritionAnalysis(for id: UUID) throws -> RecipeMealAnalysis?
    func startRecipeNutritionAnalysis(for id: UUID, requestID: UUID) throws -> RecipeMealAnalysis?
    func finishRecipeNutritionAnalysis(for id: UUID, requestID: UUID, inputRevision: Int,
        rawJSON: String, promptVersion: String, provider: String, model: String) throws -> Bool
    func failRecipeNutritionAnalysis(for id: UUID, requestID: UUID, inputRevision: Int, errorCode: String) throws -> Bool
}

@MainActor
protocol MealProcessLogging {
    func logPreparationAndCooking(for id: UUID)
}

/// 按日期区间读取最新营养修订快照，供饮食均衡与周统计聚合（不加载图片）。
@MainActor
protocol MealBalanceStoring {
    func balanceSources(fromLocalDate start: String, toExclusiveLocalDate end: String) throws -> [MealBalanceSource]
}

@MainActor
protocol MealWallPlacementStoring {
    func updateWallPlacement(_ placement: MealWallPlacement, for id: UUID) throws
}



struct MealSyncExportRecord {
    struct Image {
        let role: String
        let fileName: String
        let mediaAssetID: UUID?
        let localFileReady: Bool
    }
    let serverRevision: Int?
    let pendingSticker: Bool
    let images: [Image]
    let payload: MealSyncPayloadDTO?
}

@MainActor
protocol MealSyncStoring {
    func mealSyncExport(for id: UUID) throws -> MealSyncExportRecord?
    func mealSyncPayload(for id: UUID) throws -> MealSyncPayloadDTO?
    func syncedMealImageMetadata(for id: UUID) throws -> [MealSyncImage]
    func updateImageMediaMetadata(mealID: UUID, role: String, assetID: UUID, sha256: String,
                                  mimeType: String, byteSize: Int, width: Int, height: Int) throws
    func markImageLocalReady(mealID: UUID, role: String, fileName: String) throws
    func withSyncPage(_ write: () throws -> Void, afterCommit: (@escaping () -> Void) -> Void) throws
    func syncMealRevision(for id: UUID) throws -> Int?
    func syncMealDate(for id: UUID) throws -> String?
    func syncMealDates() throws -> Set<String>
    func applyMergedMeal(entityId: UUID, revision: Int, data: MealSyncServerDataDTO) throws
    func applySyncedMeal(entityId: UUID, revision: Int, data: MealSyncServerDataDTO) throws
    func applySyncedMealDeletion(entityId: UUID) throws
    func updateMealServerRevision(entityId: UUID, revision: Int) throws
}

@MainActor
extension MealSyncStoring {
    func syncedMealImageMetadata(for id: UUID) throws -> [MealSyncImage] { [] }
}
