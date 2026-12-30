/**
 * [INPUT]: 依赖 SwiftUI、StoreKit、SubscriptionManager、MembershipSupport 与 Core/DesignSystem 令牌及组件。
 * [OUTPUT]: 提供 MembershipQuotaProgressBar、MembershipHeroCard、MembershipPlanCard、MembershipBenefitsCard 与 MembershipTrustBaselineCard。
 * [POS]: 会员页与设置页共用的展示子模块，统一胡桃金标卡片、额度进度条、方案选择卡与数据永不锁死声明。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import StoreKit
import SwiftUI

// =============================================================================
// 通用 AI 额度进度条（会员页与设置页共用）
// =============================================================================

struct MembershipQuotaProgressBar: View {
    let remaining: Int
    let limit: Int

    var tintColor: Color {
        let ratio: Double = limit > 0 ? min(max(Double(remaining) / Double(limit), 0), 1) : 0
        if remaining == 0 { return AppColor.statusError }
        if ratio <= 0.2 { return AppColor.statusWarning }
        return AppColor.brandPrimary
    }

    var body: some View {
        let ratio: Double = limit > 0 ? min(max(Double(remaining) / Double(limit), 0), 1) : 0
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AppColor.surfaceSubtle)
                Capsule()
                    .fill(tintColor)
                    .frame(width: max(ratio > 0 ? 6 : 0, geometry.size.width * ratio))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// =============================================================================
// 会员页胡桃金标头图卡
// =============================================================================

struct MembershipHeroCard: View {
    let statusTag: String?
    let headline: String
    let subtitle: String

    private let gold = AppColor.membershipGold

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.medium) {
            HStack(alignment: .center) {
                HStack(spacing: AppSpacing.xSmall) {
                    Text("食不食 Pro")
                        .font(AppTypography.membershipEditorialTitle)
                        .tracking(1.5)
                        .foregroundStyle(gold)

                    if let statusTag {
                        Text(verbatim: statusTag)
                            .font(AppTypography.microLabel(size: 11, weight: .semibold))
                            .foregroundStyle(AppColor.textPrimary)
                            .padding(.horizontal, AppSpacing.xSmall)
                            .padding(.vertical, AppSpacing.xxSmall)
                            .background(gold, in: Capsule())
                    }
                }

                Spacer(minLength: AppSpacing.small)

                Image("BrandNavigationBadge")
                    .resizable()
                    .scaledToFit()
                    .frame(width: AppIconSize.display, height: AppIconSize.display)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                Text(verbatim: headline)
                    .appTypography(.title)
                    .foregroundStyle(AppColor.textInverse)
                    .fixedSize(horizontal: false, vertical: true)

                Text(verbatim: subtitle)
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textInverse.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(AppSpacing.medium)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                LinearGradient(
                    colors: AppColor.membershipCardGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Canvas { context, size in
                    for index in 0..<20 {
                        let step = CGFloat(index)
                        let rect = CGRect(
                            x: size.width * 0.56 + step * 4,
                            y: -size.height * 0.35 + step * 3,
                            width: size.width * 0.70,
                            height: size.height * 1.65
                        )
                        context.stroke(Path(ellipseIn: rect), with: .color(gold.opacity(0.24)), lineWidth: 0.6)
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
        .appShadow(.surfaceFloating)
    }
}

// =============================================================================
// 订阅方案选择卡（动态读取 StoreKit displayPrice 与 introductoryOffer）
// =============================================================================

struct MembershipPlanCard: View {
    let plan: SubscriptionManager.Plan
    let product: Product
    let trialEligible: Bool
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        let introOffer = plan == .yearly
            ? MembershipFormatting.freeTrialOffer(for: product, eligible: trialEligible)
            : nil
        let cyclePrice = MembershipFormatting.formattedPriceWithCycle(for: product)
        let subtitle: String = if let introOffer {
            "\(MembershipFormatting.periodDescription(introOffer.period))免费试用，随后 \(cyclePrice)"
        } else if plan == .yearly {
            "按年自动续订，随时可在系统设置取消"
        } else {
            "按月自动续订，随时可在系统设置取消"
        }

        let badgeText: String? = if let introOffer {
            "\(MembershipFormatting.periodDescription(introOffer.period))免费试用"
        } else if plan == .yearly {
            "主推方案"
        } else {
            nil
        }

        Button(action: action) {
            HStack(alignment: .center, spacing: AppSpacing.regular) {
                selectionIndicator

                VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                    HStack(spacing: AppSpacing.xSmall) {
                        Text(verbatim: product.displayName.isEmpty ? (plan == .yearly ? "Pro 年度" : "Pro 月度") : product.displayName)
                            .appTypography(.bodyEmphasized, lineSpacing: 0)
                            .foregroundStyle(AppColor.textPrimary)

                        if let badgeText {
                            Text(verbatim: badgeText)
                                .font(AppTypography.microLabel(size: 11, weight: .semibold))
                                .foregroundStyle(AppColor.textInverse)
                                .padding(.horizontal, AppSpacing.xSmall)
                                .padding(.vertical, 3)
                                .background(AppColor.brandPrimary, in: Capsule())
                        }
                    }

                    Text(verbatim: subtitle)
                        .appTypography(.caption)
                        .foregroundStyle(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: AppSpacing.xSmall)

                Text(verbatim: cyclePrice)
                    .appTypography(.bodyEmphasized, lineSpacing: 0)
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? AppColor.brandPrimary : AppColor.textPrimary)
                    .lineLimit(1)
            }
            .padding(AppSpacing.regular)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
            .background(
                isSelected ? AppColor.brandPrimary.opacity(0.06) : AppColor.surfaceRaised,
                in: RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
                    .strokeBorder(
                        isSelected ? AppColor.brandPrimary : AppColor.borderSubtle,
                        lineWidth: isSelected ? AppBorder.emphasized : AppBorder.standard
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("membership-plan-\(plan == .yearly ? "yearly" : "monthly")")
    }

    private var selectionIndicator: some View {
        ZStack {
            Circle()
                .strokeBorder(
                    isSelected ? AppColor.brandPrimary : AppColor.borderSubtle,
                    lineWidth: isSelected ? AppBorder.emphasized : AppBorder.standard
                )
                .frame(width: 22, height: 22)

            if isSelected {
                Circle()
                    .fill(AppColor.brandPrimary)
                    .frame(width: 22, height: 22)
                AppIconView(icon: .check, size: 12, isDecorative: true, tint: AppColor.textInverse)
            }
        }
        .accessibilityHidden(true)
    }
}

// =============================================================================
// 三大权益说明卡与数据永不锁死声明
// =============================================================================

struct MembershipBenefitsCard: View {
    let entitlements: EntitlementSnapshot?
    let isPro: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            Text("Pro 会员权益")
                .appTypography(.sectionLabel)
                .foregroundStyle(AppColor.textSecondary)

            AppSurface(role: .raised) {
                VStack(spacing: 0) {
                    benefitRow(
                        icon: .nutritionAnalysis,
                        title: "AI 智能额度与语音调整",
                        detail: aiBenefitDescription
                    )
                    benefitDivider
                    benefitRow(
                        icon: .recipes,
                        title: "高效入谱、连拍与完整趋势",
                        detail: efficiencyBenefitDescription
                    )
                    benefitDivider
                    benefitRow(
                        icon: .palette,
                        title: "限定餐盘美学皮肤",
                        detail: "基础餐盘随时可用，Pro 全部解锁全部限定器皿并持续上新"
                    )
                }
                .padding(.vertical, AppSpacing.xSmall)
            }
        }
    }

    private var aiBenefitDescription: String {
        if let entitlements {
            if !entitlements.freeAiEnabled && !isPro {
                return "升级 Pro 解锁 AI 食谱整理、食记拍照识图与不限次语音分量调整"
            }
            if isPro {
                return "畅享高额度 AI 食谱整理、食记拍照识图，以及不限次语音分量调整"
            }
            let base = entitlements.limits.monthlyAiQuota
            let bonus = entitlements.limits.firstMonthBonusQuota
            let currentNote = bonus > 0
                ? "当前方案每月 \(base) 次（首月另赠 \(bonus) 次）"
                : "当前方案每月 \(base) 次"
            return "\(currentNote)；升级 Pro 享更高月度 AI 额度与不限次语音调整"
        }
        return "畅享高额度 AI 食谱整理、拍照识图与不限次语音分量调整"
    }

    private var efficiencyBenefitDescription: String {
        if let limits = entitlements?.limits, !isPro {
            return "突破当前单次选择 \(limits.maxRecipeSelectionCount) 道食谱与连拍 \(limits.maxMealPhotoBurstCount) 张上限，并解锁完整周期营养趋势"
        }
        return "支持一次勾选并同时整理多道食谱、单次连拍更多菜品，并完整查看周趋势与营养复盘"
    }

    private var benefitDivider: some View {
        Rectangle()
            .fill(AppColor.borderSubtle.opacity(0.75))
            .frame(height: AppBorder.hairline)
            .padding(.leading, AppSpacing.medium + 36 + AppSpacing.small)
            .padding(.trailing, AppSpacing.medium)
    }

    private func benefitRow(icon: AppIcon, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: AppSpacing.small) {
            AppIconView(icon: icon, size: AppIconSize.regular, isDecorative: true, tint: AppColor.brandPrimary)
                .frame(width: 36, height: 36)
                .background(AppColor.brandPrimary.opacity(0.08), in: Circle())

            VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                Text(verbatim: title)
                    .appTypography(.bodyEmphasized)
                    .foregroundStyle(AppColor.textPrimary)
                Text(verbatim: detail)
                    .appTypography(.callout)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, AppSpacing.medium)
        .padding(.vertical, AppSpacing.regular)
    }
}

struct MembershipTrustBaselineCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.small) {
            AppIconView(
                icon: .sealCheck,
                size: AppIconSize.regular,
                isDecorative: true,
                tint: AppColor.brandPrimary
            )
            VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                Text("数据永不锁死")
                    .appTypography(.controlLabel)
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColor.textPrimary)
                Text("随时取消订阅，已记录的食谱、食记、照片与历史餐盘永久保留并可正常查看和编辑。")
                    .appTypography(.caption)
                    .foregroundStyle(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppSpacing.regular)
        .background(
            AppColor.surfaceSubtle,
            in: RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
                .strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("membership-trust-baseline")
    }
}
