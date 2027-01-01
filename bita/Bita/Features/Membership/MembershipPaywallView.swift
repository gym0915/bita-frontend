/**
 * [INPUT]: 依赖 SwiftUI、StoreKit、SubscriptionManager、MembershipSupport、MembershipPaywallSections、AppSession 与 Core/DesignSystem 令牌及组件。
 * [OUTPUT]: 提供 MembershipPaywallView，覆盖加载、离线、未订阅、购买/验签中、取消、待审批、同步失败重试、试用中、正式已订阅与宽限期全状态。
 * [POS]: 会员订阅与权益展示页，由设置页与全场景转化提示弹出；所有价格、试用周期、基础额度与活动券余额均实时读取 StoreKit 与服务端快照。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import StoreKit
import SwiftUI

struct MembershipPaywallView: View {
    var contextMessage: String? = nil

    @Environment(SubscriptionManager.self) private var subscriptions
    @Environment(AppSession.self) private var session: AppSession?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var openedWhilePro = false
    @State private var didCaptureInitialTier = false
    @State private var showsManageSubscriptions = false
    @State private var presentedLegalDocument: LegalDocumentKind?

    var body: some View {
        @Bindable var boundSubscriptions = subscriptions

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: AppSpacing.large) {
                    if isGracePeriod {
                        gracePeriodBanner
                    }

                    if let contextMessage, !contextMessage.isEmpty, !subscriptions.isPro {
                        contextBanner(message: contextMessage)
                    }

                    MembershipHeroCard(
                        statusTag: heroStatusTag,
                        headline: heroHeadline,
                        subtitle: heroSubtitle
                    )

                    if subscriptions.isPro {
                        activeMembershipSection
                    } else {
                        planSelectionSection(selectedPlan: $boundSubscriptions.selectedPlan)
                    }

                    MembershipBenefitsCard(
                        entitlements: entitlements,
                        isPro: subscriptions.isPro
                    )

                    MembershipTrustBaselineCard()

                    if !subscriptions.isPro {
                        legalDisclosureText
                    }
                }
                .padding(.horizontal, AppSpacing.large)
                .padding(.top, AppSpacing.small)
                .padding(.bottom, AppSpacing.xLarge)
            }
            .scrollIndicators(.hidden)
            .background(AppPaperTextureBackground())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomActionBar
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        AppIconView(
                            icon: .close,
                            size: AppIconSize.small,
                            isDecorative: true,
                            tint: AppColor.textSecondary
                        )
                        .frame(width: 32, height: 32)
                        .background(AppColor.surfaceSubtle, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(subscriptions.operation.isBusy)
                    .accessibilityLabel("icon.close.label")
                    .accessibilityIdentifier("membership-paywall-close")
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .interactiveDismissDisabled(subscriptions.operation.isBusy)
            .manageSubscriptionsSheet(isPresented: $showsManageSubscriptions)
            .sheet(item: $presentedLegalDocument) { kind in
                LegalDocumentSheet(kind: kind)
            }
            .onAppear {
                if !didCaptureInitialTier {
                    didCaptureInitialTier = true
                    openedWhilePro = subscriptions.isPro
                }
            }
            .task {
                async let loadTask: () = subscriptions.loadProducts()
                async let refreshTask: () = subscriptions.refresh()
                _ = await (loadTask, refreshTask)
            }
            .onChange(of: subscriptions.operation) { _, operation in
                handleOperationTransition(operation)
            }
            .onChange(of: subscriptions.isPro) { _, isPro in
                if !openedWhilePro, isPro, subscriptions.operation == .succeeded {
                    session?.emitFeedback(.success)
                    dismiss()
                }
            }
            .onChange(of: subscriptions.prompt?.id) { _, _ in
                if subscriptions.isPro, subscriptions.prompt?.upgradeRequired == true {
                    subscriptions.prompt = nil
                }
            }
        }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(AppRadius.sheet)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("membership-paywall-screen")
    }

    // =========================================================================
    // 状态派生与结果响应
    // =========================================================================

    private var entitlements: EntitlementSnapshot? { subscriptions.entitlements }
    private var usage: UsageSnapshot? { subscriptions.usage }
    private var isGracePeriod: Bool { entitlements?.status == "grace_period" }
    private var isTrialActive: Bool { subscriptions.isPro && entitlements?.isTrial == true }

    private var heroStatusTag: String? {
        if isGracePeriod { return "宽限期" }
        if isTrialActive { return "免费试用中" }
        if subscriptions.isPro { return "已订阅" }
        return nil
    }

    private var heroHeadline: String {
        if isTrialActive { return "Pro 免费试用已开启" }
        if subscriptions.isPro { return "感谢支持食不食" }
        return "把做饭与记录，交给更从容的节奏"
    }

    private var heroSubtitle: String {
        if isTrialActive { return "尽情体验多道食谱整理、完整营养趋势与全系列餐盘器皿" }
        if subscriptions.isPro { return "你的全部 Pro 权益已生效，随时可在系统订阅中灵活管理" }
        return "AI 智能整理、高效率连拍识图、完整营养复盘与全系列限定餐盘"
    }

    private func handleOperationTransition(_ operation: SubscriptionManager.Operation) {
        switch operation {
        case .succeeded:
            if !openedWhilePro && subscriptions.isPro {
                session?.emitFeedback(.success)
                dismiss()
            }
        case .failed:
            session?.emitFeedback(.warning)
        case .pending:
            session?.emitFeedback(.selection)
        case .idle, .purchasing, .restoring, .verifying:
            break
        }
    }

    // =========================================================================
    // 顶部宽限期告警与场景上下文提示
    // =========================================================================

    private var gracePeriodBanner: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            HStack(alignment: .top, spacing: AppSpacing.small) {
                AppIconView(icon: .sealWarning, size: AppIconSize.regular, isDecorative: true, tint: AppColor.statusWarning)
                Text("扣款异常，当前处于宽限期，请尽快检查 Apple ID 付款方式以免权益中断")
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                showsManageSubscriptions = true
            } label: {
                HStack(spacing: AppSpacing.xxSmall) {
                    Text("管理订阅")
                        .appTypography(.buttonLabel, lineSpacing: 0)
                    AppIconView(icon: .disclosure, size: AppIconSize.small, isDecorative: true, tint: AppColor.statusWarning)
                }
                .foregroundStyle(AppColor.statusWarning)
                .frame(minHeight: AppTouchTarget.minimum)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("membership-grace-manage-button")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.regular)
        .background(
            AppColor.statusWarning.opacity(0.10),
            in: RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
                .strokeBorder(AppColor.statusWarning.opacity(0.32), lineWidth: AppBorder.standard)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("membership-grace-banner")
    }

    private func contextBanner(message: String) -> some View {
        HStack(spacing: AppSpacing.small) {
            AppIconView(icon: .starFour, size: AppIconSize.small, isDecorative: true, tint: AppColor.brandPrimary)
            Text(verbatim: message)
                .appTypography(.callout)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, AppSpacing.regular)
        .padding(.vertical, AppSpacing.small)
        .background(
            AppColor.brandPrimary.opacity(0.07),
            in: RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
                .strokeBorder(AppColor.brandPrimary.opacity(0.18), lineWidth: AppBorder.hairline)
        }
    }

    // =========================================================================
    // 已订阅 / 试用中状态卡
    // =========================================================================

    private var activeMembershipSection: some View {
        AppSurface(role: .raised) {
            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: isTrialActive ? "当前状态" : "当前方案")
                        .appTypography(.sectionLabel)
                        .foregroundStyle(AppColor.textSecondary)
                    Spacer()
                    if subscriptions.isRefreshing {
                        ProgressView().controlSize(.mini)
                    }
                }

                VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                    Text(verbatim: activePlanHeading)
                        .appTypography(.bodyEmphasized)
                        .foregroundStyle(AppColor.textPrimary)

                    if let expiryLine = activeExpiryLine {
                        Text(verbatim: expiryLine)
                            .appTypography(.callout)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }

                if let usage {
                    let progressBar = MembershipQuotaProgressBar(remaining: usage.remaining, limit: usage.limit)
                    Divider().overlay(AppColor.borderSubtle)

                    VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                        HStack {
                            Text(verbatim: "可用 AI 次数")
                                .appTypography(.controlLabel)
                                .foregroundStyle(AppColor.textPrimary)
                            Spacer()
                            Text(verbatim: "\(usage.remaining) / \(usage.limit)")
                                .appTypography(.quantity, lineSpacing: 0)
                                .monospacedDigit()
                                .foregroundStyle(progressBar.tintColor)
                        }

                        progressBar

                        Text(verbatim: MembershipFormatting.quotaCaption(
                                usage,
                                graceUntil: entitlements?.status == "grace_period" ? entitlements?.gracePeriodExpiresAt : nil
                            ))
                            .appTypography(.caption)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
            }
            .padding(AppSpacing.medium)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("membership-active-card")
    }

    private var activePlanHeading: String {
        let planName = MembershipFormatting.planTitle(for: entitlements?.productId, products: subscriptions.products)
        return isTrialActive ? "Pro 免费试用中 · \(planName)" : planName
    }

    private var activeExpiryLine: String? {
        if isGracePeriod, let graceDate = entitlements?.gracePeriodExpiresAt ?? entitlements?.expiresAt {
            return "宽限期截止：\(MembershipFormatting.expiryDate(graceDate))"
        }
        guard let expiresAt = entitlements?.expiresAt else { return nil }
        let dateText = MembershipFormatting.expiryDate(expiresAt)
        if isTrialActive {
            return entitlements?.autoRenewStatus == false
                ? "试用期将于 \(dateText) 结束，已关闭自动续订"
                : "试用期结束后将于 \(dateText) 自动续订"
        }
        switch entitlements?.autoRenewStatus {
        case true: return "将于 \(dateText) 自动续订"
        case false: return "将于 \(dateText) 到期，已关闭自动续订"
        case nil: return "有效期至 \(dateText)"
        }
    }

    // =========================================================================
    // 方案选择区（加载骨架 / 失败重试 / 年卡与月卡）
    // =========================================================================

    @ViewBuilder
    private func planSelectionSection(selectedPlan: Binding<SubscriptionManager.Plan>) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            Text("选择订阅方案")
                .appTypography(.sectionLabel)
                .foregroundStyle(AppColor.textSecondary)

            switch subscriptions.catalog {
            case .idle, .loading:
                catalogLoadingSkeleton
            case .failed:
                catalogFailedCard
            case .loaded:
                VStack(spacing: AppSpacing.small) {
                    ForEach(SubscriptionManager.Plan.allCases, id: \.self) { plan in
                        if let product = subscriptions.products[plan] {
                            MembershipPlanCard(
                                plan: plan,
                                product: product,
                                trialEligible: subscriptions.trialEligible,
                                trialQuota: entitlements?.limits.trialAiQuota,
                                isSelected: selectedPlan.wrappedValue == plan,
                                isDisabled: subscriptions.operation.isBusy
                            ) {
                                guard !subscriptions.operation.isBusy else { return }
                                session?.emitFeedback(.selection)
                                withAnimation(AppMotion.feedback(reduceMotion: reduceMotion)) {
                                    selectedPlan.wrappedValue = plan
                                }
                            }
                        }
                    }
                }
            }

            operationStatusBanner
        }
    }

    private var catalogLoadingSkeleton: some View {
        AppSkeletonSweep { progress in
            VStack(spacing: AppSpacing.small) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: AppSpacing.small) {
                        RoundedRectangle(cornerRadius: AppRadius.controlSmall, style: .continuous)
                            .fill(AppColor.surfaceSubtle)
                            .frame(width: 120, height: 18)
                        RoundedRectangle(cornerRadius: AppRadius.controlSmall, style: .continuous)
                            .fill(AppColor.surfaceSubtle)
                            .frame(width: 190, height: 14)
                    }
                    .padding(AppSpacing.regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .appSkeletonShimmer(progress: progress)
                    .background(AppColor.surfaceRaised, in: RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
                            .strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
                    }
                }
            }
        }
        .accessibilityLabel("common.loading")
        .accessibilityIdentifier("membership-catalog-loading")
    }

    private var catalogFailedCard: some View {
        AppSurface(role: .raised) {
            VStack(spacing: AppSpacing.regular) {
                AppIconView(icon: .warning, size: AppIconSize.expressive, isDecorative: true, tint: AppColor.statusWarning)
                    .frame(width: 44, height: 44)
                    .background(AppColor.statusWarning.opacity(0.10), in: Circle())

                Text("无法连接 App Store，请检查网络后重试")
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
                    .multilineTextAlignment(.center)

                AppButton(role: .secondary, background: .paper, fillsWidth: false) {
                    Task { await subscriptions.loadProducts() }
                } label: {
                    HStack(spacing: AppSpacing.xSmall) {
                        AppIconView(icon: .retry, size: AppIconSize.small, isDecorative: true)
                        Text("重新加载")
                    }
                }
                .accessibilityIdentifier("membership-catalog-reload")
            }
            .frame(maxWidth: .infinity)
            .padding(AppSpacing.large)
        }
        .accessibilityIdentifier("membership-catalog-failed")
    }

    @ViewBuilder
    private var operationStatusBanner: some View {
        switch subscriptions.operation {
        case .pending:
            HStack(alignment: .top, spacing: AppSpacing.small) {
                AppIconView(icon: .warning, size: AppIconSize.small, isDecorative: true, tint: AppColor.statusWarning)
                Text("购买已提交，等待家长或系统审批通过后自动生效")
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.regular)
            .background(
                AppColor.statusWarning.opacity(0.10),
                in: RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
            )
            .accessibilityIdentifier("membership-operation-pending")

        case .failed(let message):
            VStack(alignment: .leading, spacing: AppSpacing.small) {
                HStack(alignment: .top, spacing: AppSpacing.small) {
                    AppIconView(icon: .error, size: AppIconSize.small, isDecorative: true, tint: AppColor.statusError)
                    Text(verbatim: message)
                        .appTypography(.callout)
                        .foregroundStyle(AppColor.statusError)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: AppSpacing.regular) {
                    Button {
                        Task { await subscriptions.retryUnfinished() }
                    } label: {
                        Text("重试同步")
                            .appTypography(.buttonLabel, lineSpacing: 0)
                            .foregroundStyle(AppColor.brandPrimary)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.plain)
                    .disabled(subscriptions.operation.isBusy)
                    .accessibilityIdentifier("membership-retry-unfinished")

                    Button {
                        Task { await subscriptions.restore() }
                    } label: {
                        Text("恢复购买")
                            .appTypography(.buttonLabel, lineSpacing: 0)
                            .foregroundStyle(AppColor.textSecondary)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.plain)
                    .disabled(subscriptions.operation.isBusy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(AppSpacing.regular)
            .background(
                AppColor.statusError.opacity(0.08),
                in: RoundedRectangle(cornerRadius: AppRadius.controlRegular, style: .continuous)
            )
            .accessibilityIdentifier("membership-operation-error")

        case .idle, .purchasing, .restoring, .verifying, .succeeded:
            EmptyView()
        }
    }

    // =========================================================================
    // 自动续订条款说明与底部固定操作栏
    // =========================================================================

    private var legalDisclosureText: some View {
        Text(verbatim: autoRenewDisclosure)
            .appTypography(.caption)
            .foregroundStyle(AppColor.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var autoRenewDisclosure: String {
        let base = "确认订阅后将通过你的 Apple ID 账户扣款。订阅将在当前周期结束前 24 小时内自动续订，你可随时前往系统「设置 > Apple ID > 订阅」关闭自动续订。"
        guard let product = subscriptions.selectedProduct else { return base }
        let priceWithCycle = MembershipFormatting.formattedPriceWithCycle(for: product)
        if let offer = subscriptions.trialOffer {
            let periodText = MembershipFormatting.periodDescription(offer.period)
            return "\(periodText)免费试用结束前至少 24 小时取消不会产生费用；到期后将按 \(priceWithCycle) 自动续订。\(base)"
        }
        return "所选方案价格为 \(priceWithCycle)。\(base)"
    }

    private var bottomActionBar: some View {
        VStack(spacing: AppSpacing.small) {
            if subscriptions.isPro {
                AppButton(role: .primary, background: .brand) {
                    showsManageSubscriptions = true
                } label: {
                    Text("管理订阅")
                }
                .accessibilityIdentifier("membership-manage-subscriptions")
            } else {
                AppButton(
                    role: .primary,
                    background: .brand,
                    isLoading: subscriptions.operation.isBusy
                ) {
                    Task { await subscriptions.purchase() }
                } label: {
                    Text(verbatim: primaryButtonTitle)
                }
                .disabled(
                    subscriptions.operation.isBusy
                        || subscriptions.catalog != .loaded
                        || subscriptions.selectedProduct == nil
                )
                .accessibilityIdentifier("membership-purchase-button")
            }

            HStack(spacing: AppSpacing.small) {
                if !subscriptions.isPro {
                    Button {
                        Task { await subscriptions.restore() }
                    } label: {
                        Text("恢复购买")
                            .appTypography(.caption, lineSpacing: 0)
                            .foregroundStyle(AppColor.textSecondary)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(.plain)
                    .disabled(subscriptions.operation.isBusy)
                    .accessibilityIdentifier("membership-restore-button")

                    legalSeparator
                }

                Button {
                    presentedLegalDocument = .terms
                } label: {
                    Text("用户协议")
                        .appTypography(.caption, lineSpacing: 0)
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("membership-terms-link")

                legalSeparator

                Button {
                    presentedLegalDocument = .privacy
                } label: {
                    Text("隐私政策")
                        .appTypography(.caption, lineSpacing: 0)
                        .foregroundStyle(AppColor.textSecondary)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("membership-privacy-link")
            }
        }
        .padding(.horizontal, AppSpacing.large)
        .padding(.top, AppSpacing.regular)
        .padding(.bottom, AppSpacing.regular)
        .frame(maxWidth: .infinity)
        .background(AppColor.surfaceCanvas)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(AppColor.borderSubtle.opacity(0.75))
                .frame(height: AppBorder.hairline)
        }
    }

    private var primaryButtonTitle: String {
        switch subscriptions.operation {
        case .purchasing: return "正在连接 App Store…"
        case .verifying: return "正在同步会员权益…"
        case .restoring: return "正在恢复购买…"
        default: return MembershipFormatting.primaryTrialLabel(for: subscriptions.trialOffer)
        }
    }

    private var legalSeparator: some View {
        Text("·")
            .appTypography(.caption, lineSpacing: 0)
            .foregroundStyle(AppColor.textMuted)
            .accessibilityHidden(true)
    }
}
