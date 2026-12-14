/**
 * [INPUT]: 依赖账号作用域、食谱与食记同步桥和媒体管线。
 * [OUTPUT]: 提供应用入口与账号生命周期。
 * [POS]: 登录后装配账号功能，会话结束前关闭账号作用域。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import os

enum StartupDiagnostics {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.guqinghua.youpu", category: "Startup")

    static func stage(_ message: String) {
        logger.notice("[Startup] \(message, privacy: .public)")
    }

    static func failure(_ stage: String, error: Error) {
        let nsError = error as NSError
        logger.error("[Startup] \(stage, privacy: .public) failed type=\(String(reflecting: type(of: error)), privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code) description=\(nsError.localizedDescription, privacy: .private)")
    }
}

@main
struct QiShiApp: App {
    private let dependencies: AppDependencies

    init() {
        StartupDiagnostics.stage("dependencies.begin")
        dependencies = AppDependencies.resolve()
        StartupDiagnostics.stage("dependencies.end")
        CookingCountdownStore.cancelScheduledAlarms()
    }

    var body: some Scene {
        WindowGroup {
            AppStartupView(dependencies: dependencies)
                .environment(\.locale, Locale(identifier: "zh-Hans"))
                .preferredColorScheme(.light)
        }
    }
}

@MainActor
final class ActiveAccountScope {
    let userId: String
    let dependencies: AppDependencies
    let recipeGeneration: RecipeGenerationCoordinator
    let recipeSync: SyncCoordinator?
    let recipeArtworkCache = RecipePlatedArtworkCache()
    var cancelRootWork: (() -> Void)?
    private var mealSyncBridge: MealSyncBridge?
    private(set) var mealJobs: MealAnalysisJobCoordinator?
    private(set) lazy var mealArchive = MealArchiveViewModel(
        store: dependencies.mealPhotoStore, recognizer: dependencies.objectRecognizer,
        backgroundActivity: dependencies.recipeBackgroundActivity,
        onDemandWarmUp: { [dependencies] in try? await dependencies.foodSubjectExtractor.warmUp() },
        mediaDownload: mediaDownload, mealJobs: mealJobs,
        usesServerAnalysis: dependencies.environment == .live
    )

    private var media: (api: any MediaAPIProviding, upload: MediaUploadCoordinator,
                        download: MediaDownloadCoordinator, index: AccountMediaCacheIndex)?
    private var isClosed = false
    private var isMediaClosed = false

    var mediaAPI: (any MediaAPIProviding)? { media?.api }
    var mediaUpload: MediaUploadCoordinator? { media?.upload }
    var mediaDownload: MediaDownloadCoordinator? { media?.download }

    init(userId: String, dependencies: AppDependencies) {
        self.userId = userId
        self.dependencies = dependencies
        recipeGeneration = dependencies.makeRecipeGenerationCoordinator()
        recipeSync = dependencies.makeSyncCoordinator(userId: userId)
        media = dependencies.makeMediaPipeline(
            isSessionActive: { [weak self] in self?.canSendMediaRequests == true },
            onSessionInvalidated: { [weak self] in
                guard let self, self.canSendMediaRequests else { return }
                self.closeMedia()
                await dependencies.authSession.handleSessionInvalidated()
            }
        )
        recipeSync?.onRemoteRecipeChange = { [weak recipeArtworkCache] id, recipe in
            recipeArtworkCache?.retainCurrent(recipe.flatMap(RecipePlatedArtwork.init(recipe:)), for: id)
        }
        if let media, let recipeSync, let layout = dependencies.accountLayout {
            let store = RecipeSharedMediaStore(repository: dependencies.recipeRepository,
                mealStore: dependencies.mealPhotoStore as? SwiftDataMealPhotoStore, download: media.download,
                layout: layout)
            store.onChange = { [weak recipeSync] in recipeSync?.recipeImagesDidChange() }
            recipeSync.recipeMedia = store
            recipeSync.recipeBridge = RecipeSyncBridge(layout: layout, upload: media.upload,
                index: media.index, cleanup: { [weak store] in store?.cleanup($0) })
            media.upload.onRecipeReadyForSync = { [weak recipeSync] _ in recipeSync?.recipeMediaReady() }
        }
        if let store = dependencies.mealPhotoStore as? SwiftDataMealPhotoStore,
           let upload = media?.upload, let recipeSync,
           let api = dependencies.mealJobAPI, let jobs = dependencies.activeMealJobStore {
            let bridge = MealSyncBridge(store: store, upload: upload, sync: recipeSync)
            mealSyncBridge = bridge
            mealJobs = MealAnalysisJobCoordinator(
                api: api, jobs: jobs,
                store: store, recipes: dependencies.recipeRepository,
                prepareMeal: { try await bridge.prepareForAnalysis($0) },
                prepareRecipe: { id, path in
                    try await bridge.prepareRecipeForeground(id, path: path, recipes: dependencies.recipeRepository)
                },
                pull: { try await recipeSync.syncNow() },
                saveRecipeEdit: { try recipeSync.recordRecipeUpsert(previous: $0, updated: $1) },
                online: { dependencies.authSession.isNetworkAvailable },
                sessionActive: { [weak self] in self?.canSendMediaRequests == true },
                onSessionInvalidated: { await dependencies.authSession.handleSessionInvalidated() }
            )
            store.removeUnusedMedia = { [weak download = media?.download] names, references in
                try download?.removeUnusedFiles(names, referencedFileNames: references)
            }
            store.cachedMediaFile = { [weak download = media?.download] descriptor in
                try download?.cachedFile(for: descriptor)
            }
        }
    }

    func mealNetworkChanged() {
        if !dependencies.authSession.isNetworkAvailable { mealSyncBridge?.networkLost() }
        mealJobs?.networkChanged()
    }

    func retryMealSync() { mealSyncBridge?.retryPending() }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        mealSyncBridge?.close()
        closeMedia()
        recipeSync?.closeAccount()
        dependencies.cookingCountdownStore.cancelAll()
        mealJobs?.close()
        recipeGeneration.closeAccount()
        recipeArtworkCache.close()
        mealArchive.closeAccount()
        cancelRootWork?()
        cancelRootWork = nil
        if dependencies.accountLayout != nil {
            RecipeImageReference.setActiveDirectory(nil)
        }
    }

    private var canSendMediaRequests: Bool {
        guard !isClosed, !isMediaClosed, case .authenticated = dependencies.authSession.state else { return false }
        return dependencies.authSession.user?.userId == userId
    }

    private func closeMedia() {
        guard !isMediaClosed else { return }
        isMediaClosed = true
        recipeSync?.recipeMedia?.close()
        mediaUpload?.close()
        mediaDownload?.close()
        guard let directory = dependencies.accountLayout?.mediaTempDirectory,
              let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
              ) else { return }
        for file in files where file.pathExtension == "part" {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

private struct AppStartupView: View {
    let dependencies: AppDependencies
    @Environment(\.scenePhase) private var scenePhase
    @State private var scope: ActiveAccountScope?

    private var session: SessionCoordinator { dependencies.authSession }

    private var activeUserId: String? {
        switch session.state {
        case .authenticated: session.user?.userId
        default: nil
        }
    }

    var body: some View {
#if DEBUG
        if dependencies.launchConfiguration.showsDesignSystemGallery {
            DesignSystemGalleryView()
        } else {
            sessionContent
        }
#else
        sessionContent
#endif
    }

    private var sessionContent: some View {
        Group {
            switch session.state {
            case .booting, .loggingOut:
                BootCheckingView()
            case .authenticated:
                if let scope, scope.userId == activeUserId {
                    RootView(dependencies: scope.dependencies, accountScope: scope)
                        .environment(scope.mediaDownload)
                        .id(scope.userId)
                } else {
                    BootCheckingView()
                }
            default:
#if DEBUG
                DevLoginView(session: session)
#else
                ReleaseLoginPlaceholderView(session: session)
#endif
            }
        }
        .onChange(of: activeUserId, initial: true) { _, userId in
            guard scope?.userId != userId else { return }
            scope?.close()
            scope = nil
            session.onWillEndSession = nil
            if let userId {
                let accountScope = ActiveAccountScope(userId: userId, dependencies: dependencies.scoped(for: userId))
                scope = accountScope
                session.onWillEndSession = { [weak accountScope] in accountScope?.close() }
            }
        }
        .task { await session.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.handleSceneBecameActive() }
        }
        .authRevokedAlert(session)
    }
}
