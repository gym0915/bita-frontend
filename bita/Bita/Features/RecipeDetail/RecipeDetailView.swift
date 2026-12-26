/**
 * [INPUT]: 依赖通用布局 Token； depends on RecipeDetailViewModel, RecipeDetailHeroStage, RecipeDetailHeroMetrics, RecipeDetailOverview, RecipeDetailSectionContainer, RecipeDetailIngredientsCard, RecipeDetailEquipmentChips, RecipeDetailStepList, RecipeDetailTipsCard from Features/RecipeDetail; depends on PhotoCaptureView, PlatePickerView, PlatingPreparationView from Features; depends on Core/DesignSystem tokens and components
 * [OUTPUT]: 提供食谱详情、顶图装配、媒体下拉刷新、拍照和食谱删除入口。
 * [POS]: primary detail page pushed from RecipeLibraryView via RecipeDetailScreen in RootOverlays
 * 标题滚动位置控制 QiShiTopNavigationBackdrop 的渐显进度。
 * 通过 AppSession 向根视图同步相机与照片落地状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit
struct RecipeDetailView: View {
    @Bindable var viewModel: RecipeDetailViewModel
    let onBack: () -> Void
    let onDeleted: () -> Void
    let foodSubjectExtractor: any FoodSubjectExtracting
    var onPhotoSaved: () -> Void = {}
    var onMealAdded: (UUID) -> Void = { _ in }
    var onRefreshMedia: () async -> Void = {}
    var onDisplayLoadFailure: () -> Void = {}
    @Environment(AppSession.self) private var session
    @Environment(CookingListViewModel.self) private var cookingList
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedUsage: Recipe.IngredientUsage?
    @State private var showsMealAddedToast = false
    @State private var isPhotoCapturePresented = false
    @State private var platingPhoto: PhotoCaptureResult?
    @State private var platingTask: Task<Void, Never>?
    @State private var showsPlatingPreparation = false
    @State private var platingHandoffToken = 0
    @State private var platingRequestID: UUID?
    @State private var platingImagePath: String?
    @State private var platingError = false
    @State private var mediaRetry = 0
    @StateObject private var imageHandoff = PhotoImageHandoff()
    @State private var photoLanding: PhotoLanding?
    @State private var landingOriginalPath: String?
    @State private var stickerRevealTask: Task<Void, Never>?
    @State private var detailScrollPosition = ScrollPosition()
    @Namespace private var cameraPresentationNamespace
    @State private var topInset: CGFloat = 0
    @State private var rawScrollOffset: CGFloat = 0
    @State private var navigationRevealProgress: CGFloat = 0
    @State private var isUserScrolling = false
    @State private var isBottomActionBarVisible = true
    @State private var accumulatedScrollDirection: CGFloat = 0
    @State private var bottomActionBarHeight: CGFloat = 0
    private static let bottomActionBarDirectionThreshold: CGFloat = 12
    private static let bottomActionBarScrollStart: CGFloat = 80
    private var mediaRequest: RecipeDetailMediaRequest { viewModel.mediaRequest(retry: mediaRetry) }
    private var navigationContent: some View {
        Group {
            switch viewModel.phase {
            case .idle, .loading:
                ProgressView("common.loading")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("recipe-detail-loading")
            case .content:
                if let recipe = viewModel.recipe {
                    detailContent(recipe)
                }
            case .notFound:
                QiShiStateView(
                    kind: .error,
                    title: "recipeDetail.notFound.title",
                    message: "recipeDetail.notFound.message"
                )
            case .failure:
                QiShiStateView(
                    kind: .error,
                    title: "recipeDetail.error.title",
                    message: "recipeDetail.error.message",
                    actionTitle: "recipeDetail.error.retry",
                    action: viewModel.load
                )
            }
        }
        .background(QiShiPaperTextureBackground())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar(platingPhoto != nil || showsPlatingPreparation ? .hidden : .automatic, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                if navigationRevealProgress > 0.01 {
                    Text(viewModel.recipe?.name ?? "")
                        .qiShiTypography(.homeNavigationTitle, lineSpacing: 0)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .opacity(navigationRevealProgress)
                        .offset(y: reduceMotion ? 0 : (1 - navigationRevealProgress) * 8)
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                QiShiToolbarIconButton(icon: .back, accessibilityIdentifier: "recipe-detail-back") { onBack() }
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) { viewModel.requestDeletion() } label: {
                        Label { Text("recipeDetail.action.delete") } icon: { QiShiIcon.deleteMenu.menuImage }
                    }
                    .accessibilityIdentifier("recipe-detail-delete")
                } label: {
                    QiShiIconView(icon: .more, size: QiShiIconSize.regular, isDecorative: true)
                        .qiShiToolbarControlSurface()
                }
                .accessibilityLabel("home.more")
                .accessibilityIdentifier("recipe-detail-more")
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .sheet(item: $selectedUsage) { usage in
            RecipeUseAmountSheet(model: viewModel, usage: usage)
        }
        .sheet(isPresented: $viewModel.isMealDuplicateConfirmationPresented) {
            QiShiConfirmSheet(
                title: "recipeDetail.mealDuplicate.title",
                icon: .nutritionAnalysis,
                primaryTitle: "recipeDetail.mealDuplicate.confirm",
                primaryAction: { addMeal() },
                secondaryTitle: "common.cancel"
            )
        }
        .overlay(alignment: .top) {
            if showsMealAddedToast {
                Text("recipeDetail.mealAdded.toast")
                    .qiShiTypography(.bodyEmphasized)
                    .padding(QiShiSpacing.regular)
                    .background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("recipe-detail-meal-added-toast")
                    .padding(.top, QiShiSpacing.large)
            }
        }
        .alert("recipeDetail.delete.confirm.title", isPresented: $viewModel.isDeleteConfirmationPresented) {
            Button("recipeDetail.delete.action", role: .destructive) {
                if viewModel.confirmDeletion() {
                    cookingList.load()
                    session.emitFeedback(.success)
                    onDeleted()
                }
            }
            .accessibilityIdentifier("recipe-detail-delete-confirm")
            Button("common.cancel", role: .cancel) {
                viewModel.cancelDeletion()
            }
            .accessibilityIdentifier("recipe-detail-delete-cancel")
        } message: {
            Text("recipeDetail.delete.confirm.message")
        }
    }
    private var observedContent: some View {
        navigationContent
        .task {
            cookingList.load()
            await viewModel.loadAsync()
        }
        .task(id: mediaRequest) {
            let request = mediaRequest
            guard request.needsFiles else { return }
            do {
                try await viewModel.hydrateMedia()
            } catch {
                if !Task.isCancelled { onDisplayLoadFailure() }
            }
        }
        .task(id: viewModel.recipe?.needsFoodExtraction) {
            guard viewModel.recipe?.needsFoodExtraction == true else { return }
            try? await foodSubjectExtractor.warmUp()
        }
        .onChange(of: viewModel.recipeID) { _, _ in
            imageHandoff.cancel()
            rawScrollOffset = 0
            navigationRevealProgress = 0
            isUserScrolling = false
            photoLanding = nil
            isPhotoCapturePresented = false
            isBottomActionBarVisible = true
            accumulatedScrollDirection = 0
        }
        .onChange(of: viewModel.recipe?.visionStickerImagePath) { _, path in
            guard !isPhotoCapturePresented, let path, let landing = photoLanding, !landing.usesOriginal,
                  let sticker = UIImage(contentsOfFile: RecipeImageReference.url(for: path).path) else { return }
            revealSticker(sticker, for: landing.id)
        }
        .onChange(of: viewModel.recipe?.originalImagePath) { _, path in
            if path != landingOriginalPath { photoLanding = nil }
        }
        .onChange(of: viewModel.recipe?.platePlacement) { _, placement in
            if placement != nil { photoLanding = nil }
        }
        .onChange(of: viewModel.stickerCoordinator.revision) { _, _ in
            viewModel.refreshSticker()
        }
        .onReceive(NotificationCenter.default.publisher(for: .recipePlatableAnalysisSaved)) { notification in
            if let id = notification.userInfo?["recipeID"] as? UUID {
                viewModel.refreshPlatableAnalysis(recipeID: id)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                imageHandoff.cancel()
                if photoLanding?.sticker != nil { photoLanding?.styled = true }
            }
        }
        .background(PhotoImageHandoffAnchor(handoff: imageHandoff))
        .onChange(of: imageHandoff.isActive) { _, active in
            if !active, !isPhotoCapturePresented { session.isDetailCameraPresented = false }
        }
        .fullScreenCover(isPresented: $isPhotoCapturePresented, onDismiss: {
            imageHandoff.land()
            if !imageHandoff.isActive { session.isDetailCameraPresented = false }
        }) {
            GeometryReader { geometry in
                PhotoCaptureView(
                    selectionLimit: 1,
                    dishName: viewModel.recipe?.name,
                    selectsPlate: false,
                    reviewColorScheme: .light,
                    onImageHandoff: { image, frame in imageHandoff.begin(image: image, frame: frame) },
                    onClose: { isPhotoCapturePresented = false },
                    onDemandWarmUp: { try? await foodSubjectExtractor.warmUp() },
                    onSaved: landPhoto
                ) { result in
                    try await viewModel.savePhoto(result, language: "zh-CN")
                    onPhotoSaved()
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
            .navigationTransition(.zoom(sourceID: "recipe-camera", in: cameraPresentationNamespace))
            .interactiveDismissDisabled()
        }
    }
    var body: some View {
        observedContent
        .overlay {
            if let platingPhoto {
                PlatePickerView(photo: platingPhoto, foodImage: nil, dishName: viewModel.recipe?.name,
                    foodIsInFlight: false, onFoodFrameChange: { _ in }, onBack: { self.platingPhoto = nil },
                    initialSelection: viewModel.savedPlateSelection,
                    isEditingSavedPlate: true, onConfirm: { result in
                        try await viewModel.savePlating(result, expectedImagePath: platingImagePath)
                        onPhotoSaved()
                    }, onSaved: { self.platingPhoto = nil; photoLanding = nil })
            } else if showsPlatingPreparation {
                PlatingPreparationView(
                    imageURL: viewModel.recipe?.foregroundImagePath.map { RecipeImageReference.url(for: $0) },
                    imageWidth: viewModel.recipe?.platableAnalysis?.imageWidth ?? 0,
                    imageHeight: viewModel.recipe?.platableAnalysis?.imageHeight ?? 0,
                    subjectPoints: viewModel.recipe?.platableAnalysis?.subjectPoints,
                    negativePoints: viewModel.recipe?.platableAnalysis?.negativePoints ?? [],
                    coordinateSpace: viewModel.recipe?.platableAnalysis?.coordinateSpace,
                    onCancel: { platingTask?.cancel(); platingTask = nil; platingRequestID = nil; showsPlatingPreparation = false }
                )
            }
        }
        .alert("photoCapture.recognitionError.title", isPresented: $viewModel.isRecognitionCoordinateErrorPresented) {
            Button("common.done", role: .cancel) {}
        } message: {
            Text("recipeDetail.recognitionCoordinateError.message")
        }
        .alert("recipeDetail.plating.error", isPresented: $platingError) {
            Button("common.done", role: .cancel) {}
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: platingHandoffToken)
        .onDisappear { platingTask?.cancel(); platingTask = nil; platingRequestID = nil; showsPlatingPreparation = false }
        .alert(item: $viewModel.feedback) { feedback in
            Alert(
                title: Text(feedbackTitle(feedback)),
                message: Text(feedbackMessage(feedback)),
                dismissButton: .default(Text("common.done"))
            )
        }
    }
    private func detailContent(_ recipe: Recipe) -> some View {
        GeometryReader { viewport in
            // 封面延伸到透明导航栏下方；滚动位置仍从顶部开始。
            let pageTopInset = topInset
            let heroHeight = RecipeDetailHeroMetrics.heroHeight(
                viewportSize: viewport.size,
                safeAreaInsets: viewport.safeAreaInsets,
                pageTopInset: pageTopInset
            )
            let sheetSpacerHeight = max(0, heroHeight - pageTopInset)
            let sheetMinHeight = max(0, viewport.size.height - sheetSpacerHeight + QiShiDetailHeroLayout.overlap)
            // 下拉回弹时顶图半速随动，配合弹性放大在菜盘与纸页间形成轻盈呼吸间隙。
            let heroPullFollowOffset = reduceMotion ? 0 : min(0, rawScrollOffset) * 0.5
            ScrollView {
                ZStack(alignment: .top) {
                    RecipeDetailHeroStage(
                        recipe: recipe,
                        vesselTheme: viewModel.vesselTheme(for: recipe),
                        viewportSize: viewport.size,
                        safeAreaInsets: viewport.safeAreaInsets,
                        pageTopInset: pageTopInset,
                        rawScrollOffset: rawScrollOffset,
                        photoLanding: photoLanding,
                        imageHandoff: imageHandoff,
                        imageStore: viewModel.imageStore,
                        mediaRetry: mediaRetry,
                        onDisplayLoadFailure: onDisplayLoadFailure,
                        onStartPlating: { startPlating(recipe) },
                        onOpenCamera: {
                            photoLanding = nil
                            session.isDetailCameraPresented = true
                            isPhotoCapturePresented = true
                        },
                        artworkCache: viewModel.artworkCache
                    )
                    .offset(y: -pageTopInset + heroPullFollowOffset)
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear
                            .frame(height: sheetSpacerHeight)
                            .allowsHitTesting(false)
                        editorialPaperSheet(recipe: recipe, minHeight: sheetMinHeight)
                            .padding(.top, -QiShiDetailHeroLayout.overlap)
                    }
                }
            }
            .refreshable {
                await onRefreshMedia()
                if !Task.isCancelled { mediaRetry += 1 }
            }
            .coordinateSpace(name: "recipe-detail-scroll")
            .scrollPosition($detailScrollPosition)
            .scrollIndicators(.hidden)
            // iOS 26 的顶部滚动边缘效果独立于导航背景，会为封面叠加渐变。
            .scrollEdgeEffectHidden(true, for: .top)
            .scrollClipDisabled()
            .onScrollPhaseChange { _, phase in
                isUserScrolling = phase == .interacting || phase == .decelerating
                if phase == .idle {
                    accumulatedScrollDirection = 0
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentInsets.top
            } action: { _, inset in
                topInset = inset
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                rawScrollOffset = offset
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // 夹紧回弹区，防止到顶或到底回弹时误判阅读方向。
                let maximum = max(
                    0,
                    geometry.contentSize.height - geometry.containerSize.height
                        + geometry.contentInsets.top + geometry.contentInsets.bottom
                )
                return min(max(0, geometry.contentOffset.y + geometry.contentInsets.top), maximum)
            } action: { previousOffset, offset in
                updateBottomActionBarVisibility(from: previousOffset, to: offset)
            }
            .overlay(alignment: .top) {
                QiShiTopNavigationBackdrop(topInset: pageTopInset, opacity: navigationRevealProgress)
            }
            .overlay(alignment: .bottom) {
                actionBar(for: recipe)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                        bottomActionBarHeight = $0
                    }
                    .allowsHitTesting(isBottomActionBarVisible)
                    .accessibilityHidden(!isBottomActionBarVisible)
                    .offset(y: isBottomActionBarVisible
                        ? 0
                        : bottomActionBarHeight + viewport.safeAreaInsets.bottom)
                    .animation(
                        QiShiMotion.navigationEntrance(reduceMotion: reduceMotion),
                        value: isBottomActionBarVisible
                    )
            }
        }
    }
    /// 暖纸内容承托层：随滚动从菜盘舞台下方平滑上滑，保证正文始终落在纯净可读的纸面上。
    private func editorialPaperSheet(recipe: Recipe, minHeight: CGFloat) -> some View {
        let sheetShape = UnevenRoundedRectangle(
            topLeadingRadius: QiShiRadius.sheet,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: QiShiRadius.sheet,
            style: .continuous
        )
        return VStack(alignment: .leading, spacing: 0) {
            Text(recipe.name)
                .qiShiTypography(.displayMedium)
                .foregroundStyle(QiShiColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("recipe-detail-title")
                .onGeometryChange(for: CGFloat.self) {
                    $0.frame(in: .named("recipe-detail-scroll")).minY
                } action: { minY in
                    navigationRevealProgress = RecipeDetailHeroMetrics.navigationRevealProgress(titleMinY: minY)
                }
            RecipeDetailOverview(recipe: recipe)
            Group {
                if !recipe.ingredients.isEmpty {
                    let sorted = viewModel.sortedIngredients(for: recipe.ingredients)
                    RecipeDetailSectionContainer(
                        title: "recipeDetail.section.ingredients",
                        icon: .cookingListShop,
                        count: sorted.count,
                        identifier: "ingredients"
                    ) {
                        RecipeDetailIngredientsCard(items: sorted)
                    }
                }
                if !recipe.equipment.isEmpty || !recipe.tools.isEmpty {
                    RecipeDetailSectionContainer(
                        title: "recipeDetail.section.tools",
                        icon: .cookingListPrep,
                        identifier: "equipment"
                    ) {
                        RecipeDetailEquipmentChips(recipe: recipe)
                    }
                }
                if !recipe.preparation.isEmpty {
                    RecipeDetailSectionContainer(
                        title: "recipeDetail.section.preparation",
                        icon: .cookingListMake,
                        count: recipe.preparation.count,
                        identifier: "preparation"
                    ) {
                        RecipeDetailStepList(
                            recipe: recipe,
                            entries: recipe.preparation.enumerated().map { index, entry in
                                .init(
                                    id: entry.id,
                                    orderNumber: index + 1,
                                    step: entry.step,
                                    details: entry.details,
                                    timers: entry.timers,
                                    tips: entry.tips
                                )
                            },
                            accented: false,
                            accessibilityPrefix: "recipe-detail-preparation-",
                            onTapUsage: { selectedUsage = $0 }
                        )
                    }
                }
            }
            Group {
                if !recipe.steps.isEmpty {
                    let ordered = recipe.orderedSteps
                    RecipeDetailSectionContainer(
                        title: "recipeDetail.section.cooking",
                        icon: .calorieLog,
                        count: ordered.count,
                        identifier: "cooking"
                    ) {
                        RecipeDetailStepList(
                            recipe: recipe,
                            entries: ordered.map { entry in
                                .init(
                                    id: entry.id,
                                    orderNumber: entry.order,
                                    step: entry.step,
                                    details: entry.details,
                                    timers: entry.timers,
                                    tips: entry.tips
                                )
                            },
                            accented: true,
                            accessibilityPrefix: "recipe-detail-step-",
                            onTapUsage: { selectedUsage = $0 }
                        )
                    }
                }
                if !recipe.tips.isEmpty {
                    RecipeDetailSectionContainer(
                        title: "recipeDetail.section.tips",
                        icon: .starFour,
                        identifier: "tips"
                    ) {
                        RecipeDetailTipsCard(tips: recipe.tips)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.top, QiShiSpacing.large)
        .padding(.bottom, QiShiDetailHeroLayout.actionBottomPadding)
        .background {
            sheetShape
                .fill(QiShiColor.surfaceCanvas)
                .overlay {
                    QiShiPaperTexture()
                        .clipShape(sheetShape)
                }
                .overlay(alignment: .top) {
                    sheetShape
                        .strokeBorder(QiShiColor.borderSubtle.opacity(0.45), lineWidth: QiShiBorder.hairline)
                        .mask(
                            LinearGradient(
                                colors: [.black, .clear],
                                startPoint: .top,
                                endPoint: .init(x: 0.5, y: 0.08)
                            )
                        )
                }
                .shadow(
                    color: QiShiColor.shadowPrimary.opacity(0.06),
                    radius: 14,
                    x: 0,
                    y: -4
                )
        }
    }
    private func updateBottomActionBarVisibility(from previousOffset: CGFloat, to offset: CGFloat) {
        if offset <= Self.bottomActionBarScrollStart {
            accumulatedScrollDirection = 0
            if !isBottomActionBarVisible {
                isBottomActionBarVisible = true
            }
            return
        }
        guard isUserScrolling else { return }
        let movement = offset - previousOffset
        guard abs(movement) > 0.5 else { return }
        if accumulatedScrollDirection * movement < 0 {
            accumulatedScrollDirection = 0
        }
        accumulatedScrollDirection += movement
        if accumulatedScrollDirection >= Self.bottomActionBarDirectionThreshold {
            accumulatedScrollDirection = 0
            isBottomActionBarVisible = false
        } else if accumulatedScrollDirection <= -Self.bottomActionBarDirectionThreshold {
            accumulatedScrollDirection = 0
            isBottomActionBarVisible = true
        }
    }
    private func startPlating(_ recipe: Recipe) {
        guard platingTask == nil else { return }
        let requestID = UUID()
        QiShiLogger.info(.plating, "点击摆盘 recipeID=\(recipe.id) 请求ID=\(requestID)")
        platingRequestID = requestID
        platingTask = Task {
            defer {
                if platingRequestID == requestID {
                    platingTask = nil
                    platingRequestID = nil
                    showsPlatingPreparation = false
                }
            }
            do {
                if recipe.hasUncachedMedia {
                    try await viewModel.hydrateMedia()
                }
                try Task.checkCancellation()
                guard platingRequestID == requestID, viewModel.recipe?.id == recipe.id else { return }
                platingImagePath = viewModel.recipe?.imagePath
                let saved = try await viewModel.loadSavedPlating()
                try Task.checkCancellation()
                guard platingRequestID == requestID else { return }
                let result: PhotoCaptureResult
                if let saved {
                    result = saved
                } else {
                    showsPlatingPreparation = true
                    result = try await viewModel.preparePlating()
                }
                try Task.checkCancellation()
                guard platingRequestID == requestID else { return }
                if showsPlatingPreparation { platingHandoffToken += 1 }
                platingPhoto = result
                QiShiLogger.info(.plating, "进入选盘 请求ID=\(requestID) 初始选择=\(viewModel.savedPlateSelection.template.id)")
            } catch {
                QiShiLogger.error(.plating, "准备失败 请求ID=\(requestID) 已取消=\(Task.isCancelled) 错误=\(QiShiLogger.describe(error))")
                if !Task.isCancelled && platingRequestID == requestID { platingError = true }
            }
        }
    }
    private func landPhoto(_ result: PhotoCaptureResult) {
        guard var landing = PhotoLanding(result) else {
            isPhotoCapturePresented = false
            return
        }
        if !landing.usesOriginal, let recipe = viewModel.recipe, recipe.pendingStickerBounds == nil,
           let path = recipe.visionStickerImagePath,
           let sticker = UIImage(contentsOfFile: RecipeImageReference.url(for: path).path) {
            landing.sticker = sticker
        }
        if let image = imageHandoff.image {
            landing.sticker = image
            landing.styled = true
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            detailScrollPosition.scrollTo(edge: .top)
            landingOriginalPath = viewModel.recipe?.originalImagePath
            photoLanding = landing
        }
        isPhotoCapturePresented = false
        if !imageHandoff.isActive, let sticker = landing.sticker { revealSticker(sticker, for: landing.id) }
        viewModel.processPendingSticker()
    }
    private func revealSticker(_ sticker: UIImage, for id: UUID) {
        stickerRevealTask?.cancel()
        photoLanding?.sticker = sticker
        stickerRevealTask = Task {
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled, photoLanding?.id == id else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: QiShiMotion.transitionDuration)) {
                photoLanding?.styled = true
            }
        }
    }
    private func actionBar(for recipe: Recipe) -> some View {
        let isInCookingList = viewModel.isInCookingList
        return HStack(spacing: QiShiSpacing.small) {
            Button {
                if isInCookingList {
                    if viewModel.removeFromCookingList() {
                        cookingList.load()
                        session.emitFeedback(.selection)
                    } else {
                        session.emitFeedback(.warning)
                    }
                    return
                }
                let result = viewModel.addToCookingList()
                if result == .added || result == .alreadyAdded { cookingList.load() }
                switch result {
                case .added:
                    viewModel.feedback = nil
                    session.emitFeedback(.success)
                case .alreadyAdded:
                    session.emitFeedback(.selection)
                case .sourceMissing, .failed:
                    session.emitFeedback(.warning)
                }
            } label: {
                HStack(spacing: QiShiSpacing.xSmall) {
                    QiShiIconView(
                        icon: isInCookingList ? .minus : .plus,
                        size: QiShiIconSize.small,
                        isDecorative: true,
                        tint: isInCookingList ? QiShiColor.iconSecondary : QiShiColor.textInverse
                    )
                    Text(LocalizedStringKey(isInCookingList
                        ? "recipeDetail.action.removeFromCookingList"
                        : "recipeDetail.action.addToCookingList"))
                }
            }
            .buttonStyle(RecipeDetailCookingButtonStyle(isInCookingList: isInCookingList))
            .accessibilityIdentifier("recipe-detail-add-to-cooking-list")
            .accessibilityValue(cookingList.cookingList.dishes.count > 0
                ? Text(cookingList.cookingList.dishes.count, format: .number) : Text(verbatim: ""))
            QiShiCircularNavigationControl {
                Button {
                    if let duplicate = viewModel.checkMealDuplicate() {
                        if duplicate { viewModel.isMealDuplicateConfirmationPresented = true }
                        else { addMeal() }
                    }
                } label: {
                    QiShiIconView(icon: .nutritionAnalysis, size: QiShiIconSize.medium, isDecorative: true)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isAddingMeal)
                .accessibilityLabel("recipeDetail.action.nutritionAnalysis")
                .accessibilityIdentifier("recipe-detail-fork-knife")
            }
            QiShiCircularNavigationControl {
                Button {
                    photoLanding = nil
                    session.isDetailCameraPresented = true
                    isPhotoCapturePresented = true
                } label: {
                    QiShiIconView(icon: .capture, size: QiShiIconSize.medium, isDecorative: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("icon.capture.label")
                .accessibilityIdentifier("recipe-detail-capture")
            }
            .qiShiCameraTransitionSource(id: "recipe-camera", in: cameraPresentationNamespace)
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.vertical, QiShiSpacing.small)
        .qiShiBottomBarBackdrop()
    }
    private func addMeal() {
        Task {
            if await viewModel.addToMealRecord(), let id = viewModel.lastAddedMealID {
                onMealAdded(id)
                session.emitFeedback(.success)
                showsMealAddedToast = true
                try? await Task.sleep(for: .seconds(2))
                showsMealAddedToast = false
            } else {
                session.emitFeedback(.warning)
            }
        }
    }
    private func feedbackTitle(_ feedback: RecipeDetailFeedback) -> LocalizedStringKey {
        switch feedback {
        case .cookingListAdded:
            "cookingList.add.success.title"
        case .cookingListAlreadyAdded:
            "cookingList.add.duplicate.title"
        case .cookingListSourceMissing:
            "cookingList.add.sourceMissing.title"
        case .cookingListSaveFailed:
            "cookingList.add.error.title"
        case .cookingListRemoveFailed:
            "cookingList.remove.error.title"
        case .mealRecordAdded:
            "recipeDetail.mealAdded.title"
        case .mealRecordUnavailable:
            "recipeDetail.mealAddError.title"
        case .deletionFailed:
            "recipeDetail.delete.error.title"
        }
    }
    private func feedbackMessage(_ feedback: RecipeDetailFeedback) -> LocalizedStringKey {
        switch feedback {
        case .cookingListAdded:
            "cookingList.add.success.message"
        case .cookingListAlreadyAdded:
            "cookingList.add.duplicate.message"
        case .cookingListSourceMissing:
            "cookingList.add.sourceMissing.message"
        case .cookingListSaveFailed:
            "cookingList.add.error.message"
        case .cookingListRemoveFailed:
            "cookingList.remove.error.message"
        case .mealRecordAdded:
            "recipeDetail.mealAdded.message"
        case .mealRecordUnavailable:
            "recipeDetail.unavailable.mealRecord"
        case .deletionFailed:
            "recipeDetail.delete.error.message"
        }
    }
}
private struct RecipeDetailCookingButtonStyle: ButtonStyle {
    let isInCookingList: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .qiShiTypography(.buttonLabel)
            .foregroundStyle(isInCookingList ? QiShiColor.textSecondary : QiShiColor.textInverse)
            .padding(.horizontal, QiShiSpacing.xLarge)
            .frame(minHeight: QiShiSpacing.section)
            .background(isInCookingList ? QiShiColor.surfaceSubtle : QiShiColor.brandPrimary, in: Capsule())
            .overlay {
                if isInCookingList {
                    Capsule().strokeBorder(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                }
            }
            .shadow(color: QiShiColor.shadowPrimary.opacity(isInCookingList ? 0.12 : 0.25), radius: QiShiSpacing.small,
                    y: QiShiSpacing.xxSmall)
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}
#if DEBUG
#Preview("Recipe Detail · Complete") {
    NavigationStack {
        RecipeDetailView(
            viewModel: RecipeDetailViewModel(
                recipeID: Recipe.fixtureLibrary[0].id,
                repository: InMemoryRecipeRepository(recipes: Recipe.fixtureLibrary),
                cookingListRepository: InMemoryCookingListRepository()
            ),
            onBack: {},
            onDeleted: {},
            foodSubjectExtractor: AppDependencies.preview.foodSubjectExtractor
        )
    }
    .environment(AppSession(preferencesStore: InMemoryAppPreferencesStore()))
    .environment(CookingListViewModel(
        recipeRepository: InMemoryRecipeRepository(recipes: Recipe.fixtureLibrary),
        cookingListRepository: InMemoryCookingListRepository()
    ))
}
#endif
