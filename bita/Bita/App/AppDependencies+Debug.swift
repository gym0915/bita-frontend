/**
 * [INPUT]: 依赖启动参数、测试夹具和会话协调器。
 * [OUTPUT]: 提供 Debug、预览、单测和 UI 测试依赖。
 * [POS]: 为预览和测试注入食谱任务接口替身，复用重试原文并返回盘面种子。食记菜单测试使用已分析的食记。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation
import SwiftData
import SwiftUI

enum AppFixture: String, CaseIterable, Equatable {
    case standard
    case longMaterials = "long-materials"
    case longLibrary = "long-library"
    case empty
    case error
    case success
    case failure
    case slow
    case invalid
    case persistenceFailure = "persistence-failure"
}

struct AppLaunchConfiguration: Equatable {
    let fixture: AppFixture?
    let resetsStore: Bool
    var resetsPreferences = false
    let initialSection: AppSection
    var testsAuthentication = false
    let showsDesignSystemGallery: Bool

    static func parse(arguments: [String]) -> AppLaunchConfiguration {
        AppLaunchConfiguration(
            fixture: fixtureValue(in: arguments),
            resetsStore: arguments.contains("--reset-store") || arguments.contains("-reset-store"),
            resetsPreferences: arguments.contains("--reset-preferences"),
            initialSection: sectionValue(in: arguments) ?? .calendar,
            testsAuthentication: arguments.contains("--auth-testing"),
            showsDesignSystemGallery: arguments.contains("--design-system-gallery")
        )
    }

    private static func fixtureValue(in arguments: [String]) -> AppFixture? {
        value(afterAnyOf: ["--fixture", "--fixtures"], in: arguments)
            .flatMap(AppFixture.init(rawValue:))
    }

    private static func sectionValue(in arguments: [String]) -> AppSection? {
        value(afterAnyOf: ["--section"], in: arguments)
            .flatMap(AppSection.init(launchArgument:))
    }

    private static func value(afterAnyOf flags: Set<String>, in arguments: [String]) -> String? {
        for index in arguments.indices where flags.contains(arguments[index]) {
            let valueIndex = arguments.index(after: index)
            guard valueIndex < arguments.endIndex else { return nil }
            return arguments[valueIndex]
        }
        return nil
    }
}

extension AppDependencies {
    static func resolve(arguments: [String] = ProcessInfo.processInfo.arguments) -> AppDependencies {
        let configuration = AppLaunchConfiguration.parse(arguments: arguments)
        if arguments.contains("--ui-testing") || configuration.testsAuthentication {
            if arguments.contains("--reset-meal-microphone-tip") {
                UserDefaults.standard.removeObject(forKey: "meal.microphoneTipDismissed")
            }
            return uiTest(configuration: configuration)
        }
        return live(configuration: configuration)
    }

    static func live(
        configuration: AppLaunchConfiguration = .init(
            fixture: nil,
            resetsStore: false,
            initialSection: .calendar,
            showsDesignSystemGallery: false
        )
    ) -> AppDependencies {
        var dependencies = makeLive()
        dependencies.launchConfiguration = configuration
        return dependencies
    }

    static let preview = mock(
        environment: .preview,
        configuration: .init(
            fixture: .standard,
            resetsStore: false,
            initialSection: .home,
            showsDesignSystemGallery: false
        )
    )

    static let test = mock(
        environment: .test,
        configuration: .init(
            fixture: .empty,
            resetsStore: true,
            initialSection: .home,
            showsDesignSystemGallery: false
        )
    )

    static func uiTest(configuration: AppLaunchConfiguration) -> AppDependencies {
        mock(environment: .uiTest, configuration: configuration)
    }

    private static func mock(
        environment: AppRuntimeEnvironment,
        configuration: AppLaunchConfiguration
    ) -> AppDependencies {
        let responses: [MockRecipeDraftGenerator.Response]
        switch configuration.fixture {
        case .success, .standard, .longMaterials, .longLibrary:
            responses = [.init(outcome: .draft(.fixture))]
        case .failure, .error:
            responses = [
                .init(outcome: .failure(.rateLimited)),
                .init(outcome: .draft(.fixture)),
            ]
        case .slow:
            responses = [.init(delay: .seconds(5), outcome: .draft(.fixture))]
        case .invalid:
            responses = [.init(outcome: .draft(RecipeDraft(
                name: "",
                ingredients: .init(),
                steps: []
            )))]
        case .persistenceFailure:
            responses = [.init(outcome: .draft(.fixture))]
        case .empty, .none:
            responses = [.init(outcome: .failure(.invalidResponse))]
        }
        let generator = MockRecipeDraftGenerator(responses: responses)
        let fixtureResponses = ProcessInfo.processInfo.environment["YOUPU_RECIPE_RESPONSES"]
            .flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
        let jobAPI = DebugRecipeJobAPI(generator: generator, responsesBySource: fixtureResponses)
        let foodSubjectExtractor = FixtureFoodSubjectExtractor(
            fails: ProcessInfo.processInfo.arguments.contains("--photo-extraction-failure"),
            isNotPlatable: ProcessInfo.processInfo.arguments.contains("--photo-not-platable"),
            sampleDirectory: ProcessInfo.processInfo.environment["YOUPU_PHOTO_SUBJECT_DIRECTORY"],
            processingDelay: ProcessInfo.processInfo.arguments.contains("--photo-processing-slow") ? .seconds(5) : .zero
        )
        let repository: any RecipeRepository
        let cookingListRepository: any CookingListRepository
        if configuration.fixture == .persistenceFailure {
            repository = InMemoryRecipeRepository(saveError: .saveFailed)
            cookingListRepository = InMemoryCookingListRepository()
        } else if configuration.fixture == .error {
            repository = InMemoryRecipeRepository(readError: .readFailed)
            cookingListRepository = InMemoryCookingListRepository(readError: .readFailed)
        } else if environment == .uiTest {
            let repositories = makeDebugPersistentRepositories(
                environment: environment,
                resetsStore: configuration.resetsStore
            )
            repository = repositories.recipes
            cookingListRepository = repositories.cookingList
            // UI 测试通过环境注入样例，固定数据只放在测试 Bundle，不进入 App 资源。
            if let json = ProcessInfo.processInfo.environment["YOUPU_RECIPE_SAVED_FIXTURE"],
               let payload = try? JSONDecoder().decode(RecipePersistencePayload.self, from: Data(json.utf8)) {
                try? repository.save(payload.recipe())
            }
            if let json = ProcessInfo.processInfo.environment["YOUPU_RECIPE_DRAFT_FIXTURES"],
               let drafts = try? JSONDecoder().decode([RecipeDraft].self, from: Data(json.utf8)) {
                for (index, draft) in drafts.enumerated() {
                    let id = UUID(uuidString: String(format: "10000000-0000-0000-0000-%012d", index + 1))!
                    if let recipe = try? Recipe(confirmedDraft: draft, id: id,
                                               timestamp: Date(timeIntervalSince1970: Double(100 - index))) {
                        try? repository.save(recipe)
                    }
                }
            }
            if configuration.fixture == .standard || configuration.fixture == .longMaterials || configuration.fixture == .longLibrary {
                var recipes = configuration.fixture == .longLibrary ? Recipe.fixtureLongLibrary : Recipe.fixtureLibrary
                if configuration.fixture == .longMaterials {
                    recipes[0].ingredients += (1...24).map {
                        Recipe.Ingredient(name: "补充食材 \($0)", uses: [.init(at: "备料", quantityValue: 10, unit: "g", anchor: nil)])
                    }
                }
                for recipe in recipes {
                    try? repository.save(recipe)
                }
            }
        } else if configuration.fixture == .standard {
            repository = InMemoryRecipeRepository(recipes: Recipe.fixtureLibrary)
            cookingListRepository = InMemoryCookingListRepository()
        } else {
            repository = InMemoryRecipeRepository()
            cookingListRepository = InMemoryCookingListRepository()
        }

        let mealPhotoStore = try? SwiftDataMealPhotoStore(
            inMemory: environment != .uiTest,
            storeName: "MealPhotosUITests.store",
            resetsStore: environment == .uiTest && configuration.resetsStore
        )
        if environment == .uiTest, ProcessInfo.processInfo.arguments.contains("--meal-detail-fixture"),
           let mealPhotoStore {
            do { try seedMealDetail(in: mealPhotoStore) }
            catch { StartupDiagnostics.failure("mealDetailFixture", error: error) }
        }
        return AppDependencies(
            environment: environment,
            launchConfiguration: configuration,
            authSession: .fixture(signedIn: !configuration.testsAuthentication),
            cookingCountdownStore: CookingCountdownStore(),
            pendingSyncStore: InMemoryAccountPendingSyncStore(),
            accountLayout: nil,
            preferencesStore: environment == .uiTest
                ? UserDefaultsAppPreferencesStore(reset: configuration.resetsPreferences)
                : InMemoryAppPreferencesStore(),
            recipeJobAPI: jobAPI,
            activeRecipeJobStore: InMemoryActiveRecipeJobStore(),
            mealJobAPI: nil,
            activeMealJobStore: nil,
            foodSubjectExtractor: foodSubjectExtractor,
            objectRecognizer: ProcessInfo.processInfo.arguments.contains("--meal-food-layout-fixture")
                ? MealFoodLayoutFixture() as any ObjectRecognizing
                : ProcessInfo.processInfo.arguments.contains("--recipe-meal-fail-once")
                ? RecipeMealRetryFixture() as any ObjectRecognizing
                : FixtureObjectRecognizer(
                    isPlatable: ProcessInfo.processInfo.arguments.contains("--platable-analysis-true"),
                    slowMealAnalysis: ProcessInfo.processInfo.arguments.contains("--meal-analysis-slow")
                ),
            mealPhotoStore: mealPhotoStore ?? UnavailableMealPhotoStore(),
            recipeRepository: repository,
            cookingListRepository: cookingListRepository,
            recipeBackgroundActivity: ImmediateRecipeBackgroundActivityManager(),
            pushNotifications: PushNotificationCoordinator(api: nil)
        )
    }

    private static func seedMealDetail(in store: SwiftDataMealPhotoStore) throws {
        let id = UUID(uuidString: "92000000-0000-0000-0000-000000000001")!
        let date = Date()
        let calendar = Calendar.autoupdatingCurrent
        let totals = MealNutritionSnapshot.Nutrition(energyKcal: 100, proteinG: 3, fatG: 1, carbsG: 20, fiberG: 1)
        var food = MealNutritionSnapshot.Food(id: UUID(), name: "米饭", category: "grains_tubers",
            emoji: nil, quantityText: "一碗", estimatedGrams: 100, estimatedEatenGrams: 100,
            eaten: true, isDeleted: false, ingredients: [], nutrition: totals, assumption: nil)
        if ProcessInfo.processInfo.arguments.contains("--balance-ingredients") {
            let items = [("米饭","grains_tubers"), ("番茄","vegetables"), ("苹果","fruits"),
                         ("鱼肉","seafood"), ("蛋","eggs"), ("核桃","nuts_seeds"), ("牛奶","dairy")]
            food.ingredients = items.map { name, code in
                .init(id: UUID(), name: name, category: code, emoji: nil, estimatedRetainedGrams: 10,
                      estimatedEatenGrams: 10, eaten: true, isDeleted: false, nutrition: .unknown, assumption: nil)
            }
        }
        let snapshot = MealNutritionSnapshot(name: "米饭", foods: [food])
        let analysis = MealSyncedNutritionAnalysisDTO(id: UUID(), version: 1, previousSnapshotId: nil,
            formatVersion: 1, snapshot: snapshot, totals: totals, provider: nil, modelName: nil,
            promptVersion: nil, createdAt: date)
        let edit = MealSyncedEditDTO(id: UUID(), instructionText: "这是米饭吗？", status: "unchanged",
            baseSnapshotId: analysis.id, resultSnapshotId: nil,
            response: .init(changes: [], unresolved: []),
            createdAt: date, updatedAt: date)
        try store.applySyncedMeal(entityId: id, revision: 1, data: .init(mealDate: date,
            mealLocalDate: MealLocalDateFormatter.localDateString(from: date, in: calendar),
            mealTimezone: calendar.timeZone.identifier, photoTakenAt: nil, sourceKind: "recipe",
            title: snapshot.name, recognitionInputRole: nil, images: [], plating: nil, pendingStickerBounds: nil,
            edible: true, imageRecognitionStatus: "succeeded",
            currentSnapshotId: analysis.id, nutritionAnalyses: [analysis], edits: [edit]))
    }

    private static func makeDebugPersistentRepositories(
        environment: AppRuntimeEnvironment,
        resetsStore: Bool
    ) -> (
        recipes: any RecipeRepository,
        cookingList: any CookingListRepository,
        generationTasks: any RecipeGenerationTaskStoring
    ) {
        do {
            let upgradeMode = environment == .uiTest
                ? ProcessInfo.processInfo.environment["YOUPU_V16_UPGRADE_MODE"] : nil
            let preparesLegacy = upgradeMode == "prepare"
            let schema = Schema(versionedSchema: preparesLegacy ? RecipeSchemaV5.self : RecipeSchemaV6.self)
            // 分支 App 即使被误配到相同容器，也不得打开正式有谱的数据库文件。
            let fileName = upgradeMode != nil ? "YouPuV16UpgradeUITests.store" : (environment == .uiTest
                ? "YouPuMobileSAMUITests.store"
                : "YouPuMobileSAM.store")
            let baseURL = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            if preparesLegacy {
                for suffix in ["", "-wal", "-shm"] {
                    let url = baseURL.appending(path: fileName + suffix)
                    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                }
            }
            let configuration = ModelConfiguration(
                "RecipeStore",
                schema: schema,
                url: baseURL.appending(path: fileName),
                allowsSave: true,
                cloudKitDatabase: .none
            )
            let container = try ModelContainer(
                for: schema,
                migrationPlan: preparesLegacy ? nil : RecipeMigrationPlan.self,
                configurations: [configuration]
            )
            if preparesLegacy {
                // 准备真正的 V14 字段形状；升级阶段只按记录删除，不需要旧解码器。
                let context = ModelContext(container)
                var recipe = Recipe.fixtureLibrary[0]
                recipe.name = "升级前旧菜谱"
                context.insert(RecipePersistentModel(recipe: recipe))
                guard var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(RecipePersistencePayload(recipe: recipe))) as? [String: Any] else {
                    throw CocoaError(.coderReadCorrupt)
                }
                legacy["ingredients"] = try legacyIngredients(recipe.ingredients)
                legacy.removeValue(forKey: "flavor")
                legacy["flavorProfile"] = ["tasteScores": ["salty": 3, "oily": 2, "spicy": 1, "sweet": 1, "umami": 4], "mouthfeelTags": ["嫩滑"], "description": "旧版风味"]
                context.insert(RecipeV2PersistentModel(recipeID: recipe.id, payload: try JSONSerialization.data(withJSONObject: legacy)))
                context.insert(RecipeDataUpgradePersistentModel(key: "recipe-payload-v14-reset"))
                var list = CookingList()
                _ = list.add(recipe: recipe)
                guard var legacyList = try JSONSerialization.jsonObject(with: JSONEncoder().encode(list)) as? [String: Any],
                      var dishes = legacyList["dishes"] as? [[String: Any]], !dishes.isEmpty else {
                    throw CocoaError(.coderReadCorrupt)
                }
                dishes[0]["ingredients"] = try legacyIngredients(recipe.ingredients)
                legacyList["dishes"] = dishes
                context.insert(CookingListPersistentModel(id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!, payload: try JSONSerialization.data(withJSONObject: legacyList)))
                let task = RecipeGenerationTaskRecord(request: .init(sourceText: "保留升级原文", provider: "DeepSeek", modelName: "deepseek-flash", promptVersion: "recipe-draft-v14", temperature: 1, maximumOutputTokens: 32768), status: .running)
                context.insert(RecipeGenerationTaskPersistentModel(taskID: task.id, payload: try JSONEncoder().encode(task)))
                try context.save()
                // 新代码不读取旧 payload；只有准备页使用内存展示，下一次启动打开同一磁盘验证清空。
                return (InMemoryRecipeRepository(recipes: [recipe]), InMemoryCookingListRepository(cookingList: list), SwiftDataRecipeGenerationTaskStore(container: container))
            } else {
                try RecipeV16DataUpgrade.performIfNeeded(container: container)
            }
            let storeURL = baseURL.appending(path: fileName)
            let repository = try SwiftDataRecipeRepository(
                container: container,
                storeURL: storeURL,
                prefersAsyncQueries: environment == .live
            )
            let cookingListRepository = SwiftDataCookingListRepository(container: container)
            let generationTaskStore = SwiftDataRecipeGenerationTaskStore(container: container)
            if resetsStore {
                try repository.deleteAll()
                try cookingListRepository.deleteAll()
                try generationTaskStore.deleteAll()
            }
            return (repository, cookingListRepository, generationTaskStore)
        } catch {
            StartupDiagnostics.failure("repositories.open", error: error)
            return (
                InMemoryRecipeRepository(saveError: .unavailable),
                InMemoryCookingListRepository(saveError: .saveFailed),
                InMemoryRecipeGenerationTaskStore(saveError: .unavailable)
            )
        }
    }

    /// 仅用于隔离 UI 升级样例，不为生产增加旧版兼容读取。
    private static func legacyIngredients(_ ingredients: [Recipe.Ingredient]) throws -> [[String: Any]] {
        try ingredients.map { ingredient in
            guard var value = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ingredient)) as? [String: Any] else {
                throw CocoaError(.coderReadCorrupt)
            }
            value["quantityUnit"] = ingredient.uses.first?.unit ?? "g"
            value["uses"] = ingredient.uses.map { use -> [String: Any] in
                var result: [String: Any] = ["at": use.at, "quantityValue": use.quantityValue]
                result["anchor"] = use.anchor.map { $0 as Any } ?? NSNull()
                return result
            }
            return value
        }
    }
}

@MainActor
final class InMemoryAppPreferencesStore: AppPreferenceStoring {
    private var preferences: AppPreferences

    init(preferences: AppPreferences = AppPreferences()) {
        self.preferences = preferences
    }

    func load() -> AppPreferences { preferences }

    func save(_ preferences: AppPreferences) {
        self.preferences = preferences
    }
}

// 用于 UI 测试的可重试错误，不访问网络。
private struct MealFoodLayoutFixture: ObjectRecognizing, MealEditing {
    func editMeal(snapshot: MealNutritionSnapshot, message: String, followUp: MealEditFollowUpContext? = nil) async throws -> MealEditResponse {
        try await Task.sleep(for: .seconds(1))
        if message == "模拟失败" {
            throw MealRecognitionError.failed
        }
        return try await FixtureObjectRecognizer().editMeal(snapshot: snapshot, message: message, followUp: followUp)
    }

    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        try await FixtureObjectRecognizer(isPlatable: ProcessInfo.processInfo.arguments.contains("--platable-analysis-true")).recognizeObject(in: image, language: language)
    }

    func streamMealAnalysis(in image: Data) async throws -> AsyncThrowingStream<MealAnalysisEvent, Error> {
        let nutrition = ObjectRecognition.Food.Nutrition(energyKcal: 1, carbsG: 1, proteinG: 1, fatG: 0, fiberG: 0)
        let foods = [
            ObjectRecognition.Food(name: "番茄鸡蛋汤", category: "soup", emoji: "🥣", structuredQuantity: .init(value: 1, unit: "pot", size: "large"), servingG: 100,
                ingredients: [.init(name: "番茄", category: "vegetables", emoji: "🍅", estimatedGrams: 50)], nutrition: nutrition, cookingMethod: "boil"),
            ObjectRecognition.Food(name: "米饭", category: "staple", emoji: "🍚", structuredQuantity: .init(value: 1, unit: "bowl", size: nil), servingG: 100,
                ingredients: [.init(name: "大米", category: "grains_tubers", emoji: "🍚", estimatedGrams: 100)], nutrition: nutrition, cookingMethod: "steam")
        ]
        var recognition = ObjectRecognition(name: "一餐", edible: true)
        recognition.foods = foods
        return AsyncThrowingStream { continuation in
            continuation.yield(.completed(recognition))
            continuation.finish()
        }
    }
}

private actor RecipeMealRetryFixture: ObjectRecognizing, RecipeMealNutritionAnalyzing {
    private var failedIDs: Set<UUID> = []
    private let fixture = FixtureObjectRecognizer()

    func recognizeObject(in image: Data, language: String) async throws -> ObjectRecognition {
        try await fixture.recognizeObject(in: image, language: language)
    }

    func analyzeRecipeMeal(mealID: UUID, requestID: UUID, snapshotJSON: String) async throws -> RecipeMealNutritionResponse {
        if failedIDs.insert(mealID).inserted { throw QiShiAIError.offline }
        return try await fixture.analyzeRecipeMeal(mealID: mealID, requestID: requestID, snapshotJSON: snapshotJSON)
    }
}
private actor DebugRecipeJobAPI: RecipeJobAPIProviding {
    let generator: MockRecipeDraftGenerator
    let responsesBySource: [String: String]?
    private var jobs: [UUID: CreateRecipeGenerateJobRequest] = [:]
    private var outcomes: [UUID: BackendJobDetailResponse] = [:]

    init(generator: MockRecipeDraftGenerator, responsesBySource: [String: String]?) {
        self.generator = generator
        self.responsesBySource = responsesBySource
    }

    func submitRecipeGenerate(
        _ request: CreateRecipeGenerateJobRequest, deadline: ContinuousClock.Instant
    ) async throws -> BackendJobSummary {
        let id = request.clientRequestId
        let source = request.sourceText ?? request.retryOfJobId.flatMap { jobs[$0]?.sourceText }
        guard let source else { throw BackendAPIError.jobNotFound }
        jobs[id] = .init(sourceText: source, clientRequestId: request.clientRequestId,
                         retryOfJobId: request.retryOfJobId, plateSeedId: request.plateSeedId)
        return summary(id: id, request: request, status: .processing)
    }

    func fetchJobDetail(id: UUID, deadline: ContinuousClock.Instant) async throws -> BackendJobDetailResponse {
        if let outcome = outcomes[id] { return outcome }
        guard let request = jobs[id], let source = request.sourceText else { throw BackendAPIError.jobNotFound }
        let outcome: BackendJobDetailResponse
        do {
            let draft: RecipeDraft
            if let responsesBySource {
                guard let response = responsesBySource[source] else { throw QiShiAIError.validationFailed }
                draft = try JSONDecoder().decode(RecipeDraft.self, from: Data(response.utf8))
            } else {
                draft = try await generator.generateDraft(from: source)
            }
            let now = Date.now
            outcome = .init(job: summary(id: id, request: request, status: .succeeded),
                            recipe: .init(id: id, title: draft.name, schemaVersion: "v1", content: draft,
                                          plateSeedId: request.plateSeedId, revision: 1, createdAt: now, updatedAt: now))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            outcome = .init(job: summary(id: id, request: request, status: .failed), recipe: nil)
        }
        outcomes[id] = outcome
        return outcome
    }

    private func summary(
        id: UUID, request: CreateRecipeGenerateJobRequest, status: BackendJobStatus
    ) -> BackendJobSummary {
        let now = Date.now
        return .init(id: id, type: "recipe_generate", status: status, clientRequestId: request.clientRequestId,
                     retryOfJobId: request.retryOfJobId, resultRecipeId: status == .succeeded ? id : nil,
                     errorCode: nil, errorMessage: nil, attemptCount: 1, maxAttempts: 1,
                     startedAt: now, completedAt: nil, createdAt: now, updatedAt: now)
    }
}

#endif
