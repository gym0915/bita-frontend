/**
 * [INPUT]: 依赖 SwiftUI、QiShiIconView 和 QiShiIconSize。
 * [OUTPUT]: 提供 QiShiToolbarIconButton 和 QiShiCountBadge。
 * [POS]: 工具栏按钮显示图标和计数标记。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct QiShiToolbarIconButton: View {
    let icon: QiShiIcon
    let accessibilityLabel: LocalizedStringKey
    let accessibilityIdentifier: String
    let badgeCount: Int
    let action: () -> Void

    init(
        icon: QiShiIcon,
        accessibilityLabel: LocalizedStringKey? = nil,
        accessibilityIdentifier: String,
        badgeCount: Int = 0,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.accessibilityLabel = accessibilityLabel ?? icon.accessibilityLabel
        self.accessibilityIdentifier = accessibilityIdentifier
        self.badgeCount = badgeCount
        self.action = action
    }

    var body: some View {
        QiShiButton(background: .glass, size: .icon, fillsWidth: false, action: action) {
            QiShiIconView(icon: icon, size: QiShiIconSize.regular, isDecorative: true)
                .overlay(alignment: .topTrailing) {
                    QiShiCountBadge(count: badgeCount)
                        .offset(x: 16, y: -16)
                }
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(badgeCount > 0 ? Text(badgeCount, format: .number) : Text(verbatim: ""))
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

extension View {
    func qiShiToolbarControlSurface() -> some View {
        frame(width: 44, height: 44)
            .qiShiButtonSurface(.glass)
    }
}


/// 导航入口的数量徽标，空集合不占用视觉空间。
struct QiShiCountBadge: View {
    let count: Int
    var isSelected = false
    var showsBorder = false

    private var backgroundColor: Color {
        isSelected ? QiShiColor.textInverse : QiShiColor.badgeBackground
    }

    private var foregroundColor: Color {
        isSelected ? QiShiColor.brandPrimary : QiShiColor.textInverse
    }

    var body: some View {
        if count > 0 {
            Text(count, format: .number)
                .contentTransition(.numericText())
                .qiShiTypography(.quantity)
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, QiShiSpacing.xxSmall)
                .frame(minWidth: showsBorder ? 24 : 22, minHeight: showsBorder ? 24 : 22)
                .background(backgroundColor, in: Capsule())
                .overlay {
                    if showsBorder {
                        Capsule().strokeBorder(foregroundColor, lineWidth: 2)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
