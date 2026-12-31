/**
 * [INPUT]: 依赖 Apple 授权通知、账号订阅服务、食谱与食记同步桥和媒体管线。
 * [OUTPUT]: 提供应用入口、账号生命周期与注销结果页。
 * [POS]: 账号作用域持有派生成品、上传下载和缓存维护任务。成品落盘后调度配额维护。关闭时释放内存并取消任务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AuthenticationServices
import SwiftUI
import os

enum StartupDiagnostics {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.guqinghua.bita", category: "Startup")

    static func stage(_ message: String) {
        logger.notice("[Startup] \(message, privacy: .public)")
    }

    static func failure(_ stage: String, error: Error) {
        let nsError = error as NSError
        logger.error("[Startup] \(stage, privacy: .public) failed type=\(String(reflecting: type(of: error)), privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code) description=\(nsError.localizedDescription, privacy: .private)")
    }
}

@main
struct AppEntry: App {
    @UIApplicationDelegateAdaptor(AppPushDelegate.self) private var pushDelegate
    private let dependencies: AppDependencies

    init() {
        StartupDiagnostics.stage("dependencies.begin")
        dependencies = AppDependencies.resolve()
        AppPushDelegate.bind(dependencies.pushNotifications)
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
    let subscriptions: SubscriptionManager
    let recipeGeneration: RecipeGenerationCoordinator
    let recipeSync: SyncCoordinator?
    let recipeArtworkCache: DerivedDisplayCache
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
    private var cacheMaintenance: Task<Void, Never>?
    private var isClosed = false
    private var isMediaClosed = false

    var mediaAPI: (any MediaAPIProviding)? { media?.api }
    var mediaUpload: MediaUploadCoordinator? { media?.upload }
    var mediaDownload: MediaDownloadCoordinator? { media?.download }

    init(userId: String, dependencies: AppDependencies) {
        self.userId = userId
        self.dependencies = dependencies
        let session = dependencies.authSession
        subscriptions = SubscriptionManager(userId: userId, client: session.client) { [weak session] in
            guard session?.user?.userId == userId else { return }
            await session?.handleSessionInvalidated()
        }
        recipeArtworkCache = DerivedDisplayCache(directory: dependencies.accountLayout?.derivedDisplayDirectory)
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
        recipeArtworkCache.onDiskWrite = { [weak self] in
            self?.maintainMediaCache(after: .seconds(2))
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
            mealJobs?.onPlatingInputReleased = { [weak bridge] in bridge?.scheduleMealSync($0) }
            mealJobs?.recipeForegroundMetadata = { path, id in
                let url = RecipeImageReference.url(for: path, directory: dependencies.accountLayout?.recipeImages)
                let file = try await Task.detached {
                    try MediaImageNormalizer().readCoordinateLockedFile(at: url)
                }.value
                return .init(role: "foreground", assetId: id, sha256: file.sha256,
                    mimeType: file.mimeType.rawValue, byteSize: file.byteSize, width: file.width, height: file.height)
            }
            mealJobs?.deleteRecipeForeground = { [weak self] id in
                _ = try await self?.mediaAPI?.deleteMedia(assetId: id, deadline: .now + .seconds(20))
            }
            store.removeUnusedMedia = { [weak download = media?.download] names, references in
                try download?.removeUnusedFiles(names, referencedFileNames: references)
            }
            store.onMediaAccess = { [weak download = media?.download] in download?.noteAccess(to: $0) }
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

    func maintainMediaCache(after delay: Duration = .zero) {
        cacheMaintenance?.cancel()
        cacheMaintenance = Task(priority: .utility) { [weak self] in
            do {
                try await Task.sleep(for: delay)
                guard let self, let index = self.media?.index, !self.isClosed,
                      let store = self.dependencies.mealPhotoStore as? SwiftDataMealPhotoStore else { return }
                guard let layout = self.dependencies.accountLayout else { return }
                let queue = try FileAccountPendingSyncStore(applicationSupport: layout.applicationSupport)
                    .records(for: self.userId)
                let pendingMealIDs = Set(queue.filter { $0.entityType == .meal }.map(\.entityId))
                let pendingRecipeIDs = Set(queue.filter { $0.entityType == .recipe }.map(\.entityId))
                var protected = try store.protectedImageNames(pendingMealIDs: pendingMealIDs)
                protected.formUnion(store.mediaFiles.activeFileNames)
                for recipe in try self.dependencies.recipeRepository.recipes() {
                    let synced = Set(recipe.syncedImages.map(\.role))
                    for (role, path) in ServerRecipeMapper.imagePaths(recipe) where !synced.contains(role.rawValue) || pendingRecipeIDs.contains(recipe.id) {
                        if let name = RecipeImageReference.sharedMediaFileName(for: path) { protected.insert(name) }
                    }
                }
                try index.evictColdFiles(userId: self.userId, protectedFileNames: protected)
            } catch is CancellationError {
                return
            } catch {
                AppLogger.warning(.recipeSync, "媒体缓存清理失败 error=\(AppLogger.describe(error))")
            }
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        subscriptions.close()
        cacheMaintenance?.cancel()
        mealSyncBridge?.close()
        recipeSync?.closeAccount()
        closeMedia()
        dependencies.cookingCountdownStore.cancelAll()
        mealJobs?.close()
        recipeGeneration.closeAccount()
        recipeArtworkCache.close()
        mealArchive.closeAccount()
        AppImagePipeline.shared.removeAll(cancelInFlight: true)
        StickerBackingCache.shared.removeAll(cancelInFlight: true)
        mealSyncBridge = nil
        mealJobs = nil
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
        media = nil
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scope: ActiveAccountScope?
    @State private var hasCompletedOnboarding: Bool

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
#if DEBUG
        if dependencies.launchConfiguration.forcesOnboarding {
            _hasCompletedOnboarding = State(initialValue: false)
        } else if dependencies.launchConfiguration.skipsOnboarding {
            _hasCompletedOnboarding = State(initialValue: true)
        } else {
            _hasCompletedOnboarding = State(initialValue: OnboardingStore().hasCompleted)
        }
#else
        _hasCompletedOnboarding = State(initialValue: OnboardingStore().hasCompleted)
#endif
    }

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
            case .deleting:
                AccountDeletionResultView(session: session)
            case .loggingOut:
                BootCheckingView(phase: .loggingOut)
            case .booting:
                BootCheckingView(phase: .booting)
            case .authenticated:
                if let scope, scope.userId == activeUserId {
                    RootView(dependencies: scope.dependencies, accountScope: scope)
                        .environment(scope.subscriptions)
                        .environment(scope.mediaDownload)
                        .environment(scope.recipeArtworkCache)
                        .environment(dependencies.platingCatalogSync)
                        .id(scope.userId)
                } else {
                    BootCheckingView(phase: .booting)
                }
            default:
                if !hasCompletedOnboarding, session.state == .unauthenticated {
                    OnboardingView {
                        OnboardingStore().markCompleted()
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                            hasCompletedOnboarding = true
                        }
                    }
                    .transition(.opacity)
                } else {
                    LoginView(session: session)
                        .transition(.opacity)
                }
            }
        }
        .onChange(of: activeUserId, initial: true) { _, userId in
            if userId != nil, !hasCompletedOnboarding {
                OnboardingStore().markCompleted()
                hasCompletedOnboarding = true
            }
            guard scope?.userId != userId else { return }
            scope?.close()
            scope = nil
            session.onWillEndSession = nil
            if let userId {
                let accountScope = ActiveAccountScope(userId: userId, dependencies: dependencies.scoped(for: userId))
                scope = accountScope
                if dependencies.environment == .live { accountScope.subscriptions.start() }
                session.onWillEndSession = { [weak accountScope] in accountScope?.close() }
                Task { await dependencies.pushNotifications.handleSignedIn(userId: userId) }
            }
        }
        .task {
            if scope == nil {
                session.onWillEndSession = { [store = dependencies.cookingCountdownStore] in store.cancelAll() }
            }
            session.onWillLogout = { [push = dependencies.pushNotifications] in
                await push.unbindCurrentDeviceBeforeLogout()
            }
            session.onSessionInvalidatedCleanup = { [push = dependencies.pushNotifications] in
                await push.handleSessionInvalidated()
            }
            if dependencies.environment == .live {
                Task { await dependencies.platingCatalogSync.syncIfNeeded(trigger: .launch) }
            }
            await session.start()
        }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            Task { await session.checkAppleCredential() }
        }
        .onChange(of: session.isNetworkAvailable) { _, available in
            if available {
                scope?.subscriptions.resume()
                if dependencies.environment == .live {
                    Task { await dependencies.platingCatalogSync.syncIfNeeded(trigger: .networkRestored) }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                session.handleSceneBecameActive()
                scope?.subscriptions.resume()
                Task { await dependencies.pushNotifications.refreshAuthorizationStatus() }
                if dependencies.environment == .live {
                    Task { await dependencies.platingCatalogSync.syncIfNeeded(trigger: .foreground) }
                }
            }
        }
        .authRevokedAlert(session)
    }
}
