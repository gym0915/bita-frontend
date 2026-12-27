/**
 * [INPUT]: 依赖 SwiftUI 和设计系统样式。
 * [OUTPUT]: 提供 按钮角色、尺寸及按钮视图。
 * [POS]: 定义共享按钮及交互样式。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum AppButtonRole: CaseIterable, Equatable {
    case primary, secondary, destructive

    var systemRole: ButtonRole? { self == .destructive ? .destructive : nil }

    var defaultBackground: AppButtonBackground {
        switch self {
        case .primary: .filled
        case .secondary: .paper
        case .destructive: .clear
        }
    }
}

enum AppButtonBackground {
    case glass, paper, filled, brand, clear
    case color(Color)
}

enum AppButtonSize: Equatable {
    case icon, iconLarge, label
}

struct AppButton<Label: View>: View {
    let role: AppButtonRole
    let background: AppButtonBackground
    let size: AppButtonSize
    let isLoading: Bool
    let fillsWidth: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    init(
        role: AppButtonRole = .primary,
        background: AppButtonBackground? = nil,
        size: AppButtonSize = .label,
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
        .buttonStyle(AppButtonStyle(role: role, background: background, size: size))
        .disabled(isLoading)
        .accessibilityValue(isLoading ? Text("common.loading") : Text(verbatim: ""))
    }
}

struct AppButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    let role: AppButtonRole
    let background: AppButtonBackground
    let size: AppButtonSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .appTypography(.buttonLabel)
            .foregroundStyle(foregroundColor)
            .modifier(AppButtonLayout(size: size))
            .appButtonSurface(background)
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.38)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(AppMotion.feedback(reduceMotion: reduceMotion), value: configuration.isPressed)
    }

    private var foregroundColor: Color {
        if role == .destructive { return AppColor.statusError }
        if case .filled = background { return AppColor.textInverse }
        if case .brand = background { return AppColor.textInverse }
        return AppColor.textPrimary
    }
}

private struct AppButtonLayout: ViewModifier {
    let size: AppButtonSize
    @ViewBuilder func body(content: Content) -> some View {
        switch size {
        case .icon: content.frame(width: 44, height: 44)
        case .iconLarge: content.frame(width: 56, height: 56)
        case .label: content.padding(.horizontal, AppSpacing.medium).frame(minHeight: 48)
        }
    }
}

extension View {
    @ViewBuilder
    func appButtonSurface(_ background: AppButtonBackground) -> some View {
        switch background {
        case .glass:
            self.glassEffect(.regular.interactive(), in: Capsule()).contentShape(Capsule())
        case .paper:
            self.background(AppColor.surfaceCanvas.opacity(0.9), in: Capsule())
                .overlay { Capsule().stroke(AppColor.borderSubtle, lineWidth: AppBorder.hairline) }
                .contentShape(Capsule())
        case .filled:
            self.background(AppColor.textPrimary, in: Capsule()).contentShape(Capsule())
        case .brand:
            self.background(AppColor.brandPrimary, in: Capsule()).contentShape(Capsule())
        case .clear:
            self.contentShape(Capsule())
        case .color(let color):
            self.background(color, in: Capsule()).contentShape(Capsule())
        }
    }
}
