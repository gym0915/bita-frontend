/**
 * [INPUT]: 依赖 SwiftUI、应用依赖、会话协调器和启动诊断。
 * [OUTPUT]: 提供应用入口与账号生命周期。
 * [POS]: 按账号持有食记模型与任务协调器。关闭账号时停止食记、同步和媒体任务。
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
                        download: MediaDownloadCoordinator)?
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
        mealJobs?.close()
        mealSyncBridge?.close()
        closeMedia()
        recipeSync?.closeAccount()
        recipeGeneration.closeAccount()
        mealArchive.closeAccount()
        cancelRootWork?()
        cancelRootWork = nil
        dependencies.cookingCountdownStore.cancelAll()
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
                        .id(scope.userId)
                } else {
                    BootCheckingView()
                }
            default:
#if DEBUG
                DevLoginView(session: session)
#else
                ReleaseLoginPlaceholderView()
#endif
            }
        }
        .onChange(of: activeUserId, initial: true) { _, userId in
            guard scope?.userId != userId else { return }
            scope?.close()
            scope = nil
            if let userId {
                scope = ActiveAccountScope(userId: userId, dependencies: dependencies.scoped(for: userId))
            }
        }
        .task { await session.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.handleSceneBecameActive() }
        }
        .authRevokedAlert(session)
    }
}
