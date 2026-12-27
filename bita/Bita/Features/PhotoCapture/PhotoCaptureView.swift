/**
 * [INPUT]: 依赖 SwiftUI、PhotosUI、拍照审核状态、主体裁剪与选盘。
 * [OUTPUT]: 提供拍照、相册选图、审核与照片落地视图。
 * [POS]: 审核时可直接确认原图。原图交接提供成品请求。主体交接提供贴纸或裁切边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import PhotosUI
import SwiftUI
import UIKit

struct PhotoLanding: Identifiable {
    let id: UUID
    let subject: UIImage
    let subjectBounds: CGRect?
    let usesOriginal: Bool
    let originalStickerRequest: OriginalStickerRequest?
    var sticker: UIImage?
    var styled = false

    init?(_ result: PhotoCaptureResult) {
        let usesOriginal = result.usesOriginalDisplay
        let data = usesOriginal ? result.originalData : (result.landingImage ?? result.subject?.image)
        guard let data, let subject = UIImage(data: data) else { return nil }
        id = result.id
        self.subject = subject
        self.usesOriginal = usesOriginal
        originalStickerRequest = usesOriginal ? OriginalStickerRequest(captureData: data) : nil
        self.subjectBounds = !usesOriginal && result.landingImage == nil ? result.subject?.bounds : nil
        self.sticker = usesOriginal ? nil : result.visionSticker.flatMap { UIImage(contentsOfFile: $0.url.path) }
    }
}

/// 拍摄与本地主体提取页面；保存由入口业务通过回调处理。
struct PhotoCaptureView: View {
    @StateObject private var modelStorage: PhotoCaptureModelStorage
    private var viewModel: PhotoCaptureViewModel { modelStorage.viewModel }
    private let onConfirm: (PhotoCaptureResult) async throws -> Void
    private let onSaved: ((PhotoCaptureResult) -> Void)?
    private let onMealConfirmed: ((PhotoCaptureResult, UIImage?) -> Void)?
    private let onClose: (() -> Void)?
    private let onImageHandoff: ((UIImage, CGRect) -> Bool)?
    private let onDemandWarmUp: (() async -> Void)?
    @State private var hidesHandedOffImage = false
    private let landingNamespace: Namespace.ID?
    private let dishName: String?
    private let captureDate: Date?
    private let mealAnalysis: MealAnalysisDisplay?
    private let onReview: ((PhotoCaptureResult) async throws -> Void)?
    private let onDiscard: ((UUID) -> Void)?
    private let onRetryAnalysis: ((PhotoCaptureResult) -> Void)?
    private let selectsPlate: Bool
    @State private var platePhoto: PhotoCaptureResult?
    @State private var subjectFrame: CGRect?
    @State private var isPlacingSubject = false
    private let reviewColorScheme: ColorScheme?
    @State private var isConfirming = false
    @State private var hasConfirmedMealSubject = false
    @State private var showsOriginal = false
    @State private var stickersReady = false
    @State private var originalSticker: UIImage?
    @State private var subjectSticker: UIImage?
    @State private var confirmedResult: PhotoCaptureResult?
    @State private var showsCrop = false
    @State private var cropFailed = false
    @State private var isCropping = false
    @State private var confirmationFailed = false
    @State private var recognitionFailed = false
    @State private var confirmationTask: Task<Void, Never>?
    @State private var shutterFeedback = 0
    @State private var isPhotoPickerPresented = false
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSession.self) private var session: AppSession?

    private static let sideControlSize: CGFloat = 52

    init(
        selectionLimit: Int,
        service: (any PhotoCaptureService)? = nil,
        extractor: (any FoodSubjectExtracting)? = nil,
        dishName: String? = nil,
        captureDate: Date? = nil,
        mealAnalysis: MealAnalysisDisplay? = nil,
        onReview: ((PhotoCaptureResult) async throws -> Void)? = nil,
        onDiscard: ((UUID) -> Void)? = nil,
        onRetryAnalysis: ((PhotoCaptureResult) -> Void)? = nil,
        selectsPlate: Bool = false,
        reviewColorScheme: ColorScheme? = nil,
        landingNamespace: Namespace.ID? = nil,
        onImageHandoff: ((UIImage, CGRect) -> Bool)? = nil,
        onMealConfirmed: ((PhotoCaptureResult, UIImage?) -> Void)? = nil,
        onClose: (() -> Void)? = nil,
        onDemandWarmUp: (() async -> Void)? = nil,
        onSaved: ((PhotoCaptureResult) -> Void)? = nil,
        onConfirm: @escaping (PhotoCaptureResult) async throws -> Void = { _ in }
    ) {
        self.dishName = dishName
        self.captureDate = captureDate
        self.mealAnalysis = mealAnalysis
        self.onReview = onReview
        self.onDiscard = onDiscard
        self.onRetryAnalysis = onRetryAnalysis
        self.selectsPlate = selectsPlate
        self.reviewColorScheme = reviewColorScheme
        self.onConfirm = onConfirm
        self.onSaved = onSaved
        self.onMealConfirmed = onMealConfirmed
        self.onClose = onClose
        self.onImageHandoff = onImageHandoff
        self.onDemandWarmUp = onDemandWarmUp
        self.landingNamespace = landingNamespace
        _modelStorage = StateObject(wrappedValue: PhotoCaptureModelStorage(
            selectionLimit: selectionLimit, service: service, extractor: extractor
        ))
    }

    var body: some View {
        ZStack {
            captureContent
                .opacity(platePhoto == nil ? 1 : 0)
                .allowsHitTesting(platePhoto == nil)
                .accessibilityHidden(platePhoto != nil)
            if let photo = platePhoto {
                PlatePickerView(photo: photo, foodImage: viewModel.foodPreviewImage, dishName: dishName,
                                foodIsInFlight: isPlacingSubject, onFoodFrameChange: { frame in
                    guard platePhoto != nil else { return }
                    subjectFrame = frame
                }, onBack: {
                    Task {
                        await viewModel.retake()
                        platePhoto = nil
                    }
                },
                                onConfirm: onConfirm, onSaved: {
                    _ = viewModel.confirm()
                    dismiss()
                })
                .transition(.opacity)
            }
        }
        .overlay {
            if showsCrop, let image = viewModel.cropSourceImage {
                PhotoCropView(image: image, initialRect: viewModel.cropRect, initialPreviewRect: viewModel.cropPreviewRect,
                              isProcessing: isCropping,
                              fillsViewport: viewModel.previewFillsViewport,
                              onCancel: { showsCrop = false }, onConfirm: { rect, previewRect in
                    isCropping = true
                    Task {
                        defer { isCropping = false }
                        do {
                            try await viewModel.applyCrop(rect, previewRect: previewRect)
                            showsCrop = false
                            viewModel.previewPresented()
                        } catch {
                            if !(error is CancellationError) { cropFailed = true }
                        }
                    }
                })
                .ignoresSafeArea()
            }
        }
        .alert("photoCrop.error", isPresented: $cropFailed) {
            Button("photoCrop.ok", role: .cancel) { }
        }
        .coordinateSpace(name: "photo-subject-flow")
        .overlay {
            GeometryReader { _ in
                if let food = viewModel.foodPreviewImage, let frame = subjectFrame,
                   platePhoto == nil || isPlacingSubject {
                    Image(uiImage: food)
                        .resizable()
                        .scaledToFit()
                        .frame(width: frame.width, height: frame.height)
                        .appShadow(.imageSoft)
                        .position(x: frame.midX, y: frame.midY)
                        .animation(isPlacingSubject
                                   ? AppMotion.photoPlateFlight(reduceMotion: reduceMotion)
                                   : nil, value: frame)
                        .accessibilityIdentifier("photo-subject-moving-image")
                        .accessibilityLabel(Text("photoCapture.reviewSingleSubject"))
                }
            }
            .allowsHitTesting(false)
        }
        .onChange(of: viewModel.result?.id) { oldID, newID in
            if let oldID, oldID != newID { onDiscard?(oldID) }
            subjectFrame = nil
            showsOriginal = false
            stickersReady = false
            originalSticker = nil
            confirmedResult = nil
            hasConfirmedMealSubject = false
        }
        .task(id: platePhoto?.id) {
            guard platePhoto != nil else { return }
            do {
                // 飞行期间保留同一图层；到达目标后交给选盘页的同尺寸图片。
                if !reduceMotion {
                    try await Task.sleep(for: .seconds(AppMotion.photoPlateFlightDuration))
                }
                try Task.checkCancellation()
                isPlacingSubject = false
            } catch {}
        }
        .task(id: automaticPlateTaskID) {
            guard selectsPlate, platePhoto == nil, scenePhase == .active,
                  viewModel.reviewPhase == .review, let result = viewModel.result else { return }
            do {
                // 提取完成后原位停留一秒；后台、重拍或关闭会取消此任务。
                try await Task.sleep(for: .seconds(AppMotion.photoSubjectHoldDuration))
                try Task.checkCancellation()
                guard viewModel.result?.id == result.id, viewModel.reviewPhase == .review else { return }
                isPlacingSubject = result.isPlatable && !reduceMotion
                withAnimation(AppMotion.photoPlateFlight(reduceMotion: reduceMotion)) {
                    platePhoto = result
                }
            } catch {}
        }
        .preferredColorScheme(reviewColorScheme)
        .task {
            await onDemandWarmUp?()
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                guard !Task.isCancelled else { return }
                await viewModel.start()
            } else {
                await viewModel.stop()
            }
        }
        // 只在整个拍照流程退出时清理；页面切换不丢失审核输入。
        .onDisappear {
            confirmationTask?.cancel()
            confirmationTask = nil
            originalSticker = nil
            subjectSticker = nil
            confirmedResult = nil
            platePhoto = nil
            if let id = viewModel.result?.id { onDiscard?(id) }
            Task { await viewModel.close() }
        }
    }

    private var captureTitle: Text? {
        if let name = dishName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return Text(verbatim: name)
        }
        if let captureDate {
            return Text(captureDate, format: .dateTime.year().month().day())
        }
        return nil
    }

    private var automaticPlateTaskID: String {
        "\(viewModel.result?.id.uuidString ?? "")-\(viewModel.reviewPhase)-\(scenePhase)-\(platePhoto != nil)"
    }

    private var captureContent: some View {
        GeometryReader { geometry in
            let screenHeight = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
            let previewHeight = PhotoCaptureFraming.previewHeight(in: CGSize(width: geometry.size.width, height: screenHeight))
            let viewfinder = PhotoCaptureFraming.viewfinder(in: CGSize(width: geometry.size.width, height: previewHeight))
                .offsetBy(dx: 0, dy: -geometry.safeAreaInsets.top)
            let origin = geometry.frame(in: .global).origin
            ZStack {
                PhotoCaptureCanvas(viewModel: viewModel, landingNamespace: landingNamespace,
                                   hidesHandedOffImage: hidesHandedOffImage,
                                   mealAnalysis: mealAnalysis, onRetryAnalysis: { result in
                                       onRetryAnalysis?(confirmedResult ?? result)
                                   }, showsOriginal: showsOriginal, stickersReady: $stickersReady,
                                   originalSticker: $originalSticker,
                                   subjectSticker: $subjectSticker,
                                   viewfinderFrame: viewfinder.offsetBy(dx: origin.x, dy: origin.y)) { frame in
                    guard platePhoto == nil else { return }
                    subjectFrame = frame
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .gesture(MagnifyGesture()
                    .onChanged { value in viewModel.updateZoom(magnification: value.magnification) }
                    .onEnded { value in
                        viewModel.updateZoom(magnification: value.magnification)
                        viewModel.endZoomGesture()
                    })
                if viewModel.reviewPhase == .live {
                VStack(spacing: AppSpacing.small) {
                    ViewfinderCorners()
                        .stroke(AppColor.cameraOverlay.opacity(0.78), style: StrokeStyle(
                            lineWidth: AppBorder.emphasized,
                            lineCap: .round
                        ))
                        .overlay(alignment: .bottom) {
                            Text("photoCapture.guidance")
                                .appTypography(.body)
                                .foregroundStyle(AppColor.cameraOverlay)
                                .padding(.horizontal, AppSpacing.small)
                                .padding(.bottom, AppSpacing.xxSmall)
                        }
                }
                .frame(width: viewfinder.width, height: viewfinder.height)
                .position(x: viewfinder.midX, y: viewfinder.midY)
                .accessibilityIdentifier("photo-capture-viewfinder")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("photoCapture.zoom"))
                .accessibilityHint(Text("photoCapture.guidance"))
                .accessibilityValue(Text(viewModel.cameraZoom.factor, format: .number.precision(.fractionLength(1))))
                .accessibilityAdjustableAction { direction in
                    viewModel.endZoomGesture()
                    switch direction {
                    case .increment: viewModel.updateZoom(magnification: 1.25)
                    case .decrement: viewModel.updateZoom(magnification: 0.8)
                    @unknown default: break
                    }
                    viewModel.endZoomGesture()
                }
                .allowsHitTesting(false)
                }

                if hasConfirmedMealSubject {
                    AppToolbarIconButton(icon: .back, accessibilityLabel: "photoCapture.closeAndSave",
                                           accessibilityIdentifier: "meal-analysis-back") {
                        confirmPhoto()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, AppSpacing.large)
                    .padding(.top, AppSpacing.section + AppSpacing.xLarge)
                }

                if viewModel.reviewPhase == .live && !hasConfirmedMealSubject && mealAnalysis == nil {
                    HStack(alignment: .center, spacing: AppSpacing.small) {
                        Button {
                            session?.emitFeedback(.impactLight)
                            closeCapture()
                        } label: {
                            AppIconView(icon: .close, size: 18, isDecorative: true, tint: AppColor.cameraOverlay)
                                .frame(width: 38, height: 38)
                                .background(.ultraThinMaterial, in: Circle())
                                .environment(\.colorScheme, .dark)
                        }
                        .buttonStyle(.plain)
                        .disabled(isConfirming)
                        .accessibilityLabel(Text("icon.close.label"))
                        .accessibilityIdentifier("photo-capture-close")

                        if let title = captureTitle {
                            title
                                .appTypography(.title)
                                .foregroundStyle(AppColor.cameraOverlay)
                                .appShadow(.imageContact)
                                .lineLimit(2)
                                .allowsHitTesting(false)
                                .accessibilityIdentifier("photo-capture-dish-name")
                        }
                    }
                    .padding(.leading, AppSpacing.large)
                    .padding(.trailing, AppSpacing.screen)
                    .padding(.top, AppSpacing.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if let title = captureTitle, mealAnalysis == nil {
                    title
                        .appTypography(.title)
                        .foregroundStyle(AppColor.cameraOverlay)
                        .appShadow(.imageContact)
                        .lineLimit(2)
                        .padding(.leading, AppSpacing.large)
                        .padding(.trailing, AppSpacing.screen)
                        .padding(.top, AppSpacing.section + AppSpacing.xLarge)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("photo-capture-dish-name")
                }

                if viewModel.canReviewOriginal && !hasConfirmedMealSubject && mealAnalysis == nil && !selectsPlate {
                    AppCircularNavigationControl {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.55)) {
                                showsOriginal.toggle()
                                viewModel.setOriginalReview(showsOriginal)
                            }
                        } label: {
                            AppIconView(icon: .photo, size: 26, isDecorative: true,
                                          tint: AppColor.iconPrimary)
                                .frame(width: 56, height: 56)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .disabled(isConfirming)
                    .accessibilityLabel(Text("photoCapture.toggleOriginal"))
                    .accessibilityValue(Text(showsOriginal ? "photoCapture.originalSelected" : "photoCapture.subjectSelected"))
                    .accessibilityIdentifier("photo-capture-toggle-original")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.trailing, AppSpacing.large)
                    .padding(.top, AppSpacing.xSmall)
                }

                if viewModel.reviewPhase == .live && (viewModel.phase == .denied || viewModel.phase == .unavailable) {
                    cameraStatus
                }

                VStack {
                    Spacer(minLength: 0)
                    controls()
                }
                .padding(.horizontal, AppSpacing.xxLarge)
                .padding(.bottom, AppSpacing.large)
            }
        }
        .background(AppPaperTextureBackground())
        .photosPicker(isPresented: $isPhotoPickerPresented, selection: $selectedPhotos,
                      maxSelectionCount: 1, selectionBehavior: .ordered, matching: .images,
                      preferredItemEncoding: .current)
        .task(id: selectedPhotos) {
            guard let photo = selectedPhotos.first else { return }
            await viewModel.selectPhoto(assetIdentifier: photo.itemIdentifier) {
                try await photo.loadTransferable(type: Data.self)
            }
            selectedPhotos = []
        }
        .onChange(of: viewModel.reviewPhase) { _, phase in
            let key: String? = switch phase {
            case .extracting: "photoCapture.extracting"
            case .review: "photoCapture.review"
            default: nil
            }
            if let key { AccessibilityNotification.Announcement(String(localized: String.LocalizationValue(key))).post() }
        }
        .alert("photoCapture.error.title", isPresented: Binding(
            get: { viewModel.captureFailed }, set: { viewModel.captureFailed = $0 }
        )) {
            Button("common.done", role: .cancel) {}
        } message: { Text("photoCapture.error.message") }
        .alert("photoCapture.recognitionError.title", isPresented: $recognitionFailed) {
            Button("common.done", role: .cancel) {}
        } message: { Text("photoCapture.recognitionError.message") }
        .alert("photoCapture.saveError.title", isPresented: $confirmationFailed) {
            Button("common.done", role: .cancel) {}
        } message: { Text("photoCapture.saveError.message") }
    }

    private var canConfirmPhoto: Bool {
        showsOriginal ? viewModel.canReviewOriginal
            : viewModel.reviewPhase == .review && stickersReady && viewModel.extractionFailure != .notPlatable
    }

    private func confirmPhoto() {
        guard !isConfirming, canConfirmPhoto, let result = viewModel.result else { return }
        var selectedResult = confirmedResult ?? result
        if showsOriginal {
            selectedResult.selectOriginal()
        } else {
            guard let sticker = subjectSticker, let image = sticker.cgImage,
                  let data = UIImage(cgImage: StickerImageGeometry.trimmingVerticalTransparency(image),
                                     scale: sticker.scale, orientation: sticker.imageOrientation).pngData() else {
                confirmationFailed = true
                return
            }
            selectedResult.confirmedSubjectSticker = data
        }
        if let onReview, !hasConfirmedMealSubject {
            isConfirming = true
            confirmationFailed = false
            confirmationTask = Task {
                let background = UIApplication.shared.beginBackgroundTask(withName: "SaveConfirmedPhoto")
                defer {
                    if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
                    isConfirming = false
                    confirmationTask = nil
                }
                do {
                    try await onReview(selectedResult)
                    confirmedResult = selectedResult
                    hasConfirmedMealSubject = true
                    if let image = showsOriginal ? originalSticker : subjectSticker,
                       let frame = subjectFrame, !reduceMotion {
                        hidesHandedOffImage = onImageHandoff?(image, frame) ?? false
                        if hidesHandedOffImage {
                            try await Task.sleep(for: .milliseconds(20))
                            try Task.checkCancellation()
                        }
                    }
                    if let onMealConfirmed {
                        onMealConfirmed(selectedResult, showsOriginal ? originalSticker : subjectSticker)
                    } else {
                        onSaved?(selectedResult)
                    }
                } catch {
                    if !Task.isCancelled { confirmationFailed = true }
                }
            }
            return
        }
        if onReview != nil, hasConfirmedMealSubject {
            if let onSaved { onSaved(selectedResult) } else { dismiss() }
            _ = viewModel.confirm(useOriginal: showsOriginal)
            return
        }
        var deliveredResult = selectedResult
        if selectsPlate {
            platePhoto = deliveredResult
            return
        }
        confirmationFailed = false
        isConfirming = true
        confirmationTask = Task {
            let background = UIApplication.shared.beginBackgroundTask(withName: "SaveConfirmedPhoto")
            defer {
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
                isConfirming = false
                confirmationTask = nil
            }
            do {
                try await onConfirm(deliveredResult)
                if let subject = deliveredResult.subject, deliveredResult.landingImage == nil {
                    deliveredResult.landingImage = try? await Task.detached(priority: .userInitiated) {
                        try LocalRecipeImageStore.renderSubject(subject.image, bounds: subject.bounds)
                    }.value
                }
                try Task.checkCancellation()
                if let image = showsOriginal ? originalSticker : subjectSticker,
                   let frame = subjectFrame, !reduceMotion {
                    hidesHandedOffImage = onImageHandoff?(image, frame) ?? false
                }
                if hidesHandedOffImage {
                    // 先提交图片隐藏，再让系统截取退出画面。
                    try await Task.sleep(for: .milliseconds(20))
                    try Task.checkCancellation()
                }
                if let onSaved { onSaved(deliveredResult) }
                else { dismiss() }
                if !hidesHandedOffImage { _ = viewModel.confirm(useOriginal: showsOriginal) }
            } catch {
                if !Task.isCancelled {
                    if error is MealRecognitionError { recognitionFailed = true }
                    else { confirmationFailed = true }
                }
            }
        }
    }

    private var cameraStatus: some View {
        let isDenied = viewModel.phase == .denied
        return VStack(spacing: AppSpacing.regular) {
            Image(systemName: isDenied ? "camera.fill" : "video.slash.fill")
                .font(AppTypography.symbolFont(22, weight: .medium))
                .foregroundStyle(AppColor.cameraOverlay)
                .frame(width: 48, height: 48)
                .background(AppColor.cameraOverlay.opacity(0.14), in: Circle())
                .accessibilityHidden(true)

            VStack(spacing: AppSpacing.xxSmall) {
                Text(LocalizedStringKey(isDenied ? "photoCapture.denied.title" : "photoCapture.unavailable.title"))
                    .appTypography(.body)
                    .fontWeight(.semibold)
                Text(LocalizedStringKey(isDenied ? "photoCapture.denied" : "photoCapture.unavailable"))
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.cameraOverlay.opacity(0.82))
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: AppSpacing.xSmall) {
                if isDenied {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("photoCapture.settings")
                            .appTypography(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppColor.textPrimary)
                            .padding(.horizontal, AppSpacing.large)
                            .padding(.vertical, AppSpacing.small)
                            .background(AppColor.cameraOverlay, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("photo-capture-open-settings")

                    if viewModel.canSelectPhoto {
                        Button {
                            session?.emitFeedback(.impactLight)
                            isPhotoPickerPresented = true
                        } label: {
                            Text("photoCapture.chooseFromAlbum")
                                .appTypography(.caption)
                                .foregroundStyle(AppColor.cameraOverlay.opacity(0.88))
                                .padding(.horizontal, AppSpacing.regular)
                                .padding(.vertical, AppSpacing.xSmall)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("photo-capture-fallback-album")
                    }
                } else if viewModel.canSelectPhoto {
                    Button {
                        session?.emitFeedback(.impactLight)
                        isPhotoPickerPresented = true
                    } label: {
                        Text("photoCapture.chooseFromAlbum")
                            .appTypography(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(AppColor.textPrimary)
                            .padding(.horizontal, AppSpacing.large)
                            .padding(.vertical, AppSpacing.small)
                            .background(AppColor.cameraOverlay, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("photo-capture-fallback-album")
                }
            }
        }
        .foregroundStyle(AppColor.cameraOverlay)
        .frame(maxWidth: 280)
        .padding(AppSpacing.large)
        .background(AppColor.cameraPreview.opacity(0.76), in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous)
                .stroke(AppColor.cameraOverlay.opacity(0.14), lineWidth: AppBorder.hairline)
        }
        .padding(.horizontal, AppSpacing.large)
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            ForEach(viewModel.cameraZoom.presets, id: \.self) { factor in
                let isSelected = abs(viewModel.cameraZoom.factor - factor) < 0.05
                Button {
                    viewModel.selectZoom(factor)
                } label: {
                    Text("\(factor, format: .number.precision(.fractionLength(factor.rounded() == factor ? 0 : 1)))×")
                        .appTypography(.caption)
                        .foregroundStyle(AppColor.cameraOverlay.opacity(isSelected ? 1 : 0.8))
                        .frame(minWidth: 32, minHeight: 32)
                        .background {
                            if isSelected {
                                Circle()
                                    .fill(AppColor.cameraOverlay.opacity(0.18))
                                    .overlay(Circle().strokeBorder(AppColor.cameraOverlay.opacity(0.3), lineWidth: AppBorder.hairline))
                            }
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("photoCapture.zoom"))
                .accessibilityValue(Text(factor, format: .number.precision(.fractionLength(1))))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("photo-capture-zoom-\(factor)")
            }
        }
        .background(AppColor.cameraPreview.opacity(0.6), in: Capsule())
    }

    private func controls() -> some View {
        HStack {
            if hasConfirmedMealSubject {
                Color.clear.frame(width: Self.sideControlSize, height: Self.sideControlSize).accessibilityHidden(true)
            } else if viewModel.result == nil { albumControl }
            else if showsOriginal || viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed { albumControl }
            else {
                Button {} label: { cameraControl(.photo) }
                    .buttonStyle(CameraControlButtonStyle())
                    .disabled(true)
                    .accessibilityLabel(Text("photoCapture.album"))
                    .accessibilityIdentifier("photo-capture-album-processing")
            }

            Spacer(minLength: AppSpacing.regular)

            if !hasConfirmedMealSubject || (mealAnalysis?.isAnalyzing == false && mealAnalysis?.failed == false && mealAnalysis?.recognition != nil) {
            let isLiveShutter = !isConfirming && !hasConfirmedMealSubject && viewModel.result == nil
            Button {
                if hasConfirmedMealSubject { return }
                if viewModel.result != nil {
                    session?.emitFeedback(.impactLight)
                    confirmPhoto()
                    return
                }
                guard viewModel.canCapture else { return }
                session?.emitFeedback(.impactSoft)
                shutterFeedback += 1
                Task { await viewModel.capture() }
            } label: {
                if isConfirming || (viewModel.result != nil && !showsOriginal
                    && viewModel.reviewPhase != .review && viewModel.reviewPhase != .extractionFailed) {
                    ProgressView()
                        .tint(AppColor.textInverse)
                        .accessibilityLabel(captureDate == nil ? Text("photoCapture.saving") : Text("photoCapture.recognizing"))
                } else if hasConfirmedMealSubject {
                    AppIconView(icon: .microphone, size: AppIconSize.large, isDecorative: true, tint: AppColor.textInverse)
                } else if viewModel.result != nil {
                    AppIconView(icon: .checkFat, size: AppIconSize.large, isDecorative: true, tint: AppColor.textInverse)
                } else {
                    Color.clear
                }
            }
            .buttonStyle(CapturePrimaryButtonStyle(
                isLiveShutter: isLiveShutter,
                isLiveActive: platePhoto == nil && viewModel.reviewPhase == .live,
                captureTrigger: shutterFeedback
            ))
            .opacity(viewModel.reviewPhase == .extractionFailed && !showsOriginal ? 0.35 : 1)
            .disabled(isConfirming || (viewModel.result == nil ? !viewModel.canCapture : !canConfirmPhoto))
            .accessibilityLabel(LocalizedStringKey(hasConfirmedMealSubject ? "icon.microphone.label" :
                (viewModel.result == nil ? "icon.capture.label"
                : ((canConfirmPhoto || viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed) ? (selectsPlate ? "platePicker.next" : "photoCapture.confirm")
                   : "photoCapture.extracting"))))
            .accessibilityIdentifier(hasConfirmedMealSubject ? "meal-analysis-microphone" :
                (viewModel.result == nil ? "photo-capture-shutter"
                : ((canConfirmPhoto || viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed) ? "photo-capture-confirm" : "photo-capture-processing")))
            .overlay(alignment: .top) {
                if hasConfirmedMealSubject {
                    MealMicrophoneTip()
                        .alignmentGuide(.top) { $0[.bottom] + AppSpacing.small }
                }
            }
            } else {
                Color.clear.frame(width: 88, height: 88).accessibilityHidden(true)
            }

            Spacer(minLength: AppSpacing.regular)

            if hasConfirmedMealSubject {
                Color.clear.frame(width: Self.sideControlSize, height: Self.sideControlSize).accessibilityHidden(true)
            } else if viewModel.result == nil {
                Color.clear.frame(width: Self.sideControlSize, height: Self.sideControlSize).accessibilityHidden(true)
            }
            else if showsOriginal || viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed { closeControl }
            else {
                Color.clear.frame(width: Self.sideControlSize, height: Self.sideControlSize).accessibilityHidden(true)
            }
        }
    }

    private var albumControl: some View {
        Button {
            session?.emitFeedback(.impactLight)
            if viewModel.result == nil { isPhotoPickerPresented = true }
            else {
                AppLogger.notice(.photoCapture, "点击重拍按钮，当前状态=\(viewModel.reviewPhase)")
                Task { await viewModel.retake() }
            }
        } label: {
            cameraControl(viewModel.result == nil ? .photo : .retake)
        }
        .buttonStyle(CameraControlButtonStyle())
        .disabled((viewModel.result == nil && !viewModel.canSelectPhoto)
                  || (viewModel.result != nil && !showsOriginal && viewModel.reviewPhase != .review && viewModel.reviewPhase != .extractionFailed) || isConfirming)
        .accessibilityLabel(LocalizedStringKey(viewModel.result == nil ? "photoCapture.album" : "photoCapture.retake"))
        .accessibilityValue(Text("photoCapture.selectionLimit \(viewModel.selectionLimit)"))
        .accessibilityIdentifier(viewModel.result == nil ? "photo-capture-album" : "photo-capture-retake")
    }

    private var closeControl: some View {
        Button {
            session?.emitFeedback(.impactLight)
            if viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed {
                if let id = viewModel.result?.id { onDiscard?(id) }
                hasConfirmedMealSubject = false
                showsCrop = true
            }
            else { closeCapture() }
        } label: {
            cameraControl(viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed ? .crop : .close)
        }
        .buttonStyle(CameraControlButtonStyle())
        .disabled(isConfirming)
        .accessibilityLabel(LocalizedStringKey(viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed ? "photoCrop.title" : "icon.close.label"))
        .accessibilityIdentifier(viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed ? "photo-capture-crop" : "photo-capture-close")
    }

    private func closeCapture() {
        confirmationTask?.cancel()
        if let id = viewModel.result?.id { onDiscard?(id) }
        Task {
            await viewModel.close()
            if let onClose { onClose() }
            else { dismiss() }
        }
    }

    private func cameraControl(_ icon: AppIcon) -> some View {
        AppIconView(icon: icon, size: AppIconSize.medium, isDecorative: true, tint: AppColor.iconPrimary)
            .frame(width: Self.sideControlSize, height: Self.sideControlSize)
    }

    private var reviewStatus: some View {
        VStack(spacing: AppSpacing.small) {
            if viewModel.reviewPhase == .extractionFailed {
                Text(LocalizedStringKey(
                    viewModel.extractionFailure?.localizationKey ?? "photoCapture.extractionFailed"
                ))
                    .accessibilityIdentifier("photo-capture-extraction-failed")
                HStack {
                    if viewModel.extractionFailure != .notPlatable {
                        Button("photoCapture.retry") { viewModel.retry() }
                            .accessibilityIdentifier("photo-capture-retry")
                    }

                }
            }
        }
        .opacity(viewModel.reviewPhase == .dissolving ? 0 : 1)
        .appTypography(.body)
        .foregroundStyle(AppColor.textPrimary)
        .padding(AppSpacing.small)
        .background(AppColor.surfaceRaised, in: RoundedRectangle(cornerRadius: AppRadius.controlRegular))
    }

}

#if DEBUG
#Preview("拍摄 · 单张") {
    PhotoCaptureView(selectionLimit: 1)
}

#Preview("Capture · Dark") {
    PhotoCaptureView(selectionLimit: 1)
        .environment(\.locale, Locale(identifier: "en"))
        .preferredColorScheme(.dark)
}
#endif
