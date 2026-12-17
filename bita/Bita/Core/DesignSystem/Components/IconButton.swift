/**
 * [INPUT]: 依赖 SwiftUI、QiShiIconView 和 QiShiIconSize。
 * [OUTPUT]: 提供 QiShiIconButton 和 QiShiIconButtonRole。
 * [POS]: 图标按钮按角色显示样式。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum QiShiIconButtonRole: Equatable {
    case plain, surface, navigation
}

struct QiShiIconButton: View {
    let icon: QiShiIcon
    let role: QiShiIconButtonRole
    let backgroundColor: Color?
    let iconTint: Color
    let action: () -> Void

    init(icon: QiShiIcon, role: QiShiIconButtonRole = .plain, backgroundColor: Color? = nil,
         iconTint: Color = QiShiColor.iconPrimary, action: @escaping () -> Void) {
        self.icon = icon
        self.role = role
        self.backgroundColor = backgroundColor
        self.iconTint = iconTint
        self.action = action
    }

    private var background: QiShiButtonBackground {
        if let backgroundColor { return .color(backgroundColor) }
        return switch role {
        case .plain: .clear
        case .surface: .paper
        case .navigation: .glass
        }
    }

    var body: some View {
        QiShiButton(background: background, size: .icon, fillsWidth: false, action: action) {
            QiShiIconView(icon: icon, size: QiShiIconSize.regular, isDecorative: true, tint: iconTint)
        }
        .accessibilityLabel(icon.accessibilityLabel)
    }
}

extension View {
    @ViewBuilder
    func qiShiCircularNavigationSurface(interactive: Bool = false) -> some View {
        qiShiGlassSurface(in: Circle(), interactive: interactive, showsFallbackBorder: true)
    }
}
