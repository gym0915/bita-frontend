/**
 * [INPUT]: 依赖 StoreKit 续费状态、Apple 重认证、会话协调器和设计系统。
 * [OUTPUT]: 提供账号副标题、活动券失效和订阅恢复说明与清理结果页。
 * [POS]: 设置页负责确认，应用根视图在账号目录关闭后接管结果。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AuthenticationServices
import StoreKit
import SwiftUI

extension AuthUser {
    var accountSubtitle: String {
        if provider == .apple {
            return ["通过 Apple 登录", isPrivateEmail ? email : nil].compactMap { $0 }.joined(separator: " · ")
        }
        #if DEBUG
        return "开发测试账号：\(account)"
        #else
        return displayName
        #endif
    }
}

private enum Renewal {
    case checking, enabled, disabled, unknown

    static func current() async -> Self {
        var fallback = Self.disabled
        for await entitlement in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = entitlement else {
                fallback = .unknown
                continue
            }
            guard transaction.productType == .autoRenewable, transaction.ownershipType == .purchased else { continue }
            guard let status = await transaction.subscriptionStatus,
                  case .verified(let info) = status.renewalInfo else {
                fallback = .unknown
                continue
            }
            if info.willAutoRenew { return .enabled }
        }
        return fallback
    }
}

struct AccountDeletionView: View {
    let session: SessionCoordinator
    let user: AuthUser
    @Environment(\.authorizationController) private var authorization
    @State private var renewal = Renewal.checking
    @State private var understood = false
    @State private var billingUnderstood = false
    @State private var verifying = false
    @State private var confirmDev = false
    @State private var message: String?
    @State private var pending = 0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.large) {
                VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                    Text("注销账号").appTypography(.settingsTitle).accessibilityAddTraits(.isHeader)
                    Text(user.displayName + " · " + user.accountSubtitle).appTypography(.callout)
                        .foregroundStyle(AppColor.textSecondary)
                }
                Divider()
                detail("注销立即生效，无法撤销", "云端食谱、食记和图片将永久删除。本机的食谱、食记、灶单和图片缓存也会清除。加密备份将在保留期结束后删除。")
                if pending > 0 {
                    Label("还有 \(pending) 项改动未同步，注销后也会删除。", systemImage: "exclamationmark.circle")
                        .appTypography(.callout).foregroundStyle(AppColor.statusError)
                }
                if user.provider == .apple {
                    detail("再次登录会创建新账号", "使用同一个 Apple 账号登录，也无法找回原来的内容。")
                }
                subscription
                confirmation("我已了解，注销后个人内容和活动券无法恢复", value: $understood)
            }
            .padding(AppSpacing.large)
        }
        .safeAreaInset(edge: .bottom) {
            AppButton(role: .destructive, background: .color(AppColor.statusError), isLoading: verifying) {
                if user.provider == .apple { submit() }
                else { confirmDev = true }
            } label: {
                Text("验证身份并永久注销").appTypography(.buttonLabel).foregroundStyle(AppColor.textInverse)
            }
            .disabled(!understood || renewal == .checking || (renewal == .enabled && !billingUnderstood) || verifying)
            .accessibilityIdentifier("deletion-submit")
            .padding(AppSpacing.regular)
            .background(AppColor.surfaceCanvas)
        }
        .background(AppColor.surfaceCanvas)
        .navigationBarBackButtonHidden(verifying)
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(verifying)
        .disabled(verifying)
        .overlay {
            if session.submittingDeletion { AccountDeletionResultView(session: session) }
        }
        .task(id: phase) {
            guard phase == .active, !verifying else { return }
            pending = session.pendingChangesCounter(user.userId)
            renewal = .checking
            let status = await Renewal.current()
            if !Task.isCancelled, !verifying { renewal = status }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if renewal == .checking { renewal = .unknown }
        }
        .alert("永久注销这个测试账号？", isPresented: $confirmDev) {
            Button("取消", role: .cancel) {}
            Button("永久注销", role: .destructive) { submit() }
        }
        .alert("注销提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("知道了") {}
        } message: { Text(message ?? "") }
    }

    private var subscription: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            detail("注销不会取消 Apple 订阅", renewal == .unknown
                   ? "暂时无法确认续费状态。请前往 Apple 查看并按需取消订阅。"
                   : "如果已开通自动续费，请在 Apple 订阅中手动取消，以免继续扣费。")
            Text("未使用的活动券将失效。重新登录后，可通过「恢复购买」找回有效订阅的当期剩余额度。")
                .appTypography(.callout)
                .foregroundStyle(AppColor.textSecondary)
            Link(destination: URL(string: "https://apps.apple.com/account/subscriptions")!) {
                HStack {
                    Text("管理 Apple 订阅").appTypography(.controlLabel)
                    Image(systemName: "arrow.up.right")
                }
                .frame(minHeight: AppTouchTarget.minimum)
            }
            .tint(AppColor.brandPrimary)
            if renewal == .enabled {
                confirmation("我知道注销后仍会自动续费", value: $billingUnderstood)
            }
        }
        .padding(AppSpacing.medium)
        .background(AppColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: AppRadius.card))
    }

    private func detail(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            Text(title).appTypography(.bodyEmphasized).accessibilityAddTraits(.isHeader)
            Text(body).appTypography(.callout).foregroundStyle(AppColor.textSecondary).lineSpacing(AppSpacing.xxSmall)
        }
    }

    private func confirmation(_ title: String, value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            HStack(spacing: AppSpacing.small) {
                Image(systemName: value.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.title2).foregroundStyle(AppColor.brandPrimary)
                Text(title).appTypography(.callout).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: AppTouchTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(value.wrappedValue ? "已勾选" : "未勾选")
    }

    private func submit() {
        guard !verifying else { return }
        verifying = true
        Task { @MainActor in
            defer { verifying = false }
            do {
                var credential: AppleSignInCoordinator.Credential?
                if user.provider == .apple {
                    let coordinator = AppleSignInCoordinator()
                    let request = ASAuthorizationAppleIDProvider().createRequest()
                    try coordinator.prepare(request, mode: .reauthentication)
                    guard case .appleID(let apple) = try await authorization.performRequest(request, options: []) else {
                        throw BackendAPIError.appleTokenInvalid
                    }
                    credential = try coordinator.finish(apple)
                }
                try await session.deleteAccount(userId: user.userId, credential: credential)
            } catch ASAuthorizationError.canceled {
                return
            } catch {
                message = (error as? DeletionRequestError)?.errorDescription ?? "身份验证未完成，请重试。"
            }
        }
    }
}

struct AccountDeletionResultView: View {
    let session: SessionCoordinator

    private var content: (icon: String, title: String, description: String) {
        if session.cleanupRetryUser != nil {
            return ("exclamationmark.circle", "本机清理未完成", "账号已停用。请检查可用空间，然后重试。")
        }
        switch session.deletionOutcome {
        case .completed: return ("checkmark.circle", "账号已永久注销", "本机与在线数据已清除。加密备份将在保留期结束后删除。")
        case .pending: return ("clock", "账号已停用", "本机数据已清除。云端数据正在后台清理，你可以离开此页。")
        case .unknown: return ("clock", "注销已受理", "本机数据已清除。暂时无法确认云端清理进度。")
        case .failed: return ("exclamationmark.circle", "云端清理未完成", "账号已停用，本机数据已清除。请联系支持人员核实云端清理情况。")
        case nil: return ("", session.state == .deleting ? "正在清理账号数据" : "正在提交注销申请", "请稍候")
        }
    }

    var body: some View {
        VStack(spacing: AppSpacing.large) {
            Spacer()
            if content.icon.isEmpty { ProgressView().controlSize(.large) }
            else { Image(systemName: content.icon).font(AppTypography.symbolFont(AppIconSize.display)).foregroundStyle(AppColor.brandPrimary) }
            Text(content.title).appTypography(.title)
            Text(content.description).appTypography(.body).foregroundStyle(AppColor.textSecondary)
            Spacer()
            if session.cleanupRetryUser != nil {
                AppButton { Task { await session.retryDeletionCleanup() } } label: { Text("重新清理") }
            } else if session.deletionOutcome != nil {
                AppButton(action: session.dismissDeletionResult) { Text("完成") }
            }
        }
        .multilineTextAlignment(.center)
        .padding(AppSpacing.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColor.surfaceCanvas.ignoresSafeArea())
    }
}
