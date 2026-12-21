/**
 * [INPUT]: 依赖 SwiftUI、会话协调器和认证文案。
 * [OUTPUT]: 提供开发登录表单折叠入口。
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
        DisclosureGroup("开发测试账号登录") {
            VStack(spacing: QiShiSpacing.small) {
                TextField("账号", text: $account)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("auth-account")
                SecureField("密码", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("auth-password")
                Button("登录", action: submit)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("auth-login")
                if let serverURL = session.serverURL {
                    Text(verbatim: serverURL.absoluteString)
                        .qiShiTypography(.caption)
                        .foregroundStyle(QiShiColor.textSecondary)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(.top, QiShiSpacing.small)
        }
        .disabled(isBusy)
        .accessibilityIdentifier("auth-dev-login")
    }

    private func submit() {
        guard canSubmit else { return }
        Task { await session.login(account: account, password: password) }
    }
}
#endif
