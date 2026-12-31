/**
 * [INPUT]: 依赖 SwiftData、账号存储、后端客户端和认证协调器。
 * [OUTPUT]: 装配账号仓库、同步协调器及共用媒体缓存。
 * [POS]: 认证、入谱、同步和媒体共用后端客户端。登录后装配账号仓库与媒体管线。为账号作用域提供食记任务接口和活跃任务存储。设置界面测试使用内存同步游标。 账号业务仓库共享同步写入上下文。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import SwiftData
import SwiftUI

enum AppRuntimeEnvironment: String, CaseIterable, Equatable {
    case live
#if DEBUG
    case preview
    case test
    case uiTest
#endif
}

@MainActor
struct AppDependencies {
    let environment: AppRuntimeEnvironment
#if DEBUG
    var launchConfiguration = AppLaunchConfiguration.parse(arguments: [])
#endif
    let authSession: SessionCoordinator
    let cookingCountdownStore: CookingCountdownStore
    let pendingSyncStore: any AccountPendingSyncStoring
    let accountLayout: AccountStorageLayout?
    let preferencesStore: any AppPreferenceStoring
    let recipeJobAPI: any RecipeJobAPIProviding
    let activeRecipeJobStore: any ActiveRecipeJobStoring
    let mealJobAPI: (any MealJobAPIProviding)?
    let activeMealJobStore: (any ActiveMealJobStoring)?
    let foodSubjectExtractor: any FoodSubjectExtracting
    let objectRecognizer: any ObjectRecognizing
    let mealPhotoStore: any MealPhotoStoring
    let recipeRepository: any RecipeRepository
    let cookingListRepository: any CookingListRepository
    let recipeBackgroundActivity: any RecipeBackgroundActivityManaging
    let pushNotifications: PushNotificationCoordinator
    let platingCatalogSync: PlatingCatalogSyncService

    var initialSection: AppSection {
#if DEBUG
        launchConfiguration.initialSection
#else
        .calendar
#endif
    }

#if !DEBUG
    static func resolve() -> AppDependencies {
        live()
    }

    static func live() -> AppDependencies {
        makeLive()
    }
#endif

    static func makeLive(
        reusing base: AppDependencies? = nil,
        layout: AccountStorageLayout? = nil,
        authSession: SessionCoordinator? = nil
    ) -> AppDependencies {
        let session = base?.authSession ?? authSession ?? makeLiveSession()
        let repositories = layout.map { makeLivePersistentRepositories(at: $0) } ?? (
            recipes: InMemoryRecipeRepository(saveError: .unavailable),
            cookingList: InMemoryCookingListRepository(saveError: .saveFailed),
            generationTasks: InMemoryRecipeGenerationTaskStore(saveError: .unavailable)
        )
        let activeJobStore: any ActiveRecipeJobStoring
        let pendingSyncStore: any AccountPendingSyncStoring
        if let layout {
            activeJobStore = FileActiveRecipeJobStore(fileURL: layout.activeRecipeJobs)
            pendingSyncStore = FileAccountPendingSyncStore(applicationSupport: layout.applicationSupport)
        } else {
            activeJobStore = InMemoryActiveRecipeJobStore()
            pendingSyncStore = InMemoryAccountPendingSyncStore()
        }
        let dependencies = AppDependencies(
            environment: .live,
            authSession: session,
            cookingCountdownStore: base?.cookingCountdownStore ?? CookingCountdownStore(),
            pendingSyncStore: pendingSyncStore,
            accountLayout: layout,
            preferencesStore: base?.preferencesStore ?? UserDefaultsAppPreferencesStore(),
            recipeJobAPI: session.client,
            activeRecipeJobStore: activeJobStore,
            mealJobAPI: session.client,
            activeMealJobStore: layout.map { FileActiveMealJobStore(fileURL: $0.activeMealJobs) },
            foodSubjectExtractor: VisionStickerExtractor(),
            objectRecognizer: ServerManagedObjectRecognizer(),
            mealPhotoStore: layout.map {
                makeLiveMealPhotoStore($0, recipeRepository: repositories.recipes)
            } ?? UnavailableMealPhotoStore(),
            recipeRepository: repositories.recipes,
            cookingListRepository: repositories.cookingList,
            recipeBackgroundActivity: base?.recipeBackgroundActivity ?? SystemRecipeBackgroundActivityManager(),
            pushNotifications: base?.pushNotifications ?? PushNotificationCoordinator(api: session.client),
            platingCatalogSync: base?.platingCatalogSync ?? PlatingCatalogSyncService(api: session.client, store: .shared)
        )
#if DEBUG
        if let base {
            var scopedDependencies = dependencies
            scopedDependencies.launchConfiguration = base.launchConfiguration
            return scopedDependencies
        }
#endif
        return dependencies
    }

    func makeRecipeGenerationCoordinator() -> RecipeGenerationCoordinator {
        let session = authSession
        return RecipeGenerationCoordinator(
            api: recipeJobAPI,
            store: activeRecipeJobStore,
            recipeRepository: recipeRepository,
            isNetworkAvailable: { session.isNetworkAvailable },
            onSessionInvalidated: { await session.handleSessionInvalidated() }
        )
    }

    func makeSyncCoordinator(userId: String) -> SyncCoordinator? {
        let stateStore: (any SyncStateStoring)? = {
#if DEBUG
            if environment == .uiTest, ProcessInfo.processInfo.arguments.contains("--settings-sync-fixture") {
                return InMemorySyncStateStore()
            }
#endif
            return accountLayout.map { FileSyncStateStore(fileURL: $0.syncState) }
        }()
        guard let stateStore else { return nil }
        let session = authSession
        return SyncCoordinator(
            userId: userId,
            api: session.client,
            pendingStore: pendingSyncStore,
            stateStore: stateStore,
            repository: recipeRepository,
            cookingList: cookingListRepository,
            isSessionActive: {
                guard case .authenticated = session.state else { return false }
                return session.user?.userId == userId
            },
            isNetworkAvailable: { session.isNetworkAvailable },
            onSessionInvalidated: { await session.handleSessionInvalidated() }
        )
    }

    func makeMediaPipeline(
        isSessionActive: @escaping @MainActor @Sendable () -> Bool,
        onSessionInvalidated: @escaping @MainActor @Sendable () async -> Void
    ) -> (api: any MediaAPIProviding, upload: MediaUploadCoordinator, download: MediaDownloadCoordinator,
          index: AccountMediaCacheIndex)? {
        guard let accountLayout else { return nil }
        let session = authSession
        let api = SessionReportingMediaAPI(api: session.client, isSessionActive: isSessionActive,
                                          onSessionInvalidated: onSessionInvalidated)
        let transfer = ObjectStorageTransferClient.shared
        let index = AccountMediaCacheIndex(layout: accountLayout)
        return (
            api,
            MediaUploadCoordinator(layout: accountLayout, api: api, transfer: transfer, cacheIndex: index,
                                   isNetworkAvailable: { session.isNetworkAvailable }),
            MediaDownloadCoordinator(layout: accountLayout, api: api, transfer: transfer, cacheIndex: index),
            index
        )
    }

    private static func makeLiveSession() -> SessionCoordinator {
        let store = KeychainAuthSessionStore()
        // iOS 卸载不会清空 Keychain；识别到全新安装/卸载重装时清除旧会话，确保先进入新客引导与登录页。
        if OnboardingStore().isFreshInstall() {
            try? store.clearSession()
        }
        let client = BackendAPIClient(baseURL: BackendConfiguration.current.baseURL, store: store)
        return SessionCoordinator(store: store, client: client)
    }

    func scoped(for userId: String, applicationSupport: URL = .applicationSupportDirectory) -> AppDependencies {
        guard environment == .live else { return self }
        let layout = AccountStorageLayout(userId: userId, applicationSupport: applicationSupport)
        let dependencies = Self.makeLive(reusing: self, layout: layout)
        RecipeImageReference.setActiveDirectory(layout.recipeImages)
        return dependencies
    }

    static func makeLiveMealPhotoStore(
        _ layout: AccountStorageLayout, recipeRepository: any RecipeRepository
    ) -> any MealPhotoStoring {
        StartupDiagnostics.stage("mealStore.open.begin")
        do {
            guard let recipeRepository = recipeRepository as? SwiftDataRecipeRepository else {
                throw RecipeRepositoryError.unavailable
            }
            let store = try SwiftDataMealPhotoStore(
                storeName: layout.mealStore.lastPathComponent,
                defersStartupMaintenance: true,
                defersTaskRecovery: true,
                baseDirectory: layout.directory,
                imageDirectory: layout.mealImages,
                referencedRecipeMediaFileNames: { try recipeRepository.referencedSharedMediaFileNames() },
                accountPersistence: (recipeRepository.container, recipeRepository.context)
            )
            StartupDiagnostics.stage("mealStore.open.end")
            return store
        } catch {
            StartupDiagnostics.failure("mealStore.open", error: error)
            return UnavailableMealPhotoStore()
        }
    }

    static func makeLivePersistentRepositories(at layout: AccountStorageLayout) -> (
        recipes: any RecipeRepository,
        cookingList: any CookingListRepository,
        generationTasks: any RecipeGenerationTaskStoring
    ) {
        do {
            let recipeSchema = Schema(versionedSchema: RecipeSchemaV6.self)
            let mealSchema = Schema(SwiftDataMealPhotoStore.modelTypes)
            let accountSchema = Schema(RecipeSchemaV6.models + SwiftDataMealPhotoStore.modelTypes)
            try FileManager.default.createDirectory(at: layout.directory, withIntermediateDirectories: true)
            let recipes = ModelConfiguration("RecipeStore", schema: recipeSchema, url: layout.recipeStore,
                                             allowsSave: true, cloudKitDatabase: .none)
            let meals = ModelConfiguration("MealRecords", schema: mealSchema, url: layout.mealStore,
                                           allowsSave: true, cloudKitDatabase: .none)
            let container = try ModelContainer(for: accountSchema, configurations: [recipes, meals])
            let repository = try SwiftDataRecipeRepository(
                container: container,
                storeURL: layout.recipeStore,
                prefersAsyncQueries: true
            )
            let cookingListRepository = SwiftDataCookingListRepository(container: container, sharedContext: repository.context)
            let generationTaskStore = SwiftDataRecipeGenerationTaskStore(container: container)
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
}

@MainActor
@Observable
final class AppSession {
    private let preferencesStore: any AppPreferenceStoring

    var keepScreenAwake: Bool { didSet { savePreferences() } }
    var hapticsEnabled: Bool { didSet { savePreferences() } }
    private(set) var feedbackEvent: AppFeedbackEvent?
    var isDetailCameraPresented = false

    init(preferencesStore: any AppPreferenceStoring) {
        self.preferencesStore = preferencesStore
        let preferences = preferencesStore.load()
        keepScreenAwake = preferences.keepScreenAwake
        hapticsEnabled = preferences.hapticsEnabled
    }

    func emitFeedback(_ style: AppFeedbackStyle) {
        guard hapticsEnabled else { return }
        feedbackEvent = AppFeedbackEvent(id: UUID(), style: style)
    }

    private func savePreferences() {
        preferencesStore.save(AppPreferences(
            keepScreenAwake: keepScreenAwake,
            hapticsEnabled: hapticsEnabled
        ))
    }
}

struct AppPreferences: Equatable {
    var keepScreenAwake = true
    var hapticsEnabled = true
}

@MainActor
protocol AppPreferenceStoring: AnyObject {
    func load() -> AppPreferences
    func save(_ preferences: AppPreferences)
}

@MainActor
final class UserDefaultsAppPreferencesStore: AppPreferenceStoring {
    private enum Key {
        static let keepScreenAwake = "app.preferences.keepScreenAwake"
        static let hapticsEnabled = "app.preferences.hapticsEnabled"
        static let all = [keepScreenAwake, hapticsEnabled]
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, reset: Bool = false) {
        self.defaults = defaults
        if reset {
            Key.all.forEach(defaults.removeObject(forKey:))
        }
    }

    func load() -> AppPreferences {
        AppPreferences(
            keepScreenAwake: defaults.object(forKey: Key.keepScreenAwake) as? Bool ?? true,
            hapticsEnabled: defaults.object(forKey: Key.hapticsEnabled) as? Bool ?? true
        )
    }

    func save(_ preferences: AppPreferences) {
        defaults.set(preferences.keepScreenAwake, forKey: Key.keepScreenAwake)
        defaults.set(preferences.hapticsEnabled, forKey: Key.hapticsEnabled)
    }
}

enum AppFeedbackStyle: Equatable {
    case selection
    case impactLight
    case impactSoft
    case success
    case warning

    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .selection: .selection
        case .impactLight: .impact(flexibility: .solid, intensity: 0.65)
        case .impactSoft: .impact(flexibility: .soft, intensity: 0.80)
        case .success: .success
        case .warning: .warning
        }
    }
}

struct AppFeedbackEvent: Equatable {
    let id: UUID
    let style: AppFeedbackStyle
}
