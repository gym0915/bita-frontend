/**
 * [INPUT]: depends on CoreMotion, SwiftUI, ShaderLibrary.walnutLacquerShutter, QiShiShadow, and qiShiCircularNavigationSurface
 * [OUTPUT]: provides QiShiShellCaptureFace roasted walnut lacquer shutter seal
 * [POS]: tactile shutter button face within Core/DesignSystem/Components; consumed by PhotoCaptureView and DesignSystemGalleryView
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreMotion
import SwiftUI

/// 焙茶胡桃「漆器印章」快门面：品牌棕大漆底色 + 各向异性丝绒柔光 + 陀螺仪掠光 + 快门收束微光。
struct QiShiShellCaptureFace: View {
    let diameter: CGFloat
    var captureTrigger: Int = 0
    var isPressed: Bool = false
    var isActive: Bool = true
    var isInteractive: Bool = true

    @State private var motion = LacquerMotionTracker()
    @State private var startDate = Date()
    @State private var capturePulseStartDate: Date?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Style {
        // 内嵌深焙茶漆章与透明玻璃外座之间保留清透呼吸环缝。
        static let innerDiameterRatio: CGFloat = 0.82
        static let frameInterval: TimeInterval = 1.0 / 30.0
        static let capturePulseDuration: TimeInterval = 0.72
    }

    private var isLiveAnimating: Bool {
        isActive && !reduceMotion && scenePhase == .active
    }

    var body: some View {
        let innerDiameter = diameter * Style.innerDiameterRatio
        let innerSize = CGSize(width: innerDiameter, height: innerDiameter)

        TimelineView(.animation(minimumInterval: Style.frameInterval, paused: !isLiveAnimating)) { context in
            let elapsed = isLiveAnimating ? context.date.timeIntervalSince(startDate) : 0
            let captureAge = activeCaptureAge(at: context.date)

            Color.white
                .frame(width: innerDiameter, height: innerDiameter)
                .modifier(WalnutLacquerShaderModifier(
                    size: innerSize,
                    time: elapsed,
                    tilt: motion.tilt,
                    captureAge: captureAge,
                    pressAmount: isPressed ? 1 : 0,
                    reduceMotion: reduceMotion
                ))
                .animation(
                    reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78),
                    value: isPressed
                )
        }
        .frame(width: diameter, height: diameter)
        .background {
            Color.clear
                .qiShiCircularNavigationSurface(interactive: isInteractive)
        }
        .qiShiShadow(.imageContact)
        .contentShape(Circle())
        .accessibilityHidden(true)
        .onChange(of: captureTrigger) { _, _ in
            guard !reduceMotion else { return }
            capturePulseStartDate = Date()
        }
        .onAppear {
            motion.setActive(isLiveAnimating)
        }
        .onChange(of: isLiveAnimating) { _, active in
            motion.setActive(active)
        }
        .onDisappear {
            motion.setActive(false)
        }
    }

    private func activeCaptureAge(at date: Date) -> Double {
        guard !reduceMotion, let capturePulseStartDate else { return -1 }
        let age = date.timeIntervalSince(capturePulseStartDate)
        return age >= 0 && age < Style.capturePulseDuration ? age : -1
    }
}

/// 通过 AnimatableModifier 平滑插值按压沉降量，使漆面曲率与光影过渡自然无阶跃。
private struct WalnutLacquerShaderModifier: @MainActor AnimatableModifier {
    let size: CGSize
    let time: Double
    let tilt: CGPoint
    let captureAge: Double
    var pressAmount: Double
    let reduceMotion: Bool

    var animatableData: Double {
        get { pressAmount }
        set { pressAmount = newValue }
    }

    func body(content: Content) -> some View {
        content.colorEffect(
            ShaderLibrary.walnutLacquerShutter(
                .float2(size),
                .float(time),
                .float2(tilt),
                .float(captureAge),
                .float(pressAmount),
                .float(reduceMotion ? 1 : 0)
            )
        )
    }
}

/// 轻量陀螺仪姿态跟踪器：自适应当前握持基准角并做低通滤波，离屏或后台立即停采零耗电。
@MainActor
@Observable
private final class LacquerMotionTracker {
    private(set) var tilt: CGPoint = .zero

    @ObservationIgnored private nonisolated(unsafe) let manager = CMMotionManager()
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var baselineRoll: Double?
    @ObservationIgnored private var baselinePitch: Double?

    func setActive(_ active: Bool) {
        if active { start() } else { stop() }
    }

    private func start() {
        guard !isRunning, manager.isDeviceMotionAvailable else { return }
        isRunning = true
        baselineRoll = nil
        baselinePitch = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let attitude = motion?.attitude else { return }
            let roll = attitude.roll
            let pitch = attitude.pitch
            Task { @MainActor [weak self] in
                self?.ingest(roll: roll, pitch: pitch)
            }
        }
    }

    private func stop() {
        guard isRunning else { return }
        isRunning = false
        manager.stopDeviceMotionUpdates()
        baselineRoll = nil
        baselinePitch = nil
        tilt = .zero
    }

    private func ingest(roll: Double, pitch: Double) {
        guard let baseRoll = baselineRoll, let basePitch = baselinePitch else {
            baselineRoll = roll
            baselinePitch = pitch
            return
        }
        // 缓慢跟踪长期握持姿势变化，无论平拍还是俯拍，斜向柔光带都自然居中滑过漆面。
        let deltaRoll = roll - baseRoll
        let deltaPitch = pitch - basePitch
        baselineRoll = baseRoll + deltaRoll * 0.025
        baselinePitch = basePitch + deltaPitch * 0.025

        let targetX = CGFloat(tanh(deltaRoll * 2.4))
        let targetY = CGFloat(tanh(deltaPitch * 2.4))
        let smoothing: CGFloat = 0.16
        tilt = CGPoint(
            x: tilt.x + (targetX - tilt.x) * smoothing,
            y: tilt.y + (targetY - tilt.y) * smoothing
        )
    }

    deinit {
        manager.stopDeviceMotionUpdates()
    }
}

#if DEBUG
#Preview("QiShiShellCaptureFace · Walnut Lacquer") {
    @Previewable @State var trigger = 0

    ZStack {
        QiShiColor.surfaceCanvas.ignoresSafeArea()
        QiShiShellCaptureFace(diameter: 88, captureTrigger: trigger)
            .onTapGesture { trigger += 1 }
    }
}
#endif
