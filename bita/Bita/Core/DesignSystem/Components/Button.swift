/**
 * [INPUT]: 依赖 SwiftUI 和设计系统样式。
 * [OUTPUT]: 提供 按钮角色、尺寸及按钮视图。
 * [POS]: 定义共享按钮及交互样式。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum QiShiButtonRole: CaseIterable, Equatable {
    case primary, secondary, destructive

    var systemRole: ButtonRole? { self == .destructive ? .destructive : nil }

    var defaultBackground: QiShiButtonBackground {
        switch self {
        case .primary: .filled
        case .secondary: .paper
        case .destructive: .clear
        }
    }
}

enum QiShiButtonBackground {
    case glass, paper, filled, brand, clear
    case color(Color)
}

enum QiShiButtonSize: Equatable {
    case icon, iconLarge, label
}

struct QiShiButton<Label: View>: View {
    let role: QiShiButtonRole
    let background: QiShiButtonBackground
    let size: QiShiButtonSize
    let isLoading: Bool
    let fillsWidth: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    init(
        role: QiShiButtonRole = .primary,
        background: QiShiButtonBackground? = nil,
        size: QiShiButtonSize = .label,
        isLoading: Bool = false,
        fillsWidth: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) {
        self.role = role
        self.background = background ?? role.defaultBackground
        self.size = size
        self.isLoading = isLoading
        self.fillsWidth = fillsWidth
        self.action = action
        self.label = label()
    }

    var body: some View {
        Button(role: role.systemRole, action: action) {
            ZStack {
                label.opacity(isLoading ? 0 : 1)
                if isLoading { ProgressView().controlSize(.small) }
            }
            .frame(maxWidth: fillsWidth && size == .label ? .infinity : nil)
        }
        .buttonStyle(QiShiButtonStyle(role: role, background: background, size: size))
        .disabled(isLoading)
        .accessibilityValue(isLoading ? Text("common.loading") : Text(verbatim: ""))
    }
}

struct QiShiButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    let role: QiShiButtonRole
    let background: QiShiButtonBackground
    let size: QiShiButtonSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .qiShiTypography(.buttonLabel)
            .foregroundStyle(foregroundColor)
            .modifier(QiShiButtonLayout(size: size))
            .qiShiButtonSurface(background)
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        if role == .destructive { return QiShiColor.statusError }
        if case .filled = background { return QiShiColor.textInverse }
        if case .brand = background { return QiShiColor.textInverse }
        return QiShiColor.textPrimary
    }
}

private struct QiShiButtonLayout: ViewModifier {
    let size: QiShiButtonSize
    @ViewBuilder func body(content: Content) -> some View {
        switch size {
        case .icon: content.frame(width: 44, height: 44)
        case .iconLarge: content.frame(width: 56, height: 56)
        case .label: content.padding(.horizontal, QiShiSpacing.medium).frame(minHeight: 48)
        }
    }
}

extension View {
    @ViewBuilder
    func qiShiButtonSurface(_ background: QiShiButtonBackground) -> some View {
        switch background {
        case .glass:
            self.glassEffect(.regular.interactive(), in: Capsule()).contentShape(Capsule())
        case .paper:
            self.background(QiShiColor.surfaceCanvas.opacity(0.9), in: Capsule())
                .overlay { Capsule().stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline) }
                .contentShape(Capsule())
        case .filled:
            self.background(QiShiColor.textPrimary, in: Capsule()).contentShape(Capsule())
        case .brand:
            self.background(QiShiColor.brandPrimary, in: Capsule()).contentShape(Capsule())
        case .clear:
            self.contentShape(Capsule())
        case .color(let color):
            self.background(color, in: Capsule()).contentShape(Capsule())
        }
    }
}
