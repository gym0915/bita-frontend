/**
 * [INPUT]: 依赖 SwiftUI、AppIconView 和 AppIconSize。
 * [OUTPUT]: 提供 AppSettingsRow 和 AppSettingsRowKind。
 * [POS]: 设置行根据类型展示图标与操作。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum AppSettingsRowKind: Equatable {
    case navigation
    case toggle
}

struct AppSettingsRow: View {
    let icon: AppIcon
    let title: LocalizedStringKey
    let value: LocalizedStringKey?

    private let accessory: Accessory

    init(
        icon: AppIcon,
        title: LocalizedStringKey,
        value: LocalizedStringKey? = nil,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.title = title
        self.value = value
        accessory = .navigation(action)
    }

    init(
        icon: AppIcon,
        title: LocalizedStringKey,
        isOn: Binding<Bool>
    ) {
        self.icon = icon
        self.title = title
        value = nil
        accessory = .toggle(isOn)
    }

    var kind: AppSettingsRowKind {
        switch accessory {
        case .navigation: .navigation
        case .toggle: .toggle
        }
    }

    @ViewBuilder
    var body: some View {
        switch accessory {
        case let .navigation(action):
            Button(action: action) {
                rowLabel(showsDisclosure: true)
            }
            .buttonStyle(.plain)
        case let .toggle(isOn):
            Toggle(isOn: isOn) {
                rowLabel(showsDisclosure: false)
            }
            .tint(AppColor.brandPrimary)
        }
    }

    private func rowLabel(showsDisclosure: Bool) -> some View {
        HStack(spacing: AppSpacing.small) {
            AppIconView(icon: icon, size: AppIconSize.regular, isDecorative: true)
                .frame(width: 32, height: 32)

            Text(title)
                .appTypography(.controlLabel)
                .foregroundStyle(AppColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let value {
                Text(value)
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
                    .lineLimit(1)
            }

            if showsDisclosure {
                AppIconView(icon: .disclosure, size: AppIconSize.small, isDecorative: true, tint: AppColor.iconSecondary)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private enum Accessory {
        case navigation(() -> Void)
        case toggle(Binding<Bool>)
    }
}

#if DEBUG
private struct AppSettingsRowPreview: View {
    @State private var isEnabled = true

    var body: some View {
        VStack(spacing: 0) {
            AppSettingsRow(
                icon: .settings,
                title: "gallery.components.settings.account",
                value: "gallery.components.settings.connected",
                action: {}
            )
            Divider()
            AppSettingsRow(
                icon: .capture,
                title: "gallery.components.settings.haptics",
                isOn: $isEnabled
            )
        }
        .padding(.horizontal)
        .background(AppColor.surfaceCanvas)
    }
}

#Preview("AppSettingsRow · Behaviors") {
    AppSettingsRowPreview()
}
#endif
