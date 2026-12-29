/**
 * [INPUT]: 依赖共享缩放转场。依赖食记分析状态、记录时区、图片交接、选盘视图和派生成品缓存。
 * [OUTPUT]: 提供营养卡、录音遮罩和逐字转写、手动分量编辑、营养估算说明、语音调整、失败重试与摆盘入口。换图时传入当前食记名。
 * [POS]: 原图和盘图使用同一个成品显示门控。图片与分析各用独立骨架。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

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
    @State private var editingTarget: MealPortionEditTarget?
    @State private var editingBaseID: UUID?
    @State private var notice: MealArchiveViewModel.PortionNotice?
    @State private var noticeID = UUID()
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(MediaDownloadCoordinator.self) private var mediaDownload: MediaDownloadCoordinator?
    @Environment(DerivedDisplayCache.self) private var derivedDisplayCache: DerivedDisplayCache?
    var generatesPendingSticker = true
    var mealSyncRevision: Int? = nil
    var onDisplayDownloadFailure: () -> Void = {}
    var onRefresh: () async -> Void = {}
    let onBack: () -> Void
    @State private var isPhotoCapturePresented = false
    @State private var platingPhoto: PhotoCaptureResult?
    @State private var platingSelection = PlateSelection()
    @State private var platingDisplay = ""
    @State private var platingTask: Task<Void, Never>?
    @State private var platingRequestID: UUID?
    @State private var platingPreview: (url: URL, recognition: ObjectRecognition)?
    @State private var platingHandoffToken = 0
    @State private var isLoadingPlatingAssets = false
    @State private var platingError = false
    @State private var hasReplacedPhoto = false
    @State private var replacementScrollPosition = ScrollPosition()
    @State private var liveTranscript: MealRecordingFeedback?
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
                  let cached = AppImagePipeline.shared.cachedImage(for: url, maxPixelDimension: SwiftDataMealPhotoStore.mealDetailMaxPixelDimension)?.image {
            highRes = cached
        } else {
            highRes = nil
        }
        let display = highRes ?? photo.image
        return hasReplacedPhoto || !photo.stickerPending ? display : (transitionImage ?? display)
    }
    private func loadDetailImage(retryFailed: Bool) async {
        let key = detailImageTaskKey
        if let photo, photo.displayAssetID != nil,
           !photo.isDisplayLocalReady || photo.image.size == .zero {
            if !(await viewModel.downloadDisplayImage(for: photo, retryFailed: retryFailed)), !Task.isCancelled {
                onDisplayDownloadFailure()
            }
            return
        }
        guard let photo, let url = photo.displayImageURL else {
            highResImage = nil
            highResImageKey = ""
            if photo?.displayAssetID != nil { onDisplayDownloadFailure() }
            return
        }
        guard !photo.showsOriginalSticker else { return }
        let maxPixels = SwiftDataMealPhotoStore.mealDetailMaxPixelDimension
        let decoded = await AppImagePipeline.shared.load(url: url, maxPixelDimension: maxPixels)
        guard !Task.isCancelled, detailImageTaskKey == key else { return }
        if let image = decoded?.image {
            highResImage = image
            highResImageKey = key
        } else if photo.displayAssetID != nil {
            onDisplayDownloadFailure()
        }
    }

    private var nutritionPresentation: MealNutritionPresentation? {
        photo.map {
            MealNutritionPresentation(photo: $0, analysis: viewModel.analyses[id],
                                      hasNutrition: viewModel.nutritionSnapshots[id] != nil)
        }
    }

    @State private var platedRetry = 0

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                if let photo {
                    VStack(alignment: .leading, spacing: AppSpacing.large) {
                        Text(verbatim: MealLocalDateFormatter.formatMealTime(photo.savedAt, timezoneIdentifier: photo.mealTimezone))
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.textSecondary)
                            .frame(maxWidth: .infinity)
                        FoodImageView(size: .largeSquare, available: imagePageSize) {
                            if let request = photo.derivedArtworkRequest {
                                DerivedArtworkImage(request: request, retry: platedRetry,
                                                    onLoadFailure: onDisplayDownloadFailure)
                            } else if photo.image.size == .zero,
                               let asset = photo.displayAssetID,
                               mediaDownload?.downloadState(for: asset) == .unavailable {
                                RecipeEmptyPlateArtworkView(recipeID: photo.id, showsAwaitingTag: false)
                            } else if photo.image.size == .zero, let asset = photo.displayAssetID,
                                      mediaDownload?.downloadState(for: asset) == .loading {
                                Color.clear
                            } else if photo.image.size == .zero {
                                Image(systemName: "photo")
                                    .font(.largeTitle)
                                    .foregroundStyle(AppColor.textSecondary)
                                    .accessibilityLabel(Text("mealDetail.imageUnavailable"))
                            } else if !photo.showsOriginalSticker {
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
                            if !photo.showsOriginalSticker, viewModel.platingRecords[id]?.recognition?.isPlatable == true {
                                if isLoadingPlatingAssets {
                                    ProgressView()
                                        .controlSize(.small)
                                        .frame(width: 44, height: 44)
                                        .background(.regularMaterial, in: Circle())
                                        .accessibilityIdentifier("meal-detail-platable-loading")
                                } else {
                                    AppIconButton(icon: .palette, role: .navigation, action: startPlating)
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
                            recognitionNote
                            MealAdjustmentLogView(
                                items: viewModel.editChats[id] ?? [],
                                onRetry: { viewModel.retryMealEdit(id: id, editID: $0) }
                            )
                        case .completed:
                            if let result = viewModel.nutritionSnapshots[id] {
                                snapshotNutrition(result)
                            }
                            MealAdjustmentLogView(
                                items: viewModel.editChats[id] ?? [],
                                onRetry: { viewModel.retryMealEdit(id: id, editID: $0) }
                            )
                        case .retry:
                            MealAnalysisRetryCard {
                                session?.emitFeedback(.impactLight)
                                Task { await viewModel.retryAnalysis(id: id) }
                            }
                            .transition(.opacity)
                        case nil:
                            EmptyView()
                        }

                    }
                    .padding(AppSpacing.large)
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
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden(true, for: .top)
            .background(AppPaperTextureBackground())
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentInsets.top
            } action: { _, inset in
                navigationTopInset = inset
            }
            .overlay(alignment: .top) {
                if platingPhoto == nil && platingPreview == nil {
                    AppTopNavigationBackdrop(topInset: navigationTopInset, opacity: isNavigationPinned ? 1 : 0)
                }
            }
            .overlay {
                if let liveTranscript {
                    MealTranscriptOverlay(feedback: liveTranscript)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: liveTranscript != nil)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if nutritionPresentation == .completed || nutritionPresentation == .inedible {
                    MealEditComposer(
                        isCorrection: nutritionPresentation == .inedible,
                        isProcessing: viewModel.manualPreviews[id] != nil || (viewModel.editChats[id] ?? []).contains { $0.status == .processing },
                        items: viewModel.editChats[id] ?? [],
                        onSubmit: { viewModel.submitMealEdit(id: id, text: $0) },
                        onCamera: {
                            isEditFocused = false
                            session?.isDetailCameraPresented = true
                            isPhotoCapturePresented = true
                        },
                        cameraPresentationNamespace: cameraPresentationNamespace,
                        liveTranscript: $liveTranscript
                    )
                }
            }
            }
            .overlay {
                if let platingPhoto {
                    PlatePickerView(photo: platingPhoto, foodImage: nil, dishName: photo?.name,
                                    foodIsInFlight: false, onFoodFrameChange: { _ in },
                                    onBack: { self.platingPhoto = nil }, initialSelection: platingSelection,
                                    isEditingSavedPlate: true, onConfirm: { result in
                        try await viewModel.savePlating(id: id, result: result, expectedDisplay: platingDisplay,
                                                        derivedCache: derivedDisplayCache)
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
            .sensoryFeedback(.impact(weight: .light, intensity: 0.7), trigger: platingHandoffToken)
            .toolbar(liveTranscript != nil || platingPhoto != nil || platingPreview != nil ? .hidden : .automatic, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .onAppear {
                AppLogger.mealEditTrace("detail.appear meal=\(id) owner=\(ObjectIdentifier(viewModel))")
                observedAnalysis = nutritionPresentation == .analyzing
                viewModel.refreshMealRevision(id: id)
                viewModel.startPlatingRecognition(id: id)
            }
            .task(id: detailImageTaskKey) { await loadDetailImage(retryFailed: false) }
            .refreshable {
                await onRefresh()
                platedRetry += 1
                await loadDetailImage(retryFailed: true)
            }
            .onChange(of: mealSyncRevision) { _, revision in
                AppLogger.mealEditTrace("detail.syncChanged meal=\(id) revision=\(revision.map(String.init) ?? "-")")
                viewModel.refreshMealRevision(id: id)
            }
            .onChange(of: (viewModel.editChats[id] ?? []).contains { $0.status == .processing }) { _, processing in
                AppLogger.mealEditTrace("detail.processing meal=\(id) owner=\(ObjectIdentifier(viewModel)) value=\(processing)")
            }
            .onChange(of: nutritionPresentation) { _, state in
                if state == .analyzing { observedAnalysis = true }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    AppToolbarIconButton(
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
                            Label { Text("mealDetail.delete") } icon: { AppIcon.deleteMenu.menuImage }
                        }
                        .accessibilityIdentifier("meal-detail-delete")
                    } label: {
                        AppIconView(icon: .more, size: AppIconSize.regular, isDecorative: true)
                            .appToolbarControlSurface()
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
            .zoomFullScreenCover(in: cameraPresentationNamespace, isPresented: $isPhotoCapturePresented,
                                 interactiveDismissDisabled: true, onDismiss: {
                imageHandoff.land()
                if !imageHandoff.isActive { session?.isDetailCameraPresented = false }
            }) {
                GeometryReader { geometry in
                        PhotoCaptureView(
                            selectionLimit: 1,
                            dishName: viewModel.nutritionSnapshots[id]?.name ?? photo?.name,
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
                }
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
                    .appTypography(.bodyEmphasized)
                    .padding(AppSpacing.regular)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, AppSpacing.large)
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
        .dockedBottomSheet(item: $editingTarget) { target, close in
            MealPortionEditSheet(target: target, onDismiss: close) { eaten, grams in
                guard let baseID = editingBaseID else { return }
                let original = target.ingredient.map { $0.estimatedEatenGrams } ?? target.food.estimatedEatenGrams
                let edit = MealManualEdit(foodID: target.food.id, ingredientID: target.ingredient?.id,
                                          eaten: eaten, estimatedEatenGrams: grams == original || (!eaten && grams == target.grams) ? nil : grams)
                Task {
                    if let result = await viewModel.submitPortion(id: id, baseID: baseID, edit: edit,
                                                                  reduceMotion: reduceMotion) {
                        showNotice(result)
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            if let notice {
                Text(LocalizedStringKey(notice.rawValue))
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textPrimary)
                    .padding(.horizontal, AppSpacing.regular)
                    .padding(.vertical, AppSpacing.xSmall)
                    .background(.regularMaterial, in: Capsule())
                    .padding(AppSpacing.large)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .task(id: noticeID) {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        withAnimation(AppMotion.feedback(reduceMotion: reduceMotion)) { self.notice = nil }
                    }
            }
        }
        .task(id: viewModel.nutritionSnapshots[id]) {
            guard let snapshot = viewModel.nutritionSnapshots[id] else { return }
            AppLogger.logMealNutritionSnapshot(snapshot, mealID: id)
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

    private func showNotice(_ result: MealArchiveViewModel.PortionNotice) {
        if result != .updated { session?.emitFeedback(.warning) }
        withAnimation(AppMotion.feedback(reduceMotion: reduceMotion)) {
            noticeID = UUID()
            notice = result
        }
    }

    private func openPortion(_ food: MealNutritionSnapshot.Food, ingredientID: UUID?) {
        guard liveTranscript == nil, viewModel.canEditPortion(id: id) else {
            showNotice(.busy)
            return
        }
        session?.emitFeedback(.selection)
        editingBaseID = viewModel.snapshotIDs[id]
        editingTarget = MealPortionEditTarget(food: food, ingredient: food.ingredients.first { $0.id == ingredientID })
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
                if platingPreview != nil { platingHandoffToken += 1 }
                platingDisplay = display; platingSelection = selection; platingPhoto = photo
            } catch {
                if !Task.isCancelled && platingRequestID == requestID {
                    AppLogger.error(.plating, "食记摆盘准备失败 meal=\(id) error=\(AppLogger.describe(error))")
                    platingError = true
                }
            }
        }
    }

    private func heading(_ name: String, energy: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AppSpacing.small) {
            Text(verbatim: name)
                .appTypography(.titleEditorial)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let energy {
                Text("\(energy.formatted(.number.precision(.fractionLength(0)))) kcal")
                    .contentTransition(.numericText())
                    .appTypography(.quantity)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize()
            }
        }
        .foregroundStyle(AppColor.textPrimary)
    }

    private var recognitionNote: some View {
        let snapshot = viewModel.nutritionSnapshots[id]
        let name = snapshot?.name ?? photo?.name ?? ""
        let fallback = name.isEmpty || name == "未识别" ? "这次我没能看清你拍的是什么。" : "看起来像是「\(name)」。"
        let reason: String = switch snapshot?.exclusionReason {
        case "supplement": "保健品暂不计入营养统计。"
        case "medicine": "药品不计入营养统计。"
        default: "这次先不计入营养统计。"
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text(snapshot?.imageSummary ?? fallback)
                .appTypography(.body)
                .foregroundStyle(AppColor.textPrimary)
                .lineSpacing(4)
            Text(reason + "认错了？用语音告诉我。")
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
            Text("试着按住下方说：「这是一杯无糖美式」")
                .appTypography(.caption)
                .foregroundStyle(AppColor.textMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(AppSpacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.card))
        .appShadow(.surfaceFloating)
        .accessibilityIdentifier("meal-recognition-note")
    }

    @ViewBuilder
    private func snapshotNutrition(_ result: MealNutritionSnapshot) -> some View {
        let visibleFoods = result.foods.filter { !$0.isDeleted }
        let includedFoods = visibleFoods.filter { $0.eaten }
        let totals = MealNutritionCalculator.totals(result)
        let partial = includedFoods.contains { food in
            [food.nutrition.energyKcal, food.nutrition.proteinG, food.nutrition.fatG,
             food.nutrition.carbsG, food.nutrition.fiberG].contains { $0 == nil }
        }
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                heading(result.name, energy: totals.energyKcal)
                HStack(alignment: .top, spacing: AppSpacing.small) {
                    nutrient("mealDetail.protein", totals.proteinG)
                    nutrient("mealDetail.fat", totals.fatG)
                    nutrient("mealDetail.carbs", totals.carbsG)
                    nutrient("mealDetail.fiber", totals.fiberG)
                }
                if partial {
                    Text("mealEdit.partialNutrition").appTypography(.detailStepNumber)
                        .foregroundStyle(AppColor.textSecondary)
                }
            }
            .padding(AppSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppColor.surfaceRaised)

            Rectangle()
                .fill(AppColor.borderSubtle.opacity(0.65))
                .frame(height: AppBorder.hairline)
                .padding(.horizontal, AppSpacing.regular)

            let showsFoodNutrition = visibleFoods.count > 1
            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                ForEach(Array(visibleFoods.enumerated()), id: \.element.id) { index, food in
                    MealFoodRow(name: food.name,
                        quantity: food.quantityText ?? "",
                        emoji: food.emoji,
                        ingredients: food.ingredients.filter { !$0.isDeleted }.map { ingredient in
                            MealFoodIngredient(ingredient, foodEaten: food.eaten)
                        },
                        nutrition: .init(energy: food.eaten ? food.nutrition.energyKcal : 0,
                            protein: food.eaten ? food.nutrition.proteinG : 0,
                            fat: food.eaten ? food.nutrition.fatG : 0,
                            carbs: food.eaten ? food.nutrition.carbsG : 0,
                            fiber: food.eaten ? food.nutrition.fiberG : 0),
                        identifier: "meal-detail-food-\(index)", titleStyle: .bodyEmphasized,
                        usesCompactNutrition: true,
                        showsNutritionSummary: showsFoodNutrition,
                        isUneaten: !food.eaten, editingID: editingTarget?.id, foodID: food.id,
                        onEdit: { openPortion(food, ingredientID: $0) })
                }
                MealNutritionEstimateInfoSheet()
                    .padding(.top, AppSpacing.small - AppSpacing.regular)
            }
            .padding(AppSpacing.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .phaseAnimator((viewModel.editChats[id] ?? []).contains { $0.status == .processing } && !reduceMotion ? [1.0, 0.76] : [1.0]) { content, opacity in
            content.opacity(opacity)
        } animation: { _ in .easeInOut(duration: 0.8) }
        .background(AppColor.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.card))
        .appShadow(.surfaceFloating)
    }

    private func nutrient(_ title: LocalizedStringKey, _ grams: Double?) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
            Text(title)
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
            Text(grams.map { "\($0.formatted(.number.precision(.fractionLength(0)))) g" } ?? "—")
                .contentTransition(.numericText())
                .appTypography(.quantity)
                .fontWeight(.semibold)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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


struct MealRecordingFeedback: Equatable {
    let text: String
    let cancelling: Bool
}

private struct MealTranscriptOverlay: View {
    let feedback: MealRecordingFeedback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed = ""

    private func reveal(_ text: String) async {
        guard !Task.isCancelled else { return }
        let prefix = displayed.commonPrefix(with: text)
        var result = prefix
        let remaining = text.dropFirst(prefix.count)
        let interval = min(65, max(12, 360 / max(1, remaining.count)))
        displayed = prefix
        for character in remaining {
            guard !Task.isCancelled else { return }
            result.append(character)
            displayed = result
            do { try await Task.sleep(for: .milliseconds(interval)) }
            catch { return }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(
                    colors: [AppColor.brandPrimary.opacity(0.64), AppColor.brandPrimary.opacity(0.78), .black.opacity(0.82)],
                    startPoint: .top, endPoint: .bottom
                )
                .overlay(Color.black.opacity(0.38))
                VStack(spacing: 20) {
                    let transcript = reduceMotion ? feedback.text : displayed
                    Text(transcript.isEmpty ? "正在听…" : transcript)
                        .font(.title.weight(.medium))
                        .foregroundStyle(.white.opacity(transcript.isEmpty ? 0.85 : 1))
                        .multilineTextAlignment(.center)
                        .lineSpacing(7)
                        .lineLimit(5)
                        .truncationMode(.head)
                        .accessibilityLabel(feedback.text.isEmpty ? "正在听" : feedback.text)
                    HStack(spacing: 6) {
                        Image(systemName: feedback.cancelling ? "xmark" : "arrow.up")
                            .accessibilityHidden(true)
                        Text(feedback.cancelling ? "松开取消" : "上滑取消")
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .layoutPriority(1)
                }
                .frame(maxHeight: geometry.size.height * 0.6)
                .padding(.horizontal, 32)
                .position(x: geometry.size.width / 2, y: geometry.size.height * 0.42)
            }
        }
        .ignoresSafeArea()
        .task(id: feedback.text) {
            await reveal(feedback.text)
        }
    }
}
