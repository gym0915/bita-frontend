/**
 * [INPUT]: 依赖 SwiftUI、AppIconView 和 AppIconSize。
 * [OUTPUT]: 提供 AppIconButton 和 AppIconButtonRole。
 * [POS]: 图标按钮按角色显示样式。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum AppIconButtonRole: Equatable {
    case plain, surface, navigation
}

struct AppIconButton: View {
    let icon: AppIcon
    let role: AppIconButtonRole
    let backgroundColor: Color?
    let iconTint: Color
    let action: () -> Void

    init(icon: AppIcon, role: AppIconButtonRole = .plain, backgroundColor: Color? = nil,
         iconTint: Color = AppColor.iconPrimary, action: @escaping () -> Void) {
        self.icon = icon
        self.role = role
        self.backgroundColor = backgroundColor
        self.iconTint = iconTint
        self.action = action
    }

    private var background: AppButtonBackground {
        if let backgroundColor { return .color(backgroundColor) }
        return switch role {
        case .plain: .clear
        case .surface: .paper
        case .navigation: .glass
        }
    }

    var body: some View {
        AppButton(background: background, size: .icon, fillsWidth: false, action: action) {
            AppIconView(icon: icon, size: AppIconSize.regular, isDecorative: true, tint: iconTint)
        }
        .accessibilityLabel(icon.accessibilityLabel)
    }
}

extension View {
    @ViewBuilder
    func appCircularNavigationSurface(interactive: Bool = false) -> some View {
        appGlassSurface(in: Circle(), interactive: interactive, showsFallbackBorder: true)
    }
}
