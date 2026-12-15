/**
 * [INPUT]: 依赖拍照状态、相机画面、主体轮廓和 StickerView。审核贴纸按拍摄 ID 缓存。
 * [OUTPUT]: 提供照片审核画布与主体交接位置。
 * [POS]: 提取前显示原图。提取后可在原图与主体贴纸间切换。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 镜头照片保持在上方取景区域；主体展示使用全屏坐标。
struct PhotoCaptureCanvas: View {
    let viewModel: PhotoCaptureViewModel
    let landingNamespace: Namespace.ID?
    var hidesHandedOffImage = false
    var mealAnalysis: MealAnalysisDisplay? = nil
    var onRetryAnalysis: ((PhotoCaptureResult) -> Void)? = nil
    let showsOriginal: Bool
    @Binding var stickersReady: Bool
    @Binding var originalSticker: UIImage?
    @Binding var subjectSticker: UIImage?
    let viewfinderFrame: CGRect
    let onSubjectFrameChange: (CGRect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var focusPoint: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let previewHeight = PhotoCaptureFraming.previewHeight(in: geometry.size)
            ZStack(alignment: .top) {
                QiShiPaperTextureBackground()
                if viewModel.service.usesLivePreview {
                    CameraPreview(service: viewModel.service, onPreviewingChanged: viewModel.previewStateChanged) { location, devicePoint in
                        let origin = geometry.frame(in: .global).origin
                        let globalPoint = CGPoint(x: location.x + origin.x, y: location.y + origin.y)
                        guard viewfinderFrame.contains(globalPoint) else { return }
                        Task {
                            guard await viewModel.focus(at: devicePoint), viewModel.canCapture else { return }
                            focusPoint = location
                        }
                    }
                        .overlay {
                            Color.black
                                .opacity(viewModel.isPreviewReady ? 0 : 1)
                                .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: viewModel.isPreviewReady)
                                .allowsHitTesting(false)
                        }
                        .frame(width: geometry.size.width, height: previewHeight)
                        .clipped()
                        .opacity(viewModel.workingPreviewImage == nil && viewModel.frozenPreviewImage == nil ? 1 : 0)
                        .accessibilityHidden(true)
                } else if let image = viewModel.cameraPreviewImage {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: previewHeight)
                        .clipped()
                        .opacity(viewModel.workingPreviewImage == nil && viewModel.frozenPreviewImage == nil ? 1 : 0)
                        .accessibilityHidden(true)
                }
                if let result = viewModel.result, let image = viewModel.workingPreviewImage {
                    photoLayers(result: result, image: image, size: geometry.size)
                } else if let image = viewModel.frozenPreviewImage {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: previewHeight)
                        .clipped()
                        .accessibilityIdentifier("photo-capture-frozen-frame")
                        .accessibilityLabel(Text("photoCapture.extracting"))
                }
                if PhotoCoordinateDebug.isEnabled,
                   let diagnostics = viewModel.coordinateDiagnostics,
                   let image = viewModel.workingPreviewImage {
                    PhotoCoordinateWireframe(diagnostics: diagnostics, imageSize: image.size,
                                             fillsViewport: viewModel.previewFillsViewport,
                                             cropPreviewRect: displayRect(imageSize: image.size, in: geometry.size))
                        .mask(alignment: .top) {
                            Rectangle().frame(height: displayHeight(in: geometry.size))
                        }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .overlay {
                if let point = focusPoint, viewModel.canCapture {
                    RoundedRectangle(cornerRadius: QiShiRadius.controlSmall)
                        .stroke(QiShiColor.cameraOverlay, lineWidth: QiShiBorder.emphasized)
                        .frame(width: QiShiSpacing.screen, height: QiShiSpacing.screen)
                        .position(point)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .task(id: focusPoint) {
            guard focusPoint != nil else { return }
            do { try await Task.sleep(for: .seconds(QiShiMotion.photoFocusHoldDuration)) }
            catch { return }
            withAnimation(QiShiMotion.feedback(reduceMotion: reduceMotion)) { focusPoint = nil }
        }
        .onChange(of: viewModel.reviewPhase) { _, _ in focusPoint = nil }
        .background(QiShiPaperTextureBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("photo-capture-canvas")
        .task(id: viewModel.result?.id) { viewModel.previewPresented() }
    }

    @ViewBuilder
    private func photoLayers(result: PhotoCaptureResult, image: UIImage, size: CGSize) -> some View {
        if showsOriginal, result.subject == nil {
            let frame = photoFrame(imageSize: image.size, in: size)
            StickerView.photo(image, cacheKey: "capture-original-\(result.id)")
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .frame(width: size.width, height: size.height)
        } else if viewModel.reviewPhase == .review || viewModel.reviewPhase == .dissolving,
           let subject = result.subject,
           let subjectData = result.landingImage ?? result.subject?.image,
           let subjectImage = UIImage(data: subjectData) {
            let photoFrame = photoFrame(imageSize: image.size, in: size)
            if let analysis = mealAnalysis, viewModel.reviewPhase == .review {
                MealAnalysisResultCanvas(image: subjectImage, bounds: subject.bounds, analysis: analysis,
                                         selectedSticker: showsOriginal ? originalSticker : nil,
                                         onRetry: { onRetryAnalysis?(result) })
                    .frame(width: size.width, height: size.height)
            } else if result.landingImage == nil, let cgImage = subjectImage.cgImage,
                      let layout = StickerSubjectLayout(imageSize: CGSize(width: cgImage.width, height: cgImage.height),
                                                        bounds: subject.bounds) {
                let scale = photoFrame.width / CGFloat(cgImage.width)
                let sourceSize = CGSize(width: layout.canvas.width * scale, height: layout.canvas.height * scale)
                let sourceCenter = CGPoint(x: photoFrame.minX + layout.crop.midX * scale,
                                           y: photoFrame.minY + layout.crop.midY * scale)
                let targetSize = FoodImageSize.large.dimensions(in: size)
                let targetScale = min(targetSize.width / layout.canvas.width, targetSize.height / layout.canvas.height)
                let targetHeight = targetSize.height
                let targetCenter = CGPoint(x: size.width / 2,
                                           y: 54 + QiShiSpacing.large * 2 + 20 + targetHeight / 2)
                let reviewing = viewModel.reviewPhase == .review
                FoodImageView(size: .large, available: size) {
                    ZStack {
                    if let subjectSticker, let originalSticker {
                        Image(uiImage: subjectSticker).resizable().scaledToFit()
                            .modifier(StickerFlipFace(angle: showsOriginal ? 180 : 0, isBack: false))
                        Image(uiImage: originalSticker).resizable()
                            .modifier(StickerFlipFace(angle: showsOriginal ? 180 : 0, isBack: true))
                    } else {
                        StickerSubjectPreview(image: subjectImage, bounds: subject.bounds, cacheKey: "capture-\(result.id.uuidString)")
                    }
                    }
                }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        onSubjectFrameChange($0)
                    }
                    .opacity(hidesHandedOffImage ? 0 : 1)
                    .modifier(CaptureImageTransition(id: result.id, namespace: landingNamespace, enabled: reviewing))
                    .task(id: result.id) {
                        stickersReady = false
                        subjectSticker = nil
                        originalSticker = nil
                        let stickerSize = CGSize(width: layout.canvas.width * targetScale,
                                                 height: layout.canvas.height * targetScale)
                        let subjectCG = cgImage
                        let originalCG = image.cgImage
                        let subjectBounds = subject.bounds
                        let rendered = await Task.detached(priority: .userInitiated) { () -> (CGImage?, CGImage?) in
                            let foreground = try? DieCutStickerRenderer.renderCroppedSubject(
                                from: subjectCG,
                                bounds: subjectBounds,
                                targetSize: stickerSize,
                                pixelScale: 2,
                                appearance: .foodDieCut
                            )
                            let trimmedForeground = foreground.map { StickerImageGeometry.trimmingVerticalTransparency($0) }
                            let original = originalCG.flatMap {
                                try? DieCutStickerRenderer.renderRectangularPhoto(
                                    $0,
                                    size: targetSize,
                                    pixelScale: 2,
                                    appearance: .foodDieCut
                                )
                            }
                            return (trimmedForeground, original)
                        }.value
                        guard !Task.isCancelled else { return }
                        if let fg = rendered.0 {
                            subjectSticker = UIImage(cgImage: fg, scale: 2, orientation: .up)
                        }
                        if let orig = rendered.1 {
                            originalSticker = UIImage(cgImage: orig, scale: 2, orientation: .up)
                        }
                        stickersReady = subjectSticker != nil && originalSticker != nil
                    }
                    // 固定内部画布，让主体和描边使用同一个缩放与位移动画。
                    .compositingGroup()
                    .scaleEffect(reviewing ? 1 : sourceSize.width / (layout.canvas.width * targetScale))
                    .position(reviewing ? targetCenter : sourceCenter)
                    .frame(width: size.width, height: size.height)
                    .animation(QiShiMotion.photoSubjectRise(reduceMotion: reduceMotion), value: reviewing)
                    .accessibilityIdentifier("photo-capture-sticker-preview")
                    .accessibilityLabel(Text("photoCapture.reviewSingleSubject"))
            } else {
                Image(uiImage: subjectImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: photoFrame.width, height: photoFrame.height)
                    .position(x: photoFrame.midX, y: photoFrame.midY)
                    .frame(width: size.width, height: size.height)
                    .accessibilityIdentifier("photo-capture-sticker-preview")
                    .accessibilityLabel(Text("photoCapture.reviewSingleSubject"))
            }
        } else {
            let frame = photoFrame(imageSize: image.size, in: size)
            RecognitionPhotoView(image: image, size: frame.size,
                                 isProcessing: viewModel.reviewPhase == .extracting)
                .position(x: frame.midX, y: frame.midY)
                .frame(width: size.width, height: size.height)
                .mask(alignment: .top) {
                    Rectangle().frame(height: displayHeight(in: size))
                }
                .accessibilityIdentifier("photo-capture-preview")
        }
        if viewModel.reviewPhase == .dissolving {
            BackgroundDissolveView(result: result, visionSubjectImage: viewModel.visionSubjectImage,
                                   cornerRadius: 0, fillsViewport: viewModel.previewFillsViewport,
                                   cropPreviewRect: displayRect(imageSize: image.size, in: size), reduceMotion: reduceMotion) {
                viewModel.dissolveCompleted(id: result.id)
            }
            .frame(width: size.width, height: size.height)
            .mask(alignment: .top) {
                Rectangle().frame(height: displayHeight(in: size))
            }
            .id(result.id)
            .accessibilityHidden(true)
        }
    }

    private func photoFrame(imageSize: CGSize, in size: CGSize) -> CGRect {
        if let rect = displayRect(imageSize: imageSize, in: size) {
            return CGRect(x: rect.minX * size.width, y: rect.minY * size.height,
                          width: rect.width * size.width, height: rect.height * size.height)
        }
        return viewModel.previewFillsViewport
            ? PhotoCaptureImageLayout.aspectFillRect(imageSize: imageSize, in: size)
            : PhotoCaptureImageLayout.aspectFitRect(imageSize: imageSize, in: size)
    }

    private var usesCameraPreviewArea: Bool {
        viewModel.previewFillsViewport && viewModel.cropRect == nil
    }

    private func displayHeight(in size: CGSize) -> CGFloat {
        usesCameraPreviewArea ? PhotoCaptureFraming.previewHeight(in: size) : size.height
    }

    private func displayRect(imageSize: CGSize, in size: CGSize) -> CGRect? {
        guard usesCameraPreviewArea, size.width > 0, size.height > 0 else {
            return viewModel.cropPreviewRect
        }
        let previewSize = CGSize(width: size.width, height: displayHeight(in: size))
        let frame = PhotoCaptureImageLayout.aspectFillRect(imageSize: imageSize, in: previewSize)
        return CGRect(x: frame.minX / size.width, y: frame.minY / size.height,
                      width: frame.width / size.width, height: frame.height / size.height)
    }
}

private struct CaptureImageTransition: ViewModifier {
    let id: UUID
    let namespace: Namespace.ID?
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if let namespace, enabled {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct StickerFlipFace: @MainActor AnimatableModifier {
    var angle: Double
    let isBack: Bool
    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(isBack ? (angle >= 90 ? 1 : 0) : (angle < 90 ? 1 : 0))
            .rotation3DEffect(.degrees(angle + (isBack ? 180 : 0)), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
    }
}

private struct MealAnalysisResultCanvas: View {
    let image: UIImage
    let bounds: CGRect
    let analysis: MealAnalysisDisplay
    let selectedSticker: UIImage?
    let onRetry: () -> Void
    @State private var capturedAt = Date()
    @State private var visibleStage = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var resultTransition: AnyTransition {
        reduceMotion ? .opacity : .offset(y: QiShiSpacing.large).combined(with: .opacity)
    }

    private var foods: [ObjectRecognition.Food] {
        guard analysis.recognition?.edible != false else { return [] }
        return analysis.recognition?.foods ?? []
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: QiShiSpacing.large) {
                    HStack {
                        Spacer()
                        Text(capturedAt, format: .dateTime.hour().minute())
                            .qiShiTypography(.caption)
                    }
                    Group {
                        if let selectedSticker {
                            Image(uiImage: selectedSticker).resizable().scaledToFit()
                        } else {
                            StickerSubjectPreview(image: image, bounds: bounds)
                        }
                    }
                        .frame(maxWidth: .infinity)
                        .frame(height: min(geometry.size.height * 0.38, 340))
                        .accessibilityIdentifier("meal-analysis-sticker-preview")
                        .accessibilityLabel(Text("photoCapture.reviewSingleSubject"))
                    if analysis.isAnalyzing {
                        MealAnalysisProgressView(analysis: analysis)
                            .qiShiTypography(.caption)
                            .frame(maxWidth: .infinity)
                    }
                    if visibleStage >= 1, let recognition = analysis.recognition {
                        HStack(alignment: .top) {
                            Text(verbatim: recognition.name)
                                .qiShiTypography(.title)
                                .accessibilityIdentifier("meal-analysis-name")
                            Spacer(minLength: QiShiSpacing.small)
                            if analysis.recognition != nil, !foods.isEmpty {
                                VStack(alignment: .trailing) {
                                    Text("mealDetail.energy").qiShiTypography(.caption)
                                    Text("\(foods.reduce(0) { $0 + $1.nutrition.energyKcal }.formatted(.number.precision(.fractionLength(0...2)))) kcal")
                                        .qiShiTypography(.title)
                                }
                            }
                        }
                        .transition(resultTransition)
                    }
                    if visibleStage >= 3, let summary = analysis.recognition?.summary, !summary.isEmpty {
                        Text(verbatim: summary)
                            .qiShiTypography(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(QiShiSpacing.regular)
                            .accessibilityIdentifier("meal-analysis-summary")
                            .transition(resultTransition)
                    }
                    if visibleStage >= 4, !foods.isEmpty {
                        VStack(alignment: .leading, spacing: QiShiSpacing.large) {
                            Text("mealDetail.nutrition").qiShiTypography(.title)
                            HStack(alignment: .top) {
                                nutrient("mealDetail.protein", foods.reduce(0) { $0 + $1.nutrition.proteinG })
                                nutrient("mealDetail.fat", foods.reduce(0) { $0 + $1.nutrition.fatG })
                                nutrient("mealDetail.carbs", foods.reduce(0) { $0 + $1.nutrition.carbsG })
                                nutrient("mealDetail.fiber", foods.reduce(0) { $0 + $1.nutrition.fiberG })
                            }
                        }
                        .transition(resultTransition)
                    }
                    if visibleStage >= 5, !foods.isEmpty {
                        VStack(alignment: .leading, spacing: QiShiSpacing.large) {
                            HStack {
                                Text("mealDetail.foods").qiShiTypography(.title)
                                Text("\(foods.count)").qiShiTypography(.caption)
                            }
                            ForEach(Array(foods.enumerated()), id: \.offset) { index, food in
                                MealFoodRow(name: food.name, quantity: food.quantity, category: food.category, emoji: food.emoji,
                                    ingredients: food.ingredients.map { .init(name: $0.name, category: $0.category, emoji: $0.emoji, role: $0.role) },
                                    identifier: "meal-analysis-food-\(index)", titleStyle: .body)
                            }
                        }
                        .transition(resultTransition)
                    }
                    if analysis.failed {
                        Text("mealArchive.analysisFailed").qiShiTypography(.caption)
                        Button("mealDetail.retry", action: onRetry)
                            .accessibilityIdentifier("meal-analysis-retry")
                    }
                }
                .foregroundStyle(QiShiColor.textPrimary)
                .padding(.horizontal, QiShiSpacing.large)
                .padding(.top, max(geometry.safeAreaInsets.top, 54) + QiShiSpacing.large)
                // 底部保留空间，避免返回按钮遮住食物清单。
                .padding(.bottom, 140)
            }
            .scrollIndicators(.hidden)
        }
        .task(id: analysis.recognition != nil) {
            guard let recognition = analysis.recognition else { visibleStage = 0; return }
            let stages = [1]
                + ((recognition.summary?.isEmpty == false) ? [3] : [])
                + (foods.isEmpty ? [] : [4, 5])
            for (index, stage) in stages.enumerated() {
                if index > 0 {
                    do { try await Task.sleep(for: .milliseconds(650)) }
                    catch { return }
                }
                guard !Task.isCancelled else { return }
                withAnimation(QiShiMotion.emphasis(reduceMotion: reduceMotion)) {
                    visibleStage = stage
                }
            }
        }
    }

    private func nutrient(_ title: LocalizedStringKey, _ grams: Double) -> some View {
        VStack {
            Text("\(grams.formatted(.number.precision(.fractionLength(0...2)))) g").qiShiTypography(.body)
            Text(title).qiShiTypography(.caption)
        }
        .frame(maxWidth: .infinity)
    }
}

/// 扫光仅在识别期间驱动；后台和减少动态效果时不持续刷新 GPU。
private struct RecognitionPhotoView: View {
    let image: UIImage
    let size: CGSize
    let isProcessing: Bool
    @State private var started = Date()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isProcessing || reduceMotion || scenePhase != .active)) { context in
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: size.width, height: size.height)
                .colorEffect(ShaderLibrary.recognitionGlare(
                    .float2(size),
                    .float(context.date.timeIntervalSince(started)),
                    .float(QiShiMotion.photoRecognitionSweepDuration),
                    .float(QiShiMotion.photoRecognitionInterval),
                    .float(0)
                ), isEnabled: isProcessing && !reduceMotion)
        }
        .accessibilityLabel(Text(isProcessing ? "photoCapture.extracting" : "photoCapture.extractionFailed"))
        .accessibilityValue(Text(isProcessing ? "photoCapture.extracting" : "photoCapture.extractionFailed"))
    }
}


/// 临时截图开关；仅 Debug 叠加诊断线框，Release 强制关闭，不参与提取、计时和保存。
enum PhotoCoordinateDebug {
#if DEBUG
    static let isEnabled = true
#else
    static let isEnabled = false
#endif
}

struct PhotoCoordinateWireframe: View {
    let diagnostics: FoodSubjectCoordinateDiagnostics
    let imageSize: CGSize
    let fillsViewport: Bool
    var cropPreviewRect: CGRect? = nil

    var body: some View {
        GeometryReader { geometry in
            let imageRect = cropPreviewRect.map { rect in
                CGRect(x: rect.minX * geometry.size.width, y: rect.minY * geometry.size.height,
                       width: rect.width * geometry.size.width, height: rect.height * geometry.size.height)
            } ?? (fillsViewport
                ? PhotoCaptureImageLayout.aspectFillRect(imageSize: imageSize, in: geometry.size)
                : PhotoCaptureImageLayout.aspectFitRect(imageSize: imageSize, in: geometry.size))
            let points = PhotoCaptureImageLayout.displayPoints(
                diagnostics.llmPoints, canvasSize: diagnostics.llmCanvasSize, imageRect: imageRect
            )
            Path { path in
                guard let first = points.first, points.count == 4 else { return }
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                path.closeSubpath()
            }
            .stroke(QiShiColor.coordinateValidationLLM, lineWidth: QiShiBorder.emphasized)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
