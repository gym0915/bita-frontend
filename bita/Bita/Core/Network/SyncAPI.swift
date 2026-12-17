/**
 * [INPUT]: 依赖 BackendAPIClient、食谱 v1 内容和共用媒体摆盘契约。
 * [OUTPUT]: 提供同步推送、增量拉取、首屏引导和历史回填的请求与响应。
 * [POS]: 引导、回填和增量拉取共用服务端实体契约。历史回填游标保留原始时间字符串。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

protocol SyncAPIProviding: Sendable {
    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant) async throws -> SyncPushResponse
    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant) async throws -> SyncPullResponse
    func bootstrap(localDate: String, deadline: ContinuousClock.Instant) async throws -> SyncBootstrapResponse
    func backfillMeals(
        snapshotSyncSeq: Int64, query: MealBackfillQuery, deadline: ContinuousClock.Instant
    ) async throws -> MealBackfillResponse
    func backfillRecipes(
        snapshotSyncSeq: Int64, cursor: RecipeBackfillCursor?, limit: Int, deadline: ContinuousClock.Instant
    ) async throws -> RecipeBackfillResponse
}

extension SyncAPIProviding {
    func bootstrap(localDate: String, deadline: ContinuousClock.Instant) async throws -> SyncBootstrapResponse {
        throw BackendAPIError.notConfigured
    }

    func backfillMeals(
        snapshotSyncSeq: Int64, query: MealBackfillQuery, deadline: ContinuousClock.Instant
    ) async throws -> MealBackfillResponse {
        throw BackendAPIError.notConfigured
    }

    func backfillRecipes(
        snapshotSyncSeq: Int64, cursor: RecipeBackfillCursor?, limit: Int, deadline: ContinuousClock.Instant
    ) async throws -> RecipeBackfillResponse {
        throw BackendAPIError.notConfigured
    }
}

enum SyncEntityType: String, Codable, Sendable { case recipe, meal }
enum SyncOperation: String, Codable, Sendable { case upsert, delete }

struct SyncPushMutationDTO: Encodable, Sendable {
    let clientMutationId: UUID
    let entityType: SyncEntityType
    let entityId: UUID
    let operation: SyncOperation
    let baseRevision: Int
    let payload: RecipeDraft?
    let plateSeedId: UUID?
    var images: [MealSyncImageBinding] = []
    var plating: MealSyncPlating? = nil
    var pendingStickerBounds: MealSyncRect? = nil
    var mealPayload: MealSyncPayloadDTO? = nil

    private enum CodingKeys: String, CodingKey {
        case clientMutationId, entityType, entityId, operation, baseRevision, payload, plateSeedId
        case images, plating, pendingStickerBounds
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(clientMutationId.uuidString.lowercased(), forKey: .clientMutationId)
        try fields.encode(entityType, forKey: .entityType)
        try fields.encode(entityId.uuidString.lowercased(), forKey: .entityId)
        try fields.encode(operation, forKey: .operation)
        try fields.encode(baseRevision, forKey: .baseRevision)
        if operation == .upsert {
            if entityType == .meal {
                try fields.encode(mealPayload, forKey: .payload)
            } else {
                try fields.encode(payload, forKey: .payload)
                try fields.encode(plateSeedId?.uuidString.lowercased(), forKey: .plateSeedId)
                try fields.encode(images, forKey: .images)
                try fields.encode(plating, forKey: .plating)
                try fields.encode(pendingStickerBounds, forKey: .pendingStickerBounds)
            }
        }
    }
}

struct SyncPushRequest: Encodable, Sendable {
    let mutations: [SyncPushMutationDTO]
}

struct SyncServerRecipeRecord: Decodable, Sendable {
    let revision: Int
    let syncSeq: Int64
    let updatedAt: Date
    let deletedAt: Date?
    let plateSeedId: UUID?
    let data: RecipeDraft?
    let images: [MealSyncImage]
    let plating: MealSyncPlating?
    let pendingStickerBounds: MealSyncRect?

    init(revision: Int, syncSeq: Int64, updatedAt: Date, deletedAt: Date?, plateSeedId: UUID?,
         data: RecipeDraft?, images: [MealSyncImage] = [], plating: MealSyncPlating? = nil,
         pendingStickerBounds: MealSyncRect? = nil) {
        self.revision = revision
        self.syncSeq = syncSeq
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.plateSeedId = plateSeedId
        self.data = data
        self.images = images
        self.plating = plating
        self.pendingStickerBounds = pendingStickerBounds
    }

    private enum CodingKeys: String, CodingKey {
        case revision, syncSeq, updatedAt, deletedAt, plateSeedId, data
        case images, plating, pendingStickerBounds
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        revision = try fields.decode(Int.self, forKey: .revision)
        syncSeq = try fields.decode(Int64.self, forKey: .syncSeq)
        updatedAt = try fields.decode(Date.self, forKey: .updatedAt)
        deletedAt = try fields.decode(Date?.self, forKey: .deletedAt)
        plateSeedId = try fields.decode(UUID?.self, forKey: .plateSeedId)
        data = try fields.decode(RecipeDraft?.self, forKey: .data)
        images = try fields.decode([MealSyncImage].self, forKey: .images)
        plating = try fields.decode(MealSyncPlating?.self, forKey: .plating)
        pendingStickerBounds = try fields.decode(MealSyncRect?.self, forKey: .pendingStickerBounds)
    }
}

enum SyncRejectionReason: String, Decodable, Sendable {
    case notFound = "not_found"
    case entityOwnershipConflict = "entity_ownership_conflict"
    case invalidMediaReference = "invalid_media_reference"
}

struct SyncPushResultItem: Decodable, Sendable {
    enum Status: Sendable {
        case applied(revision: Int, syncSeq: Int64)
        case conflict(serverRecord: SyncServerRecipeRecord)
        case mealConflict(serverRecord: SyncServerMealRecord)
        case rejected(reason: SyncRejectionReason)
    }

    let clientMutationId: UUID
    let entityType: SyncEntityType
    let entityId: UUID
    let status: Status

    init(clientMutationId: UUID, entityType: SyncEntityType, entityId: UUID, status: Status) {
        self.clientMutationId = clientMutationId
        self.entityType = entityType
        self.entityId = entityId
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case clientMutationId, entityType, entityId, status, revision, syncSeq, serverRecord, reason
    }

    private enum WireStatus: String, Decodable { case applied, conflict, rejected }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        clientMutationId = try fields.decode(UUID.self, forKey: .clientMutationId)
        entityType = try fields.decode(SyncEntityType.self, forKey: .entityType)
        entityId = try fields.decode(UUID.self, forKey: .entityId)
        status = switch try fields.decode(WireStatus.self, forKey: .status) {
        case .applied:
            .applied(revision: try fields.decode(Int.self, forKey: .revision),
                     syncSeq: try fields.decode(Int64.self, forKey: .syncSeq))
        case .conflict:
            entityType == .meal
                ? .mealConflict(serverRecord: try fields.decode(SyncServerMealRecord.self, forKey: .serverRecord))
                : .conflict(serverRecord: try fields.decode(SyncServerRecipeRecord.self, forKey: .serverRecord))
        case .rejected:
            .rejected(reason: try fields.decode(SyncRejectionReason.self, forKey: .reason))
        }
    }
}

struct SyncPushResponse: Decodable, Sendable {
    let results: [SyncPushResultItem]
}

struct SyncPullChange: Decodable, Sendable {
    let entityType: SyncEntityType
    let entityId: UUID
    private let recipeRecord: SyncServerRecipeRecord?
    let mealRecord: SyncServerMealRecord?
    var record: SyncServerRecipeRecord { recipeRecord! }

    init(entityType: SyncEntityType, entityId: UUID, record: SyncServerRecipeRecord) {
        self.entityType = entityType
        self.entityId = entityId
        self.recipeRecord = record
        self.mealRecord = nil
    }

    init(entityId: UUID, mealRecord: SyncServerMealRecord) {
        entityType = .meal
        self.entityId = entityId
        recipeRecord = nil
        self.mealRecord = mealRecord
    }

    private enum CodingKeys: String, CodingKey { case entityType, entityId }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        entityType = try fields.decode(SyncEntityType.self, forKey: .entityType)
        entityId = try fields.decode(UUID.self, forKey: .entityId)
        if entityType == .meal {
            mealRecord = try SyncServerMealRecord(from: decoder)
            recipeRecord = nil
        } else {
            recipeRecord = try SyncServerRecipeRecord(from: decoder)
            mealRecord = nil
        }
    }
}

struct SyncPullResponse: Decodable, Sendable {
    let changes: [SyncPullChange]
    let nextCursor: Int64
    let hasMore: Bool
}

struct SyncMealEntry: Decodable, Sendable {
    let entityId: UUID
    let record: SyncServerMealRecord

    init(entityId: UUID, record: SyncServerMealRecord) {
        self.entityId = entityId
        self.record = record
    }

    private enum CodingKeys: String, CodingKey { case entityId }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        entityId = try fields.decode(UUID.self, forKey: .entityId)
        record = try SyncServerMealRecord(from: decoder)
    }
}

struct SyncRecipeEntry: Decodable, Sendable {
    let entityId: UUID
    let record: SyncServerRecipeRecord

    init(entityId: UUID, record: SyncServerRecipeRecord) {
        self.entityId = entityId
        self.record = record
    }

    private enum CodingKeys: String, CodingKey { case entityId }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        entityId = try fields.decode(UUID.self, forKey: .entityId)
        record = try SyncServerRecipeRecord(from: decoder)
    }
}

struct MealBackfillCursor: Codable, Equatable, Sendable {
    let beforeLocalDate: String
    var beforeMealDate: String?
    var beforeId: UUID?
}

struct RecipeBackfillCursor: Codable, Equatable, Sendable {
    let beforeUpdatedAt: String
    let beforeId: UUID
}

enum MealBackfillQuery: Equatable, Sendable {
    case page(cursor: MealBackfillCursor, limit: Int)
    case range(fromDate: String, toDate: String)
}

struct SyncBackfillPage<Cursor: Decodable & Sendable>: Decodable, Sendable {
    let hasMore: Bool
    let nextCursor: Cursor?
}

struct SyncBootstrapResponse: Decodable, Sendable {
    let snapshotSyncSeq: Int64
    let mealDates: [String]
    let meals: [SyncMealEntry]
    let mealsBackfill: SyncBackfillPage<MealBackfillCursor>
    let recipes: [SyncRecipeEntry]
    let recipesBackfill: SyncBackfillPage<RecipeBackfillCursor>
}

struct MealBackfillResponse: Decodable, Sendable {
    let meals: [SyncMealEntry]
    let hasMore: Bool
    let nextCursor: MealBackfillCursor?
}

struct RecipeBackfillResponse: Decodable, Sendable {
    let recipes: [SyncRecipeEntry]
    let hasMore: Bool
    let nextCursor: RecipeBackfillCursor?
}

extension BackendAPIClient: SyncAPIProviding {
    func push(_ request: SyncPushRequest, deadline: ContinuousClock.Instant = .now + .seconds(20)) async throws -> SyncPushResponse {
        try await authorized("sync/push", method: "POST", body: request, deadline: deadline)
    }

    func pull(cursor: Int64, limit: Int, deadline: ContinuousClock.Instant = .now + .seconds(20)) async throws -> SyncPullResponse {
        try await authorized("sync/pull", body: Optional<String>.none, query: [
            URLQueryItem(name: "cursor", value: String(cursor)),
            URLQueryItem(name: "limit", value: String(limit))
        ], deadline: deadline)
    }

    func bootstrap(
        localDate: String, deadline: ContinuousClock.Instant = .now + .seconds(20)
    ) async throws -> SyncBootstrapResponse {
        try await authorized("sync/bootstrap", body: Optional<String>.none, query: [
            URLQueryItem(name: "localDate", value: localDate),
            URLQueryItem(name: "mealDays", value: "7"),
            URLQueryItem(name: "recipeLimit", value: "30")
        ], deadline: deadline)
    }

    func backfillMeals(
        snapshotSyncSeq: Int64, query: MealBackfillQuery, deadline: ContinuousClock.Instant = .now + .seconds(20)
    ) async throws -> MealBackfillResponse {
        var items = [URLQueryItem(name: "snapshotSyncSeq", value: String(snapshotSyncSeq))]
        switch query {
        case let .page(cursor, limit):
            items.append(URLQueryItem(name: "beforeLocalDate", value: cursor.beforeLocalDate))
            items.append(URLQueryItem(name: "limit", value: String(limit)))
            switch (cursor.beforeMealDate, cursor.beforeId) {
            case let (date?, id?):
                items.append(URLQueryItem(name: "beforeMealDate", value: date))
                items.append(URLQueryItem(name: "beforeId", value: id.uuidString.lowercased()))
            case (nil, nil):
                break
            default:
                throw BackendAPIError.invalidResponse
            }
        case let .range(fromDate, toDate):
            items.append(URLQueryItem(name: "fromDate", value: fromDate))
            items.append(URLQueryItem(name: "toDate", value: toDate))
        }
        return try await authorized("sync/backfill/meals", body: Optional<String>.none, query: items, deadline: deadline)
    }

    func backfillRecipes(
        snapshotSyncSeq: Int64, cursor: RecipeBackfillCursor?, limit: Int, deadline: ContinuousClock.Instant = .now + .seconds(20)
    ) async throws -> RecipeBackfillResponse {
        var items = [
            URLQueryItem(name: "snapshotSyncSeq", value: String(snapshotSyncSeq)),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        if let cursor {
            items.append(URLQueryItem(name: "beforeUpdatedAt", value: cursor.beforeUpdatedAt))
            items.append(URLQueryItem(name: "beforeId", value: cursor.beforeId.uuidString.lowercased()))
        }
        return try await authorized("sync/backfill/recipes", body: Optional<String>.none, query: items, deadline: deadline)
    }
}
