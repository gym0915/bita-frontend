/**
 * [INPUT]: 依赖 SwiftUI、品牌图片和认证文案。
 * [OUTPUT]: 提供正式版登录占位页与未同步提示。
 * [POS]: 在 Release 构建展示正式登录计划。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if !DEBUG
import SwiftUI

struct ReleaseLoginPlaceholderView: View {
    let session: SessionCoordinator
    var body: some View {
        VStack(spacing: QiShiSpacing.regular) {
            AuthBrandImage()
            Text("auth.release.title").font(.title2.weight(.semibold))
            Text("auth.release.message")
                .foregroundStyle(QiShiColor.textSecondary)
            if let notice = session.pendingChangesNotice { PendingSyncChangesBanner(count: notice.count) }
            Button("auth.release.apple", action: {})
                .buttonStyle(.bordered)
                .disabled(true)
        }
        .multilineTextAlignment(.center)
        .padding(QiShiSpacing.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(QiShiColor.surfaceCanvas.ignoresSafeArea())
        .accessibilityIdentifier("auth-release-login")
    }
}
#endif
