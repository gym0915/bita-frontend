/**
 * [INPUT]: 依赖食记分析状态、记录时区、图片交接、选盘视图和设计系统。
 * [OUTPUT]: 提供营养卡、未食用状态、对话修改、失败重试与摆盘入口。
 * [POS]: 详情根据分析状态选择骨架、总结、营养或重试。摆盘入口按需加载素材。更多菜单提供删除入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

private struct MealReplyScrollModifier: ViewModifier {
    let items: [MealEditChatItem]
    let proxy: ScrollViewProxy
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content.onChange(of: items) { previous, current in
            if let sent = current.last,
               sent.status == .processing,
               !previous.contains(where: { $0.id == sent.id }) {
                DispatchQueue.main.async {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.85)) {
                        proxy.scrollTo("meal-detail-content-end", anchor: .bottom)
                    }
                }
                return
            }
            guard let reply = current.last(where: { item in
                item.status == .completed && previous.contains { $0.id == item.id && $0.status == .processing }
            }) else { return }
            DispatchQueue.main.async {
                withAnimation(reduceMotion ? nil : .easeOut(duration: QiShiMotion.transitionDuration)) {
                    proxy.scrollTo("meal-edit-reply-\(reply.id)", anchor: .top)
                }
            }
        }
    }
}

struct MealDetailView: View {
    static let nutritionDisclaimerAccessibilityIdentifier = "meal-detail-nutrition-disclaimer"

    let id: UUID
    let viewModel: MealArchiveViewModel
    var transitionNamespace: Namespace.ID? = nil
    var transitionImage: UIImage? = nil
    var hidesTransitionImage = false
    var onImageFrame: ((CGRect) -> Void)? = nil
    @StateObject private var imageHandoff = PhotoImageHandoff()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppSession.self) private var session: AppSession?
    var generatesPendingSticker = true
    var mealSyncRevision: Int? = nil
    var onDisplayDownloadFailure: () -> Void = {}
    let onBack: () -> Void
    @State private var isPhotoCapturePresented = false
    @State private var platingPhoto: PhotoCaptureResult?
    @State private var platingSelection = PlateSelection()
    @State private var platingDisplay = ""
    @State private var platingTask: Task<Void, Never>?
    @State private var platingRequestID: UUID?
    @State private var platingPreview: (url: URL, recognition: ObjectRecognition)?
    @State private var isLoadingPlatingAssets = false
    @State private var platingError = false
    @State private var hasReplacedPhoto = false
    @State private var replacementScrollPosition = ScrollPosition()
    @Namespace private var cameraPresentationNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDeleteError = false
    @State private var observedAnalysis = false
    @State private var imagePageSize = CGSize(width: 400, height: 874)
    @State private var isNavigationPinned = false
    @State private var navigationTopInset: CGFloat = 0
    @State private var highResImage: UIImage?
    @State private var highResImageKey = ""
    @FocusState private var isEditFocused: Bool

    private var photo: MealPhoto? { viewModel.photos.first { $0.id == id } }
    private var detailImageTaskKey: String {
        guard let photo else { return id.uuidString }
        return "\(id.uuidString)|\(photo.imageVersion)|\(photo.displayImageURL?.path ?? "")|\(photo.isDisplayLocalReady)"
    }
    private func resolvedDetailImage(for photo: MealPhoto) -> UIImage {
        let key = detailImageTaskKey
        let highRes: UIImage?
        if highResImageKey == key, let loaded = highResImage {
            highRes = loaded
        } else if let url = photo.displayImageURL,
                  let cached = QiShiImagePipeline.shared.cachedImage(for: url, maxPixelDimension: SwiftDataMealPhotoStore.mealDetailMaxPixelDimension)?.image {
            highRes = cached
        } else {
            highRes = nil
        }
        let display = highRes ?? photo.image
        return hasReplacedPhoto || !photo.stickerPending ? display : (transitionImage ?? display)
    }
    private var nutritionPresentation: MealNutritionPresentation? {
        photo.map {
            MealNutritionPresentation(photo: $0, analysis: viewModel.analyses[id],
                                      hasNutrition: viewModel.nutritionSnapshots[id] != nil)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                if let photo {
                    VStack(alignment: .leading, spacing: QiShiSpacing.large) {
                        Text(verbatim: MealLocalDateFormatter.formatMealTime(photo.savedAt, timezoneIdentifier: photo.mealTimezone))
                            .qiShiTypography(.caption)
                            .foregroundStyle(QiShiColor.textSecondary)
                            .frame(maxWidth: .infinity)
                        FoodImageView(size: .largeSquare, available: imagePageSize) {
                            if photo.image.size == .zero {
                                Image(systemName: "photo")
                                    .font(.largeTitle)
                                    .foregroundStyle(QiShiColor.textSecondary)
                                    .accessibilityLabel(Text("mealDetail.imageUnavailable"))
                            } else {
                                Image(uiImage: resolvedDetailImage(for: photo)).resizable().scaledToFit()
                            }
                        }
                        .opacity(imageHandoff.isActive || hidesTransitionImage ? 0 : 1)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                            imageHandoff.destination = $0
                            onImageFrame?($0)
                        }
                        .onGeometryChange(for: Bool.self) { proxy in
                            let frame = proxy.frame(in: .named("meal-detail-scroll"))
                            return frame.height > 0 && frame.maxY <= frame.height * 0.25
                        } action: { isOccluded in
                            isNavigationPinned = isOccluded
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if viewModel.platingRecords[id]?.recognition?.isPlatable == true {
                                if isLoadingPlatingAssets {
                                    ProgressView()
                                        .controlSize(.small)
                                        .frame(width: 44, height: 44)
                                        .background(.regularMaterial, in: Circle())
                                        .accessibilityIdentifier("meal-detail-platable-loading")
                                } else {
                                    QiShiIconButton(icon: .palette, role: .navigation, action: startPlating)
                                        .accessibilityLabel("recipeDetail.platable.result")
                                        .accessibilityIdentifier("meal-detail-platable-button")
                                }
                            }
                        }
                        .id("meal-detail-image-top")
                        .modifier(MealImageTransition(id: id, namespace: transitionNamespace))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .accessibilityIdentifier("meal-detail-image")
                        switch nutritionPresentation {
                        case .analyzing:
                            MealAnalysisSkeletonView()
                                .transition(.opacity)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text("mealArchive.progress.0.4"))
                                .accessibilityIdentifier("meal-analysis-loading")
                        case .inedible:
                            if let summary = photo.initialSummary ?? viewModel.initialMealSummaries[id] ?? photo.snapshot?.recognition?.summary,
                               !summary.isEmpty {
                                MealSummaryView(summary: summary, animate: observedAnalysis)
                            }
                        case .completed:
                            if let result = viewModel.nutritionSnapshots[id] {
                                snapshotNutrition(result)
                            }
                        case .retry:
                            MealAnalysisRetryCard {
                                session?.emitFeedback(.impactLight)
                                Task { await viewModel.retryAnalysis(id: id) }
                            }
                            .transition(.opacity)
                        case nil:
                            EmptyView()
                        }
                        if nutritionPresentation == .completed {
                            MealEditChatView(
                                items: viewModel.editChats[id] ?? [],
                                isProcessing: (viewModel.editChats[id] ?? []).contains { $0.status == .processing },
                                onRetry: { viewModel.retryMealEdit(id: id, editID: $0) }
                            )
                            if viewModel.editErrors.contains(id) {
                                Text("mealEdit.failed").qiShiTypography(.detailStepNumber)
                                    .foregroundStyle(QiShiColor.textSecondary)
                            }
                        }
                    }
                    .padding(QiShiSpacing.large)
                    .animation(QiShiMotion.transition(reduceMotion: reduceMotion), value: nutritionPresentation)
                    .id("meal-detail-content-end")
                }
            }
            .coordinateSpace(name: "meal-detail-scroll")
            .scrollPosition($replacementScrollPosition)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { isEditFocused = false })
            .scrollDismissesKeyboard(.never)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, _ in
                if isEditFocused {
                    proxy.scrollTo("meal-detail-content-end", anchor: .bottom)
                }
            }
            .onChange(of: isEditFocused) { _, focused in
                if focused {
                    withAnimation { proxy.scrollTo("meal-detail-content-end", anchor: .bottom) }
                }
            }
            .modifier(MealReplyScrollModifier(items: viewModel.editChats[id] ?? [], proxy: proxy, reduceMotion: reduceMotion))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if nutritionPresentation == .completed {
                    MealEditComposer(
                        isProcessing: (viewModel.editChats[id] ?? []).contains { $0.status == .processing },
                        isFocused: $isEditFocused,
                        onSubmit: { viewModel.submitMealEdit(id: id, text: $0) },
                        onCamera: {
                            isEditFocused = false
                            session?.isDetailCameraPresented = true
                            isPhotoCapturePresented = true
                        },
                        cameraPresentationNamespace: cameraPresentationNamespace
                    )
                }
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden(true, for: .top)
            .background(QiShiPaperTextureBackground())
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentInsets.top
            } action: { _, inset in
                navigationTopInset = inset
            }
            .overlay(alignment: .top) {
                if platingPhoto == nil && platingPreview == nil {
                    QiShiTopNavigationBackdrop(topInset: navigationTopInset, opacity: isNavigationPinned ? 1 : 0)
                }
            }
            }
            .overlay {
                if let platingPhoto {
                    PlatePickerView(photo: platingPhoto, foodImage: nil, dishName: photo?.name,
                                    foodIsInFlight: false, onFoodFrameChange: { _ in },
                                    onBack: { self.platingPhoto = nil }, initialSelection: platingSelection,
                                    isEditingSavedPlate: true, onConfirm: { result in
                        try await viewModel.savePlating(id: id, result: result, expectedDisplay: platingDisplay)
                    }, onSaved: { self.platingPhoto = nil })
                } else if let preview = platingPreview {
                    let coordinates = preview.recognition.foregroundCoordinates
                    PlatingPreparationView(
                        imageURL: preview.url,
                        imageWidth: coordinates?.imageWidth ?? 0,
                        imageHeight: coordinates?.imageHeight ?? 0,
                        subjectPoints: coordinates?.subjectPoints,
                        negativePoints: preview.recognition.negativePoints,
                        coordinateSpace: "foreground_pixels_v1",
                        onCancel: cancelPlating
                    )
                }
            }
            .toolbar(platingPhoto != nil || platingPreview != nil ? .hidden : .automatic, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .onAppear {
                QiShiLogger.mealEditTrace("detail.appear meal=\(id) owner=\(ObjectIdentifier(viewModel))")
                observedAnalysis = nutritionPresentation == .analyzing
                viewModel.refreshMealRevision(id: id)
                viewModel.startPlatingRecognition(id: id)
            }
            .task(id: detailImageTaskKey) {
                let key = detailImageTaskKey
                if let photo, !photo.isDisplayLocalReady {
                    if !(await viewModel.downloadDisplayImage(for: photo)), !Task.isCancelled {
                        onDisplayDownloadFailure()
                    }
                    return
                }
                guard let photo, photo.image.size != .zero, let url = photo.displayImageURL else {
                    highResImage = nil
                    highResImageKey = ""
                    return
                }
                let maxPixels = SwiftDataMealPhotoStore.mealDetailMaxPixelDimension
                if let cached = QiShiImagePipeline.shared.cachedImage(for: url, maxPixelDimension: maxPixels)?.image {
                    highResImage = cached
                    highResImageKey = key
                    return
                }
                let decoded = await QiShiImagePipeline.shared.load(url: url, maxPixelDimension: maxPixels)
                guard !Task.isCancelled else { return }
                if let image = decoded?.image {
                    highResImage = image
                    highResImageKey = key
                }
            }
            .onChange(of: mealSyncRevision) { _, revision in
                QiShiLogger.mealEditTrace("detail.syncChanged meal=\(id) revision=\(revision.map(String.init) ?? "-")")
                viewModel.refreshMealRevision(id: id)
            }
            .onChange(of: (viewModel.editChats[id] ?? []).contains { $0.status == .processing }) { _, processing in
                QiShiLogger.mealEditTrace("detail.processing meal=\(id) owner=\(ObjectIdentifier(viewModel)) value=\(processing)")
            }
            .onChange(of: nutritionPresentation) { _, state in
                if state == .analyzing { observedAnalysis = true }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    QiShiToolbarIconButton(
                        icon: .back,
                        accessibilityLabel: "mealDetail.back",
                        accessibilityIdentifier: "meal-detail-back",
                        action: onBack
                    )
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            do {
                                try viewModel.deleteAnalysis(id)
                                onBack()
                            } catch {
                                showDeleteError = true
                            }
                        } label: {
                            Label { Text("mealDetail.delete") } icon: { QiShiIcon.deleteMenu.menuImage }
                        }
                        .accessibilityIdentifier("meal-detail-delete")
                    } label: {
                        QiShiIconView(icon: .more, size: QiShiIconSize.regular, isDecorative: true)
                            .qiShiToolbarControlSurface()
                    }
                    .accessibilityLabel("home.more")
                    .accessibilityIdentifier("meal-detail-more")
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .toolbarTitleDisplayMode(.inline)
            .background(PhotoImageHandoffAnchor(handoff: imageHandoff))
            .onChange(of: imageHandoff.isActive) { _, active in
                if !active, !isPhotoCapturePresented { session?.isDetailCameraPresented = false }
            }
            .fullScreenCover(isPresented: $isPhotoCapturePresented, onDismiss: {
                imageHandoff.land()
                if !imageHandoff.isActive { session?.isDetailCameraPresented = false }
            }) {
                GeometryReader { geometry in
                        PhotoCaptureView(
                            selectionLimit: 1,
                            allowsOriginal: false,
                            selectsPlate: false,
                            reviewColorScheme: .light,
                            onImageHandoff: { image, frame in imageHandoff.begin(image: image, frame: frame) },
                            onClose: { isPhotoCapturePresented = false },
                            onDemandWarmUp: { await viewModel.warmUpPlatingModel() },
                            onSaved: { _ in
                                var transaction = Transaction(animation: nil)
                                transaction.disablesAnimations = true
                                withTransaction(transaction) {
                                    hasReplacedPhoto = true
                                    isNavigationPinned = false
                                    replacementScrollPosition.scrollTo(edge: .top)
                                }
                                isPhotoCapturePresented = false
                            },
                            onConfirm: { result in
                                try await viewModel.replaceDisplayPhoto(id: id, result: result)
                            }
                        )
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .ignoresSafeArea()
                }
                .ignoresSafeArea()
                .navigationTransition(.zoom(sourceID: "meal-replacement-camera", in: cameraPresentationNamespace))
                .interactiveDismissDisabled()
            }
            .alert("mealArchive.deleteError.title", isPresented: $showDeleteError) {
                Button("photoCrop.ok", role: .cancel) { }
            } message: {
                Text("mealArchive.deleteError.message")
            }

        }
        .overlay(alignment: .top) {
            if platingError {
                Text("recipeDetail.plating.error")
                    .qiShiTypography(.bodyEmphasized)
                    .padding(QiShiSpacing.regular)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, QiShiSpacing.large)
            }
        }
        .task(id: platingError) {
            guard platingError else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { platingError = false }
        }
        .onDisappear { imageHandoff.cancel(); cancelPlating() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { imageHandoff.cancel() }
        }
        .task(id: id) {
            isNavigationPinned = false
            if generatesPendingSticker { viewModel.startStickerIfNeeded(id: id) }
        }
        .task(id: viewModel.nutritionSnapshots[id]) {
            guard let snapshot = viewModel.nutritionSnapshots[id] else { return }
            QiShiLogger.logMealNutritionSnapshot(snapshot, mealID: id)
        }
        .task(id: viewModel.platingRecords[id]?.recognition?.isPlatable == true) {
            guard viewModel.platingRecords[id]?.recognition?.isPlatable == true else { return }
            await viewModel.warmUpPlatingModel()
        }
        .onGeometryChange(for: CGSize.self) { geometry in
            CGSize(width: geometry.size.width,
                   height: geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom)
        } action: { size in
            if !isEditFocused { imagePageSize = size }
        }
    }

    private func cancelPlating() {
        platingTask?.cancel()
        platingTask = nil
        platingRequestID = nil
        isLoadingPlatingAssets = false
        platingPreview = nil
    }

    private func startPlating() {
        guard platingTask == nil else { return }
        let requestID = UUID()
        platingRequestID = requestID
        isLoadingPlatingAssets = true
        platingTask = Task {
            defer {
                if platingRequestID == requestID {
                    platingTask = nil
                    platingRequestID = nil
                    isLoadingPlatingAssets = false
                    platingPreview = nil
                }
            }
            do {
                let saved = try await viewModel.loadSavedPlating(id: id)
                try Task.checkCancellation()
                guard platingRequestID == requestID else { return }
                let prepared: (PhotoCaptureResult, String, PlateSelection)
                if let saved {
                    prepared = saved
                } else {
                    prepared = try await viewModel.preparePlating(id: id) { url, recognition in
                        guard platingRequestID == requestID else { return }
                        isLoadingPlatingAssets = false
                        platingPreview = (url, recognition)
                    }
                }
                try Task.checkCancellation()
                guard platingRequestID == requestID else { return }
                let (photo, display, selection) = prepared
                platingDisplay = display; platingSelection = selection; platingPhoto = photo
            } catch {
                if !Task.isCancelled && platingRequestID == requestID {
                    QiShiLogger.error(.plating, "食记摆盘准备失败 meal=\(id) error=\(QiShiLogger.describe(error))")
                    platingError = true
                }
            }
        }
    }

    private func heading(_ name: String, energy: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.small) {
            Text(verbatim: name)
                .qiShiTypography(.titleEditorial)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let energy {
                Text("\(energy.formatted(.number.precision(.fractionLength(0...2)))) kcal")
                    .qiShiTypography(.quantity)
                    .fontWeight(.semibold)
                    .foregroundStyle(QiShiColor.textPrimary)
                    .fixedSize()
            }
        }
        .foregroundStyle(QiShiColor.textPrimary)
    }

    @ViewBuilder
    private func snapshotNutrition(_ result: MealNutritionSnapshot) -> some View {
        let visibleFoods = result.foods.filter { !$0.isDeleted }
        let includedFoods = visibleFoods.filter { $0.eaten }
        let partial = includedFoods.contains { food in
            [food.nutrition.energyKcal, food.nutrition.proteinG, food.nutrition.fatG,
             food.nutrition.carbsG, food.nutrition.fiberG].contains { $0 == nil }
        }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                heading(result.name, energy: total(includedFoods.map { $0.nutrition.energyKcal }))
                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    nutrient("mealDetail.protein", total(includedFoods.map { $0.nutrition.proteinG }))
                    nutrient("mealDetail.fat", total(includedFoods.map { $0.nutrition.fatG }))
                    nutrient("mealDetail.carbs", total(includedFoods.map { $0.nutrition.carbsG }))
                    nutrient("mealDetail.fiber", total(includedFoods.map { $0.nutrition.fiberG }))
                }
                if partial {
                    Text("mealEdit.partialNutrition").qiShiTypography(.detailStepNumber)
                        .foregroundStyle(QiShiColor.textSecondary)
                }
            }
            .padding(QiShiSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(colorScheme == .dark ? 0.06 : 0.55))

            VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                ForEach(Array(visibleFoods.enumerated()), id: \.element.id) { index, food in
                    MealFoodRow(name: food.name,
                        quantity: food.quantityText ?? "",
                        category: food.category, emoji: food.emoji,
                        ingredients: food.ingredients.filter { !$0.isDeleted }.map { ingredient in
                            MealFoodIngredient(ingredient, foodEaten: food.eaten)
                        },
                        nutrition: .init(energy: food.eaten ? food.nutrition.energyKcal : 0,
                            protein: food.eaten ? food.nutrition.proteinG : 0,
                            fat: food.eaten ? food.nutrition.fatG : 0,
                            carbs: food.eaten ? food.nutrition.carbsG : 0,
                            fiber: food.eaten ? food.nutrition.fiberG : 0),
                        identifier: "meal-detail-food-\(index)", titleStyle: .bodyEmphasized,
                        usesCompactNutrition: true, isUneaten: !food.eaten)
                }
                Text("mealDetail.nutritionEstimateDisclaimer")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(Self.nutritionDisclaimerAccessibilityIdentifier)
            }
            .padding(QiShiSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(QiShiColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: QiShiRadius.card))
        .qiShiShadow(.surfaceFloating)
        if let summary = photo?.initialSummary ?? viewModel.initialMealSummaries[id], !summary.isEmpty {
            MealSummaryView(summary: summary, animate: observedAnalysis && (viewModel.editChats[id] ?? []).isEmpty)
        }
    }

    private func total(_ values: [Double?]) -> Double? {
        let known = values.compactMap { $0 }
        if values.isEmpty { return 0 }
        guard !known.isEmpty else { return nil }
        return known.reduce(0, +)
    }

    private func nutrient(_ title: LocalizedStringKey, _ grams: Double?) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
            Text(title)
                .qiShiTypography(.caption)
                .foregroundStyle(QiShiColor.textSecondary)
            Text(grams.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) g" } ?? "—")
                .qiShiTypography(.quantity)
                .fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MealSummaryView: View {
    let summary: String
    let animate: Bool
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = ""

    init(summary: String, animate: Bool) {
        self.summary = summary
        self.animate = animate
    }

    var body: some View {
        Text(verbatim: summary)
            .hidden()
            .overlay(alignment: .topLeading) {
                Text(verbatim: visible)
            }
            .qiShiTypography(.body)
            .foregroundStyle(QiShiColor.textPrimary)
            .padding(QiShiSpacing.regular)
            .background {
                RoundedRectangle(cornerRadius: QiShiRadius.card)
                    .fill(QiShiColor.surfaceRaised)
                    .qiShiShadow(.surfaceFloating)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(Text(verbatim: summary))
            .fixedSize(horizontal: false, vertical: true)
            .task(id: AnimationID(summary: summary, animate: animate, reduceMotion: reduceMotion)) {
                visible = ""
                if !animate || reduceMotion { visible = summary; return }
                for (index, character) in summary.enumerated() {
                    guard !Task.isCancelled else { return }
                    visible.append(character)
                    if index % 4 == 0 { session.emitFeedback(.selection) }
                    do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
                }
            }
    }

    private struct AnimationID: Equatable {
        let summary: String
        let animate: Bool
        let reduceMotion: Bool
    }
}

private struct MealImageTransition: ViewModifier {
    let id: UUID
    let namespace: Namespace.ID?

    @ViewBuilder func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

struct MealFoodIngredient {
    let name: String
    let category: String?
    var emoji: String? = nil
    var intakeGrams: Double? = nil
    var role: String
    var isUneaten = false
    var preparedGrams: Double? = nil

    var displayName: String {
        "\(name)（\(role)）"
    }
}

extension MealFoodIngredient {
    init(_ ingredient: MealNutritionSnapshot.Ingredient, foodEaten: Bool) {
        let isUneaten = !foodEaten || !ingredient.eaten
        self.init(name: ingredient.name, category: ingredient.category, emoji: ingredient.emoji,
                  intakeGrams: isUneaten ? nil : ingredient.estimatedEatenGrams,
                  role: ingredient.role, isUneaten: isUneaten, preparedGrams: ingredient.estimatedRetainedGrams)
    }
}

struct MealFoodNutrition {
    let energy: Double?
    let protein: Double?
    let fat: Double?
    let carbs: Double?
    let fiber: Double?
}

struct MealFoodRow: View {
    let name: String
    let quantity: String
    let category: String?
    let emoji: String?
    let ingredients: [MealFoodIngredient]
    var nutrition: MealFoodNutrition? = nil
    let identifier: String
    let titleStyle: QiShiTypographyStyle
    var usesCompactNutrition = false
    var isUneaten = false
    @State private var isExpanded = false

    private var canExpand: Bool {
        !ingredients.isEmpty || (isUneaten && nutrition != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
            if !canExpand {
                title
            } else {
                Button { isExpanded.toggle() } label: {
                    if usesCompactNutrition {
                        title.contentShape(Rectangle())
                    } else {
                        HStack {
                            title
                            Spacer(minLength: QiShiSpacing.small)
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption)
                                .foregroundStyle(QiShiColor.textSecondary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(identifier)
                .accessibilityValue(Text(isExpanded ? "mealDetail.ingredientsExpanded" : "mealDetail.ingredientsCollapsed"))
            }
            if isExpanded {
                ForEach(Array(ingredients.enumerated()), id: \.offset) { index, ingredient in
                    HStack {
                        if let emoji = ingredient.emoji ?? ingredient.category.flatMap({ MealIngredientCategory.emoji(for: $0) }) {
                            Text(verbatim: emoji).accessibilityHidden(true)
                        }
                        Text(verbatim: ingredient.displayName)
                        if ingredient.isUneaten { uneatenBadge }
                        if nutrition != nil {
                            Spacer()
                            if ingredient.isUneaten {
                                if let grams = ingredient.preparedGrams {
                                    preparedWeight(grams)
                                        .fixedSize()
                                }
                            } else {
                                Text(ingredient.intakeGrams.map { "≈\(formattedGrams($0)) g" } ?? "—")
                                    .qiShiTypography(usesCompactNutrition ? .quantity : .body)
                                    .foregroundStyle(QiShiColor.textSecondary)
                            }
                        }
                    }
                    .qiShiTypography(.body)
                    .padding(.leading, QiShiSpacing.large)
                    .accessibilityIdentifier("\(identifier)-ingredient-\(index)")
                }
            }
        }
        .onChange(of: isUneaten) { _, uneaten in
            if uneaten { isExpanded = false }
        }
    }

    private var uneatenBadge: some View {
        Text("mealEdit.notEaten")
            .qiShiTypography(.caption)
            .foregroundStyle(QiShiColor.textSecondary)
            .padding(.horizontal, QiShiSpacing.small)
            .padding(.vertical, QiShiSpacing.xxSmall)
            .background(QiShiColor.surfaceSubtle, in: Capsule())
            .fixedSize()
    }

    private func formattedGrams(_ grams: Double) -> String {
        grams.formatted(.number.precision(.fractionLength(0)))
    }

    private func preparedWeight(_ grams: Double) -> some View {
        Text("mealDetail.preparedWeight \(formattedGrams(grams))")
            .qiShiTypography(.caption)
            .foregroundStyle(QiShiColor.textSecondary)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            HStack(alignment: .firstTextBaseline) {
                if let symbol = emoji.flatMap({ $0.isEmpty ? nil : $0 }) ?? category.flatMap({ MealFoodCategory.emoji(for: $0) }) {
                    Text(verbatim: symbol).accessibilityHidden(true)
                }
                Text(verbatim: isUneaten ? name : quantity.trimmingCharacters(in: .whitespacesAndNewlines) + name)
                    .qiShiTypography(titleStyle)
                if isUneaten { uneatenBadge }
                Spacer(minLength: QiShiSpacing.small)
                if let nutrition {
                    Text(nutrition.energy.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) kcal" } ?? "— kcal")
                        .qiShiTypography(usesCompactNutrition ? .quantity : .body)
                        .foregroundStyle(usesCompactNutrition ? QiShiColor.textSecondary : QiShiColor.textPrimary)
                }
                if usesCompactNutrition && canExpand {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            if let nutrition, !isUneaten || isExpanded {
                if usesCompactNutrition {
                    HStack(alignment: .top, spacing: QiShiSpacing.small) {
                        compactNutrient("mealDetail.protein", nutrition.protein)
                        compactNutrient("mealDetail.fat", nutrition.fat)
                        compactNutrient("mealDetail.carbs", nutrition.carbs)
                        compactNutrient("mealDetail.fiber", nutrition.fiber)
                    }
                } else {
                    HStack(spacing: QiShiSpacing.small) {
                        nutrientLabel("mealDetail.protein", nutrition.protein)
                        nutrientLabel("mealDetail.fat", nutrition.fat)
                        nutrientLabel("mealDetail.carbs", nutrition.carbs)
                        nutrientLabel("mealDetail.fiber", nutrition.fiber)
                    }
                    .foregroundStyle(QiShiColor.textSecondary)
                }
            }
        }
    }

    private func compactNutrient(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
            Text(title)
                .foregroundStyle(QiShiColor.textSecondary)
            Text(value.map { "\($0.formatted(.number.precision(.fractionLength(0...2)))) g" } ?? "—")
                .qiShiTypography(.quantity)
                .foregroundStyle(QiShiColor.textPrimary)
        }
        .qiShiTypography(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func nutrientLabel(_ title: LocalizedStringKey, _ value: Double?) -> some View {
        Text("\(Text(title))\(Text(value.map { " \($0.formatted(.number.precision(.fractionLength(0...2)))) g" } ?? " —"))")
            .qiShiTypography(.detailStepNumber)
            .fixedSize(horizontal: false, vertical: true)
    }
}

