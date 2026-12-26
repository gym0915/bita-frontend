/**
 * [INPUT]: 依赖账号作用域、同步、媒体下载和业务视图模型。
 * [OUTPUT]: 提供应用根视图 RootView。
 * [POS]: 装配首页与账号导航，显示入谱提交提示并维护媒体缓存。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

/// 应用根装配容器：
/// 仅负责持有应用级依赖与核心 ViewModel、协调跨模块业务事件与生命周期、组装导航壳及顶层弹层入口。
/// 高频滚动状态、底部悬浮栏（含按需倒计时）、全屏拍照转场均已下沉至独立子容器以隔离重绘。
struct RootView: View {
    let dependencies: AppDependencies
    private let accountScope: ActiveAccountScope?
    private var recipeSync: SyncCoordinator? { accountScope?.recipeSync }
    private var mediaUpload: MediaUploadCoordinator? { accountScope?.mediaUpload }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var router: AppRouter
    @State private var chromeState = RootChromeState()
    @State private var session: AppSession
    @State private var previewArtworkCache = DerivedDisplayCache()
    @State private var recipeLibrary: RecipeLibraryViewModel
    @State private var cookingList: CookingListViewModel
    private var cookingCountdownStore: CookingCountdownStore { dependencies.cookingCountdownStore }
    @State private var timerNavigationRequest: CookingCountdownStore.NavigationRequest?
    @State private var calendarSelection = Date()
    @State private var calendarTimezone = TimeZone.current
    @State private var hydratingCalendar: CalendarSelection?
    @State private var calendarPaginationTask: Task<Void, Never>?
    @State private var isAddingCookingMeals = false
    @State private var cookingDuplicateState: CookingMealDuplicates?
    @State private var cookingMealError = false
    @State private var completedRecipeToast: Recipe?
    @State private var showsCookingMealToast = false
    @State private var recipeSubmitToastID = 0
    @State private var showsRecipeSubmitToast = false
    @State private var syncErrorToastID = 0
    @State private var showsSyncErrorToast = false
    @State private var pushRouteNoticeToast: String?
    @State private var pushRouteNoticeToastID = 0
    @State private var pushForegroundRefreshTask: Task<Void, Never>?
    @State private var manualRefreshTask: Task<Void, Never>?
    @State private var syncedMealReloadTask: Task<Bool, Never>?
    @State private var cookingMealToastTask: Task<Void, Never>?

    @State private var failedRecipeToEdit: FailedRecipeGenerationItem?
    @State private var mealCaptureDate: Date?
    @State private var recipeGeneration: RecipeGenerationCoordinator
    @State private var mealArchive: MealArchiveViewModel
    @State private var mealLanding: PhotoLanding?
    @State private var mealStickerRevealTask: Task<Void, Never>?
    @Namespace private var cameraPresentationNamespace
    @Namespace private var mealLandingNamespace

    private struct CalendarSelection: Equatable {
        let date: Date
        let timezone: TimeZone
    }

    private var mealCalendarSelection: CalendarSelection {
        CalendarSelection(date: calendarSelection, timezone: calendarTimezone)
    }

    private var isMealCalendarVisible: Bool {
        router.selectedSection == .calendar && router.path(for: .calendar).isEmpty
            && router.presentedSheet != .mealCapture && scenePhase == .active
    }

    private var visibleCalendarSelection: CalendarSelection? {
        isMealCalendarVisible ? mealCalendarSelection : nil
    }

    init(dependencies: AppDependencies, accountScope: ActiveAccountScope? = nil) {
        self.dependencies = dependencies
        self.accountScope = accountScope
        let appSession = AppSession(preferencesStore: dependencies.preferencesStore)
        _router = State(initialValue: AppRouter(
            initialSection: dependencies.initialSection
        ))
        _session = State(initialValue: appSession)
        _recipeLibrary = State(initialValue: RecipeLibraryViewModel(
            repository: dependencies.recipeRepository,
            stickerCoordinator: RecipeStickerCoordinator(repository: dependencies.recipeRepository,
                recipeSync: accountScope?.recipeSync)
        ))
        _cookingList = State(initialValue: CookingListViewModel(
            recipeRepository: dependencies.recipeRepository,
            cookingListRepository: dependencies.cookingListRepository
        ))
        _recipeGeneration = State(initialValue:
            accountScope?.recipeGeneration ?? dependencies.makeRecipeGenerationCoordinator()
        )
        _mealArchive = State(initialValue: accountScope?.mealArchive ?? MealArchiveViewModel(
            store: dependencies.mealPhotoStore, recognizer: dependencies.objectRecognizer,
            backgroundActivity: dependencies.recipeBackgroundActivity,
            onDemandWarmUp: { try? await dependencies.foodSubjectExtractor.warmUp() },
            usesServerAnalysis: dependencies.environment == .live
        ))
    }

    private func checkCookingMeals() {
        guard !isAddingCookingMeals else { return }
        guard let store = dependencies.mealPhotoStore as? any MealRecipeStoring else {
            cookingMealError = true
            session.emitFeedback(.warning)
            return
        }
        let dishes = cookingList.cookingList.dishes
        guard !dishes.isEmpty else { return }
        do {
            let now = Date()
            let recorder = RecipeMealRecorder(store: store, imageStore: LocalRecipeImageStore(), recipeSync: recipeSync)
            let unrecorded = try recorder.unrecorded(dishes, on: now, calendar: .autoupdatingCurrent)
            if unrecorded.count == dishes.count { addCookingMeals(dishes) }
            else { cookingDuplicateState = CookingMealDuplicates(all: dishes, unrecordedIDs: Set(unrecorded.map(\.sourceRecipeID))) }
        } catch {
            cookingMealError = true
            session.emitFeedback(.warning)
        }
    }

    private func addCookingMeals(_ dishes: [CookingList.DishSnapshot]) {
        guard !isAddingCookingMeals, let store = dependencies.mealPhotoStore as? any MealRecipeStoring else { return }
        isAddingCookingMeals = true
        Task { @MainActor in
            defer { isAddingCookingMeals = false }
            let recorder = RecipeMealRecorder(store: store, imageStore: LocalRecipeImageStore(), recipeSync: recipeSync)
            let ids = await recorder.record(dishes: dishes, repository: dependencies.recipeRepository, on: Date())
            guard !ids.isEmpty else {
                session.emitFeedback(.warning)
                cookingMealError = true
                return
            }
            for id in ids { mealArchive.startRecipeAnalysis(id: id) }
            await mealArchive.load(date: calendarSelection)
            session.emitFeedback(.success)
            showsCookingMealToast = true
            cookingMealToastTask?.cancel()
            cookingMealToastTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { showsCookingMealToast = false }
            }
        }
    }

    private var rootContent: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                sectionStack(router.selectedSection, bottomInset: geometry.safeAreaInsets.bottom)

                RootBottomOverlayContainer(
                    router: router,
                    chromeState: chromeState,
                    recipeLibrary: recipeLibrary,
                    recipeGeneration: recipeGeneration,
                    countdownStore: cookingCountdownStore,
                    containerSize: geometry.size,
                    cameraPresentationNamespace: cameraPresentationNamespace,
                    onTimerTapped: { destination in
                        timerNavigationRequest = .init(destination: destination)
                        router.setPath([], for: .cookingList)
                        router.selectedSection = .cookingList
                    },
                    onCookingNutritionTapped: checkCookingMeals,
                    isAddingCookingMeals: isAddingCookingMeals
                )

                RootTopPaperMask(
                    router: router,
                    chromeState: chromeState,
                    containerMinY: geometry.frame(in: .global).minY,
                    topSafeAreaInset: geometry.safeAreaInsets.top
                )
            }
        }
        .sheet(item: $cookingDuplicateState) { state in
            CookingMealConfirmSheet(state: state) { selected in
                addCookingMeals(selected)
            }
        }
        .sheet(isPresented: $cookingMealError) {
            QiShiConfirmSheet(
                title: "cookingList.mealError.title",
                message: "cookingList.mealError.message",
                icon: .warning,
                primaryTitle: "common.done",
                primaryAction: {}
            )
        }
        .overlay(alignment: .top) {
            VStack(spacing: QiShiSpacing.small) {
                if router.presentedSheet != .recipeEntry { completionToast }
                if showsSyncErrorToast {
                    Text(verbatim: "网络异常，下拉刷新重试")
                        .qiShiTypography(.bodyEmphasized)
                        .padding(QiShiSpacing.regular)
                        .background(.regularMaterial, in: Capsule())
                }
                if showsRecipeSubmitToast && router.presentedSheet != .recipeEntry {
                    Text("整理中，请稍等")
                        .qiShiTypography(.bodyEmphasized)
                        .padding(QiShiSpacing.regular)
                        .background(.regularMaterial, in: Capsule())
                }
                if showsCookingMealToast {
                    Text("recipeDetail.mealAdded.toast")
                        .qiShiTypography(.bodyEmphasized)
                        .padding(QiShiSpacing.regular)
                        .background(.regularMaterial, in: Capsule())
                        .accessibilityIdentifier("cooking-list-meal-added-toast")
                }
            }
            .padding(.horizontal, QiShiSpacing.regular)
            .padding(.top, QiShiSpacing.large)
        }
        .task(id: recipeSubmitToastID) {
            guard showsRecipeSubmitToast else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { showsRecipeSubmitToast = false }
        }
        .task(id: syncErrorToastID) {
            guard showsSyncErrorToast else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { showsSyncErrorToast = false }
        }
        .task(id: completedRecipeToast?.id) {
            guard let id = completedRecipeToast?.id else { return }
            do {
                try await Task.sleep(for: .seconds(3.5))
                if completedRecipeToast?.id == id { dismissCompletionToast() }
            } catch { }
        }
    }

    private var calendarContent: some View {
        rootContent
        .task {
            StartupDiagnostics.stage("root.cookingList.begin")
            cookingList.load()
            accountScope?.mealJobs?.restoreOnLaunch()
            accountScope?.retryMealSync()
            recipeSync?.syncOnLaunch()
            accountScope?.maintainMediaCache(after: .seconds(5))
            if scenePhase == .active { mediaUpload?.handleSceneBecameActive() }
            if scenePhase == .background { mediaUpload?.handleSceneDidEnterBackground() }
            StartupDiagnostics.stage("root.recipeRecovery.begin")
            if scenePhase == .active { recipeGeneration.handleSceneBecameActive() }
            else {
                recipeGeneration.handleSceneBecameInactive()
                recipeGeneration.restoreOnLaunch()
            }
            StartupDiagnostics.stage("root.mealArchive.begin")
            if !isMealCalendarVisible { await mealArchive.load(date: calendarSelection) }
            StartupDiagnostics.stage("root.mealArchive.end")
            await dependencies.mealPhotoStore.performDeferredMaintenance()
        }
        .onChange(of: mealArchive.photos.map(\.imageVersion)) { _, _ in
            guard router.presentedSheet != .mealCapture, let landing = mealLanding,
                  let photo = mealArchive.photos.first(where: { $0.id == landing.id }),
                  !photo.stickerPending else { return }
            revealMealSticker(photo.image, for: landing.id)
        }
        .onChange(of: mealCalendarSelection) { _, _ in mealLanding = nil }
        .onChange(of: visibleCalendarSelection) { oldSelection, _ in
            guard oldSelection != nil else { return }
            calendarPaginationTask?.cancel()
            syncedMealReloadTask?.cancel()
            manualRefreshTask?.cancel()
        }
        .task(id: visibleCalendarSelection) {
            guard let selection = visibleCalendarSelection else { return }
            await loadCalendar(selection)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            updateMealCalendarTimezone()
        }
    }

    private var syncContent: some View {
        calendarContent
        .onChange(of: router.presentedSheet) { _, sheet in
            if sheet != .recipeEntry { failedRecipeToEdit = nil }
            if sheet == .mealCapture {
                dismissCompletionToast()
                mealLanding = nil
                mealCaptureDate = calendarSelection
            }
        }
        .onChange(of: session.isDetailCameraPresented) { _, isPresented in
            if isPresented { dismissCompletionToast() }
        }
        .task(id: recipeGeneration.completedInSessionCount) {
            guard let recipeID = recipeGeneration.lastCompletedRecipeID else { return }
            session.emitFeedback(.success)
            if router.selectedSection == .home && router.path(for: .home).isEmpty && !reduceMotion {
                do { try await Task.sleep(for: .seconds(OrganizingPlateBloomPhase.completionDuration)) }
                catch { return }
            }
            recipeDidComplete(recipeID)
        }
        .onChange(of: dependencies.authSession.isNetworkAvailable) { _, available in
            recipeGeneration.handleNetworkChanged()
            accountScope?.mealNetworkChanged()
            if available {
                recipeSync?.handleNetworkRestored()
                mediaUpload?.handleNetworkRestored()
            } else {
                recipeSync?.handleNetworkLost()
            }
        }
        .onChange(of: recipeSync?.recoveryFailureCount) { _, count in
            let isRecipeLibraryVisible = router.selectedSection == .home && router.path(for: .home).isEmpty
            guard count != nil, manualRefreshTask == nil, scenePhase == .active,
                  isRecipeLibraryVisible || isMealCalendarVisible else { return }
            showSyncErrorToast()
        }
        .onChange(of: recipeSync?.libraryRevision) { _, _ in
            recipeLibrary.load()
            cookingList.load()
        }
        .onChange(of: recipeSync?.mealLibraryRevision) { _, _ in
            guard manualRefreshTask == nil else { return }
            Task {
                guard manualRefreshTask == nil else { return }
                if !(await reloadSyncedMeals()) {
                    showSyncErrorToast()
                }
            }
        }
        .onChange(of: dependencies.authSession.state) { previous, current in
            if previous == .authenticated(isOffline: true), current == .authenticated(isOffline: false) {
                recipeGeneration.handleNetworkChanged()
                accountScope?.mealNetworkChanged()
                recipeSync?.handleNetworkRestored()
                mediaUpload?.handleNetworkRestored()
            }
        }
        .onChange(of: recipeLibrary.stickerCoordinator.revision) { _, _ in
            recipeLibrary.load()
        }
    }

    var body: some View {
        syncContent
        .onChange(of: router.selectedSection) { _, section in
            if section != .calendar { mealLanding = nil }
            if section != .cookingList { timerNavigationRequest = nil }
            chromeState.setBottomNavigationVisible(true)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, mealLanding?.sticker != nil { mealLanding?.styled = true }
            if phase == .active {
                updateMealCalendarTimezone()
                recipeGeneration.handleSceneBecameActive()
                accountScope?.mealJobs?.restoreOnLaunch()
                recipeSync?.handleSceneBecameActive()
                mediaUpload?.handleSceneBecameActive()
                recipeLibrary.load()
            } else {
                recipeGeneration.handleSceneBecameInactive()
                if phase == .background {
                    mediaUpload?.handleSceneDidEnterBackground()
                    accountScope?.maintainMediaCache()
                }
                dismissCompletionToast()
            }
        }
        .onChange(of: scenePhase == .active && session.keepScreenAwake, initial: true) { _, shouldStayAwake in
            UIApplication.shared.isIdleTimerDisabled = shouldStayAwake
        }
        .onAppear {
            guard let accountScope else { return }
            accountScope.cancelRootWork = { [weak stickerCoordinator = recipeLibrary.stickerCoordinator] in
                stickerCoordinator?.cancelAll()
            }
        }
        .onAppear {
            dependencies.pushNotifications.onForegroundRemotePush = {
                pushForegroundRefreshTask?.cancel()
                pushForegroundRefreshTask = Task {
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                    try? await recipeSync?.syncNow()
                    recipeLibrary.load()
                }
            }
        }
        .task(id: dependencies.pushNotifications.pendingRoute) {
            await handlePendingPushRoute()
        }
        .onDisappear {
            calendarPaginationTask?.cancel()
            manualRefreshTask?.cancel()
            syncedMealReloadTask?.cancel()
            pushForegroundRefreshTask?.cancel()
            dependencies.pushNotifications.onForegroundRemotePush = nil
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .sheet(item: presentedSheetBinding) { sheet in
            AppSheetView(
                sheet: sheet,
                failedRecipe: failedRecipeToEdit,
                accountStorageKey: dependencies.accountLayout?.directory.lastPathComponent,
                allowsRecipeSamples: recipeLibrary.totalRecipeCount == 0
                    && !recipeGeneration.isActive
                    && recipeGeneration.failedTasks.isEmpty
                    && recipeLibrary.finishingGeneration == nil,
                onRecipeSubmitted: submitRecipeEntry
            )
            .overlay(alignment: .top) {
                completionToast
                    .padding(.horizontal, QiShiSpacing.regular)
                    .padding(.top, QiShiSpacing.small)
            }
        }
        .fullScreenCover(isPresented: mealCaptureBinding, onDismiss: {
            mealCaptureDate = nil
        }) {
            RootMealCaptureFlowView(
                captureDate: mealCaptureDate ?? calendarSelection,
                mealArchive: mealArchive,
                mealSyncRevision: recipeSync?.mealLibraryRevision,
                onDemandWarmUp: { try? await dependencies.foodSubjectExtractor.warmUp() },
                onConfirmedNavigateToCalendar: {
                    router.selectedSection = .calendar
                    router.setPath([], for: .calendar)
                    Task { await dependencies.pushNotifications.presentPrePromptIfNeeded() }
                },
                onDismiss: { router.presentedSheet = nil }
            )
            .navigationTransition(.zoom(sourceID: "meal-camera", in: cameraPresentationNamespace))
            .interactiveDismissDisabled()
        }
        .sheet(isPresented: pushPrePromptBinding) {
            NotificationPrePromptSheet(
                onAccept: {
                    Task { await dependencies.pushNotifications.acceptPrePrompt() }
                },
                onDismiss: {
                    dependencies.pushNotifications.dismissPrePrompt()
                }
            )
        }
        .overlay(alignment: .top) {
            if let pushRouteNoticeToast {
                Text(pushRouteNoticeToast)
                    .qiShiTypography(.bodyEmphasized)
                    .padding(QiShiSpacing.regular)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, QiShiSpacing.large)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("push-route-notice-toast")
            }
        }
        .task(id: pushRouteNoticeToastID) {
            guard pushRouteNoticeToast != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { pushRouteNoticeToast = nil }
        }
        .background {
            if AppSectionNavigation.sections.contains(router.selectedSection)
                && router.path(for: router.selectedSection).isEmpty {
                QiShiPaperTextureBackground()
            } else {
                QiShiColor.surfaceCanvas
            }
        }
        .environment(session)
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.light)
        .sensoryFeedback(trigger: session.feedbackEvent) { _, event in
            event?.style.sensoryFeedback
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("root-view")
    }

    @ViewBuilder
    private var completionToast: some View {
        if let recipe = completedRecipeToast {
            RecipeCompletionToastView(
                recipe: recipe,
                onOpen: {
                    dismissCompletionToast()
                    recipeLibrary.load()
                    router.presentedSheet = nil
                    router.setPath([.detail(id: recipe.id)], for: .home)
                    router.selectedSection = .home
                },
                onDismiss: dismissCompletionToast
            )
            .transition(reduceMotion ? .opacity : .offset(y: -12).combined(with: .opacity))
        }
    }

    private func recipeDidComplete(_ id: UUID) {
        recipeLibrary.load()
        let isCapturing = router.presentedSheet == .mealCapture
            || mealCaptureDate != nil || session.isDetailCameraPresented
        guard RecipeCompletionToastView.shouldShow(scenePhase: scenePhase, isCapturing: isCapturing),
              let recipe = try? dependencies.recipeRepository.recipe(id: id) else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            completedRecipeToast = recipe
        }
    }

    private func dismissCompletionToast() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            completedRecipeToast = nil
        }
    }

    private var mealCaptureBinding: Binding<Bool> {
        Binding(
            get: { router.presentedSheet == .mealCapture },
            set: { if !$0 { router.presentedSheet = nil } }
        )
    }

    private var presentedSheetBinding: Binding<AppSheet?> {
        Binding(
            get: { router.presentedSheet == .recipeEntry ? .recipeEntry : nil },
            set: { router.presentedSheet = $0 }
        )
    }

    private func revealMealSticker(_ sticker: UIImage, for id: UUID) {
        mealStickerRevealTask?.cancel()
        mealLanding?.sticker = sticker
        mealStickerRevealTask = Task {
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled, mealLanding?.id == id else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: QiShiMotion.transitionDuration)) {
                mealLanding?.styled = true
            }
        }
    }

    private func submitRecipeEntry(_ sourceText: String, replacingFailedTaskID: UUID?) -> RecipeGenerationSubmitResult {
        let result = recipeGeneration.submit(sourceText: sourceText, replacingFailedTaskID: replacingFailedTaskID)
        guard result == .submitted else { return result }
        router.selectedSection = .home
        router.setPath([], for: .home)
        router.presentedSheet = nil
        showsRecipeSubmitToast = true
        recipeSubmitToastID += 1
        Task { await dependencies.pushNotifications.presentPrePromptIfNeeded() }
        return result
    }

    private var pushPrePromptBinding: Binding<Bool> {
        Binding(
            get: { dependencies.pushNotifications.showsPrePrompt },
            set: { newValue in
                if !newValue && dependencies.pushNotifications.showsPrePrompt {
                    dependencies.pushNotifications.dismissPrePrompt()
                }
            }
        )
    }

    private func handlePendingPushRoute() async {
        guard let route = dependencies.pushNotifications.consumePendingRoute() else { return }
        router.presentedSheet = nil
        try? await recipeSync?.syncNow()

        switch route.entityType {
        case .recipe:
            recipeLibrary.load()
            router.selectedSection = .home
            let recipe = try? await dependencies.recipeRepository.recipeAsync(id: route.entityId)
            if recipe != nil {
                router.setPath([.detail(id: route.entityId)], for: .home)
            } else {
                router.setPath([], for: .home)
                pushRouteNoticeToast = "该内容已不存在"
                pushRouteNoticeToastID += 1
            }
        case .meal:
            var calendar = Calendar.current
            calendar.timeZone = calendarTimezone
            let targetDate: Date
            if let localDate = route.mealLocalDate,
               let parsed = MealLocalDateFormatter.date(fromLocalDate: localDate, in: calendar) {
                targetDate = parsed
                calendarSelection = parsed
            } else {
                targetDate = calendarSelection
            }
            router.selectedSection = .calendar
            await mealArchive.load(date: targetDate, calendar: calendar)
            let photos = (try? await dependencies.mealPhotoStore.photos(on: targetDate, calendar: calendar)) ?? []
            if mealArchive.photos.contains(where: { $0.id == route.entityId })
                || photos.contains(where: { $0.id == route.entityId }) {
                router.setPath([.mealDetail(id: route.entityId)], for: .calendar)
            } else {
                router.setPath([], for: .calendar)
                pushRouteNoticeToast = "该内容已不存在"
                pushRouteNoticeToastID += 1
            }
        }
    }

    private func pathBinding(for section: AppSection) -> Binding<[AppRoute]> {
        Binding(
            get: { router.path(for: section) },
            set: { router.setPath($0, for: section) }
        )
    }

    private func showSyncErrorToast() {
        showsSyncErrorToast = true
        syncErrorToastID += 1
    }

    private func loadCalendar(_ selection: CalendarSelection) async {
        var calendar = Calendar.current
        calendar.timeZone = selection.timezone
        await mealArchive.load(date: selection.date, calendar: calendar)
        guard !Task.isCancelled, visibleCalendarSelection == selection else { return }
        var recovery: ManualSyncOutcome?
        if let recipeSync, recipeSync.mealRangeToHydrate(selection.date, calendar: calendar) != nil {
            hydratingCalendar = selection
            recovery = await recipeSync.hydrateMealDate(selection.date, calendar: calendar)
            if hydratingCalendar == selection { hydratingCalendar = nil }
            guard !Task.isCancelled, visibleCalendarSelection == selection else { return }
            await mealArchive.reloadSyncedMeals(date: selection.date, calendar: calendar)
        }
        guard !Task.isCancelled, visibleCalendarSelection == selection else { return }
        let imagesReady = await mealArchive.downloadMissingDisplayImages(for: selection.date)
        if !Task.isCancelled, visibleCalendarSelection == selection,
           recovery.isSyncFailure || !imagesReady {
            showSyncErrorToast()
        }
    }

    private func loadMoreMeals(after id: UUID?) {
        guard calendarPaginationTask == nil, let selection = visibleCalendarSelection else { return }
        calendarPaginationTask = Task {
            defer { calendarPaginationTask = nil }
            let loaded = await mealArchive.loadMore(after: id, downloadImages: false)
            guard !Task.isCancelled, visibleCalendarSelection == selection else { return }
            let imagesReady = await mealArchive.downloadMissingDisplayImages(for: selection.date)
            if !Task.isCancelled, !loaded || !imagesReady { showSyncErrorToast() }
        }
    }

    private func loadMoreRecipes() async {
        let result = await recipeSync?.loadMoreRecipes()
        if result.isSyncFailure && !Task.isCancelled { showSyncErrorToast() }
    }

    private func loadRecipeDisplay(id: UUID, retryFailed: Bool) async {
        guard let recipeSync, let media = recipeSync.recipeMedia else { return }
        do {
            _ = try await media.hydrate(id: id, includeDetail: false, retryFailed: retryFailed)
        } catch {
            if !Task.isCancelled { showSyncErrorToast() }
        }
    }

    private func refreshDetail() async {
        let result = await recipeSync?.syncManually()
        if !Task.isCancelled, result.isSyncFailure { showSyncErrorToast() }
    }

    private func refreshLibrary(for section: AppSection) async {
        if let manualRefreshTask {
            await manualRefreshTask.value
            return
        }
        let task = Task {
            defer { manualRefreshTask = nil }
            mediaUpload?.retryFailed()
            accountScope?.retryMealSync()
            let result = await recipeSync?.syncManually()
            guard !Task.isCancelled else { return }
            var recovery: ManualSyncOutcome?
            var imagesReady = true
            if section == .calendar, let selection = visibleCalendarSelection {
                var calendar = Calendar.current
                calendar.timeZone = selection.timezone
                if !result.isSyncFailure {
                    recovery = await recipeSync?.hydrateMealDate(selection.date, calendar: calendar)
                }
                guard !Task.isCancelled, visibleCalendarSelection == selection else { return }
                imagesReady = await reloadSyncedMeals(retryFailed: true)
            } else if section == .home && !result.isSyncFailure {
                recovery = await recipeSync?.loadMoreRecipes()
            }
            guard !Task.isCancelled else { return }
            if result.isSyncFailure || recovery.isSyncFailure || !imagesReady { showSyncErrorToast() }
        }
        manualRefreshTask = task
        await task.value
    }

    private func updateMealCalendarTimezone() {
        let timezone = TimeZone.current
        guard timezone != calendarTimezone else { return }
        var calendar = Calendar.current
        calendar.timeZone = timezone
        let selectionKey = MealLocalDateFormatter.localDateString(for: calendarSelection, timeZone: calendarTimezone)
        calendarSelection = MealLocalDateFormatter.date(fromLocalDate: selectionKey, in: calendar) ?? calendarSelection
        if let date = mealCaptureDate {
            let captureKey = MealLocalDateFormatter.localDateString(for: date, timeZone: calendarTimezone)
            mealCaptureDate = MealLocalDateFormatter.date(fromLocalDate: captureKey, in: calendar) ?? date
        }
        calendarTimezone = timezone
    }

    private func reloadSyncedMeals(retryFailed: Bool = false) async -> Bool {
        if let syncedMealReloadTask {
            let result = await syncedMealReloadTask.value
            if !retryFailed { return result }
        }
        let task = Task {
            defer { syncedMealReloadTask = nil }
            var revision: Int?
            var imagesReady: Bool
            repeat {
                revision = recipeSync?.mealLibraryRevision
                let selection = mealCalendarSelection
                await mealArchive.reloadSyncedMeals(date: selection.date)
                if visibleCalendarSelection == selection {
                    imagesReady = await mealArchive.downloadMissingDisplayImages(for: selection.date,
                                                                                retryFailed: retryFailed)
                } else {
                    imagesReady = true
                }
            } while !Task.isCancelled && revision != recipeSync?.mealLibraryRevision
            return Task.isCancelled || imagesReady
        }
        syncedMealReloadTask = task
        return await task.value
    }

    private func sectionStack(_ section: AppSection, bottomInset: CGFloat) -> some View {
        AppPageNavigationContainer(
            path: pathBinding(for: section),
            transparentRootBackground: section == .cookingList || section == .home || section == .calendar
        ) {
            NavigationStack {
                AppSectionPageSwitcher(router: router) { page in
                    ZStack {
                        AppSectionView(
                            section: page,
                            chromeState: chromeState,
                            calendarSelection: $calendarSelection,
                            router: router,
                            recipeLibrary: recipeLibrary,
                            cookingList: cookingList,
                            cookingCountdownStore: cookingCountdownStore,
                            timerNavigationRequest: timerNavigationRequest,
                            onTimerNavigationRequestHandled: { requestID in
                                guard timerNavigationRequest?.id == requestID else { return }
                                timerNavigationRequest = nil
                            },
                            recipeGeneration: recipeGeneration,
                            mealArchive: mealArchive,
                            mealLanding: mealLanding,
                            mealLandingNamespace: reduceMotion ? nil : mealLandingNamespace,
                            isMealCapturePresented: router.presentedSheet == .mealCapture,
                            syncMealDates: recipeSync?.mealDates ?? [],
                            isRestoringMeals: recipeSync?.isBootstrapping == true || hydratingCalendar == mealCalendarSelection,
                            isBootstrapping: recipeSync?.isBootstrapping == true,
                            hasMoreRecipes: recipeSync?.hasMoreRecipes == true,
                            onRefresh: { await refreshLibrary(for: page) },
                            onLoadMoreRecipes: loadMoreRecipes,
                            onLoadRecipeDisplay: loadRecipeDisplay,
                            onDisplayLoadFailure: showSyncErrorToast,
                            onLoadMoreMeals: loadMoreMeals,
                            onEditFailedRecipe: { failedRecipe in
                                failedRecipeToEdit = failedRecipe
                                router.presentedSheet = .recipeEntry
                            }
                        )
                        .contentMargins(.bottom, bottomInset, for: .scrollContent)
                        .modifier(PaperNavigationBackground(isEnabled: page == .cookingList || page == .home || page == .calendar))
                    }
                }
                .ignoresSafeArea(.container, edges: .bottom)
                // 固定顶栏位于栏目切换区域外，由首页容器持续持有。
                .overlay(alignment: .top) {
                    RootSectionNavigationBar(
                        section: section,
                        router: router,
                        chromeState: chromeState,
                        cookingList: cookingList,
                        recipeSync: recipeSync,
                        mediaUpload: mediaUpload
                    )
                }
                .background(QiShiPaperTextureBackground())
                .containerBackground(.clear, for: .navigation)
            }
            .scrollEdgeEffectHidden(section == .home || section == .cookingList || section == .calendar, for: [.top, .bottom])
            .environment(session)
            .environment(cookingList)
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            .preferredColorScheme(.light)
        } destination: { route in
            Group {
                switch route {
                case .detail(let id):
                    RecipeDetailScreen(
                        recipeID: id,
                        initialRecipe: recipeLibrary.recipes.first { $0.id == id },
                        artworkCache: accountScope?.recipeArtworkCache ?? previewArtworkCache,
                        repository: dependencies.recipeRepository,
                        cookingListRepository: dependencies.cookingListRepository,
                        mealStore: dependencies.mealPhotoStore as? any MealRecipeStoring,
                        foodSubjectExtractor: dependencies.foodSubjectExtractor,
                        objectRecognizer: dependencies.objectRecognizer,
                        stickerCoordinator: recipeLibrary.stickerCoordinator,
                        recipeSync: recipeSync,
                        mealJobs: accountScope?.mealJobs,
                        usesServerAnalysis: dependencies.environment == .live,
                        onBack: { router.setPath([], for: .home) },
                        onDeleted: {
                            recipeLibrary.load()
                            router.pop(in: .home)
                        },
                        onPhotoSaved: {
                            recipeLibrary.load()
                            cookingList.load()
                        },
                        onMealAdded: { id in
                            mealArchive.startRecipeAnalysis(id: id)
                            Task { await mealArchive.load(date: calendarSelection) }
                        },
                        onRefreshMedia: refreshDetail,
                        onDisplayLoadFailure: showSyncErrorToast
                    )
                case .mealDetail(let id):
                    MealDetailView(id: id, viewModel: mealArchive,
                                   transitionNamespace: mealLandingNamespace,
                                   mealSyncRevision: recipeSync?.mealLibraryRevision,
                                   onDisplayDownloadFailure: showSyncErrorToast,
                                   onRefresh: refreshDetail,
                                   onBack: { router.pop(in: section) })
                case .settings:
                    NavigationStack {
                        SettingsView(
                            dependencies: dependencies,
                            recipeSync: recipeSync,
                            mediaUpload: mediaUpload,
                            onRetryMealSync: { accountScope?.retryMealSync() },
                            onBack: { router.pop(in: section) }
                        )
                    }
                }
            }
            .environment(session)
            .environment(cookingList)
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            .preferredColorScheme(.light)
        }
        .ignoresSafeArea(.container, edges: [.top, .bottom])
    }
}

#if DEBUG
#Preview("App Shell") {
    RootView(dependencies: .preview)
}
#endif

private extension Optional where Wrapped == ManualSyncOutcome {
    var isSyncFailure: Bool {
        if case .failed? = self { return true }
        return false
    }
}
