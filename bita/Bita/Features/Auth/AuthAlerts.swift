/**
 * [INPUT]: 依赖 SwiftUI、会话协调器和认证文案。
 * [OUTPUT]: 提供接管、失效和退出弹窗。
 * [POS]: 统一显示接管、失效、退出提示。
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

    func authLogoutAlert(_ session: SessionCoordinator, isPresented: Binding<Bool>) -> some View {
        alert("auth.logout.title", isPresented: isPresented) {
            Button("auth.cancel", role: .cancel) {}
            Button("auth.logout.action", role: .destructive) { Task { await session.logout() } }
        } message: {
            Text("auth.logout.message")
        }
    }
}
