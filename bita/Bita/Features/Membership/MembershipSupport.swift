/**
 * [INPUT]: 依赖 Foundation、StoreKit 与 Core/Billing 的权益和订阅模型。
 * [OUTPUT]: 提供 MembershipLegalLinks（协议与隐私外链）与 MembershipFormatting（日期、周期与方案动态格式化）。
 * [POS]: Features/Membership 与 Features/Settings 共用的合规链接与文案格式化工具，确保零硬编码价格与额度数字。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import StoreKit

// =============================================================================
// 协议与隐私外链（支持 Info.plist 覆盖，默认指向 bita.net.cn）
// =============================================================================

enum MembershipLegalLinks {
    static let defaultTermsURL = URL(string: "https://bita.net.cn/terms")!
    static let defaultPrivacyURL = URL(string: "https://bita.net.cn/privacy")!

    static var termsURL: URL {
        configuredURL(infoKey: "TermsOfServiceURL") ?? defaultTermsURL
    }

    static var privacyURL: URL {
        configuredURL(infoKey: "PrivacyPolicyURL") ?? defaultPrivacyURL
    }

    private static func configuredURL(infoKey: String) -> URL? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: infoKey) as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.scheme?.lowercased() == "https" else {
            return nil
        }
        return url
    }
}

// =============================================================================
// 动态日期、订阅周期与方案名称格式化
// =============================================================================

enum MembershipFormatting {
    private static let shanghaiTimeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = shanghaiTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let chineseDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = shanghaiTimeZone
        formatter.dateFormat = "yyyy年M月d日"
        return formatter
    }()

    static func resetDate(_ date: Date) -> String {
        isoDateFormatter.string(from: date)
    }

    static func expiryDate(_ date: Date) -> String {
        chineseDateFormatter.string(from: date)
    }

    /// 按 StoreKit 返回的真实试用周期动态生成时长描述（如 1 周 → "7 天"）。
    static func periodDescription(_ period: Product.SubscriptionPeriod) -> String {
        switch period.unit {
        case .day:
            return "\(period.value) 天"
        case .week:
            return "\(period.value * 7) 天"
        case .month:
            return "\(period.value) 个月"
        case .year:
            return "\(period.value) 年"
        @unknown default:
            return ""
        }
    }

    /// 按 StoreKit 返回的真实续订周期生成价格后缀（如 "/年"、"/月"）。
    static func billingCycleSuffix(_ period: Product.SubscriptionPeriod?) -> String {
        guard let period else { return "" }
        switch period.unit {
        case .day:
            return period.value == 1 ? "/天" : "/\(period.value) 天"
        case .week:
            return period.value == 1 ? "/周" : "/\(period.value) 周"
        case .month:
            return period.value == 1 ? "/月" : "/\(period.value) 个月"
        case .year:
            return period.value == 1 ? "/年" : "/\(period.value) 年"
        @unknown default:
            return ""
        }
    }

    static func formattedPriceWithCycle(for product: Product) -> String {
        let suffix = billingCycleSuffix(product.subscription?.subscriptionPeriod)
        return "\(product.displayPrice)\(suffix)"
    }

    static func planTitle(
        for productId: String?,
        products: [SubscriptionManager.Plan: Product]
    ) -> String {
        if let productId, let plan = SubscriptionManager.Plan(rawValue: productId) {
            if let displayName = products[plan]?.displayName, !displayName.isEmpty {
                return displayName
            }
            switch plan {
            case .yearly: return "Pro 年度"
            case .monthly: return "Pro 月度"
            }
        }
        return "食不食 Pro"
    }

    static func freeTrialOffer(for product: Product?, eligible: Bool) -> Product.SubscriptionOffer? {
        guard eligible,
              let offer = product?.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else {
            return nil
        }
        return offer
    }

    static func primaryTrialLabel(for offer: Product.SubscriptionOffer?) -> String {
        guard let offer else { return "立即订阅" }
        let span = periodDescription(offer.period)
        return span.isEmpty ? "开启免费试用" : "开启 \(span)免费试用"
    }
}
