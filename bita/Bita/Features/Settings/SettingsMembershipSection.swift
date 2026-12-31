/**
 * [INPUT]: 依赖 SwiftUI、SubscriptionManager、MembershipSupport、AppSettingsRow 与 Core/DesignSystem 令牌。
 * [OUTPUT]: 提供 SettingsMembershipCard 与 SettingsMembershipSection。
 * [POS]: 设置页专属的会员卡与「会员与 AI 额度」分组组件，动态绑定服务端 EntitlementSnapshot 与 UsageSnapshot。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct SettingsMembershipCard: View {
    let name: String?
    let subtitle: String?
    let shortId: String?
    let subscriptions: SubscriptionManager?
    let onCopyShortId: (() -> Void)?
    let onTap: () -> Void

    init(
        name: String?,
        subtitle: String?,
        shortId: String? = nil,
        subscriptions: SubscriptionManager?,
        onCopyShortId: (() -> Void)? = nil,
        onTap: @escaping () -> Void
    ) {
        self.name = name
        self.subtitle = subtitle
        self.shortId = shortId
        self.subscriptions = subscriptions
        self.onCopyShortId = onCopyShortId
        self.onTap = onTap
    }

    private let gold = AppColor.membershipGold

    private var isGracePeriod: Bool {
        subscriptions?.entitlements?.status == "grace_period"
    }

    private var statusText: String {
        guard let subscriptions else { return "食不食会员" }
        guard let entitlements = subscriptions.entitlements else {
            return subscriptions.isRefreshing ? "正在获取会员状态…" : "查看会员方案"
        }
        if entitlements.status == "grace_period" {
            return "Pro 宽限期 · 请检查 Apple ID 付款方式"
        }
        if subscriptions.isPro {
            if entitlements.isTrial {
                if let expiresAt = entitlements.expiresAt {
                    return "Pro 免费试用中 · \(MembershipFormatting.expiryDate(expiresAt))到期"
                }
                return "Pro 免费试用中"
            }
            let title = MembershipFormatting.planTitle(for: entitlements.productId, products: subscriptions.products)
            if let expiresAt = entitlements.expiresAt {
                return "\(title) · 有效期至 \(MembershipFormatting.expiryDate(expiresAt))"
            }
            return "\(title) · 已生效"
        }
        if !entitlements.freeAiEnabled {
            return "免费版 · 升级 Pro 解锁 AI 能力"
        }
        return "免费版 · 升级 Pro 解锁更多权益"
    }

    private var actionBadge: String? {
        guard let subscriptions else { return nil }
        if isGracePeriod { return "去处理" }
        return subscriptions.isPro ? "查看权益" : "升级 Pro"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack {
                Text("食不食会员")
                    .font(AppTypography.membershipEditorialTitle)
                    .tracking(2)
                Spacer()
                Image("BrandNavigationBadge")
                    .resizable()
                    .scaledToFit()
                    .frame(width: AppIconSize.display, height: AppIconSize.display)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(gold)

            VStack(alignment: .leading, spacing: 5) {
                if let name {
                    Text(name)
                        .appTypography(.bodyEmphasized)
                        .foregroundStyle(AppColor.textInverse)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .appTypography(.callout)
                            .foregroundStyle(AppColor.textInverse.opacity(0.8))
                    }
                    if let shortId, !shortId.isEmpty {
                        Button {
                            onCopyShortId?()
                        } label: {
                            HStack(spacing: AppSpacing.xxSmall) {
                                Text(verbatim: "ID: \(shortId)")
                                    .appTypography(.caption)
                                    .monospacedDigit()
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 11, weight: .medium))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(AppColor.textInverse.opacity(0.75))
                            .padding(.top, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("ID \(shortId)")
                        .accessibilityHint("复制 ID")
                        .accessibilityIdentifier("settings-membership-short-id")
                    }
                }
            }
            .accessibilityIdentifier("settings-auth-account")

            HStack(alignment: .center, spacing: AppSpacing.small) {
                Text(verbatim: statusText)
                    .appTypography(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(isGracePeriod ? AppColor.statusWarning : gold)
                    .lineLimit(2)
                    .accessibilityIdentifier("settings-membership-status")

                Spacer(minLength: AppSpacing.xSmall)

                if let actionBadge {
                    Button(action: onTap) {
                        HStack(spacing: AppSpacing.xxSmall) {
                            Text(verbatim: actionBadge)
                                .font(AppTypography.microLabel(size: 12, weight: .semibold))
                            AppIconView(
                                icon: .disclosure,
                                size: 12,
                                isDecorative: true,
                                tint: AppColor.textPrimary
                            )
                        }
                        .foregroundStyle(AppColor.textPrimary)
                        .padding(.horizontal, AppSpacing.small)
                        .padding(.vertical, AppSpacing.xxSmall + 2)
                        .background(gold, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-membership-card-action")
                }
            }
        }
        .padding(AppSpacing.medium)
        .background {
            ZStack {
                LinearGradient(
                    colors: AppColor.membershipCardGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Canvas { context, size in
                    for index in 0..<24 {
                        let step = CGFloat(index)
                        let rect = CGRect(
                            x: size.width * 0.54 + step * 4,
                            y: -size.height * 0.4 + step * 3,
                            width: size.width * 0.72,
                            height: size.height * 1.65
                        )
                        context.stroke(Path(ellipseIn: rect), with: .color(gold.opacity(0.27)), lineWidth: 0.6)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.card - 3, style: .continuous)
                .strokeBorder(gold.opacity(0.32), lineWidth: 0.7)
                .padding(AppSpacing.xxSmall)
                .allowsHitTesting(false)
        }
        .contentShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .onTapGesture {
            if subscriptions != nil {
                onTap()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-membership-card")
    }
}

struct SettingsMembershipSection: View {
    let subscriptions: SubscriptionManager
    let onOpenPaywall: () -> Void
    let onManageSubscriptions: () -> Void

    var body: some View {
        Section {
            if subscriptions.entitlements?.status == "grace_period" {
                gracePeriodRow
                    .listRowBackground(AppColor.statusWarning.opacity(0.08))
            }

            quotaRow
                .listRowBackground(AppColor.surfaceCanvas)

            if subscriptions.isPro {
                if let renewalSummary = subscriptionRenewalSummary(for: subscriptions.entitlements) {
                    HStack(spacing: AppSpacing.small) {
                        AppIconView(icon: .sealCheck, size: AppIconSize.regular, isDecorative: true, tint: AppColor.brandPrimary)
                            .frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("订阅与续订状态")
                                .appTypography(.controlLabel)
                                .foregroundStyle(AppColor.textPrimary)
                            Text(verbatim: renewalSummary)
                                .appTypography(.caption)
                                .foregroundStyle(AppColor.textSecondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: AppTouchTarget.minimum)
                    .listRowBackground(AppColor.surfaceCanvas)
                }

                AppSettingsRow(icon: .starFour, title: "会员权益详情", action: onOpenPaywall)
                    .accessibilityIdentifier("settings-membership-details")
                    .listRowBackground(AppColor.surfaceCanvas)

                AppSettingsRow(icon: .settings, title: "管理订阅", action: onManageSubscriptions)
                    .accessibilityIdentifier("settings-manage-subscriptions")
                    .listRowBackground(AppColor.surfaceCanvas)
            } else {
                AppSettingsRow(icon: .starFour, title: "升级食不食 Pro", action: onOpenPaywall)
                    .accessibilityIdentifier("settings-upgrade-pro")
                    .listRowBackground(AppColor.surfaceCanvas)
            }
        } header: {
            Text("会员与 AI 额度")
                .appTypography(.sectionLabel)
                .foregroundStyle(AppColor.textSecondary)
        } footer: {
            VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                Text("自动续订订阅可通过系统「设置 > Apple ID > 订阅」随时取消，取消后已记录的食谱、食记与照片永久保留。")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textMuted)
                HStack(spacing: AppSpacing.small) {
                    Link("用户协议", destination: MembershipLegalLinks.termsURL)
                    Text("·").foregroundStyle(AppColor.textMuted)
                    Link("隐私政策", destination: MembershipLegalLinks.privacyURL)
                }
                .appTypography(.caption)
                .tint(AppColor.textSecondary)
            }
            .padding(.top, AppSpacing.xxSmall)
        }
    }

    private var gracePeriodRow: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            HStack(alignment: .top, spacing: AppSpacing.xSmall) {
                AppIconView(icon: .sealWarning, size: AppIconSize.small, isDecorative: true, tint: AppColor.statusWarning)
                Text("扣款异常，当前处于宽限期，请尽快检查 Apple ID 付款方式以免权益中断。")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: onManageSubscriptions) {
                Text("前往管理订阅")
                    .appTypography(.buttonLabel, lineSpacing: 0)
                    .foregroundStyle(AppColor.statusWarning)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("settings-grace-manage")
        }
        .padding(.vertical, AppSpacing.xxSmall)
    }

    @ViewBuilder
    private var quotaRow: some View {
        let entitlements = subscriptions.entitlements
        if !subscriptions.isPro, entitlements?.freeAiEnabled == false {
            VStack(alignment: .leading, spacing: AppSpacing.small) {
                HStack(spacing: AppSpacing.xSmall) {
                    AppIconView(icon: .nutritionAnalysis, size: AppIconSize.small, isDecorative: true, tint: AppColor.brandPrimary)
                    Text("升级 Pro 解锁 AI 能力")
                        .appTypography(.controlLabel)
                        .foregroundStyle(AppColor.textPrimary)
                }
                Text("当前账号暂未开放免费 AI 额度；已有食谱、食记与照片仍可正常查看和编辑。")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
                Button(action: onOpenPaywall) {
                    Text("查看 Pro 会员方案")
                        .appTypography(.buttonLabel, lineSpacing: 0)
                        .foregroundStyle(AppColor.brandPrimary)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("settings-free-ai-disabled-upgrade")
            }
            .padding(.vertical, AppSpacing.xxSmall)
            .accessibilityIdentifier("settings-quota-row")
        } else if let usage = subscriptions.usage {
            let progressBar = MembershipQuotaProgressBar(remaining: usage.remaining, limit: usage.limit)

            VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: usage.isTrial ? "试用期剩余 AI 额度" : "本月剩余 AI 额度")
                        .appTypography(.controlLabel)
                        .foregroundStyle(AppColor.textPrimary)
                    Spacer()
                    Text(verbatim: "\(usage.remaining) / \(usage.limit)")
                        .appTypography(.quantity, lineSpacing: 0)
                        .monospacedDigit()
                        .foregroundStyle(progressBar.tintColor)
                        .accessibilityIdentifier("settings-quota-remaining")
                }

                progressBar

                HStack(spacing: AppSpacing.xSmall) {
                    Text(verbatim: "将于 \(MembershipFormatting.resetDate(usage.resetsAt)) 重置")
                        .appTypography(.caption)
                        .foregroundStyle(AppColor.textSecondary)

                    if usage.bonusLimit > 0 {
                        Text(verbatim: "· 含首月加成 +\(usage.bonusLimit)")
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.brandPrimary)
                    }
                }

                if usage.activeRecipeJobs > 0 {
                    Text(verbatim: "当前有 \(usage.activeRecipeJobs) 道食谱正在整理中")
                        .appTypography(.caption)
                        .foregroundStyle(AppColor.textMuted)
                }

                if subscriptions.isStale {
                    HStack(spacing: AppSpacing.xSmall) {
                        Text("额度数据可能不是最新")
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.textMuted)
                        Spacer()
                        Button {
                            Task { await subscriptions.refresh() }
                        } label: {
                            HStack(spacing: AppSpacing.xxSmall) {
                                if subscriptions.isRefreshing {
                                    ProgressView().controlSize(.mini)
                                }
                                Text("刷新")
                                    .appTypography(.caption)
                                    .foregroundStyle(AppColor.brandPrimary)
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(subscriptions.isRefreshing)
                        .accessibilityIdentifier("settings-quota-refresh")
                    }
                }
            }
            .padding(.vertical, AppSpacing.xxSmall)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("settings-quota-row")
        } else if subscriptions.isRefreshing {
            HStack(spacing: AppSpacing.small) {
                ProgressView().controlSize(.small)
                Text("正在获取权益与 AI 额度…")
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
            }
            .frame(minHeight: AppTouchTarget.minimum)
            .accessibilityIdentifier("settings-quota-loading")
        } else {
            HStack(spacing: AppSpacing.small) {
                Text("暂时无法获取 AI 额度")
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("重试") {
                    Task { await subscriptions.refresh() }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(AppColor.brandPrimary)
                .accessibilityIdentifier("settings-quota-retry")
            }
            .frame(minHeight: AppTouchTarget.minimum)
            .accessibilityIdentifier("settings-quota-unavailable")
        }
    }

    private func subscriptionRenewalSummary(for entitlements: EntitlementSnapshot?) -> String? {
        guard let entitlements else { return nil }
        if entitlements.status == "grace_period" {
            if let grace = entitlements.gracePeriodExpiresAt ?? entitlements.expiresAt {
                return "宽限期截止至 \(MembershipFormatting.expiryDate(grace))"
            }
            return "当前处于扣款宽限期"
        }
        guard let expiresAt = entitlements.expiresAt else { return nil }
        let dateText = MembershipFormatting.expiryDate(expiresAt)
        switch entitlements.autoRenewStatus {
        case true:
            return entitlements.isTrial
                ? "试用期将于 \(dateText) 结束并自动续订"
                : "已开启自动续订，下次续订 \(dateText)"
        case false:
            return "已关闭自动续订，权益有效期至 \(dateText)"
        case nil:
            return "权益有效期至 \(dateText)"
        }
    }
}
