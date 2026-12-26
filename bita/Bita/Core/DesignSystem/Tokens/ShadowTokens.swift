/**
 * [INPUT]: depends on SwiftUI, QiShiColor.shadowPrimary, and QiShiSpacing
 * [OUTPUT]: exports QiShiShadow elevation roles, QiShiShadowParameters, QiShiReliefShadow soft-relief light/shadow parameters, and View shadow modifiers
 * [POS]: single source of truth for elevation and tactile shadows in Core/DesignSystem/Tokens; tuned for the pure-white #FFFFFF gallery canvas
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum QiShiShadow: CaseIterable {
    case imageSoft
    case imageContact
    case surfaceFloating
    case recipeListCard
    case navigationFloating
    case searchFloating

    func parameters(for colorScheme: ColorScheme) -> QiShiShadowParameters {
        switch (self, colorScheme) {
        case (.searchFloating, .light):
            QiShiShadowParameters(opacity: 0.07, radius: 14, x: 0, y: 6)
        case (.searchFloating, .dark):
            QiShiShadowParameters(opacity: 0.24, radius: 14, x: 0, y: 6)
        case (.imageSoft, .light):
            QiShiShadowParameters(opacity: 0.08, radius: 10, x: 0, y: 7)
        case (.imageSoft, .dark):
            QiShiShadowParameters(opacity: 0.24, radius: 12, x: 0, y: 12)
        case (.imageContact, .light):
            QiShiShadowParameters(opacity: 0.05, radius: 2.5, x: 0, y: 2)
        case (.imageContact, .dark):
            QiShiShadowParameters(opacity: 0.14, radius: 3, x: 0, y: 3)
        case (.recipeListCard, _):
            QiShiShadowParameters(opacity: colorScheme == .dark ? 0.18 : 0.045, radius: 6, x: 0, y: 2)
        case (.surfaceFloating, .light):
            QiShiShadowParameters(opacity: 0.045, radius: 10, x: 0, y: 4)
        case (.surfaceFloating, .dark):
            QiShiShadowParameters(opacity: 0.18, radius: 10, x: 0, y: 4)
        case (.navigationFloating, .light):
            QiShiShadowParameters(opacity: 0.08, radius: 18, x: 0, y: 6)
        case (.navigationFloating, .dark):
            QiShiShadowParameters(opacity: 0.24, radius: 18, x: 0, y: 6)
        @unknown default:
            parameters(for: .light)
        }
    }
}

struct QiShiShadowParameters: Equatable {
    let opacity: Double
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat
}

/// 软雕塑控件（筛选胶囊等）在纯白画布上的轻量化凹凸光影参数，与 `QiShiColor.relief*` 配套使用。
enum QiShiReliefShadow {
    static let restingFaceGradientMix: Double = 0.03
    static let restingInnerHighlight = QiShiShadowParameters(opacity: 0.95, radius: 0, x: 0, y: 1.5)
    static let restingInnerShade = QiShiShadowParameters(opacity: 0.035, radius: 0, x: 0, y: -1.5)
    static let restingOuterEdge = QiShiShadowParameters(opacity: 0.04, radius: 0.5, x: 0, y: 0.5)
    static let restingOuterDrop = QiShiShadowParameters(opacity: 0.07, radius: 3, x: 0, y: 2)
    static let pressedInnerDeep = QiShiShadowParameters(opacity: 0.12, radius: 2.5, x: 0, y: 2.5)
    static let pressedInnerSoft = QiShiShadowParameters(opacity: 0.07, radius: 1, x: 0, y: 1)
    static let pressedOuterHighlight = QiShiShadowParameters(opacity: 0.95, radius: 0, x: 0, y: 1)
}

extension View {
    func qiShiShadow(_ role: QiShiShadow) -> some View {
        modifier(QiShiShadowModifier(role: role))
    }

    func qiShiHomeCardGroundShadow() -> some View {
        modifier(QiShiHomeCardGroundShadowModifier())
    }
}

private struct QiShiHomeCardGroundShadowModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                // 投影与菜品分离，落在图片下方预留的空间内，纯白底保持清透顶光感。
                Ellipse()
                    .fill(QiShiColor.shadowPrimary.opacity(colorScheme == .dark ? 0.26 : 0.13))
                    .frame(width: geometry.size.width * 0.46, height: geometry.size.width * 0.07)
                    .blur(radius: geometry.size.width * 0.045)
                    .position(x: geometry.size.width / 2, y: geometry.size.height + QiShiSpacing.xSmall)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct QiShiShadowModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let role: QiShiShadow

    @ViewBuilder
    func body(content: Content) -> some View {
        let parameters = role.parameters(for: colorScheme)
        let shadowed = content.shadow(
            color: QiShiColor.shadowPrimary.opacity(parameters.opacity),
            radius: parameters.radius,
            x: parameters.x,
            y: parameters.y
        )
        if role == .searchFloating {
            // 宽幅轻影负责空气浮起，极轻近边影锚定胶囊轮廓。
            shadowed.shadow(
                color: QiShiColor.shadowPrimary.opacity(colorScheme == .dark ? 0.10 : 0.03),
                radius: 2,
                x: 0,
                y: 1
            )
        } else if role == .imageSoft {
            let contact = QiShiShadow.imageContact.parameters(for: colorScheme)
            shadowed.shadow(
                color: QiShiColor.shadowPrimary.opacity(contact.opacity),
                radius: contact.radius,
                x: contact.x,
                y: contact.y
            )
        } else {
            shadowed
        }
    }
}
