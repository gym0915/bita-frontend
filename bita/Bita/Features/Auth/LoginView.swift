/**
 * [INPUT]: 依赖 AuthenticationServices、会话协调器和 AuthBrandImage。
 * [OUTPUT]: 提供 Apple 登录、接管确认与未同步改动提示。
 * [POS]: 登录页在 Debug 构建中附加折叠的开发账号表单。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AuthenticationServices
import SwiftUI

struct LoginView: View {
    let session: SessionCoordinator
    @Environment(\.colorScheme) private var scheme
    @State private var apple = AppleSignInCoordinator()
    @State private var isRecheckingNetwork = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: QiShiSpacing.regular) {
                    Spacer(minLength: QiShiSpacing.section)
                    AuthBrandImage()
                    Text("食不食").qiShiTypography(.displayMedium)
                    Text("食不食").qiShiTypography(.callout).foregroundStyle(QiShiColor.textSecondary)
                    Spacer(minLength: QiShiSpacing.section)
                    if let notice = session.pendingChangesNotice {
                        PendingSyncChangesBanner(count: notice.count)
                    }
                    SignInWithAppleButton(.signIn) { request in
                        guard session.beginAppleLogin() else { return }
                        do { try apple.prepare(request) } catch { session.failAppleLogin(error) }
                    } onCompletion: { result in
                        Task { await session.completeAppleLogin(result, using: apple) }
                    }
                    .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                    .frame(height: 50)
                    .disabled(session.state != .unauthenticated || !session.isNetworkAvailable)
                    if session.state == .authenticating || session.state == .confirmingTakeover {
                        ProgressView()
                    } else if !session.isNetworkAvailable {
                        offlineCard
                    } else if let message = session.loginMessage {
                        Text(LocalizedStringKey(message))
                            .qiShiTypography(.callout)
                            .foregroundStyle(QiShiColor.textSecondary)
                            .accessibilityIdentifier("auth-login-error")
                    }
#if DEBUG
                    DevLoginView(session: session)
#endif
                    Spacer(minLength: QiShiSpacing.large)
                    Text("登录即表示你同意《用户协议》和《隐私政策》")
                        .qiShiTypography(.caption)
                        .foregroundStyle(QiShiColor.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: 400)
                .padding(QiShiSpacing.large)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(QiShiColor.surfaceCanvas.ignoresSafeArea())
        .authTakeoverAlert(session)
    }

    private var offlineCard: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            HStack(spacing: QiShiSpacing.xSmall) {
                Image(systemName: "wifi.slash")
                    .font(QiShiTypography.symbolFont(14, weight: .semibold))
                    .foregroundStyle(QiShiColor.statusWarning)
                    .accessibilityHidden(true)
                Text("auth.login.offline.title")
                    .qiShiTypography(.callout)
                    .fontWeight(.semibold)
                    .foregroundStyle(QiShiColor.textPrimary)
                Spacer(minLength: 0)
                Button {
                    guard !isRecheckingNetwork else { return }
                    isRecheckingNetwork = true
                    Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        session.recheckNetwork()
                        isRecheckingNetwork = false
                    }
                } label: {
                    HStack(spacing: QiShiSpacing.xxSmall) {
                        if isRecheckingNetwork {
                            ProgressView().controlSize(.mini)
                        }
                        Text("auth.login.offline.recheck")
                            .qiShiTypography(.caption)
                            .fontWeight(.medium)
                    }
                    .foregroundStyle(QiShiColor.brandPrimary)
                    .padding(.horizontal, QiShiSpacing.small)
                    .padding(.vertical, QiShiSpacing.xxSmall + 2)
                    .background(QiShiColor.surfaceCanvas, in: Capsule())
                    .overlay {
                        Capsule().stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isRecheckingNetwork)
                .accessibilityIdentifier("auth-login-offline-recheck")
            }

            Text("auth.login.offline")
                .qiShiTypography(.caption)
                .foregroundStyle(QiShiColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(QiShiSpacing.regular)
        .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: QiShiRadius.controlRegular, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: QiShiRadius.controlRegular, style: .continuous)
                .stroke(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("auth-login-error")
    }
}
