/**
 * [INPUT]: depends on SwiftUI, QiShiColor, QiShiSpacing, QiShiRadius, QiShiBorder, QiShiButton, QiShiIconView, and QiShiPaperTextureBackground
 * [OUTPUT]: exports QiShiConfirmSheet reusable warm-paper confirmation bottom sheet component
 * [POS]: unified confirmation and notice bottom sheet in Core/DesignSystem/Components, replacing generic system alerts across Features
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct QiShiConfirmSheet<BodyContent: View>: View {
    @Environment(\.dismiss) private var dismiss

    let title: LocalizedStringKey
    let message: LocalizedStringKey?
    let icon: QiShiIcon?
    let primaryTitle: LocalizedStringKey
    let primaryRole: QiShiButtonRole
    let primaryBackground: QiShiButtonBackground
    let primaryEnabled: Bool
    let primaryAction: () -> Void
    let secondaryTitle: LocalizedStringKey?
    let secondaryAction: (() -> Void)?
    @ViewBuilder let content: () -> BodyContent

    @State private var measuredHeight: CGFloat = 280

    init(
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        icon: QiShiIcon? = nil,
        primaryTitle: LocalizedStringKey,
        primaryRole: QiShiButtonRole = .primary,
        primaryBackground: QiShiButtonBackground = .brand,
        primaryEnabled: Bool = true,
        primaryAction: @escaping () -> Void,
        secondaryTitle: LocalizedStringKey? = nil,
        secondaryAction: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> BodyContent
    ) {
        self.title = title
        self.message = message
        self.icon = icon
        self.primaryTitle = primaryTitle
        self.primaryRole = primaryRole
        self.primaryBackground = primaryBackground
        self.primaryEnabled = primaryEnabled
        self.primaryAction = primaryAction
        self.secondaryTitle = secondaryTitle
        self.secondaryAction = secondaryAction
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.large) {
            header

            content()

            actions
        }
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.top, QiShiSpacing.large + QiShiSpacing.xSmall)
        .padding(.bottom, QiShiSpacing.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            let clamped = min(max(newHeight, 210), 620)
            if abs(clamped - measuredHeight) > 1 {
                measuredHeight = clamped
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(measuredHeight)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(QiShiRadius.sheet)
        .presentationBackground { QiShiPaperTextureBackground() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: QiShiSpacing.regular) {
            VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                HStack(alignment: .center, spacing: QiShiSpacing.small) {
                    if let icon {
                        QiShiIconView(
                            icon: icon,
                            size: QiShiIconSize.small,
                            isDecorative: true,
                            tint: iconTint
                        )
                        .frame(width: 32, height: 32)
                        .background(QiShiColor.surfaceSubtle, in: Circle())
                        .overlay {
                            Circle().stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                        }
                    }

                    Text(title)
                        .qiShiTypography(.title)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let message {
                    Text(message)
                        .qiShiTypography(.callout)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                dismiss()
            } label: {
                QiShiIconView(
                    icon: .close,
                    size: QiShiIconSize.small,
                    isDecorative: true,
                    tint: QiShiColor.textMuted
                )
                .frame(width: 32, height: 32)
                .background(QiShiColor.surfaceSubtle, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("icon.close.label")
            .accessibilityIdentifier("qishi-confirm-sheet-close")
        }
    }

    private var actions: some View {
        VStack(spacing: QiShiSpacing.small) {
            QiShiButton(
                role: primaryRole,
                background: primaryBackground,
                action: {
                    primaryAction()
                    dismiss()
                }
            ) {
                Text(primaryTitle)
            }
            .disabled(!primaryEnabled)
            .accessibilityIdentifier("qishi-confirm-sheet-primary")

            if let secondaryTitle {
                QiShiButton(
                    role: .secondary,
                    background: .clear,
                    action: {
                        secondaryAction?()
                        dismiss()
                    }
                ) {
                    Text(secondaryTitle)
                        .foregroundStyle(QiShiColor.textSecondary)
                }
                .accessibilityIdentifier("qishi-confirm-sheet-secondary")
            }
        }
    }

    private var iconTint: Color {
        switch primaryRole {
        case .destructive: QiShiColor.statusError
        default: QiShiColor.brandPrimary
        }
    }
}

extension QiShiConfirmSheet where BodyContent == EmptyView {
    init(
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        icon: QiShiIcon? = nil,
        primaryTitle: LocalizedStringKey,
        primaryRole: QiShiButtonRole = .primary,
        primaryBackground: QiShiButtonBackground = .brand,
        primaryEnabled: Bool = true,
        primaryAction: @escaping () -> Void,
        secondaryTitle: LocalizedStringKey? = nil,
        secondaryAction: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            message: message,
            icon: icon,
            primaryTitle: primaryTitle,
            primaryRole: primaryRole,
            primaryBackground: primaryBackground,
            primaryEnabled: primaryEnabled,
            primaryAction: primaryAction,
            secondaryTitle: secondaryTitle,
            secondaryAction: secondaryAction,
            content: { EmptyView() }
        )
    }
}
