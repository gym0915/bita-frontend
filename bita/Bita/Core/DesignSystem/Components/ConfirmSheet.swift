/**
 * [INPUT]: depends on SwiftUI, AppColor, AppSpacing, AppRadius, AppBorder, AppButton, AppIconView, and AppPaperTextureBackground
 * [OUTPUT]: exports AppConfirmSheet reusable warm-paper confirmation bottom sheet component
 * [POS]: unified confirmation and notice bottom sheet in Core/DesignSystem/Components, replacing generic system alerts across Features
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct AppConfirmSheet<BodyContent: View>: View {
    @Environment(\.dismiss) private var dismiss

    let title: LocalizedStringKey
    let message: LocalizedStringKey?
    let icon: AppIcon?
    let primaryTitle: LocalizedStringKey
    let primaryRole: AppButtonRole
    let primaryBackground: AppButtonBackground
    let primaryEnabled: Bool
    let primaryAction: () -> Void
    let secondaryTitle: LocalizedStringKey?
    let secondaryAction: (() -> Void)?
    @ViewBuilder let content: () -> BodyContent

    @State private var measuredHeight: CGFloat = 280

    init(
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        icon: AppIcon? = nil,
        primaryTitle: LocalizedStringKey,
        primaryRole: AppButtonRole = .primary,
        primaryBackground: AppButtonBackground = .brand,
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
        VStack(alignment: .leading, spacing: AppSpacing.large) {
            header

            content()

            actions
        }
        .padding(.horizontal, AppSpacing.large)
        .padding(.top, AppSpacing.large + AppSpacing.xSmall)
        .padding(.bottom, AppSpacing.large)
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
        .presentationCornerRadius(AppRadius.sheet)
        .presentationBackground { AppPaperTextureBackground() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: AppSpacing.regular) {
            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                HStack(alignment: .center, spacing: AppSpacing.small) {
                    if let icon {
                        AppIconView(
                            icon: icon,
                            size: AppIconSize.small,
                            isDecorative: true,
                            tint: iconTint
                        )
                        .frame(width: 32, height: 32)
                        .background(AppColor.surfaceSubtle, in: Circle())
                        .overlay {
                            Circle().stroke(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
                        }
                    }

                    Text(title)
                        .appTypography(.title)
                        .foregroundStyle(AppColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let message {
                    Text(message)
                        .appTypography(.callout)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                dismiss()
            } label: {
                AppIconView(
                    icon: .close,
                    size: AppIconSize.small,
                    isDecorative: true,
                    tint: AppColor.textMuted
                )
                .frame(width: 32, height: 32)
                .background(AppColor.surfaceSubtle, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("icon.close.label")
            .accessibilityIdentifier("confirm-sheet-close")
        }
    }

    private var actions: some View {
        VStack(spacing: AppSpacing.small) {
            AppButton(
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
            .accessibilityIdentifier("confirm-sheet-primary")

            if let secondaryTitle {
                AppButton(
                    role: .secondary,
                    background: .clear,
                    action: {
                        secondaryAction?()
                        dismiss()
                    }
                ) {
                    Text(secondaryTitle)
                        .foregroundStyle(AppColor.textSecondary)
                }
                .accessibilityIdentifier("confirm-sheet-secondary")
            }
        }
    }

    private var iconTint: Color {
        switch primaryRole {
        case .destructive: AppColor.statusError
        default: AppColor.brandPrimary
        }
    }
}

extension AppConfirmSheet where BodyContent == EmptyView {
    init(
        title: LocalizedStringKey,
        message: LocalizedStringKey? = nil,
        icon: AppIcon? = nil,
        primaryTitle: LocalizedStringKey,
        primaryRole: AppButtonRole = .primary,
        primaryBackground: AppButtonBackground = .brand,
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
