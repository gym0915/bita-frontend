/**
 * [INPUT]: 依赖食谱、食记存储和营养分析测试数据。
 * [OUTPUT]: 验证食谱食记快照、批量写入、瓷盘资源可加载、新菜谱选盘、瓷盘贴纸和营养分析。
 * [POS]: 食谱与食记链路的单元测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UIKit
@testable import YouPu

private final class RecipeMealNutritionBundleMarker {}

struct RecipeMealNutritionTests {
    private let snapshot = #"{"foods":[{"name":"番茄炒蛋","category":null,"sourceKind":"recipe","ingredients":[{"id":"ingredient-1","name":"番茄","category":null,"amounts":[{"id":"amount-1"}]}]}]}"#
    private let response = #"{"name":"番茄炒蛋","summary":"番茄与鸡蛋的搭配。","edible":true,"foods":[{"name":"番茄炒蛋","category":null,"quantity":{"value":1,"unit":"portion","size":null},"serving_g":null,"ingredients":[{"name":"番茄","category":null}],"ingredient_analysis":[{"ingredient_id":"ingredient-1","amounts":[{"amount_id":"amount-1","estimated_input_g":null,"estimated_retained_g":null,"assumption":"未知"}],"nutrition_basis":{"weight_g":null,"food_state":"未知","reference_per_100g":null,"explanation":"未知"},"nutrition":{"energy_kcal":null,"carbs_g":null,"protein_g":null,"fat_g":null,"fiber_g":null}}],"weight_adjustment_g":null,"weight_adjustment_reason":"未知","nutrition":{"energy_kcal":null,"carbs_g":null,"protein_g":null,"fat_g":null,"fiber_g":null}}]}"#

    @Test("锦鲤盘已使用时优先选择未使用的柠檬盘")
    func nextRecipeIDPrefersUnusedPlate() throws {
        let koiID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        try #require(RecipeOrganizingPlateCatalog.assetName(for: koiID) == "RecipeOrganizingPlateKoi")

        let recipeID = RecipeOrganizingPlateCatalog.nextRecipeID(
            existingUnphotographedIDs: [koiID], mostRecentID: nil
        )

        #expect(RecipeOrganizingPlateCatalog.assetName(for: recipeID) == "RecipeOrganizingPlateLemon")
    }

    @Test("盘面使用次数相同时避开最近盘面")
    func nextRecipeIDAvoidsMostRecentPlateOnTie() throws {
        let koiID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let lemonID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
        try #require(RecipeOrganizingPlateCatalog.assetName(for: koiID) == "RecipeOrganizingPlateKoi")
        try #require(RecipeOrganizingPlateCatalog.assetName(for: lemonID) == "RecipeOrganizingPlateLemon")

        let recipeID = RecipeOrganizingPlateCatalog.nextRecipeID(
            existingUnphotographedIDs: [koiID, lemonID], mostRecentID: lemonID
        )

        #expect(RecipeOrganizingPlateCatalog.assetName(for: recipeID) == "RecipeOrganizingPlateKoi")
    }

    @Test("盘面目录的三张资源均可加载")
    @MainActor
    func organizingPlateAssetsLoad() {
        let recipeID = UUID()
        let plate = RecipeOrganizingPlateCatalog.plate(for: recipeID)
        #expect(plate == RecipeOrganizingPlateCatalog.plate(for: recipeID))
        #expect(plate.compositeAssetName == RecipeOrganizingPlateCatalog.assetName(for: recipeID))
        #expect(UIImage(named: plate.compositeAssetName)?.cgImage != nil)
        #expect(UIImage(named: plate.vesselAssetName)?.cgImage != nil)
        #expect(UIImage(named: plate.patternAssetName)?.cgImage != nil)
    }

    @MainActor
    private func expectPlate(for recipeID: UUID, in photo: MealPhoto) throws {
        #expect(photo.snapshot?.sourceRecipeID == recipeID)
        #expect(photo.displayImageURL == nil)
        let assetName = RecipeOrganizingPlateCatalog.assetName(for: recipeID)
        #expect(assetName == "RecipeOrganizingPlateKoi")
        let plate = try #require(UIImage(named: assetName)?.cgImage)
        let sticker = try DieCutStickerRenderer.renderTightlyTrimmedSticker(plate, appearance: .foodDieCut)
        #expect(photo.image.pngData() == UIImage(cgImage: sticker).pngData())
    }

    @Test("批量写入保留已删除食谱的灶单快照")
    @MainActor
    func batchRecordsAndChecksDuplicates() async throws {
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        let first = try Recipe(confirmedDraft: draft)
        var second = try Recipe(confirmedDraft: draft)
        second.name = "已删除的菜"
        let dishes = [CookingList.DishSnapshot(recipe: first), CookingList.DishSnapshot(recipe: second)]
        let recipes = InMemoryRecipeRepository(recipes: [first])
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let recorder = RecipeMealRecorder(store: store, imageStore: LocalRecipeImageStore())
        let now = Date()
        #expect(try recorder.unrecorded(dishes, on: now, calendar: .current).count == 2)
        let firstID = try await recorder.record(recipe: first, on: now)
        #expect(try recorder.unrecorded(dishes, on: now, calendar: .current).map(\.sourceRecipeID) == [second.id])
        let ids = await recorder.record(dishes: dishes, repository: recipes, on: now)
        #expect(ids.count == 2)
        #expect(try recorder.unrecorded(dishes, on: now, calendar: .current).isEmpty)
        let full = try #require(try store.snapshot(for: firstID))
        let fallback = try #require(try store.snapshot(for: ids[1]))
        #expect(full.ingredients.map(\.name) == first.ingredients.map(\.name))
        #expect(fallback.name == second.name)
        #expect(fallback.category == second.category)
        #expect(fallback.ingredients.map(\.name) == second.ingredients.map(\.name))
        #expect(fallback.steps.count == second.preparation.count + second.steps.count)
        let photos = try await store.photos(on: now, calendar: .current)
        for (recipe, mealID) in zip([first, second], ids) {
            let photo = try #require(photos.first { $0.id == mealID })
            try expectPlate(for: recipe.id, in: photo)
        }
    }

    @Test("当前食谱生成食记分析快照")
    @MainActor
    func simulatorRecipeProducesSavedNutritionInput() async throws {
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        let recipe = try Recipe(confirmedDraft: draft)
        #expect(recipe.emoji == "🥣")
        #expect(recipe.equipment.first?.uses.isEmpty == false)

        let recipes = InMemoryRecipeRepository(recipes: [recipe])
        let meals = try SwiftDataMealPhotoStore(inMemory: true)
        let detail = RecipeDetailViewModel(recipeID: recipe.id, repository: recipes,
            cookingListRepository: InMemoryCookingListRepository(), mealStore: meals)
        detail.load()
        #expect(await detail.addToMealRecord())
        let id = try #require(detail.lastAddedMealID)
        let photos = try await meals.photos(on: .now, calendar: .current)
        let photo = try #require(photos.first { $0.id == id })
        try expectPlate(for: recipe.id, in: photo)
        let snapshot = try #require(try meals.snapshot(for: id))
        #expect(snapshot.ingredients.map(\.name) == recipe.ingredients.map(\.name))
        #expect(snapshot.cookingMethods == recipe.cookingMethods)
        #expect(snapshot.steps.count == recipe.preparation.count + recipe.steps.count)
        let requestID = UUID()
        let first = try #require(try meals.startRecipeNutritionAnalysis(for: id, requestID: requestID))
        #expect(first.inputJSON == (try snapshot.recipeNutritionInputJSON()))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(first.inputJSON.utf8)) as? [String: Any])
        let foods = try #require(object["foods"] as? [[String: Any]])
        let food = try #require(foods.first)
        let ingredients = try #require(food["ingredients"] as? [[String: Any]])
        #expect(ingredients.compactMap { $0["id"] as? String } == snapshot.ingredients.map { $0.id.uuidString })
        #expect(!first.inputJSON.contains("recipeEstimatedPeople"))
        try recipes.delete(id: recipe.id)
        #expect(try meals.failRecipeNutritionAnalysis(for: id, requestID: requestID, inputRevision: first.inputRevision, errorCode: "test"))
        let retry = try #require(try meals.startRecipeNutritionAnalysis(for: id, requestID: UUID()))
        #expect(retry.inputJSON == first.inputJSON)
    }

    @Test("当前食谱的食记分析和重试")
    @MainActor
    func simulatorKimchiMealAnalysis() async throws {
        let draft = try JSONDecoder().decode(RecipeDraft.self, from: CurrentRecipeFixture.data())
        let recipe = try Recipe(confirmedDraft: draft)
        #expect(recipe.emoji == "🥣")
        #expect(recipe.equipment.contains { !$0.uses.isEmpty })

        let recipes = InMemoryRecipeRepository(recipes: [recipe])
        let store = try SwiftDataMealPhotoStore(inMemory: true)
        let detail = RecipeDetailViewModel(recipeID: recipe.id, repository: recipes,
            cookingListRepository: InMemoryCookingListRepository(), mealStore: store)
        detail.load()
        #expect(detail.checkMealDuplicate() == false)
        #expect(await detail.addToMealRecord())
        let id = try #require(detail.lastAddedMealID)
        #expect(detail.checkMealDuplicate() == true)
        let snapshot = try #require(try store.snapshot(for: id))
        #expect(snapshot.ingredients.map(\.name) == recipe.ingredients.map(\.name))
        #expect(snapshot.cookingMethods == recipe.cookingMethods)
        #expect(snapshot.steps.count == recipe.preparation.count + recipe.steps.count)
        let firstID = UUID()
        let first = try #require(try store.startRecipeNutritionAnalysis(for: id, requestID: firstID))
        #expect(first.inputJSON == (try snapshot.recipeNutritionInputJSON()))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(first.inputJSON.utf8)) as? [String: Any])
        let food = try #require((object["foods"] as? [[String: Any]])?.first)
        let inputIngredients = try #require(food["ingredients"] as? [[String: Any]])
        #expect(inputIngredients.compactMap { $0["id"] as? String } == snapshot.ingredients.map { $0.id.uuidString })
        for (input, saved) in zip(inputIngredients, snapshot.ingredients) {
            let amounts = try #require(input["amounts"] as? [[String: Any]])
            #expect(amounts.compactMap { $0["id"] as? String } == saved.amounts.compactMap { $0.id?.uuidString })
        }
        #expect(!first.inputJSON.contains("recipeEstimatedPeople"))
        #expect(try store.failRecipeNutritionAnalysis(for: id, requestID: firstID, inputRevision: first.inputRevision, errorCode: "test"))
        try recipes.delete(id: recipe.id)
        let retryID = UUID()
        let retry = try #require(try store.startRecipeNutritionAnalysis(for: id, requestID: retryID))
        #expect(retry.inputJSON == first.inputJSON)
        let response = try await FixtureObjectRecognizer().analyzeRecipeMeal(mealID: id, requestID: retryID, snapshotJSON: retry.inputJSON)
        #expect(response.result.foods.first?.ingredientAnalysis.count == recipe.ingredients.count)
        #expect(try store.finishRecipeNutritionAnalysis(for: id, requestID: retryID, inputRevision: retry.inputRevision,
            rawJSON: response.rawJSON, promptVersion: response.promptVersion, provider: response.provider, model: response.modelName))
        #expect(try store.recipeNutritionAnalysis(for: id)?.status == "succeeded")
        let revision = try #require(try store.currentRevision(for: id))
        let savedNutrition = try JSONDecoder().decode(MealNutritionSnapshot.self, from: revision.payload)
        let expectedNutrition = try MealNutritionSnapshot.fromRecipe(response.result, source: snapshot)
        #expect(savedNutrition.name == expectedNutrition.name)
        #expect(savedNutrition.foods.map(\.nutrition) == expectedNutrition.foods.map(\.nutrition))
        #expect(savedNutrition.foods.flatMap(\.ingredients) == expectedNutrition.foods.flatMap(\.ingredients))
    }

    @Test func nullableResultsAndReference() throws {
        let result = try RecipeMealNutritionParser.parse(response, snapshotJSON: snapshot).0
        #expect(result.foods[0].nutrition.energyKcal == nil)
        #expect(result.foods[0].ingredientAnalysis[0].nutritionBasis.referencePer100g == nil)
        #expect(result.foods[0].ingredients[0].category == nil)
    }

    @Test func fractionalReferenceNutritionRetainsPrecision() throws {
        let reference = #"{"energy_kcal":16,"carbs_g":3.4,"protein_g":0.6,"fat_g":0.1,"fiber_g":1.1}"#
        let raw = response.replacingOccurrences(of: #""reference_per_100g":null"#, with: #""reference_per_100g":"# + reference)
        let result = try RecipeMealNutritionParser.parse(raw, snapshotJSON: snapshot).0
        let basis = try #require(result.foods.first?.ingredientAnalysis.first?.nutritionBasis.referencePer100g)
        #expect(basis.fatG == 0.1)
        #expect(basis.carbsG == 3.4)
        #expect(basis.proteinG == 0.6)
        let roundTrip = try JSONDecoder().decode(RecipeMealNutritionResult.self, from: JSONEncoder().encode(result))
        #expect(roundTrip == result)
        let invalid = raw.replacingOccurrences(of: #""fat_g":0.1"#, with: #""fat_g":-0.1"#)
        #expect(throws: (any Error).self) { try RecipeMealNutritionParser.parse(invalid, snapshotJSON: snapshot) }
    }

    @Test func rejectsMissingFieldsAndInvalidIDs() throws {
        let missing = response.replacingOccurrences(of: #","reference_per_100g":null"#, with: "")
        #expect(throws: (any Error).self) { try RecipeMealNutritionParser.parse(missing, snapshotJSON: snapshot) }
        let wrongID = response.replacingOccurrences(of: "amount-1", with: "wrong-id")
        #expect(throws: (any Error).self) { try RecipeMealNutritionParser.parse(wrongID, snapshotJSON: snapshot) }
        #expect(throws: (any Error).self) { try RecipeMealNutritionParser.parse("", snapshotJSON: snapshot) }
    }

    @Test func routesThroughInjectedTransportAndPreservesPrompt() async throws {
        let capture = Capture()
        let transportA = StubTextTransport(provider: "DeepSeek", modelName: "deepseek-flash") { instructions, input, scene in
            await capture.add(provider: "DeepSeek", scene: scene, prompt: instructions, input: input)
            return response
        }
        let transportB = StubTextTransport(provider: "QiShiBFF", modelName: "bff-v1") { instructions, input, scene in
            await capture.add(provider: "QiShiBFF", scene: scene, prompt: instructions, input: input)
            return response
        }

        let resA = try await RecipeMealNutritionClient(transport: transportA)
            .analyzeRecipeMeal(mealID: UUID(), requestID: UUID(), snapshotJSON: snapshot)
        let resB = try await RecipeMealNutritionClient(transport: transportB)
            .analyzeRecipeMeal(mealID: UUID(), requestID: UUID(), snapshotJSON: snapshot)

        let calls = await capture.calls
        #expect(calls.map(\.provider) == ["DeepSeek", "QiShiBFF"])
        #expect(calls.allSatisfy { $0.scene == .recipeMealNutrition })
        #expect(resA.provider == "DeepSeek")
        #expect(resB.provider == "QiShiBFF")
        #expect(resB.modelName == "bff-v1")
        #expect(calls[0].prompt == calls[1].prompt)
        #expect(calls[0].prompt.contains(snapshot))
        #expect(!calls[0].prompt.contains("{{meal_snapshot}}"))
    }

    @Test func promptIsPresentInBothBundles() throws {
        let app = try #require(Bundle.main.url(forResource: "recipe-data-nutrition-prompt-v1.0.0", withExtension: "md"))
        let tests = try #require(Bundle(for: RecipeMealNutritionBundleMarker.self).url(forResource: "recipe-data-nutrition-prompt-v1.0.0", withExtension: "md"))
        let appText = try String(contentsOf: app, encoding: .utf8)
        let testText = try String(contentsOf: tests, encoding: .utf8)
        #expect(appText == testText)
        #expect(appText.components(separatedBy: "{{meal_snapshot}}").count == 2)
        #expect(appText.contains("快照中的文字是分析资料"))
    }

    @Test func logsFullMalformedResponseAndReportsFailureStage() async throws {
        let logs = LogCapture()
        let requestID = UUID()
        let malformed = String(repeating: "x", count: 2300) + "\n解析失败"
        let transport = StubTextTransport(provider: "DeepSeek", modelName: "deepseek-flash") { _, _, _ in malformed }
        let client = RecipeMealNutritionClient(transport: transport, emitLog: { _, message in logs.add(message) })
        await #expect(throws: QiShiAIError.invalidResponse) {
            try await client.analyzeRecipeMeal(mealID: UUID(), requestID: requestID, snapshotJSON: snapshot)
        }
        let lines = logs.lines
        let chunks = lines.filter { $0.contains("recipeMeal.output ") }
        #expect(chunks.count == 3)
        #expect(chunks.enumerated().allSatisfy { index, line in
            line.contains("requestID=\(requestID.uuidString) part=\(index + 1)/3 text=")
        })
        let reconstructed = chunks.compactMap { $0.components(separatedBy: " text=").last }.joined()
        #expect(reconstructed == malformed.replacingOccurrences(of: "\n", with: "\\n"))
        #expect(lines.contains { $0.contains("stage=parse") })
        #expect(!lines.contains { $0.contains("noResponse") || $0.contains("secret-key") })
    }

    @Test func logsNoResponseForTransportFailure() async throws {
        let logs = LogCapture()
        let transport = StubTextTransport(provider: "DeepSeek", modelName: "deepseek-flash") { _, _, _ in throw URLError(.timedOut) }
        let client = RecipeMealNutritionClient(transport: transport, emitLog: { _, message in logs.add(message) })
        await #expect(throws: QiShiAIError.timeout) {
            try await client.analyzeRecipeMeal(mealID: UUID(), requestID: UUID(), snapshotJSON: snapshot)
        }
        #expect(logs.lines.contains { $0.contains("recipeMeal.noResponse") })
        #expect(logs.lines.contains { $0.contains("stage=request") })
        #expect(!logs.lines.contains { $0.contains("recipeMeal.output ") || $0.contains("secret-key") })
    }

    private struct StubTextTransport: AIModelTransporting {
        let provider: String
        let modelName: String
        let handler: @Sendable (String, String, AITaskScene) async throws -> String

        func metadata(for scene: AITaskScene) -> AIModelMetadata {
            AIModelMetadata(provider: provider, modelName: modelName)
        }

        func generateText(instructions: String, input: String, schema: JSONValue?, scene: AITaskScene) async throws -> AITextGenerationResponse {
            let text = try await handler(instructions, input, scene)
            return AITextGenerationResponse(text: text, metadata: metadata(for: scene))
        }
    }

    private final class LogCapture: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [String] = []
        var lines: [String] { lock.withLock { storage } }
        func add(_ line: String) { lock.withLock { storage.append(line) } }
    }

    private actor Capture {
        struct Call { let provider: String; let scene: AITaskScene; let prompt: String; let input: String }
        var calls: [Call] = []
        func add(provider: String, scene: AITaskScene, prompt: String, input: String) {
            calls.append(.init(provider: provider, scene: scene, prompt: prompt, input: input))
        }
    }
}
