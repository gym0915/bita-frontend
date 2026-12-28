/**
 * [INPUT]: 依赖拍照视图模型、相机服务、主体提取器与设计系统控件。
 * [OUTPUT]: 提供 PhotoReviewLayout、PhotoReviewActions、拍照几何、按钮样式、失败文案与模型装配。
 * [POS]: 供拍照视图和审核画布复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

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
        let length = AppSpacing.xLarge
        let radius = AppRadius.card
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
    static let controlSize: CGFloat = 88
    let isLiveShutter: Bool
    let isLiveActive: Bool
    let captureTrigger: Int

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = isEnabled && configuration.isPressed
        Group {
            if isLiveShutter {
                AppShellCaptureFace(
                    diameter: 88,
                    captureTrigger: captureTrigger,
                    isPressed: isPressed,
                    isActive: isLiveActive,
                    isInteractive: isEnabled
                )
            } else {
                // 非快门态（确认/加载/语音）使用纯原生品牌色液态玻璃圆钮，直径 72pt 与快门内章严格同宽。
                configuration.label
                    .frame(width: 72, height: 72)
                    .contentShape(Circle())
                    .appGlassSurface(
                        in: Circle(),
                        tint: AppColor.brandPrimary,
                        interactive: isEnabled
                    )
                    .appShadow(.surfaceFloating)
                    .frame(width: Self.controlSize, height: Self.controlSize)
            }
        }
        .scaleEffect(reduceMotion ? 1 : (isPressed ? 0.86 : 1))
        .animation(
            reduceMotion ? nil : (isPressed ? .easeOut(duration: 0.08) : .spring(response: 0.26, dampingFraction: 0.62)),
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
            .appCircularNavigationSurface(interactive: isEnabled)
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
        let samplePath = fixture ? ProcessInfo.processInfo.environment["TEST_PHOTO_SAMPLE"] : nil
        let sampleDirectory = fixture ? ProcessInfo.processInfo.environment["TEST_PHOTO_SUBJECT_DIRECTORY"] : nil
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

struct PhotoReviewActions {
    enum Source { case capture, draft }
    let source: Source
    let showsOriginal: Bool
    var confirmLabel: LocalizedStringKey = "photoCapture.confirm"
    var canToggle = true
    var canConfirm = true
    var isProcessing = false
    var isBusy = false
    var onToggle: (() -> Void)?
    let onBack: () -> Void
    let onConfirm: () -> Void
    let onCrop: () -> Void
    var onClose: (() -> Void)?
}

/// 控件留在安全区内。全屏相机通过全局坐标接收预览框。
struct PhotoReviewLayout<Canvas: View>: View {
    let actions: PhotoReviewActions?
    @ViewBuilder let canvas: (CGRect) -> Canvas
    @Environment(AppSession.self) private var session: AppSession?
    private let toggleSize: CGFloat = 56

    var body: some View {
        GeometryReader { geometry in
            let bounds = geometry.frame(in: .global)
            let top = toggleSize + AppSpacing.xSmall
            let bottom = CapturePrimaryButtonStyle.controlSize + AppSpacing.large
            let available = max(0, bounds.height - top - bottom)
            let size = FoodImageSize.large.dimensions(in: bounds.size)
            let scale = min(1, available / max(1, size.height))
            let frame = CGRect(x: bounds.midX - size.width * scale / 2,
                               y: bounds.minY + top + (available - size.height * scale) / 2,
                               width: size.width * scale, height: size.height * scale)
            ZStack {
                canvas(frame)
                if let actions {
                    VStack(spacing: 0) {
                        if let toggle = actions.onToggle {
                            AppCircularNavigationControl {
                                Button { perform(toggle) } label: {
                                    AppIconView(icon: .photo, size: 26, isDecorative: true, tint: AppColor.iconPrimary)
                                        .frame(width: toggleSize, height: toggleSize)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .disabled(!actions.canToggle)
                            .opacity(actions.canToggle ? 1 : 0.45)
                            .accessibilityLabel(Text("photoCapture.toggleOriginal"))
                            .accessibilityValue(Text(actions.showsOriginal ? "photoCapture.originalSelected" : "photoCapture.subjectSelected"))
                            .accessibilityIdentifier(actions.source == .draft ? "meal-draft-review-toggle-original" : "photo-capture-toggle-original")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.trailing, AppSpacing.large)
                            .padding(.top, AppSpacing.xSmall)
                        }
                        Spacer(minLength: 0)
                        buttons(actions)
                    }
                    .disabled(actions.isBusy)
                }
            }
            .frame(width: bounds.width, height: bounds.height)
        }
    }

    private func perform(_ action: () -> Void) {
        session?.emitFeedback(.impactLight)
        action()
    }

    private func buttons(_ actions: PhotoReviewActions) -> some View {
        let draft = actions.source == .draft
        let prefix = draft ? "meal-draft-review-" : "photo-capture-"
        return HStack {
            Button { perform(actions.onBack) } label: {
                sideIcon(actions.isProcessing ? .photo : .retake)
            }
            .buttonStyle(CameraControlButtonStyle())
            .disabled(actions.isProcessing)
            .accessibilityLabel(Text(draft ? "common.cancel" : actions.isProcessing ? "photoCapture.album" : "photoCapture.retake"))
            .accessibilityIdentifier(prefix + (draft ? "cancel" : actions.isProcessing ? "album-processing" : "retake"))
            Spacer(minLength: AppSpacing.regular)
            Button { perform(actions.onConfirm) } label: {
                if actions.isBusy || actions.isProcessing {
                    ProgressView().tint(AppColor.textInverse)
                } else {
                    AppIconView(icon: .checkFat, size: AppIconSize.large, isDecorative: true, tint: AppColor.textInverse)
                }
            }
            .buttonStyle(CapturePrimaryButtonStyle(isLiveShutter: false, isLiveActive: false, captureTrigger: 0))
            .disabled(!actions.canConfirm || actions.isProcessing)
            .accessibilityLabel(Text(actions.isProcessing ? "photoCapture.extracting" : actions.confirmLabel))
            .accessibilityIdentifier(prefix + (actions.isProcessing ? "processing" : "confirm"))
            Spacer(minLength: AppSpacing.regular)
            Button { perform(actions.onClose ?? actions.onCrop) } label: {
                sideIcon(actions.onClose == nil ? .crop : .close)
            }
            .buttonStyle(CameraControlButtonStyle())
            .accessibilityLabel(Text(actions.onClose == nil ? "photoCrop.title" : "icon.close.label"))
            .accessibilityIdentifier(prefix + (actions.onClose == nil ? "crop" : "close"))
            .opacity(actions.isProcessing ? 0 : 1)
            .disabled(actions.isProcessing)
            .accessibilityHidden(actions.isProcessing)
        }
        .padding(.horizontal, AppSpacing.xxLarge)
        .padding(.bottom, AppSpacing.large)
    }

    private func sideIcon(_ icon: AppIcon) -> some View {
        AppIconView(icon: icon, size: AppIconSize.medium, isDecorative: true, tint: AppColor.iconPrimary)
            .frame(width: 52, height: 52)
    }
}
