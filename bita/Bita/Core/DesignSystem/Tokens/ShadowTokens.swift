/**
 * [INPUT]: depends on SwiftUI, AppColor.shadowPrimary, and AppSpacing
 * [OUTPUT]: exports AppShadow elevation roles, AppShadowParameters, AppReliefShadow soft-relief light/shadow parameters, and View shadow modifiers
 * [POS]: single source of truth for elevation and tactile shadows in Core/DesignSystem/Tokens; tuned for the pure-white #FFFFFF gallery canvas
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum AppShadow: CaseIterable {
    case imageSoft
    case imageContact
    case surfaceFloating
    case recipeListCard
    case navigationFloating
    case searchFloating

    func parameters(for colorScheme: ColorScheme) -> AppShadowParameters {
        switch (self, colorScheme) {
        case (.searchFloating, .light):
            AppShadowParameters(opacity: 0.07, radius: 14, x: 0, y: 6)
        case (.searchFloating, .dark):
            AppShadowParameters(opacity: 0.24, radius: 14, x: 0, y: 6)
        case (.imageSoft, .light):
            AppShadowParameters(opacity: 0.08, radius: 10, x: 0, y: 7)
        case (.imageSoft, .dark):
            AppShadowParameters(opacity: 0.24, radius: 12, x: 0, y: 12)
        case (.imageContact, .light):
            AppShadowParameters(opacity: 0.05, radius: 2.5, x: 0, y: 2)
        case (.imageContact, .dark):
            AppShadowParameters(opacity: 0.14, radius: 3, x: 0, y: 3)
        case (.recipeListCard, _):
            AppShadowParameters(opacity: colorScheme == .dark ? 0.18 : 0.045, radius: 6, x: 0, y: 2)
        case (.surfaceFloating, .light):
            AppShadowParameters(opacity: 0.045, radius: 10, x: 0, y: 4)
        case (.surfaceFloating, .dark):
            AppShadowParameters(opacity: 0.18, radius: 10, x: 0, y: 4)
        case (.navigationFloating, .light):
            AppShadowParameters(opacity: 0.08, radius: 18, x: 0, y: 6)
        case (.navigationFloating, .dark):
            AppShadowParameters(opacity: 0.24, radius: 18, x: 0, y: 6)
        @unknown default:
            parameters(for: .light)
        }
    }
}

struct AppShadowParameters: Equatable {
    let opacity: Double
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat
}

/// 软雕塑控件（筛选胶囊等）在纯白画布上的轻量化凹凸光影参数，与 `AppColor.relief*` 配套使用。
enum AppReliefShadow {
    static let restingFaceGradientMix: Double = 0.03
    static let restingInnerHighlight = AppShadowParameters(opacity: 0.95, radius: 0, x: 0, y: 1.5)
    static let restingInnerShade = AppShadowParameters(opacity: 0.035, radius: 0, x: 0, y: -1.5)
    static let restingOuterEdge = AppShadowParameters(opacity: 0.04, radius: 0.5, x: 0, y: 0.5)
    static let restingOuterDrop = AppShadowParameters(opacity: 0.07, radius: 3, x: 0, y: 2)
    static let pressedInnerDeep = AppShadowParameters(opacity: 0.12, radius: 2.5, x: 0, y: 2.5)
    static let pressedInnerSoft = AppShadowParameters(opacity: 0.07, radius: 1, x: 0, y: 1)
    static let pressedOuterHighlight = AppShadowParameters(opacity: 0.95, radius: 0, x: 0, y: 1)
}

extension View {
    func appShadow(_ role: AppShadow) -> some View {
        modifier(AppShadowModifier(role: role))
    }

    func appHomeCardGroundShadow() -> some View {
        modifier(AppHomeCardGroundShadowModifier())
    }
}

private struct AppHomeCardGroundShadowModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                // 投影与菜品分离，落在图片下方预留的空间内，纯白底保持清透顶光感。
                Ellipse()
                    .fill(AppColor.shadowPrimary.opacity(colorScheme == .dark ? 0.26 : 0.13))
                    .frame(width: geometry.size.width * 0.46, height: geometry.size.width * 0.07)
                    .blur(radius: geometry.size.width * 0.045)
                    .position(x: geometry.size.width / 2, y: geometry.size.height + AppSpacing.xSmall)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

private struct AppShadowModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let role: AppShadow

    @ViewBuilder
    func body(content: Content) -> some View {
        let parameters = role.parameters(for: colorScheme)
        let shadowed = content.shadow(
            color: AppColor.shadowPrimary.opacity(parameters.opacity),
            radius: parameters.radius,
            x: parameters.x,
            y: parameters.y
        )
        if role == .searchFloating {
            // 宽幅轻影负责空气浮起，极轻近边影锚定胶囊轮廓。
            shadowed.shadow(
                color: AppColor.shadowPrimary.opacity(colorScheme == .dark ? 0.10 : 0.03),
                radius: 2,
                x: 0,
                y: 1
            )
        } else if role == .imageSoft {
            let contact = AppShadow.imageContact.parameters(for: colorScheme)
            shadowed.shadow(
                color: AppColor.shadowPrimary.opacity(contact.opacity),
                radius: contact.radius,
                x: contact.x,
                y: contact.y
            )
        } else {
            shadowed
        }
    }
}
