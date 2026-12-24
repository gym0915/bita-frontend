/**
 * [INPUT]: 读取悬浮状态、触点方向、系统减弱动态效果设置和设计令牌。
 * [OUTPUT]: 提供 stickerPeelEffect 与悬浮中心偏移量。
 * [POS]: 设计系统贴纸动效。调用方持有手势和摆放坐标。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

extension View {
    func stickerPeelEffect(isLifted: Bool, direction: CGVector = CGVector(dx: 0, dy: -1)) -> some View {
        modifier(StickerPeelEffect(isLifted: isLifted, direction: direction))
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
    let direction: CGVector
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let duration = isLifted ? QiShiMotion.emphasisDuration : 0.38
        content
            .modifier(PeelSurface(progress: isLifted ? 1 : 0, direction: direction))
            .animation(reduceMotion ? nil : .linear(duration: duration), value: isLifted)
    }
}

private struct PeelSurface: @MainActor AnimatableModifier {
    var progress: CGFloat
    let direction: CGVector
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let height = progress * progress * (3 - 2 * progress)
        let shadow = height * height
        let length = hypot(direction.dx, direction.dy)
        let axis = length > 1 ? CGVector(dx: direction.dx / length, dy: direction.dy / length) : CGVector(dx: 0, dy: -1)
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
            .scaleEffect(1 + 0.06 * height)
            .offset(y: -StickerPeelEffect.liftOffset * height)
            .shadow(color: QiShiColor.shadowPrimary.opacity(0.08 + 0.08 * Double(height)),
                    radius: 4 + 11 * height, x: 0, y: 2 + 11 * shadow)
    }
}
