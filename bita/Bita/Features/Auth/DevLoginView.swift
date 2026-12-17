/**
 * [INPUT]: 依赖 SwiftUI、会话协调器和认证文案。
 * [OUTPUT]: 提供开发登录表单与未同步提示。
 * [POS]: 在 Debug 构建收集凭证并保留接管失败后的账号输入。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import SwiftUI

struct DevLoginView: View {
    let session: SessionCoordinator
    @State private var account = ""
    @State private var password = ""

    private var isBusy: Bool { session.state != .unauthenticated }
    private var canSubmit: Bool {
        !isBusy && !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    var body: some View {
        Form {
            if let notice = session.pendingChangesNotice {
                Section { PendingSyncChangesBanner(count: notice.count) }
            }
            Section {
                TextField("auth.account.title", text: $account)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("auth-account")
                SecureField("auth.login.password", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("auth-password")
            } header: {
                Text("auth.login.development")
            }
            .disabled(isBusy)

            Section {
                Button(action: submit) {
                    if session.state == .authenticating || session.state == .confirmingTakeover {
                        ProgressView("auth.login.submitting")
                    } else {
                        Text("auth.login.submit")
                    }
                }
                .disabled(!canSubmit)
                .accessibilityIdentifier("auth-login")
            } footer: {
                if let message = session.loginMessage {
                    Text(LocalizedStringKey(message))
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("auth-login-error")
                }
            }

            if let serverURL = session.serverURL {
                Text("auth.login.server.label \(serverURL.absoluteString)")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(QiShiColor.surfaceCanvas.ignoresSafeArea())
        .accessibilityIdentifier("auth-dev-login")
        .authTakeoverAlert(session)
    }

    private func submit() {
        guard canSubmit else { return }
        Task { await session.login(account: account, password: password) }
    }
}
#endif
