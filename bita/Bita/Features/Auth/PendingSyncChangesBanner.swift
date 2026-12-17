/**
 * [INPUT]: 依赖未同步实体数量和本地化文案。
 * [OUTPUT]: 提供登录页只读提示条。
 * [POS]: 由 Debug 与 Release 登录页共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct PendingSyncChangesBanner: View {
    let count: Int
    var body: some View {
        if count > 0 {
            HStack(alignment: .top) {
                Image(systemName: "icloud.and.arrow.up")
                Text(String(format: String(localized: "auth.login.pendingSyncNotice"), Int64(count)))
            }
            .foregroundStyle(QiShiColor.textSecondary)
            .padding(QiShiSpacing.regular)
            .background(QiShiColor.surfaceCanvas, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityIdentifier("auth-pending-sync-notice")
        }
    }
}
