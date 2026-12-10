/**
 * [INPUT]: 依赖通用布局 Token； depends on PhotosUI, SwiftUI, UIKit, AppSession, PhotoCaptureViewModel, PhotoCaptureCanvas, PhotoCaptureFraming, PlatePickerView, PhotoCropView, and QiShi design system tokens/components
 * [OUTPUT]: provides PhotoLanding, PhotoCaptureView, and PhotoCaptureImageLayout
 * [POS]: main camera capture and subject review screen within Features/PhotoCapture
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
    var sticker: UIImage?
    var styled = false

    init?(_ result: PhotoCaptureResult) {
        guard let subjectData = result.selectedOriginalSticker ?? result.landingImage ?? result.subject?.image,
              let subject = UIImage(data: subjectData) else { return nil }
        id = result.id
        self.subject = subject
        self.usesOriginal = result.selectedOriginalSticker != nil
        self.subjectBounds = result.selectedOriginalSticker == nil && result.landingImage == nil ? result.subject?.bounds : nil
        self.sticker = result.selectedOriginalSticker.flatMap { UIImage(data: $0) }
            ?? result.visionSticker.flatMap { UIImage(contentsOfFile: $0.url.path) }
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
    private let allowsOriginal: Bool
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
        allowsOriginal: Bool = true,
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
        self.allowsOriginal = allowsOriginal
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
                        .qiShiShadow(.imageSoft)
                        .position(x: frame.midX, y: frame.midY)
                        .animation(isPlacingSubject
                                   ? QiShiMotion.photoPlateFlight(reduceMotion: reduceMotion)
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
                    try await Task.sleep(for: .seconds(QiShiMotion.photoPlateFlightDuration))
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
                try await Task.sleep(for: .seconds(QiShiMotion.photoSubjectHoldDuration))
                try Task.checkCancellation()
                guard viewModel.result?.id == result.id, viewModel.reviewPhase == .review else { return }
                isPlacingSubject = result.isPlatable && !reduceMotion
                withAnimation(QiShiMotion.photoPlateFlight(reduceMotion: reduceMotion)) {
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
                VStack(spacing: QiShiSpacing.small) {
                    ViewfinderCorners()
                        .stroke(QiShiColor.cameraOverlay, style: StrokeStyle(
                            lineWidth: QiShiBorder.emphasized,
                            lineCap: .round
                        ))
                        .overlay(alignment: .bottom) {
                            Text("photoCapture.guidance")
                                .qiShiTypography(.body)
                                .foregroundStyle(QiShiColor.cameraOverlay)
                                .padding(.horizontal, QiShiSpacing.small)
                                .padding(.bottom, QiShiSpacing.xxSmall)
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
                    QiShiToolbarIconButton(icon: .back, accessibilityLabel: "photoCapture.closeAndSave",
                                           accessibilityIdentifier: "meal-analysis-back") {
                        confirmPhoto()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, QiShiSpacing.large)
                    .padding(.top, QiShiSpacing.section + QiShiSpacing.xLarge)
                }

                if let title = captureTitle, mealAnalysis == nil {
                    title
                        .qiShiTypography(.title)
                        .foregroundStyle(QiShiColor.cameraOverlay)
                        .qiShiShadow(.imageContact)
                        .lineLimit(2)
                        .padding(.leading, QiShiSpacing.large)
                        .padding(.trailing, QiShiSpacing.screen)
                        .padding(.top, QiShiSpacing.section + QiShiSpacing.xLarge)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("photo-capture-dish-name")
                }

                if viewModel.reviewPhase == .review && !hasConfirmedMealSubject && mealAnalysis == nil && !selectsPlate {
                    QiShiCircularNavigationControl {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.55)) { showsOriginal.toggle() }
                        } label: {
                            QiShiIconView(icon: .photo, size: 26, isDecorative: true,
                                          tint: QiShiColor.iconPrimary)
                                .frame(width: 56, height: 56)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .disabled(!stickersReady || isConfirming)
                    .accessibilityLabel(Text("photoCapture.toggleOriginal"))
                    .accessibilityValue(Text(showsOriginal ? "photoCapture.originalSelected" : "photoCapture.subjectSelected"))
                    .accessibilityIdentifier("photo-capture-toggle-original")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.trailing, QiShiSpacing.large)
                    .padding(.top, QiShiSpacing.section + QiShiSpacing.xLarge)
                }

                if viewModel.reviewPhase == .live && (viewModel.phase == .denied || viewModel.phase == .unavailable) {
                    cameraStatus
                }

                Group {
                    if viewModel.reviewPhase == .live && viewModel.canCapture {
                        zoomControls
                            .position(x: geometry.size.width / 2,
                                      y: previewHeight - geometry.safeAreaInsets.top - QiShiSpacing.large - 22)
                            .transition(.opacity)
                    }
                }
                .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: viewModel.canCapture)

                VStack {
                    Spacer(minLength: 0)
                    controls()
                }
                .padding(.horizontal, QiShiSpacing.xxLarge)
                .padding(.bottom, QiShiSpacing.large)
            }
        }
        .background(QiShiPaperTextureBackground())
        .photosPicker(isPresented: $isPhotoPickerPresented, selection: $selectedPhotos,
                      maxSelectionCount: 1, selectionBehavior: .ordered, matching: .images)
        .task(id: selectedPhotos) {
            guard let photo = selectedPhotos.first else { return }
            await viewModel.selectPhoto { try await photo.loadTransferable(type: Data.self) }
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

    private func confirmPhoto(useOriginal: Bool = false) {
        guard !isConfirming, stickersReady, viewModel.extractionFailure != .notPlatable,
              let result = viewModel.result,
              viewModel.reviewPhase == .review else { return }
        var selectedResult = confirmedResult ?? result
        selectedResult.useOriginalForRecognition = showsOriginal
        if showsOriginal, selectedResult.selectedOriginalSticker == nil {
            guard let data = originalSticker?.pngData() else {
                confirmationFailed = true
                return
            }
            selectedResult.selectedOriginalSticker = data
        }
        if !showsOriginal {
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
            _ = viewModel.confirm(useOriginal: useOriginal)
            return
        }
        var deliveredResult = selectedResult
        if useOriginal { deliveredResult.subject = nil }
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
                if !hidesHandedOffImage { _ = viewModel.confirm(useOriginal: useOriginal) }
            } catch {
                if !Task.isCancelled {
                    if error is MealRecognitionError { recognitionFailed = true }
                    else { confirmationFailed = true }
                }
            }
        }
    }

    private var cameraStatus: some View {
        VStack(spacing: QiShiSpacing.small) {
            Text(LocalizedStringKey(viewModel.phase == .denied ? "photoCapture.denied" : "photoCapture.unavailable"))
                .qiShiTypography(.body)
            if viewModel.phase == .denied {
                Button("photoCapture.settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        }
        .foregroundStyle(QiShiColor.cameraOverlay)
        .padding(QiShiSpacing.large)
        .background(QiShiColor.cameraPreview.opacity(0.65), in: RoundedRectangle(cornerRadius: QiShiRadius.controlRegular))
        .padding(.horizontal, QiShiSpacing.large)
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            ForEach(viewModel.cameraZoom.presets, id: \.self) { factor in
                let isSelected = abs(viewModel.cameraZoom.factor - factor) < 0.05
                Button {
                    viewModel.selectZoom(factor)
                } label: {
                    Text("\(factor, format: .number.precision(.fractionLength(factor.rounded() == factor ? 0 : 1)))×")
                        .qiShiTypography(.caption)
                        .foregroundStyle(QiShiColor.cameraOverlay.opacity(isSelected ? 1 : 0.8))
                        .frame(minWidth: 32, minHeight: 32)
                        .background {
                            if isSelected {
                                Circle()
                                    .fill(QiShiColor.cameraOverlay.opacity(0.18))
                                    .overlay(Circle().strokeBorder(QiShiColor.cameraOverlay.opacity(0.3), lineWidth: QiShiBorder.hairline))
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
        .background(QiShiColor.cameraPreview.opacity(0.6), in: Capsule())
    }

    private func controls() -> some View {
        HStack {
            if hasConfirmedMealSubject {
                Color.clear.frame(width: Self.sideControlSize, height: Self.sideControlSize).accessibilityHidden(true)
            } else if viewModel.result == nil { closeControl }
            else if viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed { albumControl }
            else {
                Button {} label: { cameraControl(.close) }
                    .buttonStyle(CameraControlButtonStyle())
                    .disabled(true)
                    .accessibilityLabel(Text("icon.close.label"))
                    .accessibilityIdentifier("photo-capture-close")
            }

            Spacer(minLength: QiShiSpacing.regular)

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
                if isConfirming || (viewModel.result != nil && viewModel.reviewPhase != .review && viewModel.reviewPhase != .extractionFailed) {
                    ProgressView()
                        .tint(QiShiColor.textInverse)
                        .accessibilityLabel(captureDate == nil ? Text("photoCapture.saving") : Text("photoCapture.recognizing"))
                } else if hasConfirmedMealSubject {
                    QiShiIconView(icon: .microphone, size: QiShiIconSize.large, isDecorative: true, tint: QiShiColor.textInverse)
                } else if viewModel.result != nil {
                    QiShiIconView(icon: .checkFat, size: QiShiIconSize.large, isDecorative: true, tint: QiShiColor.textInverse)
                } else {
                    Color.clear
                }
            }
            .buttonStyle(CapturePrimaryButtonStyle(
                isLiveShutter: isLiveShutter,
                isLiveActive: platePhoto == nil && viewModel.reviewPhase == .live,
                captureTrigger: shutterFeedback
            ))
            .opacity(viewModel.reviewPhase == .extractionFailed ? 0.35 : 1)
            .disabled(isConfirming || (viewModel.result == nil ? !viewModel.canCapture : viewModel.reviewPhase != .review || !stickersReady))
            .accessibilityLabel(LocalizedStringKey(hasConfirmedMealSubject ? "icon.microphone.label" :
                (viewModel.result == nil ? "icon.capture.label"
                : ((viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed) ? (selectsPlate ? "platePicker.next" : "photoCapture.confirm")
                   : "photoCapture.extracting"))))
            .accessibilityIdentifier(hasConfirmedMealSubject ? "meal-analysis-microphone" :
                (viewModel.result == nil ? "photo-capture-shutter"
                : ((viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed) ? "photo-capture-confirm" : "photo-capture-processing")))
            .overlay(alignment: .top) {
                if hasConfirmedMealSubject {
                    MealMicrophoneTip()
                        .alignmentGuide(.top) { $0[.bottom] + QiShiSpacing.small }
                }
            }
            } else {
                Color.clear.frame(width: 88, height: 88).accessibilityHidden(true)
            }

            Spacer(minLength: QiShiSpacing.regular)

            if hasConfirmedMealSubject {
                Color.clear.frame(width: Self.sideControlSize, height: Self.sideControlSize).accessibilityHidden(true)
            } else if viewModel.result == nil { albumControl }
            else if viewModel.reviewPhase == .review || viewModel.reviewPhase == .extractionFailed { closeControl }
            else {
                Button {} label: { cameraControl(.photo) }
                    .buttonStyle(CameraControlButtonStyle())
                    .disabled(true)
                    .accessibilityLabel(Text("photoCapture.album"))
                    .accessibilityIdentifier("photo-capture-album-processing")
            }
        }
    }

    private var albumControl: some View {
        Button {
            session?.emitFeedback(.impactLight)
            if viewModel.result == nil { isPhotoPickerPresented = true }
            else {
                QiShiLogger.notice(.photoCapture, "点击重拍按钮，当前状态=\(viewModel.reviewPhase)")
                Task { await viewModel.retake() }
            }
        } label: {
            cameraControl(viewModel.result == nil ? .photo : .retake)
        }
        .buttonStyle(CameraControlButtonStyle())
        .disabled((viewModel.result == nil && !viewModel.canSelectPhoto)
                  || (viewModel.result != nil && viewModel.reviewPhase != .review && viewModel.reviewPhase != .extractionFailed) || isConfirming)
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

    private func cameraControl(_ icon: QiShiIcon) -> some View {
        QiShiIconView(icon: icon, size: QiShiIconSize.medium, isDecorative: true, tint: QiShiColor.iconPrimary)
            .frame(width: Self.sideControlSize, height: Self.sideControlSize)
    }

    private var reviewStatus: some View {
        VStack(spacing: QiShiSpacing.small) {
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
        .qiShiTypography(.body)
        .foregroundStyle(QiShiColor.textPrimary)
        .padding(QiShiSpacing.small)
        .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: QiShiRadius.controlRegular))
    }

}

enum PhotoCaptureImageLayout {
    /// SAM 图为居中补边的正方形；先还原原图坐标，再定位可食主体。
    static func subjectFrame(
        bounds: CGRect, sourceSize: CGSize, containerSize: CGSize, containerCenter: CGPoint,
        fillsContainer: Bool = false
    ) -> CGRect {
        let photo = fillsContainer
            ? aspectFillRect(imageSize: sourceSize, in: containerSize)
            : aspectFitRect(imageSize: sourceSize, in: containerSize)
        guard sourceSize.width > 0, sourceSize.height > 0 else { return .zero }
        let canvasSide = max(sourceSize.width, sourceSize.height)
        let scale = photo.width / sourceSize.width
        let side = max(bounds.width, bounds.height) * canvasSide * scale
        let x = bounds.midX * canvasSide - (canvasSide - sourceSize.width) / 2
        let y = bounds.midY * canvasSide - (canvasSide - sourceSize.height) / 2
        return CGRect(
            x: containerCenter.x - photo.width / 2 + x * scale - side / 2,
            y: containerCenter.y - photo.height / 2 + y * scale - side / 2,
            width: side, height: side
        )
    }

    /// 与镜头、冻结帧和 GPU 消散共用居中裁切，主体始终沿用同一缩放比例。
    static func aspectFillRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else { return .zero }
        let scale = max(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (containerSize.width - size.width) / 2,
                      y: (containerSize.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func aspectFitRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else { return .zero }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let fittedSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (containerSize.width - fittedSize.width) / 2,
            y: (containerSize.height - fittedSize.height) / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    static func displayPoints(
        _ points: [FoodSubjectCoordinateDiagnostics.Point],
        canvasSize: PixelSize,
        imageRect: CGRect
    ) -> [CGPoint] {
        guard canvasSize.isValid, imageRect.width > 0, imageRect.height > 0 else { return [] }
        return points.map { point in
            CGPoint(
                x: imageRect.minX + CGFloat(point.x) / CGFloat(canvasSize.width) * imageRect.width,
                y: imageRect.minY + CGFloat(point.y) / CGFloat(canvasSize.height) * imageRect.height
            )
        }
    }
}

private extension PhotoCaptureViewModel.ExtractionFailure {
    var localizationKey: String {
        switch self {
        case .notPlatable: "photoCapture.notPlatable"
        case .llmUnavailable: "photoCapture.llmUnavailable"
        case .invalidLLMResponse: "photoCapture.invalidLLMResponse"
        case .invalidCoordinates: "photoCapture.invalidCoordinates"
        case .noMask: "photoCapture.noMask"
        case .timedOut: "photoCapture.timedOut"
        case .unavailable: "photoCapture.extractionFailed"
        }
    }
}

private struct ViewfinderCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let length = QiShiSpacing.xLarge
        let radius = QiShiRadius.card
        return Path { path in
            for corner in [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.maxX, y: rect.maxY)
            ] {
                let dx: CGFloat = corner.x == rect.minX ? 1 : -1
                let dy: CGFloat = corner.y == rect.minY ? 1 : -1
                path.move(to: CGPoint(x: corner.x + dx * length, y: corner.y))
                path.addLine(to: CGPoint(x: corner.x + dx * radius, y: corner.y))
                path.addQuadCurve(
                    to: CGPoint(x: corner.x, y: corner.y + dy * radius),
                    control: corner
                )
                path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * length))
            }
        }
    }
}

private struct CapturePrimaryButtonStyle: ButtonStyle {
    let isLiveShutter: Bool
    let isLiveActive: Bool
    let captureTrigger: Int

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = isEnabled && configuration.isPressed
        Group {
            if isLiveShutter {
                QiShiShellCaptureFace(
                    diameter: 88,
                    captureTrigger: captureTrigger,
                    isPressed: isPressed,
                    isActive: isLiveActive,
                    isInteractive: isEnabled
                )
                .phaseAnimator([1.0, 0.90, 1.0], trigger: captureTrigger) { content, scale in
                    content.scaleEffect(reduceMotion ? 1 : scale)
                } animation: { scale in
                    scale < 1 ? .easeOut(duration: QiShiMotion.feedbackDuration)
                        : .spring(duration: QiShiMotion.emphasisDuration, bounce: 0.18)
                }
            } else {
                // 非快门态（确认/加载/语音）使用纯原生品牌色液态玻璃圆钮，直径 72pt 与快门内章严格同宽。
                configuration.label
                    .frame(width: 72, height: 72)
                    .contentShape(Circle())
                    .qiShiGlassSurface(
                        in: Circle(),
                        tint: QiShiColor.brandPrimary,
                        interactive: isEnabled
                    )
                    .qiShiShadow(.surfaceFloating)
                    .frame(width: 88, height: 88)
            }
        }
        .scaleEffect(reduceMotion ? 1 : (isPressed ? 0.93 : 1))
        .animation(
            reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.74),
            value: isPressed
        )
    }
}

private struct CameraControlButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = isEnabled && configuration.isPressed
        configuration.label
            .contentShape(Circle())
            .qiShiCircularNavigationSurface(interactive: isEnabled)
            .opacity(isEnabled ? (isPressed ? 0.78 : 1) : 0.38)
            .scaleEffect(reduceMotion ? 1 : (isPressed ? 0.92 : 1))
            .animation(
                reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72),
                value: isPressed
            )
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

/// StateObject 延迟创建模型，父视图刷新不会重建相机和提取器。
@MainActor
private final class PhotoCaptureModelStorage: ObservableObject {
    let viewModel: PhotoCaptureViewModel

    init(selectionLimit: Int, service: (any PhotoCaptureService)?, extractor: (any FoodSubjectExtracting)?) {
#if DEBUG
        let fixture = ProcessInfo.processInfo.arguments.contains("--ui-testing")
            || ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        let samplePath = fixture ? ProcessInfo.processInfo.environment["YOUPU_PHOTO_SAMPLE"] : nil
        let sampleDirectory = fixture ? ProcessInfo.processInfo.environment["YOUPU_PHOTO_SUBJECT_DIRECTORY"] : nil
        let usesLiveVision = fixture && ProcessInfo.processInfo.arguments.contains("--photo-use-live-vision")
        let resolvedExtractor: any FoodSubjectExtracting = extractor ?? (fixture && !usesLiveVision
            ? FixtureFoodSubjectExtractor(
                fails: ProcessInfo.processInfo.arguments.contains("--photo-extraction-failure"),
                isNotPlatable: false,
                sampleDirectory: sampleDirectory,
                processingDelay: ProcessInfo.processInfo.arguments.contains("--photo-processing-slow") ? .seconds(5) : .zero
            )
            : VisionStickerExtractor())
        let resolvedService: any PhotoCaptureService = service ?? (fixture
            ? FixturePhotoCaptureService(sampleURL: samplePath.map { URL(fileURLWithPath: $0) })
            : LivePhotoCaptureService())
#else
        let resolvedExtractor: any FoodSubjectExtracting = extractor ?? VisionStickerExtractor()
        let resolvedService: any PhotoCaptureService = service ?? LivePhotoCaptureService()
#endif
        viewModel = PhotoCaptureViewModel(
            selectionLimit: selectionLimit,
            service: resolvedService,
            extractor: resolvedExtractor
        )
    }
}

