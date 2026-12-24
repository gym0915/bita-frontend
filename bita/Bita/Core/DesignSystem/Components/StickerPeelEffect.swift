/**
 * [INPUT]: 读取悬浮状态、摆放角度、触点方向、系统减弱动态效果设置和设计令牌。
 * [OUTPUT]: 提供 stickerPeelEffect 与悬浮中心偏移量。
 * [POS]: 设计系统贴纸动效。调用方持有手势和摆放坐标。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

extension View {
    func stickerPeelEffect(isLifted: Bool, rotation: Angle = .zero, direction: CGVector = CGVector(dx: 0, dy: -1)) -> some View {
        modifier(StickerPeelEffect(isLifted: isLifted, rotation: rotation, direction: direction))
    }
}

struct StickerPeelEffect: ViewModifier {
    static let liftOffset: CGFloat = 10

    private static let preparation = Task {
        let shader = ShaderLibrary.stickerPeel(.boundingRect, .float(0), .float2(0, -1))
        try? await shader.compile(as: .layerEffect)
    }

    static func prepare() async {
        await preparation.value
    }

    let isLifted: Bool
    let rotation: Angle
    let direction: CGVector
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let duration = isLifted ? QiShiMotion.emphasisDuration : 0.38
        content
            .modifier(PeelSurface(progress: isLifted ? 1 : 0, rotation: rotation, direction: direction))
            .animation(reduceMotion ? nil : .linear(duration: duration), value: isLifted)
    }
}

private struct PeelSurface: @MainActor AnimatableModifier {
    var progress: CGFloat
    let rotation: Angle
    let direction: CGVector
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let height = progress * progress * (3 - 2 * progress)
        let shadow = height * height
        // 先在贴纸自身坐标中形变，再旋转整张纸面。
        let local = CGPoint(x: direction.dx, y: direction.dy).applying(CGAffineTransform(rotationAngle: -rotation.radians))
        let length = hypot(local.x, local.y)
        let axis = length > 1 ? CGVector(dx: local.x / length, dy: local.y / length) : CGVector(dx: 0, dy: -1)
        let margin: CGFloat = 16
        content
            .padding(margin)
            .layerEffect(
                ShaderLibrary.stickerPeel(
                    .boundingRect, .float(Float(progress)), .float2(Float(axis.dx), Float(axis.dy))
                ),
                maxSampleOffset: CGSize(width: margin, height: margin),
                isEnabled: !reduceMotion && progress > 0 && progress < 1
            )
            .padding(-margin)
            .rotationEffect(rotation)
            .scaleEffect(1 + 0.06 * height)
            .offset(y: -StickerPeelEffect.liftOffset * height)
            .shadow(color: QiShiColor.shadowPrimary.opacity(0.08 + 0.08 * Double(height)),
                    radius: 4 + 11 * height, x: 0, y: 2 + 11 * shadow)
    }
}
