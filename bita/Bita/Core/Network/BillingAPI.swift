/**
 * [INPUT]: 依赖 BackendAPIClient 的鉴权请求与日期解码。
 * [OUTPUT]: 提供权益、基础与活动券余额、交易同步和计费错误契约。
 * [POS]: 为账号订阅状态提供服务端快照。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum MembershipTier: String, Codable, Sendable { case free, pro }

struct EntitlementSnapshot: Codable, Sendable {
    struct Limits: Codable, Sendable {
        let maxActiveRecipeJobs, maxRecipeSelectionCount, maxMealPhotoBurstCount: Int
        let monthlyAiQuota, firstMonthBonusQuota, freeMealEditBonusPerMeal: Int
        let proDailyMealEditSoftLimit, trialAiQuota: Int?
    }
    struct Features: Codable, Sendable {
        let nutritionStatsScope, plateSkins: String
    }
    let tier: MembershipTier
    let status: String
    let isTrial, freeAiEnabled: Bool
    let appAccountToken: UUID?
    let productId, environment: String?
    let expiresAt, gracePeriodExpiresAt: Date?
    let autoRenewStatus: Bool?
    let limits: Limits
    let features: Features

    var validUntil: Date? {
        status == "grace_period" ? gracePeriodExpiresAt ?? expiresAt : expiresAt
    }

    func isActive(at date: Date) -> Bool {
        tier == .pro && ["active", "grace_period"].contains(status) && (validUntil ?? .distantPast) > date
    }
}

struct UsageSnapshot: Codable, Sendable {
    let tier: MembershipTier
    let isTrial, freeAiEnabled: Bool
    let periodKey: String
    let used, reserved, remaining, limit, baseLimit, bonusLimit: Int
    let baseRemaining, bonusRemaining: Int?
    let resetsAt: Date
    let activeRecipeJobs, maxActiveRecipeJobs, mealEditDailyUsed: Int
    let mealEditDailyLimit: Int?
}

enum BillingIssue: Equatable, Sendable {
    case freeConcurrency, subscriberConcurrency, freeAIDisabled, dailyMealEdit
    case quota(tier: MembershipTier?, isTrial: Bool?, resetsAt: Date?, limit: Int?, message: String? = nil)
    case otherAccount, unavailable

    var code: String {
        switch self {
        case .freeConcurrency: "FREE_CONCURRENCY_LIMIT"
        case .subscriberConcurrency: "SUBSCRIBER_CONCURRENCY_LIMIT"
        case .dailyMealEdit: "PRO_MEAL_EDIT_DAILY_LIMIT"
        case .freeAIDisabled: "FREE_AI_DISABLED"
        case .quota: "QUOTA_EXCEEDED"
        case .otherAccount: "TRANSACTION_OWNED_BY_ANOTHER_ACCOUNT"
        case .unavailable: "BILLING_UNAVAILABLE"
        }
    }

    static func decode(status: Int, code: String?, data: Data) -> Self? {
        struct Context: Decodable {
            let tier: MembershipTier?
            let isTrial: Bool?
            let resetsAt: Date?
            let limit: Int?
            let message: String?
        }
        switch (status, code) {
        case (429, "FREE_CONCURRENCY_LIMIT"): return .freeConcurrency
        case (429, "SUBSCRIBER_CONCURRENCY_LIMIT"): return .subscriberConcurrency
        case (429, "PRO_MEAL_EDIT_DAILY_LIMIT"): return .dailyMealEdit
        case (402, "FREE_AI_DISABLED"): return .freeAIDisabled
        case (402, "QUOTA_EXCEEDED"):
            struct Envelope: Decodable { let details: Context? }
            let decoder = BackendAPIClient.responseDecoder()
            let context = (try? decoder.decode(Envelope.self, from: data))?.details
                ?? (try? decoder.decode(Context.self, from: data))
            return .quota(tier: context?.tier, isTrial: context?.isTrial,
                          resetsAt: context?.resetsAt, limit: context?.limit, message: context?.message)
        case (409, "TRANSACTION_OWNED_BY_ANOTHER_ACCOUNT"), (403, "TRANSACTION_ACCOUNT_MISMATCH"):
            return .otherAccount
        case (503, "BILLING_UNAVAILABLE"): return .unavailable
        default: return nil
        }
    }
}

extension BackendAPIClient {
    func entitlements(for userId: String) async throws -> EntitlementSnapshot {
        try await authorized("entitlements", body: Optional<String>.none, expectedUser: userId, deadline: .now + .seconds(10))
    }

    func usage(for userId: String) async throws -> UsageSnapshot {
        try await authorized("usage", body: Optional<String>.none, expectedUser: userId, deadline: .now + .seconds(10))
    }

    func syncTransaction(_ jws: String, for userId: String, restore: Bool = false) async throws -> EntitlementSnapshot {
        struct TransactionBody: Encodable, Sendable {
            let signedTransactionInfo: String
            let restore: Bool?
        }
        let body = TransactionBody(signedTransactionInfo: jws, restore: restore ? true : nil)
        return try await authorized("billing/apple/transactions", method: "POST", body: body,
                             expectedUser: userId, deadline: .now + .seconds(20))
    }
}

@MainActor
final class BillingEvents {
    nonisolated init() {}
    weak var target: SubscriptionManager?

    func report(userId: String, issue: BillingIssue? = nil) {
        guard let target, target.userId == userId else { return }
        target.jobChanged(issue)
    }
}
