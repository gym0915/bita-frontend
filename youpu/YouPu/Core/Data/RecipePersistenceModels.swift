/**
 * [INPUT]: 依赖食谱值模型、灶单与 SwiftData。
 * [OUTPUT]: 提供持久化模型、迁移版本和食谱 JSON 载荷。
 * [POS]: 食谱 JSON 载荷保存服务端版本、照片绑定和摆盘状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import SwiftData

@Model
final class RecipePersistentModel {
    /// V1 菜谱的稳定 UUID。
    @Attribute(.unique) var id: UUID
    /// V1 菜谱名称。
    var name: String
    /// V1 列表简介。
    var summary: String?
    /// V1 单值菜谱分类。
    var category: String?
    /// V1 建议份数。
    var servings: Int?
    /// 菜谱创建时间。
    var createdAt: Date
    /// 菜谱最近更新时间。
    var updatedAt: Date

    /// 按 kind 与 position 保存的 V1 食材及调味料。
    @Relationship(deleteRule: .cascade)
    var items: [RecipeItemPersistentModel]

    /// 按 kind 与 position 保存的 V1 有序文本内容。
    @Relationship(deleteRule: .cascade)
    var textEntries: [RecipeTextPersistentModel]

    init(recipe: Recipe) {
        id = recipe.id
        name = recipe.name
        summary = nil
        category = recipe.category
        servings = recipe.servings.estimatedPeople.map(Int.init)
        createdAt = recipe.createdAt
        updatedAt = recipe.updatedAt
        items = []
        textEntries = []
        replaceOrderedValues(with: recipe)
    }

    private func replaceOrderedValues(with recipe: Recipe) {
        items = recipe.ingredients.enumerated().map {
            .init(id: $0.element.id, kind: RecipeItemKind.ingredient.rawValue,
                  position: $0.offset, name: $0.element.name, amount: $0.element.displayAmount)
        }
        func models(_ values: [(UUID, String)], kind: RecipeTextEntryKind) -> [RecipeTextPersistentModel] {
            values.enumerated().map { .init(id: $0.element.0, kind: kind.rawValue, position: $0.offset, text: $0.element.1) }
        }
        textEntries = models(recipe.tools.map { ($0.id, $0.name) }, kind: .tool)
            + models(recipe.preparation.map { ($0.id, $0.details) }, kind: .preparationStep)
            + models(recipe.steps.map { ($0.id, $0.details) }, kind: .cookingStep)
            + models(recipe.tips.map { (UUID(), $0) }, kind: .tip)
    }

}

@Model
final class RecipeItemPersistentModel {
    /// 食材或调味料行的稳定 UUID。
    @Attribute(.unique) var id: UUID
    /// 区分食材与调味料的类型标记。
    var kind: String
    /// 同类行中的显示顺序，从 0 开始。
    var position: Int
    /// 食材或调味料名称。
    var name: String
    /// V1 合并保存的自由文本用量。
    var amount: String?

    init(id: UUID, kind: String, position: Int, name: String, amount: String?) {
        self.id = id
        self.kind = kind
        self.position = position
        self.name = name
        self.amount = amount
    }
}

@Model
final class RecipeTextPersistentModel {
    /// 文本行的稳定 UUID。
    @Attribute(.unique) var id: UUID
    /// 区分酱料、器具、备菜、烹饪步骤和提示的类型标记。
    var kind: String
    /// 同类行中的显示顺序，从 0 开始。
    var position: Int
    /// V1 有序文本内容。
    var text: String

    init(id: UUID, kind: String, position: Int, text: String) {
        self.id = id
        self.kind = kind
        self.position = position
        self.text = text
    }
}

private enum RecipeItemKind: String {
    case ingredient
    case seasoning
}

private enum RecipeTextEntryKind: String {
    case sauce
    case tool
    case preparationStep
    case cookingStep
    case tip
}

struct RecipePersistencePayload: Codable {
    var serverRevision: Int? = nil
    var sourceContentID: String? = nil
    var review: [RecipeDraft.ReviewItem]? = nil
    var plateSeedID: UUID? = nil
    var syncedImages: [MealSyncImage]?
    var foregroundRole: MediaPurpose?
    var platingDisabled: Bool?
    var vesselID: String?
    var id: UUID
    var name: String
    var imagePath: String?
    var originalImagePath: String?
    var croppedImagePath: String?
    var foregroundImagePath: String?
    var visionStickerImagePath: String?
    var pendingStickerBounds: CGRect?
    var foodImagePath: String?
    var platePlacement: PlatePlacement?
    var platableAnalysis: Recipe.PlatableAnalysis?
    var cuisineTags: [String]
    var category: String?
    var emoji: String?
    var season: [String]
    var cookingMethods: [String]
    var difficulty: String
    var time: Recipe.Time
    var servings: Recipe.Servings
    var equipment: [Recipe.Equipment]
    var ingredients: [Recipe.Ingredient]
    var flavor: Recipe.Flavor
    var searchTags: [String]
    var tools: [Recipe.Tool]
    var preparation: [Recipe.Preparation]
    var steps: [Recipe.CookingStep]
    var tips: [String]
    var createdAt: Date
    var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case serverRevision, sourceContentID, review, plateSeedID, vesselID, id
        case syncedImages, foregroundRole, platingDisabled
        case name, imagePath, originalImagePath, croppedImagePath, foregroundImagePath, visionStickerImagePath
        case pendingStickerBounds, foodImagePath, platePlacement, platableAnalysis, cuisineTags, category
        case emoji, season, cookingMethods, difficulty, time, servings
        case equipment, ingredients, flavor, searchTags, tools, preparation
        case steps, tips, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        serverRevision = try values.decodeIfPresent(Int.self, forKey: .serverRevision)
        sourceContentID = try values.decodeIfPresent(String.self, forKey: .sourceContentID)
        review = try values.decodeIfPresent([RecipeDraft.ReviewItem].self, forKey: .review)
        plateSeedID = try values.decodeIfPresent(UUID.self, forKey: .plateSeedID)
        syncedImages = try values.decodeIfPresent([MealSyncImage].self, forKey: .syncedImages)
        foregroundRole = try values.decodeIfPresent(MediaPurpose.self, forKey: .foregroundRole)
        platingDisabled = try values.decodeIfPresent(Bool.self, forKey: .platingDisabled)
        vesselID = try values.decodeIfPresent(String.self, forKey: .vesselID)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        imagePath = try values.decodeIfPresent(String.self, forKey: .imagePath)
        originalImagePath = try values.decodeIfPresent(String.self, forKey: .originalImagePath)
        croppedImagePath = try values.decodeIfPresent(String.self, forKey: .croppedImagePath)
        foregroundImagePath = try values.decodeIfPresent(String.self, forKey: .foregroundImagePath)
        visionStickerImagePath = try values.decodeIfPresent(String.self, forKey: .visionStickerImagePath)
        pendingStickerBounds = try values.decodeIfPresent(CGRect.self, forKey: .pendingStickerBounds)
        foodImagePath = try values.decodeIfPresent(String.self, forKey: .foodImagePath)
        platePlacement = try values.decodeIfPresent(PlatePlacement.self, forKey: .platePlacement)
        platableAnalysis = try values.decodeIfPresent(Recipe.PlatableAnalysis.self, forKey: .platableAnalysis)
        cuisineTags = try values.decode([String].self, forKey: .cuisineTags)
        category = try values.decodeIfPresent(String.self, forKey: .category)
        emoji = try values.decodeIfPresent(String.self, forKey: .emoji)
        season = try values.decode([String].self, forKey: .season)
        cookingMethods = try values.decode([String].self, forKey: .cookingMethods)
        difficulty = try values.decode(String.self, forKey: .difficulty)
        time = try values.decode(Recipe.Time.self, forKey: .time)
        servings = try values.decode(Recipe.Servings.self, forKey: .servings)
        equipment = try values.decode([Recipe.Equipment].self, forKey: .equipment)
        ingredients = try values.decode([Recipe.Ingredient].self, forKey: .ingredients)
        flavor = try values.decode(Recipe.Flavor.self, forKey: .flavor)
        searchTags = try values.decode([String].self, forKey: .searchTags)
        tools = try values.decode([Recipe.Tool].self, forKey: .tools)
        preparation = try values.decode([Recipe.Preparation].self, forKey: .preparation)
        steps = try values.decode([Recipe.CookingStep].self, forKey: .steps)
        tips = try values.decode([String].self, forKey: .tips)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        updatedAt = try values.decode(Date.self, forKey: .updatedAt)
    }

    init(recipe: Recipe) {
        id = recipe.id
        name = recipe.name
        serverRevision = recipe.serverRevision
        sourceContentID = recipe.sourceContentID
        review = recipe.review
        plateSeedID = recipe.plateSeedID
        syncedImages = recipe.syncedImages
        foregroundRole = recipe.foregroundRole
        platingDisabled = recipe.platingDisabled
        vesselID = recipe.vesselID
        imagePath = recipe.imagePath
        originalImagePath = recipe.originalImagePath
        croppedImagePath = recipe.croppedImagePath
        foregroundImagePath = recipe.foregroundImagePath
        visionStickerImagePath = recipe.visionStickerImagePath
        pendingStickerBounds = recipe.pendingStickerBounds
        foodImagePath = recipe.foodImagePath
        platePlacement = recipe.platePlacement
        platableAnalysis = recipe.platableAnalysis
        cuisineTags = recipe.cuisineTags
        category = recipe.category
        emoji = recipe.emoji
        season = recipe.season
        cookingMethods = recipe.cookingMethods
        difficulty = recipe.difficulty
        time = recipe.time
        servings = recipe.servings
        equipment = recipe.equipment
        ingredients = recipe.ingredients
        flavor = recipe.flavor
        searchTags = recipe.searchTags
        tools = recipe.tools
        preparation = recipe.preparation
        steps = recipe.steps
        tips = recipe.tips
        createdAt = recipe.createdAt
        updatedAt = recipe.updatedAt
    }

    func recipe() -> Recipe {
        var result = Recipe(
            id: id,
            name: name,
            imagePath: imagePath,
            originalImagePath: originalImagePath,
            croppedImagePath: croppedImagePath,
            vesselID: vesselID,
            foodImagePath: foodImagePath,
            platePlacement: platePlacement,
            cuisineTags: cuisineTags,
            category: category ?? "other",
            season: season,
            cookingMethods: cookingMethods,
            difficulty: difficulty,
            time: time,
            servings: servings,
            equipment: equipment,
            ingredients: ingredients,
            flavor: flavor,
            searchTags: searchTags,
            tools: tools,
            preparation: preparation,
            steps: steps,
            tips: tips,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        result.serverRevision = serverRevision
        result.sourceContentID = sourceContentID
        result.review = review
        result.plateSeedID = plateSeedID
        result.syncedImages = syncedImages ?? []
        result.foregroundRole = foregroundRole
        result.platingDisabled = platingDisabled ?? false
        result.emoji = emoji
        result.foregroundImagePath = foregroundImagePath
        result.visionStickerImagePath = visionStickerImagePath
        result.pendingStickerBounds = pendingStickerBounds
        result.platableAnalysis = platableAnalysis
        return result
    }
}

@Model
final class RecipeV2PersistentModel {
    /// V2 快照对应的正式菜谱 UUID。
    @Attribute(.unique) var recipeID: UUID
    /// 独立持久化 DTO 的 Codable 数据。
    var payload: Data

    init(recipeID: UUID, payload: Data) {
        self.recipeID = recipeID
        self.payload = payload
    }
}

/// 菜谱轻量级数据库索引表：
/// 将分类、名称、时间、搜索关键词与待处理贴纸状态提取为 SQLite 独立列，
/// 使首页分类统计、分类筛选与排序直接在数据库层完成，避免全表反序列化完整 JSON。
@Model
final class RecipeIndexPersistentModel {
    @Attribute(.unique) var recipeID: UUID
    var name: String
    var category: String
    var createdAt: Date
    var updatedAt: Date
    var imagePath: String?
    var hasPendingSticker: Bool
    var searchTokens: String

    init(recipe: Recipe) {
        recipeID = recipe.id
        name = recipe.name
        category = recipe.category
        createdAt = recipe.createdAt
        updatedAt = recipe.updatedAt
        imagePath = recipe.imagePath
        hasPendingSticker = recipe.pendingStickerBounds != nil
        searchTokens = ([recipe.name] + recipe.searchTags).joined(separator: "\n")
    }

    func update(from recipe: Recipe) {
        name = recipe.name
        category = recipe.category
        createdAt = recipe.createdAt
        updatedAt = recipe.updatedAt
        imagePath = recipe.imagePath
        hasPendingSticker = recipe.pendingStickerBounds != nil
        searchTokens = ([recipe.name] + recipe.searchTags).joined(separator: "\n")
    }
}

enum RecipeSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static let models: [any PersistentModel.Type] = [
        RecipePersistentModel.self,
        RecipeItemPersistentModel.self,
        RecipeTextPersistentModel.self,
    ]
}

enum RecipeSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static let models: [any PersistentModel.Type] = [
        RecipePersistentModel.self,
        RecipeItemPersistentModel.self,
        RecipeTextPersistentModel.self,
        RecipeV2PersistentModel.self,
    ]
}

enum RecipeSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static let models: [any PersistentModel.Type] = [
        RecipePersistentModel.self,
        RecipeItemPersistentModel.self,
        RecipeTextPersistentModel.self,
        RecipeV2PersistentModel.self,
        CookingListPersistentModel.self,
    ]
}

enum RecipeSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static let models: [any PersistentModel.Type] = [
        RecipePersistentModel.self,
        RecipeItemPersistentModel.self,
        RecipeTextPersistentModel.self,
        RecipeV2PersistentModel.self,
        CookingListPersistentModel.self,
        RecipeGenerationTaskPersistentModel.self,
    ]
}

/// 物理版本只增加升级标记表；既有模型的存储属性保持不变。
enum RecipeSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static let models: [any PersistentModel.Type] = RecipeSchemaV4.models + [RecipeDataUpgradePersistentModel.self]
}

/// 物理版本新增菜谱轻量索引表，支持数据库层分类筛选、排序与统计；V5 -> V6 纯轻量级自动迁移。
enum RecipeSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)
    static let models: [any PersistentModel.Type] = RecipeSchemaV5.models + [RecipeIndexPersistentModel.self]
}

@Model
final class RecipeDataUpgradePersistentModel {
    @Attribute(.unique) var key: String

    init(key: String) { self.key = key }
}

/// 在仓储创建前执行。删除与标记一次提交，失败时下次启动仍会重试。
@MainActor
enum RecipeV16DataUpgrade {
    static let markerKey = "recipe-payload-v16-reset"

    static func performIfNeeded(
        container: ModelContainer,
        beforeSave: () throws -> Void = {}
    ) throws {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        guard try !context.fetch(FetchDescriptor<RecipeDataUpgradePersistentModel>())
            .contains(where: { $0.key == markerKey }) else { return }
        do {
            // 只解码任务；旧菜谱和灶单即使损坏，也可直接按记录删除。
            for stored in try context.fetch(FetchDescriptor<RecipeGenerationTaskPersistentModel>()) {
                var task = try JSONDecoder().decode(RecipeGenerationTaskRecord.self, from: stored.payload)
                if task.request.promptVersion != "recipe-draft-v16", task.status.isRecoverable {
                    task.status = .cancelled
                    task.updatedAt = .now
                    stored.payload = try JSONEncoder().encode(task)
                }
            }
            let recipes = try context.fetch(FetchDescriptor<RecipePersistentModel>())
            let attachedItems = Set(recipes.flatMap(\.items).map(\.persistentModelID))
            let attachedTexts = Set(recipes.flatMap(\.textEntries).map(\.persistentModelID))
            let orphanItems = try context.fetch(FetchDescriptor<RecipeItemPersistentModel>())
                .filter { !attachedItems.contains($0.persistentModelID) }
            let orphanTexts = try context.fetch(FetchDescriptor<RecipeTextPersistentModel>())
                .filter { !attachedTexts.contains($0.persistentModelID) }
            let payloads = try context.fetch(FetchDescriptor<RecipeV2PersistentModel>())
            let lists = try context.fetch(FetchDescriptor<CookingListPersistentModel>())
            // 先读取再删除；关联子项只走 cascade，避免再次读取待删项使 SwiftData 崩溃。
            recipes.forEach(context.delete)
            orphanItems.forEach(context.delete)
            orphanTexts.forEach(context.delete)
            payloads.forEach(context.delete)
            lists.forEach(context.delete)
            context.insert(RecipeDataUpgradePersistentModel(key: markerKey))
            try beforeSave()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

enum RecipeMigrationPlan: SchemaMigrationPlan {
    static let schemas: [any VersionedSchema.Type] = [
        RecipeSchemaV1.self,
        RecipeSchemaV2.self,
        RecipeSchemaV3.self,
        RecipeSchemaV4.self,
        RecipeSchemaV5.self,
        RecipeSchemaV6.self,
    ]
    static let stages: [MigrationStage] = [
        // 旧数据由 V16 启动事务清空，不再先转换为新的 payload。
        .lightweight(fromVersion: RecipeSchemaV1.self, toVersion: RecipeSchemaV2.self),
        .lightweight(fromVersion: RecipeSchemaV2.self, toVersion: RecipeSchemaV3.self),
        .lightweight(fromVersion: RecipeSchemaV3.self, toVersion: RecipeSchemaV4.self),
        .lightweight(fromVersion: RecipeSchemaV4.self, toVersion: RecipeSchemaV5.self),
        .lightweight(fromVersion: RecipeSchemaV5.self, toVersion: RecipeSchemaV6.self),
    ]
}

@Model
final class CookingListPersistentModel {
    /// 整份灶单使用固定标识，内容快照与完成状态原子地写入同一记录。
    @Attribute(.unique) var id: UUID
    var payload: Data

    init(id: UUID, payload: Data) {
        self.id = id
        self.payload = payload
    }
}
