/**
 * [INPUT]: 依赖 SwiftUI 与设计系统间距、色彩和排版 Token。
 * [OUTPUT]: 提供首次提交 AI 长任务时的通知价值前置引导弹层 NotificationPrePromptSheet。
 * [POS]: 由 RootView 在首次提交异步 AI 任务后条件展示，拒绝不阻断业务。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct NotificationPrePromptSheet: View {
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.large) {
            VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                Text("整理完成后通知你？")
                    .qiShiTypography(.title)
                    .foregroundStyle(QiShiColor.textPrimary)

                Text("AI 整理通常需要几十秒，开启通知后可以先去忙别的，好了第一时间叫你。")
                    .qiShiTypography(.body)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: QiShiSpacing.small) {
                Button(action: onAccept) {
                    Text("开启提醒")
                        .qiShiTypography(.controlLabel)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, QiShiSpacing.regular)
                        .background(QiShiColor.textPrimary, in: Capsule())
                        .foregroundStyle(QiShiColor.surfaceCanvas)
                }
                .accessibilityIdentifier("push-preprompt-accept")

                Button(action: onDismiss) {
                    Text("暂不需要")
                        .qiShiTypography(.controlLabel)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, QiShiSpacing.small)
                        .foregroundStyle(QiShiColor.textSecondary)
                }
                .accessibilityIdentifier("push-preprompt-dismiss")
            }
        }
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.top, QiShiSpacing.large)
        .padding(.bottom, QiShiSpacing.regular)
        .background(QiShiColor.surfaceCanvas)
        .presentationDetents([.height(250)])
        .presentationDragIndicator(.visible)
    }
}
