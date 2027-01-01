/**
 * [INPUT]: 依赖 Foundation、StoreKit 与 Core/Billing 的权益和订阅模型。
 * [OUTPUT]: 提供 MembershipLegalLinks（协议与隐私外链）与 MembershipFormatting（基础与活动券余额、日期、周期与方案格式化）。
 * [POS]: Features/Membership 与 Features/Settings 共用的合规链接与文案格式化工具，确保零硬编码价格与额度数字。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import StoreKit
import SwiftUI
import WebKit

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
// App 内置协议与隐私查看页（WKWebView 无地址栏，绝不向前端暴露 URL）
// =============================================================================

enum LegalDocumentKind: String, Identifiable, Sendable {
    case terms
    case privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .terms: "用户协议"
        case .privacy: "隐私政策"
        }
    }

    var url: URL {
        switch self {
        case .terms: MembershipLegalLinks.termsURL
        case .privacy: MembershipLegalLinks.privacyURL
        }
    }
}

struct LegalDocumentSheet: View {
    let kind: LegalDocumentKind
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var reloadToken = 0

    var body: some View {
        NavigationStack {
            ZStack {
                LegalDocumentWebView(
                    url: kind.url,
                    reloadToken: reloadToken,
                    isLoading: $isLoading,
                    loadFailed: $loadFailed
                )
                .ignoresSafeArea(edges: .bottom)

                if isLoading {
                    ProgressView()
                        .controlSize(.regular)
                } else if loadFailed {
                    VStack(spacing: AppSpacing.small) {
                        Text("文档加载失败，请检查网络后重试")
                            .appTypography(.callout)
                            .foregroundStyle(AppColor.textSecondary)
                        Button("重新加载") {
                            loadFailed = false
                            isLoading = true
                            reloadToken += 1
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppColor.brandPrimary)
                    }
                    .padding(AppSpacing.large)
                }
            }
            .background(AppColor.surfaceCanvas)
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct LegalDocumentWebView: UIViewRepresentable {
    let url: URL
    let reloadToken: Int
    @Binding var isLoading: Bool
    @Binding var loadFailed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(allowedHost: url.host?.lowercased(), isLoading: $isLoading, loadFailed: $loadFailed)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = false
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        context.coordinator.lastReloadToken = reloadToken
        webView.load(URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 15))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.lastReloadToken != reloadToken else { return }
        context.coordinator.lastReloadToken = reloadToken
        webView.load(URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 15))
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let allowedHost: String?
        @Binding var isLoading: Bool
        @Binding var loadFailed: Bool
        var lastReloadToken = 0

        init(allowedHost: String?, isLoading: Binding<Bool>, loadFailed: Binding<Bool>) {
            self.allowedHost = allowedHost
            _isLoading = isLoading
            _loadFailed = loadFailed
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
            loadFailed = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            loadFailed = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
            loadFailed = true
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
            loadFailed = true
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType != .linkActivated else {
                decisionHandler(.cancel)
                return
            }
            if let host = navigationAction.request.url?.host?.lowercased(),
               let allowedHost,
               host != allowedHost {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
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
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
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

    static func quotaCaption(_ usage: UsageSnapshot, graceUntil: Date?) -> String {
        var lines: [String] = []
        if let base = usage.baseRemaining, let bonus = usage.bonusRemaining, bonus > 0 {
            let title = usage.isTrial ? "试用" : (usage.tier == .free ? "免费" : "Pro")
            lines.append("\(title) \(base) 次 · 活动券 \(bonus) 次")
        }
        if let graceUntil {
            lines.append("续费处理中，权益可用至 \(resetDate(graceUntil))")
        } else {
            let event = usage.isTrial ? "试用结束" : (usage.tier == .free ? "免费额度重置" : "本期结束")
            lines.append("\(resetDate(usage.resetsAt)) \(event)")
        }
        return lines.joined(separator: "\n")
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
