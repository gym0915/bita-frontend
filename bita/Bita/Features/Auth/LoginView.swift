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
                VStack(spacing: AppSpacing.regular) {
                    Spacer(minLength: AppSpacing.section)
                    AuthBrandImage()
                    Text("食不食").appTypography(.displayMedium)
                    Text("食不食").appTypography(.callout).foregroundStyle(AppColor.textSecondary)
                    Spacer(minLength: AppSpacing.section)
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
                            .appTypography(.callout)
                            .foregroundStyle(AppColor.textSecondary)
                            .accessibilityIdentifier("auth-login-error")
                    }
#if DEBUG
                    DevLoginView(session: session)
#endif
                    Spacer(minLength: AppSpacing.large)
                    Text("登录即表示你同意《用户协议》和《隐私政策》")
                        .appTypography(.caption)
                        .foregroundStyle(AppColor.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: 400)
                .padding(AppSpacing.large)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(AppColor.surfaceCanvas.ignoresSafeArea())
        .authTakeoverAlert(session)
    }

    private var offlineCard: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            HStack(spacing: AppSpacing.xSmall) {
                Image(systemName: "wifi.slash")
                    .font(AppTypography.symbolFont(14, weight: .semibold))
                    .foregroundStyle(AppColor.statusWarning)
                    .accessibilityHidden(true)
                Text("auth.login.offline.title")
                    .appTypography(.callout)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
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
                    HStack(spacing: AppSpacing.xxSmall) {
                        if isRecheckingNetwork {
                            ProgressView().controlSize(.mini)
                        }
                        Text("auth.login.offline.recheck")
                            .appTypography(.caption)
                            .fontWeight(.medium)
                    }
                    .foregroundStyle(AppColor.brandPrimary)
                    .padding(.horizontal, AppSpacing.small)
                    .padding(.vertical, AppSpacing.xxSmall + 2)
                    .background(AppColor.surfaceCanvas, in: Capsule())
                    .overlay {
                        Capsule().stroke(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isRecheckingNetwork)
                .accessibilityIdentifier("auth-login-offline-recheck")
            }

            Text("auth.login.offline")
                .appTypography(.caption)
                .foregroundStyle(AppColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.regular)
        .background(AppColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
                .stroke(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("auth-login-error")
    }
}
