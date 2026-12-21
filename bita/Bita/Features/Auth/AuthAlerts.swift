/**
 * [INPUT]: 依赖 SwiftUI、会话协调器和认证文案。
 * [OUTPUT]: 提供接管、失效和退出弹窗。
 * [POS]: 退出前展示待同步数量与本机保留说明。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

extension View {
    func authTakeoverAlert(_ session: SessionCoordinator) -> some View {
        // 提交状态由按钮更新。系统关闭弹窗时保留原按钮动作。
        alert("auth.takeover.title", isPresented: Binding(
            get: { session.state == .awaitingTakeover }, set: { _ in }
        )) {
            Button("auth.cancel", role: .cancel) { session.cancelTakeover() }.keyboardShortcut(.defaultAction)
            Button("auth.takeover.confirm") { Task { await session.confirmTakeover() } }
        } message: {
            Text("auth.takeover.message")
        }
    }

    func authRevokedAlert(_ session: SessionCoordinator) -> some View {
        alert("auth.revoked.title", isPresented: Binding(
            get: { session.pendingSessionRevokedNotice },
            set: { if !$0 { session.dismissRevokedNotice() } }
        )) {
            Button("auth.revoked.action") { session.dismissRevokedNotice() }
        } message: {
            Text("auth.revoked.message")
        }
    }

    func authLogoutAlert(_ session: SessionCoordinator, isPresented: Binding<Bool>, count: Int) -> some View {
        alert("auth.logout.title", isPresented: isPresented) {
            Button("auth.cancel", role: .cancel) {}
            Button("auth.logout.action", role: .destructive) { Task { await session.logout() } }
        } message: {
            if count > 0 {
                Text("还有 \(count) 项改动尚未同步。退出后会保留在本机，重新登录同一账号后继续同步。")
            } else {
                Text("退出后将停止同步和烹饪计时。本机和云端数据都会保留。")
            }
        }
    }
}
