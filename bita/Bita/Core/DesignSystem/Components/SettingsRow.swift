/**
 * [INPUT]: 依赖 SwiftUI、QiShiIconView 和 QiShiIconSize。
 * [OUTPUT]: 提供 QiShiSettingsRow 和 QiShiSettingsRowKind。
 * [POS]: 设置行根据类型展示图标与操作。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

enum QiShiSettingsRowKind: Equatable {
    case navigation
    case toggle
}

struct QiShiSettingsRow: View {
    let icon: QiShiIcon
    let title: LocalizedStringKey
    let value: LocalizedStringKey?

    private let accessory: Accessory

    init(
        icon: QiShiIcon,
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
        icon: QiShiIcon,
        title: LocalizedStringKey,
        isOn: Binding<Bool>
    ) {
        self.icon = icon
        self.title = title
        value = nil
        accessory = .toggle(isOn)
    }

    var kind: QiShiSettingsRowKind {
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
            .tint(QiShiColor.brandPrimary)
        }
    }

    private func rowLabel(showsDisclosure: Bool) -> some View {
        HStack(spacing: QiShiSpacing.small) {
            QiShiIconView(icon: icon, size: QiShiIconSize.regular, isDecorative: true)
                .frame(width: 32, height: 32)

            Text(title)
                .qiShiTypography(.controlLabel)
                .foregroundStyle(QiShiColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let value {
                Text(value)
                    .qiShiTypography(.callout)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .lineLimit(1)
            }

            if showsDisclosure {
                QiShiIconView(icon: .disclosure, size: QiShiIconSize.small, isDecorative: true, tint: QiShiColor.iconSecondary)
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
private struct QiShiSettingsRowPreview: View {
    @State private var isEnabled = true

    var body: some View {
        VStack(spacing: 0) {
            QiShiSettingsRow(
                icon: .settings,
                title: "gallery.components.settings.account",
                value: "gallery.components.settings.connected",
                action: {}
            )
            Divider()
            QiShiSettingsRow(
                icon: .capture,
                title: "gallery.components.settings.haptics",
                isOn: $isEnabled
            )
        }
        .padding(.horizontal)
        .background(QiShiColor.surfaceCanvas)
    }
}

#Preview("QiShiSettingsRow · Behaviors") {
    QiShiSettingsRowPreview()
}
#endif
