/**
 * [INPUT]: 依赖 SwiftUI、Observation、SubscriptionManager、MembershipPrompt、MembershipPaywallView 与 AppConfirmSheet。
 * [OUTPUT]: 提供 MembershipPromptPresentationStack 与 View.membershipPromptHost 修饰器。
 * [POS]: 跟踪当前最上层展示容器并消费 SubscriptionManager.prompt；仅 upgradeRequired 为真时引导打开会员升级页，保留原编辑与拍摄状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import StoreKit
import SwiftUI

/// 账号作用域内的弹层宿主栈，确保同一时刻仅由最上层容器消费 `SubscriptionManager.prompt`。
@MainActor
@Observable
final class MembershipPromptPresentationStack {
    private var activeHostIDs: [UUID] = []

    var topHostID: UUID? { activeHostIDs.last }

    func register(_ id: UUID) {
        activeHostIDs.removeAll { $0 == id }
        activeHostIDs.append(id)
    }

    func unregister(_ id: UUID) {
        activeHostIDs.removeAll { $0 == id }
    }
}

extension View {
    /// 挂载全局会员提示与升级页宿主；仅当当前视图处于弹层栈顶且未被抑制时消费 `SubscriptionManager.prompt`。
    func membershipPromptHost(
        isSuppressed: Bool = false,
        suppressedReasons: Set<MembershipPromptReasonFilter> = []
    ) -> some View {
        modifier(MembershipPromptHostModifier(
            isSuppressed: isSuppressed,
            suppressedReasons: suppressedReasons
        ))
    }
}

/// 供页面局部内联消费（如营养周趋势模糊解锁卡）时声明跳过弹窗的轻量原因过滤器。
enum MembershipPromptReasonFilter: Hashable {
    case nutritionHistory

    func matches(_ reason: MembershipPrompt.Reason) -> Bool {
        switch (self, reason) {
        case (.nutritionHistory, .nutritionHistory):
            return true
        default:
            return false
        }
    }
}

private struct MembershipPromptHostModifier: ViewModifier {
    let isSuppressed: Bool
    let suppressedReasons: Set<MembershipPromptReasonFilter>

    @Environment(SubscriptionManager.self) private var subscriptions: SubscriptionManager?
    @Environment(MembershipPromptPresentationStack.self) private var stack: MembershipPromptPresentationStack?

    @State private var hostID = UUID()
    @State private var presentedPrompt: MembershipPrompt?
    @State private var activePromptID: UUID?
    @State private var showsPaywall = false
    @State private var pendingPaywallMessage: String?
    @State private var paywallContextMessage: String?

    private var isTopHost: Bool {
        guard !isSuppressed, !showsPaywall else { return false }
        if let stack {
            return stack.topHostID == hostID
        }
        return true
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                stack?.register(hostID)
                syncPromptIfNeeded()
            }
            .onDisappear {
                stack?.unregister(hostID)
            }
            .onChange(of: subscriptions?.prompt?.id) { _, _ in
                syncPromptIfNeeded()
            }
            .onChange(of: stack?.topHostID) { _, _ in
                syncPromptIfNeeded()
            }
            .onChange(of: isSuppressed) { _, _ in
                syncPromptIfNeeded()
            }
            .sheet(item: $presentedPrompt, onDismiss: handlePromptDismissed) { prompt in
                MembershipPromptSheet(
                    prompt: prompt,
                    trialOffer: subscriptions?.trialOffer,
                    onUpgrade: {
                        pendingPaywallMessage = prompt.message
                    }
                )
            }
            .sheet(isPresented: $showsPaywall, onDismiss: handlePaywallDismissed) {
                if let subscriptions {
                    MembershipPaywallView(contextMessage: paywallContextMessage)
                        .environment(subscriptions)
                }
            }
    }

    private func syncPromptIfNeeded() {
        guard isTopHost, let prompt = subscriptions?.prompt else { return }
        if suppressedReasons.contains(where: { $0.matches(prompt.reason) }) {
            return
        }
        guard presentedPrompt?.id != prompt.id else { return }
        activePromptID = prompt.id
        presentedPrompt = prompt
    }

    private func handlePromptDismissed() {
        if let activePromptID, subscriptions?.prompt?.id == activePromptID {
            subscriptions?.prompt = nil
        }
        activePromptID = nil
        if let message = pendingPaywallMessage {
            pendingPaywallMessage = nil
            paywallContextMessage = message
            showsPaywall = true
        }
    }

    private func handlePaywallDismissed() {
        paywallContextMessage = nil
    }
}

private struct MembershipPromptSheet: View {
    let prompt: MembershipPrompt
    let trialOffer: Product.SubscriptionOffer?
    let onUpgrade: () -> Void

    var body: some View {
        AppConfirmSheet(
            title: titleKey,
            message: nil,
            icon: prompt.upgradeRequired ? .starFour : .warning,
            primaryTitle: primaryButtonTitle,
            primaryRole: .primary,
            primaryBackground: prompt.upgradeRequired ? .brand : .filled,
            primaryAction: {
                if prompt.upgradeRequired {
                    onUpgrade()
                }
            },
            secondaryTitle: prompt.upgradeRequired ? "暂不升级" : nil
        ) {
            VStack(alignment: .leading, spacing: AppSpacing.small) {
                Text(verbatim: prompt.message)
                    .appTypography(.body)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if prompt.upgradeRequired {
                    HStack(spacing: AppSpacing.xSmall) {
                        AppIconView(
                            icon: .sealCheck,
                            size: AppIconSize.small,
                            isDecorative: true,
                            tint: AppColor.brandPrimary
                        )
                        Text("数据永不锁死，随时可取消；当前草稿与照片已完整保留。")
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, AppSpacing.small)
                    .padding(.vertical, AppSpacing.xSmall)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        AppColor.surfaceSubtle,
                        in: RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
                    )
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("membership-prompt-sheet")
    }

    private var titleKey: LocalizedStringKey {
        switch prompt.reason {
        case .recipeSelection:
            return "解锁多食谱同时整理"
        case .photoBurst:
            return "解锁更多连拍张数"
        case .nutritionHistory:
            return "解锁完整营养趋势"
        case .plateSkin:
            return "解锁限定餐盘"
        case .missingSnapshot:
            return "暂时无法获取权益"
        case .job(.freeConcurrency):
            return "升级 Pro 同时整理多道食谱"
        case .job(.subscriberConcurrency):
            return "整理队列已满"
        case .job(.freeAIDisabled):
            return "Pro 会员专属 AI 能力"
        case .job(.dailyMealEdit):
            return "今日语音调整已达上限"
        case .job(.quota):
            return prompt.upgradeRequired ? "免费 AI 额度已用完" : "AI 额度已用完"
        case .job(.otherAccount), .job(.unavailable):
            return "订阅状态提醒"
        }
    }

    private var primaryButtonTitle: LocalizedStringKey {
        guard prompt.upgradeRequired else { return "知道了" }
        if let trialOffer {
            let span = MembershipFormatting.periodDescription(trialOffer.period)
            if !span.isEmpty {
                return LocalizedStringKey("开启 \(span)免费试用")
            }
            return "开启免费试用"
        }
        return "查看 Pro 会员"
    }
}
