/**
 * [INPUT]: 依赖拍照视图模型、相机服务、主体提取器与设计系统控件。
 * [OUTPUT]: 提供拍照几何、按钮样式、失败文案与模型装配。
 * [POS]: 供拍照视图和审核画布复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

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

extension PhotoCaptureViewModel.ExtractionFailure {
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

struct ViewfinderCorners: Shape {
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

struct CapturePrimaryButtonStyle: ButtonStyle {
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

struct CameraControlButtonStyle: ButtonStyle {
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

/// StateObject 延迟创建模型，父视图刷新不会重建相机和提取器。
@MainActor
final class PhotoCaptureModelStorage: ObservableObject {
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
