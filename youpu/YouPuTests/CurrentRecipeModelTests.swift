/**
 * [INPUT]: 依赖食谱样本、领域模型、JSON 载荷和 SwiftData。
 * [OUTPUT]: 验证食谱映射、媒体摆盘同步契约与业务库行为。
 * [POS]: 当前食谱模型与旧载荷的测试入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import SwiftData
@testable import YouPu

struct RecipeV16ModelTests {
    @Test("食谱盘面保存在 JSON 载荷中，旧载荷按食谱 ID 选盘")
    func plateSeedPayloadRoundTrip() throws {
        var recipe = Recipe.fixtureLibrary[0]
        let seed = UUID()
        recipe.plateSeedID = seed
        let data = try JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))
        let payload = try JSONDecoder().decode(RecipePersistencePayload.self, from: data)
        #expect(payload.recipe().effectivePlateID == seed)

        var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "plateSeedID")
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        let legacyRecipe = try JSONDecoder().decode(RecipePersistencePayload.self, from: legacyData).recipe()
        #expect(legacyRecipe.plateSeedID == nil)
        #expect(legacyRecipe.effectivePlateID == recipe.id)
    }

    @Test("食谱同步恢复六个图片路径和摆盘状态", arguments: [MediaPurpose.foreground, .platingForeground])
    func recipeMediaRoundTrip(foreground: MediaPurpose) throws {
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        let seed = UUID()
        let vessel = try #require(UUID(uuidString: "11111111-ABCD-4000-8000-123456789ABC"))
        let placement = PlatePlacement(foodScale: 1.25, offsetX: -0.2, offsetY: 0.15, plateAngle: 30)
        let roles: [MediaPurpose] = [.display, .original, .crop, foreground, .visionSticker, .edible]
        let pathByRole = Dictionary(uniqueKeysWithValues: roles.map { ($0, "\($0.rawValue).png") })
        let images = roles.map {
            MealSyncImage(role: $0.rawValue, assetId: UUID(), sha256: String(repeating: "a", count: 64),
                mimeType: "image/png", byteSize: 32, width: 200, height: 100)
        }
        let foregroundID = try #require(images.first { $0.role == foreground.rawValue }?.assetId)
        let recognized = MealSyncRecognition(name: "食材", edible: true, language: "zh",
            isPlatable: true, subjectPoints: [.init(x: -0.1, y: 0.2), .init(x: 1.1, y: 0.8)],
            negativePoints: [.init(x: 1.2, y: -0.2)], foregroundCoordinates: .init(
                imageWidth: 200, imageHeight: 100, subjectPoints: [.init(x: 40, y: 20), .init(x: 160, y: 80)]))
        let record = SyncServerRecipeRecord(revision: 2, syncSeq: 3, updatedAt: .now, deletedAt: nil,
            plateSeedId: seed, data: draft, images: images, plating: .init(disabled: true,
                vesselId: vessel.uuidString, placement: placement, foregroundRole: foreground.rawValue,
                foregroundAssetId: foregroundID, recognition: recognized),
            pendingStickerBounds: .init(x: -0.2, y: 0.25, width: 2, height: 0.5))
        let recipe = try ServerRecipeMapper.recipe(entityId: UUID(), from: record, existing: nil, pathsByRole: pathByRole)
        #expect(recipe.plateSeedID == seed)
        #expect(recipe.vesselID == vessel.uuidString.lowercased())
        #expect(recipe.platePlacement == placement)
        #expect(recipe.platingDisabled)
        #expect(recipe.imagePath == "display.png")
        #expect(recipe.originalImagePath == "original.png")
        #expect(recipe.croppedImagePath == "crop.png")
        #expect(recipe.foregroundImagePath == pathByRole[foreground])
        #expect(recipe.visionStickerImagePath == "vision_sticker.png")
        #expect(recipe.foodImagePath == "edible.png")
        #expect(recipe.platableAnalysis?.subjectPoints == [[40, 20], [160, 20], [160, 80], [40, 80]])
        #expect(recipe.platableAnalysis?.negativePoints == [[999, 0]])

        let snapshot = try ServerRecipeMapper.toSnapshot(recipe)
        #expect(snapshot.images == images.map(\.binding))
        #expect(snapshot.plating?.foregroundAssetId == foregroundID)
        #expect(snapshot.plating?.foregroundRole == foreground.rawValue)
        #expect(snapshot.plating?.recognition?.subjectPoints.first?.x == 0)
        #expect(snapshot.plating?.recognition?.subjectPoints.last?.x == 1)
        #expect(snapshot.pendingStickerBounds == .init(x: 0, y: 0.25, width: 1, height: 0.5))

        let cleared = SyncServerRecipeRecord(revision: 3, syncSeq: 4, updatedAt: .now, deletedAt: nil,
            plateSeedId: seed, data: draft)
        let updated = try ServerRecipeMapper.recipe(entityId: recipe.id, from: cleared, existing: recipe)
        #expect(updated.plateSeedID == seed)
        #expect(updated.vesselID == nil)
        #expect(updated.platePlacement == nil)
        #expect(updated.platableAnalysis == nil)
        #expect(updated.pendingStickerBounds == nil)
        #expect(!updated.platingDisabled)
        #expect(updated.syncedImages.isEmpty)
        #expect(ServerRecipeMapper.imagePaths(updated).isEmpty)
    }

    @Test("食谱媒体和摆盘位于同步正文外层")
    func recipeMediaWireContract() throws {
        let seed = try #require(UUID(uuidString: "11111111-ABCD-4000-8000-123456789ABC"))
        let asset = try #require(UUID(uuidString: "22222222-ABCD-4000-8000-123456789ABC"))
        let mutation = SyncPushMutationDTO(clientMutationId: UUID(), entityType: .recipe,
            entityId: UUID(), operation: .upsert, baseRevision: 1,
            payload: try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data()),
            plateSeedId: seed, images: [.init(role: "vision_sticker", assetId: asset)])
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(mutation)) as? [String: Any])
        let content = try #require(object["payload"] as? [String: Any])
        let images = try #require(object["images"] as? [[String: String]])
        #expect(object["plateSeedId"] as? String == seed.uuidString.lowercased())
        #expect(images == [["role": "vision_sticker", "assetId": asset.uuidString.lowercased()]])
        #expect(object["plating"] is NSNull)
        #expect(object["pendingStickerBounds"] is NSNull)
        #expect(content["images"] == nil)
        #expect(content["plating"] == nil)
        #expect(content["pendingStickerBounds"] == nil)

        let decoder = JSONDecoder()
        let tombstone: [String: Any] = [
            "revision": 2, "syncSeq": 3, "updatedAt": 1000, "deletedAt": 1000,
            "plateSeedId": NSNull(), "images": [String](), "plating": NSNull(),
            "pendingStickerBounds": NSNull(), "data": NSNull()
        ]
        let record = try decoder.decode(SyncServerRecipeRecord.self,
            from: JSONSerialization.data(withJSONObject: tombstone))
        #expect(record.images.isEmpty)
        #expect(record.plating == nil)
        #expect(record.pendingStickerBounds == nil)
        for field in ["images", "plating", "pendingStickerBounds"] {
            var missing = tombstone
            missing.removeValue(forKey: field)
            let json = try JSONSerialization.data(withJSONObject: missing)
            #expect(throws: DecodingError.self) { try decoder.decode(SyncServerRecipeRecord.self, from: json) }
        }
    }

    @Test("生产 DTO 解码 V27 JSON")
    func completeDTO() throws {
        let data = try CurrentRecipeFixture.data()
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: data)
        #expect(try draft.validated() == draft)
        let encoded = try JSONEncoder().encode(draft)
        let output = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(output["category"] != nil)
        #expect(output["dish_categories"] == nil)
        #expect(output["scenario_tags"] == nil)
    }

    @Test("DTO 映射全部领域字段和原始顺序")
    func completeDomainMapping() throws {
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        let id = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
        let recipe = try Recipe(confirmedDraft: draft, id: id, timestamp: timestamp)
        #expect(recipe.id == id)
        #expect(recipe.name == draft.name)
        #expect(recipe.cuisineTags == draft.cuisineTags)
        #expect(recipe.category == draft.category)
        #expect(recipe.season == draft.season)
        #expect(recipe.cookingMethods == draft.cookingMethods)
        #expect(recipe.difficulty == draft.difficulty)
        #expect(recipe.tips == draft.tips)
        #expect(recipe.servings.stated == draft.servings.stated)
        #expect(recipe.servings.estimatedPeople == draft.servings.estimatedPeople)
        #expect(recipe.time.stated?.minutes == draft.time.stated?.minutes)
        #expect(recipe.time.stated?.text == draft.time.stated?.text)
        #expect(recipe.time.prepActiveMinutes == draft.time.prepActiveMinutes)
        #expect(recipe.time.prepWaitMinutes == draft.time.prepWaitMinutes)
        #expect(recipe.time.stepsActiveMinutes == draft.time.stepsActiveMinutes)
        #expect(recipe.time.stepsWaitMinutes == draft.time.stepsWaitMinutes)
        #expect(recipe.time.basis == draft.time.basis)
        #expect(recipe.createdAt == timestamp)
        #expect(recipe.updatedAt == timestamp)
        #expect(recipe.imagePath == nil)
        #expect(recipe.ingredients.count == draft.ingredients.count)
        #expect(Set(recipe.ingredients.map(\.id)).count == recipe.ingredients.count)
        for (value, source) in zip(recipe.ingredients, draft.ingredients) {
            #expect(value.name == source.name)
            #expect(value.category == source.category)
            #expect(value.uses.map(\.unit) == source.uses.map(\.unit))
            #expect(value.isEstimated == source.isEstimated)
            #expect(value.substitutes == source.substitutes)
            #expect(value.uses.map(\.at) == source.uses.map(\.at))
            #expect(value.uses.map(\.quantityValue) == source.uses.map(\.quantityValue))
            #expect(value.uses.map(\.anchor) == source.uses.map(\.anchor))
        }
        #expect(recipe.equipment.map(\.name) == draft.equipment.map(\.name))
        #expect(recipe.equipment.map(\.required) == draft.equipment.map(\.required))
        #expect(recipe.equipment.map(\.substitute) == draft.equipment.map(\.substitute))
        #expect(recipe.tools.map(\.name) == draft.tools.map(\.name))
        #expect(recipe.preparation.map(\.step) == draft.preparation.map(\.step))
        #expect(recipe.preparation.map(\.details) == draft.preparation.map(\.details))
        #expect(recipe.preparation.map(\.tips) == draft.preparation.map(\.tips))
        for (value, source) in zip(recipe.preparation, draft.preparation) {
            #expect(value.timers.map(\.label) == source.timers.map(\.label))
            #expect(value.timers.map(\.seconds) == source.timers.map(\.seconds))
            #expect(value.timers.map(\.text) == source.timers.map(\.text))
        }
        #expect(recipe.steps.map(\.order) == draft.steps.map(\.order))
        #expect(recipe.steps.map(\.step) == draft.steps.map(\.step))
        #expect(recipe.steps.map(\.details) == draft.steps.map(\.details))
        #expect(recipe.steps.map(\.tips) == draft.steps.map(\.tips))
        for (value, source) in zip(recipe.steps, draft.steps) {
            #expect(value.timers.map(\.label) == source.timers.map(\.label))
            #expect(value.timers.map(\.seconds) == source.timers.map(\.seconds))
            #expect(value.timers.map(\.text) == source.timers.map(\.text))
        }
        #expect(recipe.flavor.taste == draft.flavor.taste)
        #expect(recipe.flavor.mouthfeel == draft.flavor.mouthfeel)
    }

    @Test("V27 搜索标签由菜谱字段组装并去重")
    func generatedSearchTags() throws {
        var draft = RecipeDraft(name: "测试菜", ingredients: [.init(name: "食材")], steps: [.init(details: "制作")])
        draft.cuisineTags = ["川菜", "炒"]
        draft.category = "staples"
        draft.season = ["四季", "川菜"]
        draft.cookingMethods = ["saute", "steam", "unknown"]
        draft.difficulty = "简单"
        draft.flavor = .init(taste: "鲜", mouthfeel: nil)
        draft.equipment = [.init(name: "炒锅", substitute: "平底锅")]
        draft.tools = [.init(name: "刀")]
        draft.ingredients = [
            .init(name: "米", category: "grains_tubers"),
            .init(name: "豆腐", category: "legumes_soy"),
            .init(name: "青菜", category: "vegetables"),
            .init(name: "香菇", category: "mushrooms_algae"),
            .init(name: "牛肉", category: "red_meat"),
            .init(name: "鸡肉", category: "poultry"),
            .init(name: "虾", category: "seafood"),
            .init(name: "盐", category: "seasonings_spices"),
            .init(name: "米", category: "grains_tubers")
        ]
        let recipe = try Recipe(confirmedDraft: draft)
        #expect(recipe.searchTags == ["川菜", "炒", "主食", "四季", "蒸", "简单", "鲜", "炒锅", "米", "豆腐", "青菜", "香菇", "牛肉", "鸡肉", "虾"])
        let data = try JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))
        #expect(try JSONDecoder().decode(RecipePersistencePayload.self, from: data).recipe().searchTags == recipe.searchTags)
        let encoded = try JSONEncoder().encode(draft)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["search_tags"] == nil)
        object["search_tags"] = 123
        let withIgnoredTags = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(RecipeDraft.self, from: withIgnoredTags) == draft)
    }

    @Test("解码器忽略额外键，缺失非核心数组回退为空")
    func optionalArraysAndExtraKey() throws {
        let decoder = JSONDecoder()
        let original = try decoder.decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        #expect(try decoder.decode(RecipeDraft.self, from: CurrentRecipeResponseCase.extraKey.data()) == original)
        for variation in [CurrentRecipeResponseCase.emptyOptionalArrays, .missingOptionalArrays] {
            let draft = try decoder.decode(RecipeDraft.self, from: variation.data())
            #expect(draft.equipment.isEmpty)
            #expect(draft.tools.isEmpty)
            #expect(draft.tips.isEmpty)
        }
    }

    @Test("风味单值和缺失风味不编造另一种口味")
    func optionalFlavorValues() throws {
        var object = try CurrentRecipeFixture.object()
        object["flavor"] = ["taste": "麻辣", "mouthfeel": NSNull()] as [String: Any]
        let tasteOnly = try JSONDecoder().decode(RecipeDraft.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(tasteOnly.flavor.taste == "麻辣")
        #expect(tasteOnly.flavor.mouthfeel == nil)
        object.removeValue(forKey: "flavor")
        let absent = try JSONDecoder().decode(RecipeDraft.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(absent.flavor == .init())
        #expect(try Recipe(confirmedDraft: absent).flavor == .init())
    }

    @Test("生产 DTO 拒绝核心字段缺失、类型错误与损坏 JSON", arguments: [
        CurrentRecipeResponseCase.missingName, .missingIngredients, .missingSteps,
        .wrongIngredientsType, .wrongQuantityType, .missingUseUnit, .wrongUseUnitType, .malformedJSON, .truncatedJSON,
    ])
    func invalidResponses(variation: CurrentRecipeResponseCase) throws {
        let data = try variation.data()
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(RecipeDraft.self, from: data) }
    }

    @Test("四项净时间任一缺失都不能当作零", arguments: [
        "prep_active_minutes", "prep_wait_minutes", "steps_active_minutes", "steps_wait_minutes",
    ])
    func incompleteTime(key: String) throws {
        var object = try CurrentRecipeFixture.object()
        var time = try #require(object["time"] as? [String: Any])
        time.removeValue(forKey: key)
        object["time"] = time
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(try Recipe(confirmedDraft: draft).time.totalMinutes == nil)
    }

    @Test("合法零时间与小数值保持原值")
    func zeroAndFractionalNumbers() throws {
        var draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        draft.time = .init(prepActiveMinutes: 0, prepWaitMinutes: 0, stepsActiveMinutes: 0, stepsWaitMinutes: 0)
        #expect(try Recipe(confirmedDraft: draft).time.totalMinutes == 0)
        draft.time.stated = .init(minutes: 2.5, text: "两分半")
        draft.servings.estimatedPeople = 2.5
        let value = try Recipe(confirmedDraft: draft)
        #expect(value.time.totalMinutes == 2.5)
        #expect(value.servings.estimatedPeople == 2.5)
    }

    @Test("制作排序对同序号保持稳定，原始数组不改变")
    func stableStepOrdering() {
        let steps: [Recipe.CookingStep] = [
            .init(order: 3, details: "最后"), .init(order: 1, details: "先下锅"), .init(order: 1, details: "再翻炒"),
        ]
        let value = Recipe(name: "排序", steps: steps)
        #expect(value.orderedSteps.map(\.id) == [steps[1].id, steps[2].id, steps[0].id])
        #expect(value.steps == steps)
    }

    @Test("领域 Codable 值及 App 标识在快照往返后完整保留")
    func valueRoundTrip() throws {
        var value = try Recipe(confirmedDraft: JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data()))
        value.imagePath = "local-image.png"
        value.originalImagePath = "original.jpg"
        value.croppedImagePath = "cropped.jpg"
        let data = try JSONEncoder().encode(RecipePersistencePayload(recipe: value))
        #expect(try JSONDecoder().decode(RecipePersistencePayload.self, from: data).recipe() == value)
    }


}

@MainActor
struct RecipeV16PersistenceTests {
    private enum SimulatedInterruption: Error { case beforeCommit }

    private func container(at url: URL? = nil, version: Int = 5) throws -> ModelContainer {
        let type: any VersionedSchema.Type = switch version {
        case 1: RecipeSchemaV1.self
        case 2: RecipeSchemaV2.self
        case 3: RecipeSchemaV3.self
        case 4: RecipeSchemaV4.self
        default: RecipeSchemaV5.self
        }
        let schema = Schema(versionedSchema: type)
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration("V16Persistence", schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration("V16Persistence", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, migrationPlan: RecipeMigrationPlan.self, configurations: [configuration])
    }

    private func recipe(timestamp: Date = .now) throws -> Recipe {
        try Recipe(confirmedDraft: JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data()), timestamp: timestamp)
    }

    private func task(status: RecipeGenerationTaskStatus, version: String = "recipe-draft-v3") -> RecipeGenerationTaskRecord {
        RecipeGenerationTaskRecord(request: .init(
            sourceText: "保留用户原文", provider: "deepseek", modelName: "fixture",
            promptVersion: version, temperature: 0, maximumOutputTokens: 100
        ), status: status, attemptCount: 2, lastErrorKey: "fixture.error")
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "V16-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("菜谱仓储完整往返、更新、分类、排序和删除")
    func crud() throws {
        let container = try container()
        try RecipeV16DataUpgrade.performIfNeeded(container: container)
        let repositories: [any RecipeRepository] = [try SwiftDataRecipeRepository(container: container), InMemoryRecipeRepository()]
        var first = try recipe(timestamp: Date(timeIntervalSince1970: 100))
        first.category = "red_meat"
        var second = try recipe(timestamp: Date(timeIntervalSince1970: 200))
        second.category = "grains_tubers"
        for repository in repositories {
            try repository.save(first)
            try repository.save(second)
            #expect(try repository.recipe(id: first.id) == first)
            first.name += "更新"
            try repository.save(first)
            #expect(try repository.recipe(id: first.id) == first)
            #expect(try repository.recipes(matching: .init(category: "red_meat")) == [first])
            #expect(try repository.recipes().map(\.id) == [second.id, first.id])
            #expect(try repository.recipes(matching: .init(sort: .oldestFirst)).map(\.id) == [first.id, second.id])
            #expect(try repository.storageSummary().recipeCount == 2)
            try repository.delete(id: second.id)
            #expect(try repository.recipe(id: second.id) == nil)
            try repository.deleteAll()
            #expect(try repository.recipes().isEmpty)
        }
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<RecipePersistentModel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RecipeItemPersistentModel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RecipeTextPersistentModel>()) == 0)
    }

    @Test("编码失败保留已存菜谱与灶单，随后可以正常保存")
    func failedWrites() throws {
        let container = try container()
        let repository = try SwiftDataRecipeRepository(container: container)
        let lists = SwiftDataCookingListRepository(container: container)
        let original = try recipe()
        try repository.save(original)
        var list = CookingList()
        let added = list.add(recipe: original)
        #expect(added)
        try lists.save(list)
        var invalid = original
        invalid.name = "不应保存"
        invalid.ingredients[0].uses[0].quantityValue = .nan
        #expect(throws: RecipeRepositoryError.saveFailed) { try repository.save(invalid) }
        #expect(try repository.recipe(id: original.id) == original)
        list.dishes[0].ingredients = invalid.ingredients
        #expect(throws: CookingListRepositoryError.saveFailed) { try lists.save(list) }
        #expect(try lists.load().dishes[0].ingredients == original.ingredients)
        try repository.save(original)
        #expect(try repository.recipes() == [original])
    }

    @Test("V1 至 V5 旧磁盘库即使有 V14 标记也先清空记录再读 payload", arguments: [1, 2, 3, 4, 5])
    func oldDiskUpgrade(version: Int) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "recipes.store")
        do {
            let old = try container(at: url, version: version)
            let context = ModelContext(old)
            context.insert(RecipePersistentModel(recipe: try recipe()))
            if version >= 2 {
                context.insert(RecipeV2PersistentModel(recipeID: UUID(), payload: Data("invalid recipe".utf8)))
            }
            if version >= 3 {
                context.insert(CookingListPersistentModel(id: UUID(), payload: Data("invalid cooking list".utf8)))
            }
            if version >= 4 {
                let task = task(status: .running)
                context.insert(RecipeGenerationTaskPersistentModel(taskID: task.id, payload: try JSONEncoder().encode(task)))
            }
            if version == 5 {
                context.insert(RecipeDataUpgradePersistentModel(key: "recipe-payload-v14-reset"))
            }
            try context.save()
        }
        let current = try container(at: url)
        try RecipeV16DataUpgrade.performIfNeeded(container: current)
        let context = ModelContext(current)
        #expect(try context.fetchCount(FetchDescriptor<RecipePersistentModel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RecipeItemPersistentModel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RecipeTextPersistentModel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RecipeV2PersistentModel>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<CookingListPersistentModel>()) == 0)
        #expect(try SwiftDataRecipeRepository(container: current).recipes().isEmpty)
        #expect(try SwiftDataCookingListRepository(container: current).load() == CookingList())
        let markerKeys = try context.fetch(FetchDescriptor<RecipeDataUpgradePersistentModel>()).map(\.key)
        #expect(markerKeys.contains("recipe-payload-v16-reset"))
        if version == 5 { #expect(markerKeys.contains("recipe-payload-v14-reset")) }
        if version >= 4 {
            let stored = try #require(context.fetch(FetchDescriptor<RecipeGenerationTaskPersistentModel>()).first)
            let cancelled = try JSONDecoder().decode(RecipeGenerationTaskRecord.self, from: stored.payload)
            #expect(cancelled.status == .cancelled)
            #expect(cancelled.request.sourceText == "保留用户原文")
        }
    }

    @Test("升级取消所有非 V16 可恢复任务，保留原文及终态")
    func taskCancellation() throws {
        let container = try container()
        let store = SwiftDataRecipeGenerationTaskStore(container: container)
        let old = ["recipe-draft-v3", "recipe-draft-v14"].flatMap { version in
            RecipeGenerationTaskStatus.allCases.map { task(status: $0, version: version) }
        }
        let current = RecipeGenerationTaskStatus.allCases.map { task(status: $0, version: "recipe-draft-v16") }
        for task in old + current { try store.save(task) }
        try RecipeV16DataUpgrade.performIfNeeded(container: container)
        let reader = SwiftDataRecipeGenerationTaskStore(container: container)
        for original in old + current {
            let loaded = try reader.task(id: original.id)
            let saved = try #require(loaded)
            var expected = original
            if original.request.promptVersion != "recipe-draft-v16", original.status.isRecoverable {
                expected.status = .cancelled
                expected.updatedAt = saved.updatedAt
            }
            #expect(saved == expected)
        }
        #expect(try reader.recoverableTasks().allSatisfy { $0.request.promptVersion == "recipe-draft-v16" })
    }

    @Test("事务中断后不写标记、不部分删除，下次启动可重试")
    func interruptedUpgrade() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "recipes.store")
        let original = try recipe()
        let oldTask = task(status: .running)
        do {
            let container = try container(at: url)
            let context = ModelContext(container)
            context.insert(RecipePersistentModel(recipe: original))
            context.insert(RecipeItemPersistentModel(id: UUID(), kind: "ingredient", position: 0, name: "孤立食材", amount: nil))
            context.insert(RecipeTextPersistentModel(id: UUID(), kind: "tip", position: 0, text: "孤立提醒"))
            context.insert(RecipeV2PersistentModel(recipeID: original.id, payload: Data("old".utf8)))
            context.insert(CookingListPersistentModel(id: UUID(), payload: Data("old".utf8)))
            try context.save()
            try SwiftDataRecipeGenerationTaskStore(container: container).save(oldTask)
            #expect(throws: SimulatedInterruption.self) {
                try RecipeV16DataUpgrade.performIfNeeded(container: container) { throw SimulatedInterruption.beforeCommit }
            }
            let reader = ModelContext(container)
            #expect(try reader.fetchCount(FetchDescriptor<RecipeDataUpgradePersistentModel>()) == 0)
            #expect(try reader.fetchCount(FetchDescriptor<RecipePersistentModel>()) == 1)
            #expect(try reader.fetchCount(FetchDescriptor<RecipeItemPersistentModel>()) == original.ingredients.count + 1)
            #expect(try reader.fetchCount(FetchDescriptor<RecipeV2PersistentModel>()) == 1)
            #expect(try reader.fetchCount(FetchDescriptor<CookingListPersistentModel>()) == 1)
            #expect(try SwiftDataRecipeGenerationTaskStore(container: container).task(id: oldTask.id) == oldTask)
        }
        let reopened = try container(at: url)
        try RecipeV16DataUpgrade.performIfNeeded(container: reopened)
        #expect(try SwiftDataRecipeRepository(container: reopened).recipes().isEmpty)
        #expect(try ModelContext(reopened).fetchCount(FetchDescriptor<RecipeItemPersistentModel>()) == 0)
        #expect(try ModelContext(reopened).fetchCount(FetchDescriptor<RecipeTextPersistentModel>()) == 0)
        #expect(try SwiftDataRecipeGenerationTaskStore(container: reopened).task(id: oldTask.id)?.status == .cancelled)
        #expect(try ModelContext(reopened).fetchCount(FetchDescriptor<RecipeDataUpgradePersistentModel>()) == 1)
    }

    @Test("二次启动保留菜谱和灶单快照")
    func diskReopen() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "recipes.store")
        let original = try recipe()
        var list = CookingList()
        let added = list.add(recipe: original)
        #expect(added)
        let duplicate = list.add(recipe: original)
        #expect(!duplicate)
        let itemID = try #require(list.shoppingItems.first?.id)
        list.toggleShoppingItem(itemID)
        do {
            let container = try container(at: url)
            try RecipeV16DataUpgrade.performIfNeeded(container: container)
            try SwiftDataRecipeRepository(container: container).save(original)
            try SwiftDataCookingListRepository(container: container).save(list)
        }
        do {
            let container = try container(at: url)
            try RecipeV16DataUpgrade.performIfNeeded(container: container) { Issue.record("不应再次重置") }
            let repository = try SwiftDataRecipeRepository(container: container)
            #expect(try repository.recipe(id: original.id) == original)
            #expect(try SwiftDataCookingListRepository(container: container).load() == list)
            try repository.delete(id: original.id)
        }
        let container = try container(at: url)
        try RecipeV16DataUpgrade.performIfNeeded(container: container)
        let lists = SwiftDataCookingListRepository(container: container)
        var restored = try lists.load()
        #expect(restored == list)
        #expect(restored.isShoppingItemCompleted(restored.shoppingItems[0]))
        #expect(restored.dishes[0].ingredients == original.ingredients)
        #expect(restored.dishes[0].preparation == original.preparation)
        #expect(restored.dishes[0].cookingSteps == original.steps)
        let removed = restored.remove(recipeID: original.id)
        #expect(removed)
        #expect(restored.completedShoppingItemIDs.isEmpty)
        try lists.save(restored)
        #expect(try lists.load().dishes.isEmpty)
    }

    @Test("清空不修改偏好、外部文件；损坏任务阻止完成标记")
    func boundedResetAndDamagedTask() throws {
        let directory = try temporaryDirectory()
        let suite = "V16-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        defaults.set("dark", forKey: "appearance")
        let image = directory.appending(path: "existing-photo.png")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: image)
        let container = try container(at: directory.appending(path: "recipes.store"))
        let context = ModelContext(container)
        let damaged = RecipeGenerationTaskPersistentModel(taskID: UUID(), payload: Data("invalid task".utf8))
        context.insert(damaged)
        context.insert(RecipeV2PersistentModel(recipeID: UUID(), payload: Data("old".utf8)))
        try context.save()
        #expect(throws: (any Error).self) { try RecipeV16DataUpgrade.performIfNeeded(container: container) }
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<RecipeDataUpgradePersistentModel>()) == 0)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<RecipeV2PersistentModel>()) == 1)
        let originalTask = task(status: .failed)
        damaged.payload = try JSONEncoder().encode(originalTask)
        try context.save()
        try RecipeV16DataUpgrade.performIfNeeded(container: container)
        #expect(defaults.string(forKey: "appearance") == "dark")
        #expect(try Data(contentsOf: image) == bytes)
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "recipes.store").path))
    }
}

struct RecipeV16DetailPresentationTests {
    private let chinese = Locale(identifier: "zh_Hans_CN")
    private let english = Locale(identifier: "en_US")

    @Test("通用时长格式按区间选择单位")
    func durationFormatting() {
        #expect(QiShiFormat.duration(minutes: 59, locale: chinese) == "59 分钟")
        #expect(QiShiFormat.duration(minutes: 60, locale: chinese) == "1 小时")
        #expect(QiShiFormat.duration(minutes: 1_435, locale: chinese) == "23.9 小时")
        #expect(QiShiFormat.duration(minutes: 1_440, locale: chinese) == "1 天")
        #expect(QiShiFormat.duration(minutes: 10_079, locale: chinese) == "7 天")
        #expect(QiShiFormat.duration(minutes: 10_080, locale: chinese) == "1 周")
        #expect(QiShiFormat.duration(minutes: 43_199, locale: chinese) == "4.3 周")
        #expect(QiShiFormat.duration(minutes: 43_200, locale: chinese) == "1 个月")
        #expect(QiShiFormat.duration(minutes: 525_599, locale: chinese) == "12.2 个月")
        #expect(QiShiFormat.duration(minutes: 525_600, locale: chinese) == "1 年")
        #expect(QiShiFormat.duration(minutes: 1_051_200, locale: english) == "2 yr")
    }

    @Test("总时长在小时以上时转换单位并保留约数提示")
    func totalTimeConvertsLongDurations() {
        #expect(RecipeDisplayFormat.totalTime(.init(stated: .init(minutes: 100, text: "约100分钟")), locale: chinese) == "约1.7 小时")
        #expect(RecipeDisplayFormat.totalTime(.init(stated: .init(minutes: 10_099, text: "10,099 分钟")), locale: chinese) == "1 周")
        #expect(RecipeDisplayFormat.totalTime(.init(stated: .init(minutes: 120, text: "about 120 minutes")), locale: english) == "About 2 hr")
    }

    @Test("详情食材用量仅在估算时增加约数提示")
    func ingredientAmountMarksEstimates() {
        let usages = [
            Recipe.Use(at: "备料", quantityValue: 2, unit: "勺", anchor: nil),
            Recipe.Use(at: "烹饪", quantityValue: 5, unit: "g", anchor: nil),
        ]
        let estimated = Recipe.Ingredient(name: "糖", isEstimated: true, uses: usages)
        let stated = Recipe.Ingredient(name: "糖", isEstimated: false, uses: usages)

        #expect(RecipeDisplayFormat.ingredientAmount(estimated, locale: chinese) == "约2 勺 + 5 g")
        #expect(RecipeDisplayFormat.ingredientAmount(estimated, locale: english) == "About 2 勺 + 5 g")
        #expect(RecipeDisplayFormat.ingredientAmount(stated, locale: chinese) == "2 勺 + 5 g")
    }

    @Test("原文时长不重复插入，未写入正文的计时保持只读展示")
    func timersDoNotRepeatBody() {
        let inBody = Recipe.Timer(label: "腌制", seconds: 600, text: "10分钟")
        let separate = Recipe.Timer(label: "等待", seconds: 5, text: "5秒")
        let missingText = Recipe.Timer(label: "静置", seconds: 90, text: "")
        let projection = RecipeStepPresentation(details: "腌制10分钟。",  usages: [],
            timers: [inBody, separate, missingText], locale: chinese)
        #expect(projection.segments.map(\.text).joined() == "腌制10分钟。")
        #expect(projection.additionalTimers == [separate, missingText])
        #expect(RecipeDisplayFormat.timer(separate, locale: chinese) == "5秒")
        #expect(RecipeDisplayFormat.timer(missingText, locale: english) == "90 sec")
    }

    @Test("倒计时入口紧跟包含计时文本的句子")
    func timerSentencePlacement() {
        let timers = [
            Recipe.Timer(label: "腌制", seconds: 600, text: "10分钟"),
            Recipe.Timer(label: "等待", seconds: 300, text: "5分钟"),
            Recipe.Timer(label: "备用", seconds: 60, text: "")
        ]
        let sentences = CookingTimerSentence.make(details: "拌匀后腌制10分钟。随后等待5分钟。", timers: timers)
        #expect(sentences.map(\.text) == ["拌匀后腌制10分钟。", "随后等待5分钟。"])
        #expect(sentences.map(\.timerIndices) == [[0], [1, 2]])

        let sentencesWithBlankLines = CookingTimerSentence.make(
            details: "加入调料，抓匀。\n\n腌制5分钟。",
            timers: [timers[1]]
        )
        #expect(sentencesWithBlankLines.map(\.text) == ["加入调料，抓匀。", "腌制5分钟。"])
        #expect(sentencesWithBlankLines.map(\.timerIndices) == [[], [0]])

        let repeatedTimers = [
            Recipe.Timer(label: "煮配菜", seconds: 180, text: "3分钟"),
            Recipe.Timer(label: "煮豆腐", seconds: 180, text: "3分钟")
        ]
        let repeatedSentences = CookingTimerSentence.make(
            details: "水开后继续煮3分钟。\n\n放入豆腐和黄瓜，转最大火煮3分钟。",
            timers: repeatedTimers
        )
        #expect(repeatedSentences.map(\.timerIndices) == [[0], [1]])

        let boundaryTimers = [
            Recipe.Timer(label: "慢炖", seconds: 21_600, text: "6小时"),
            Recipe.Timer(label: "腌制", seconds: 604_800, text: "1周")
        ]
        let boundarySentences = CookingTimerSentence.make(
            details: "小火慢炖6小时。冷藏腌制1周。",
            timers: boundaryTimers
        )
        #expect(boundarySentences.map(\.timerIndices) == [[0], []])
    }

    @Test("倒计时正文分片保留内容并避免拆开英文单词")
    func timerFlowTokensPreserveText() {
        let text = "腌制 10 minutes，就可以。"
        let tokens = CookingTimerFlowLayout.tokens(for: text)
        #expect(tokens.joined() == text)
        #expect(tokens.contains("minutes，"))
        #expect(tokens.last == "以。")
    }

    @Test("灶单步骤高亮精确匹配全部重复片段并合并重叠范围")
    func cookingStepHighlightsMatchSavedText() {
        let text = "开大火煮至沸腾，再用大火收汁。"
        let offsets = RecipeStepPresentation.highlightedCharacterOffsets(
            in: text,
            highlights: ["大火", "火煮至", "不存在", ""]
        )

        #expect(offsets == Set([1, 2, 3, 4, 10, 11]))

        let tokens = CookingTimerFlowLayout.tokens(for: text)
        let attributedTokens = RecipeStepPresentation.highlightedTokens(
            tokens,
            sourceText: text,
            highlights: ["大火"]
        )
        #expect(attributedTokens.map { String($0.characters) }.joined() == text)
    }

    @Test("倒计时暂停后可从剩余时间继续")
    @MainActor
    func countdownPauseAndResume() {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        store.toggle("step", duration: 600, at: start)
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(90)) == 510)
        store.toggle("step", duration: 600, at: start.addingTimeInterval(90))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(200)) == 510)
        store.toggle("step", duration: 600, at: start.addingTimeInterval(200))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(210)) == 500)
        store.toggle("step", duration: 600, at: start.addingTimeInterval(800))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(800)) == 600)
        store.restart("step", duration: 600, at: start.addingTimeInterval(900))
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(900)) == 600)
        #expect(store.entries["step"]?.remaining(at: start.addingTimeInterval(910)) == 590)
        store.cancel("step")
        #expect(store.entries["step"] == nil)
    }

    @Test("清空全部倒计时")
    @MainActor
    func cancelAllClearsCountdowns() {
        let store = CookingCountdownStore()
        store.toggle("first", duration: 60)
        store.toggle("second", duration: 120)
        store.cancelAll()
        #expect(store.entries.isEmpty)
        #expect(store.nextRunningTimer(at: .now) == nil)
    }

    @Test("底栏显示最先到时的运行中倒计时")
    @MainActor
    func nearestRunningCountdown() {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        store.toggle("marinate", duration: 300, label: "腌制", at: start)
        store.toggle("boil", duration: 180, label: "煮制", at: start)
        #expect(store.nextRunningTimer(at: start)?.label == "煮制")
        #expect(store.nextRunningTimer(at: start)?.remainingSeconds == 180)
        #expect(store.nextRunningTimer(at: start)?.totalSeconds == 180)
        #expect(store.nextRunningTimer(at: start)?.remainingProgress == 1)
        #expect(store.nextRunningTimer(at: start)?.queueCount == 2)

        store.toggle("boil", duration: 180, label: "煮制", at: start.addingTimeInterval(30))
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.label == "腌制")
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.totalSeconds == 300)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.remainingProgress == 0.9)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(30))?.queueCount == 1)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(300))?.remainingSeconds == 0)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(300))?.remainingProgress == 0)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(305)) == nil)

        store.toggle("week-cure", duration: 604_800, label: "腌制一周", at: start)
        #expect(store.entries["week-cure"] == nil)
    }

    @Test("到点计时器显示五秒后再切换队列")
    @MainActor
    func completedCountdownRemainsVisibleBriefly() {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        let preparation = CookingCountdownStore.Destination(
            dishID: UUID(), stepID: UUID(), phase: .preparation
        )
        let cooking = CookingCountdownStore.Destination(
            dishID: UUID(), stepID: UUID(), phase: .cooking
        )
        store.toggle("first", duration: 10, label: "第一项", destination: preparation, at: start)
        store.toggle("second", duration: 30, label: "第二项", destination: cooking, at: start)

        #expect(store.nextRunningTimer(at: start.addingTimeInterval(10))?.label == "第一项")
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(10))?.remainingSeconds == 0)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(10))?.destination == preparation)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(14))?.queueCount == 2)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(15))?.label == "第二项")
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(15))?.destination == cooking)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(15))?.queueCount == 1)
        #expect(store.nextRunningTimer(at: start.addingTimeInterval(35)) == nil)
    }

    @Test("移除菜谱时只清理其计时器")
    @MainActor
    func removingDishCancelsItsTimers() async {
        let store = CookingCountdownStore()
        let start = Date(timeIntervalSince1970: 1_000)
        let removedDishID = UUID()
        let otherDishID = UUID()
        store.toggle("removed-1", duration: 60, destination: .init(
            dishID: removedDishID, stepID: UUID(), phase: .preparation
        ), at: start)
        store.toggle("removed-2", duration: 90, destination: .init(
            dishID: removedDishID, stepID: UUID(), phase: .cooking
        ), at: start)
        store.toggle("other", duration: 120, destination: .init(
            dishID: otherDishID, stepID: UUID(), phase: .cooking
        ), at: start)

        await store.cancelAlarms(forDishID: removedDishID)

        #expect(store.entries["removed-1"] == nil)
        #expect(store.entries["removed-2"] == nil)
        #expect(store.entries["other"] != nil)
        #expect(store.nextRunningTimer(at: start)?.queueCount == 1)
    }
}

struct RecipeV16CookingListTests {
    @Test("灶单快照的步骤用量和数据与原菜谱一致")
    func snapshotPresentation() throws {
        let recipe = try Recipe(confirmedDraft: JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data()))
        let dish = CookingList.DishSnapshot(recipe: recipe)
        #expect(dish.prepActiveMinutes == recipe.time.prepActiveMinutes)
        #expect(dish.prepWaitMinutes == recipe.time.prepWaitMinutes)
        #expect(dish.stepsActiveMinutes == recipe.time.stepsActiveMinutes)
        #expect(dish.stepsWaitMinutes == recipe.time.stepsWaitMinutes)
        #expect(dish.preparationMinutes == recipe.time.preparationMinutes)
        #expect(dish.cookingMinutes == recipe.time.stepsMinutes)
        #expect(dish.equipment == recipe.equipment)
        #expect(dish.tools == recipe.tools)
        #expect(dish.preparation == recipe.preparation)
        #expect(dish.cookingSteps == recipe.steps)
        #expect(dish.tips == recipe.tips)
        for name in recipe.preparation.map(\.step) + recipe.steps.map(\.step) {
            #expect(dish.ingredientUsages(forStep: name) == recipe.ingredientUsages(forStep: name))
        }
        let restored = try JSONDecoder().decode(CookingList.DishSnapshot.self, from: JSONEncoder().encode(dish))
        #expect(restored == dish)

    }

}

struct RecipeV18ContractTests {
    @Test("灶单采购按来源分类；同名分类冲突归其他")
    func shoppingCategoriesFromRecipeSnapshots() throws {
        #expect(Recipe.Ingredient.categoryOrder == ["肉类", "水产类", "蔬菜", "谷薯类", "豆类", "菌菇藻类", "蛋类", "乳制品", "油脂类", "调味品", "坚果类", "水果", "饮品类", "其他"])
        var list = CookingList()
        let beef = Recipe(name: "牛肉菜", ingredients: [
            .init(name: "牛肉", category: "肉类"),
            .init(name: "盐", category: "调味品"),
        ])
        let seafood = Recipe(name: "鱼汤", ingredients: [
            .init(name: "鱼", category: "水产类"),
            .init(name: "盐", category: "其他"),
        ])
        let addedBeef = list.add(recipe: beef)
        let addedSeafood = list.add(recipe: seafood)
        #expect(addedBeef)
        #expect(addedSeafood)
        #expect(list.shoppingItems.first { $0.name == "牛肉" }?.category == "肉类")
        #expect(list.shoppingItems.first { $0.name == "鱼" }?.category == "水产类")
        let salt = try #require(list.shoppingItems.first { $0.name == "盐" })
        #expect(salt.category == "其他")
        #expect(salt.sourceRecipeIDs.count == 2)
        #expect(Recipe.Ingredient.normalizedCategory("未知类别") == "其他")
    }

    @Test("食谱样本可解码并保存食材 emoji")
    @MainActor
    func recipeSampleRoundTrip() throws {
        let data = try CurrentRecipeFixture.data()
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: data)
        let stepTips = draft.preparation.flatMap(\.tips) + draft.steps.flatMap(\.tips)
        #expect(stepTips.count == 3)
        #expect(stepTips.allSatisfy { draft.tips.contains($0) })
        #expect(draft.tips.count == 3)
        #expect(draft.category == "staples")
        #expect(draft.emoji == "🥣")
        #expect(draft.ingredients.allSatisfy { !$0.category.isEmpty && !($0.emoji ?? "").isEmpty })
        let recipe = try Recipe(confirmedDraft: draft)
        let restored = try JSONDecoder().decode(RecipePersistencePayload.self,
            from: JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))).recipe()
        #expect(restored.category == recipe.category)
        #expect(restored.emoji == "🥣")
        #expect(restored.tips == draft.tips)
        #expect(restored.preparation.flatMap(\.tips) == draft.preparation.flatMap(\.tips))
        #expect(restored.steps.flatMap(\.tips) == draft.steps.flatMap(\.tips))
        let schema = Schema(versionedSchema: RecipeSchemaV5.self)
        let configuration = ModelConfiguration(
            "V24Tips", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
        )
        let container = try ModelContainer(
            for: schema, migrationPlan: RecipeMigrationPlan.self, configurations: [configuration]
        )
        let repository = try SwiftDataRecipeRepository(container: container)
        try repository.save(recipe)
        let storedRecipe = try repository.recipe(id: recipe.id)
        let saved = try #require(storedRecipe)
        #expect(saved.tips == draft.tips)
        #expect(saved.preparation.flatMap(\.tips) == draft.preparation.flatMap(\.tips))
        #expect(saved.steps.flatMap(\.tips) == draft.steps.flatMap(\.tips))
        #expect(restored.ingredients.map(\.category) == recipe.ingredients.map(\.category))
        #expect(saved.ingredients.map(\.emoji) == draft.ingredients.map(\.emoji))
        #expect(restored.ingredients.map(\.emoji) == draft.ingredients.map(\.emoji))
        #expect(draft.equipment.first?.uses.first?.at == "炒虾油")
        #expect(draft.tools.first?.uses.first?.at == "处理虾")
        #expect(restored.equipment.first?.uses == recipe.equipment.first?.uses)
        #expect(restored.tools.first?.uses == recipe.tools.first?.uses)
        #expect(restored.preparation.map(\.highlights) == draft.preparation.map(\.highlights))
        #expect(restored.steps.map(\.highlights) == draft.steps.map(\.highlights))
        #expect(restored.ingredients.flatMap(\.uses).map(\.quantityModifier) == draft.ingredients.flatMap(\.uses).map(\.quantityModifier))
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        #expect(json["category"] as? String == "staples")
        #expect(json["dish_categories"] == nil)
        #expect(json["scenario_tags"] == nil)
        let preparation = try #require(json["preparation"] as? [[String: Any]])
        #expect(preparation.allSatisfy { $0["highlights"] is [String] })
        #expect(draft.steps.contains { !$0.highlights.isEmpty })
    }

    @Test("V23 用量限定词和高亮经过草稿、菜谱与持久化往返")
    func v23AddedFieldsRoundTrip() throws {
        let use = try JSONDecoder().decode(RecipeDraft.Use.self, from: Data(#"{"at":"备菜","quantity_value":1,"unit":"颗","quantity_modifier":"小","anchor":"洋葱"}"#.utf8))
        #expect(use.quantityModifier == "小")
        let domainUse = Recipe.Use(at: use.at, quantityValue: use.quantityValue, unit: use.unit,
                                   anchor: use.anchor, quantityModifier: use.quantityModifier)
        let savedUse = try JSONDecoder().decode(Recipe.Use.self, from: JSONEncoder().encode(domainUse))
        #expect(savedUse.quantityModifier == "小")
        let step = Recipe.CookingStep(details: "开大火煮至沸腾。", highlights: ["大火", "沸腾"])
        let savedStep = try JSONDecoder().decode(Recipe.CookingStep.self, from: JSONEncoder().encode(step))
        #expect(savedStep.highlights == ["大火", "沸腾"])
    }

}

struct RecipeV28CategoryTests {
    @Test("V28 分类显示中文并按编码筛选")
    @MainActor
    func categoryTabsUseV28Codes() throws {
        let labels = ["肉类", "海鲜", "蔬菜", "蛋豆", "主食", "汤羹", "沙拉凉菜", "小吃", "甜品", "饮品", "基础配方", "其他"]
        #expect(RecipeCategory.options.map(RecipeCategory.label) == labels)
        let recipes = RecipeCategory.options.map { Recipe(name: $0, category: $0) }
        let repository = InMemoryRecipeRepository(recipes: recipes)
        let model = RecipeLibraryViewModel(repository: repository)
        model.load()
        #expect(model.categories == RecipeCategory.options)
        for recipe in recipes {
            model.selectCategory(recipe.category)
            #expect(model.recipes.map(\.category) == [recipe.category])
            #expect(try repository.recipe(id: recipe.id)?.category == recipe.category)
        }
    }
}
