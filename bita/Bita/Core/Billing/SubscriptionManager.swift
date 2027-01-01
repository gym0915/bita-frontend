/**
 * [INPUT]: 依赖账号鉴权客户端、StoreKit 2 和账号快照缓存。
 * [OUTPUT]: 提供订阅、用量、购买和恢复状态。
 * [POS]: 每个登录账号持有一个实例。主动恢复由服务端验证历史交易归属。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import StoreKit

@MainActor @Observable
final class SubscriptionManager {
    enum Plan: String, CaseIterable {
        case yearly = "com.guqinghua.bita.pro.yearly"
        case monthly = "com.guqinghua.bita.pro.monthly"
    }
    enum Operation: Equatable {
        case idle, purchasing, restoring, verifying, pending, succeeded, failed(String)
        var isBusy: Bool { self == .purchasing || self == .restoring || self == .verifying }
    }
    enum Catalog: Equatable { case idle, loading, loaded, failed }
    private struct Delivery: Hashable {
        let id: UInt64
        let restore: Bool
        let revokedAt: Date?
        let expiresAt: Date?
    }

    private struct Cache: Codable {
        var entitlements: EntitlementSnapshot?
        var usage: UsageSnapshot?
    }

    let userId: String
    private let client: BackendAPIClient
    private let defaults: UserDefaults
    private var cacheKey: String { "subscriptions.\(userId)" }
    private(set) var entitlements: EntitlementSnapshot?
    private(set) var usage: UsageSnapshot?
    private(set) var isStale = true
    private(set) var isRefreshing = false
    private(set) var products: [Plan: Product] = [:]
    private(set) var trialEligible = false
    private(set) var catalog: Catalog = .idle
    private(set) var operation: Operation = .idle
    var selectedPlan = Plan.yearly
    var prompt: MembershipPrompt?
    var isPro: Bool { entitlements?.isActive(at: .now) == true }
    var selectedProduct: Product? { products[selectedPlan] }
    var trialOffer: Product.SubscriptionOffer? {
        guard trialEligible, let offer = selectedProduct?.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
        return offer
    }

    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var recovery: Task<Void, Never>?
    @ObservationIgnored private var jobRefresh: Task<Void, Never>?
    @ObservationIgnored private var expiration: Task<Void, Never>?
    @ObservationIgnored private var submissions: [Delivery: Task<Void, Error>] = [:]
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private(set) var closed = false
    @ObservationIgnored private let invalidated: () async -> Void

    init(userId: String, client: BackendAPIClient, defaults: UserDefaults = .standard,
         invalidated: @escaping () async -> Void = {}) {
        self.userId = userId
        self.client = client
        self.defaults = defaults
        self.invalidated = invalidated
        if let data = defaults.data(forKey: cacheKey), let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            apply(cache.entitlements)
            usage = matchingUsage(cache.usage)
        }
    }

    func start() {
        guard !closed, listener == nil else { return }
        client.billingEvents.target = self
        listener = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled, let self, !self.closed else { break }
                await self.receive(result)
            }
        }
        resume()
    }

    func resume() {
        guard !closed, listener != nil, recovery == nil else { return }
        recovery = Task {
            defer { recovery = nil }
            await refresh()
            await retryUnfinished()
        }
    }

    func close() {
        closed = true
        if client.billingEvents.target === self { client.billingEvents.target = nil }
        listener?.cancel()
        recovery?.cancel()
        jobRefresh?.cancel()
        expiration?.cancel()
        submissions.values.forEach { $0.cancel() }
        submissions.removeAll()
        entitlements = nil
        usage = nil
        prompt = nil
        operation = .idle
        products = [:]
        trialEligible = false
        catalog = .idle
        isRefreshing = false
        defaults.removeObject(forKey: cacheKey)
    }

    private func apply(_ snapshot: EntitlementSnapshot?) {
        expiration?.cancel()
        entitlements = snapshot
        guard let snapshot, snapshot.tier == .pro else { return }
        guard snapshot.isActive(at: .now), let end = snapshot.validUntil else {
            entitlements = nil
            return
        }
        expiration = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow))) } catch { return }
            guard let self, !self.closed else { return }
            self.entitlements = nil
            self.usage = nil
            await self.refresh()
        }
    }

    private func matchingUsage(_ value: UsageSnapshot?) -> UsageSnapshot? {
        guard let value, value.tier == entitlements?.tier, value.isTrial == entitlements?.isTrial,
              value.freeAiEnabled == entitlements?.freeAiEnabled else { return nil }
        return value
    }

    private func save() {
        guard !closed else { return }
        let cache = Cache(entitlements: entitlements, usage: usage)
        defaults.set(try? JSONEncoder().encode(cache), forKey: cacheKey)
    }

    func refresh() async {
        guard !closed else { return }
        revision += 1
        let version = revision
        isRefreshing = true
        async let rights = client.entitlements(for: userId)
        async let meter = client.usage(for: userId)
        var stale = false
        do {
            let value = try await rights
            guard !closed, version == revision else { return }
            apply(value)
        } catch {
            stale = true
            await checkSession(error)
        }
        do {
            let value = try await meter
            guard !closed, version == revision else { return }
            usage = value
        } catch {
            stale = true
            await checkSession(error)
        }
        guard !closed, version == revision else { return }
        usage = matchingUsage(usage)
        isRefreshing = false
        isStale = stale || usage == nil
        save()
    }

    private func checkSession(_ error: Error) async {
        if !closed, (error as? BackendAPIError)?.invalidatesSession == true { await invalidated() }
    }

    func jobChanged(_ issue: BillingIssue?) {
        guard !closed else { return }
        if let issue { prompt = MembershipPrompt(issue: issue, snapshot: entitlements, usage: usage) }
        jobRefresh?.cancel()
        jobRefresh = Task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            await refresh()
        }
    }

    func loadProducts() async {
        guard !closed, catalog != .loading else { return }
        catalog = .loading
        do {
            let values = try await Product.products(for: Plan.allCases.map(\.rawValue))
            let eligible = await values.first { $0.id == Plan.yearly.rawValue }?.subscription?.isEligibleForIntroOffer
            guard !closed else { return }
            products = Dictionary(uniqueKeysWithValues: values.compactMap { product in
                Plan(rawValue: product.id).map { ($0, product) }
            })
            trialEligible = eligible == true
            catalog = products.count == Plan.allCases.count ? .loaded : .failed
        } catch {
            if !closed { catalog = .failed }
        }
    }

    func purchase() async {
        guard !closed, !isPro, !operation.isBusy, let product = selectedProduct else { return }
        operation = .purchasing
        if entitlements?.appAccountToken == nil || isStale { await refresh() }
        guard !closed else { return }
        if isPro { operation = .idle; return }
        guard let token = entitlements?.appAccountToken else {
            operation = .failed("无法获取账号信息，请联网重试")
            return
        }
        do {
            let result = try await product.purchase(options: [.appAccountToken(token)])
            guard !closed else { return }
            switch result {
            case .success(let verification):
                operation = .verifying
                try await submit(verification)
                if !closed { operation = isPro ? .succeeded : .failed("订阅尚未生效，请稍后刷新权益") }
            case .pending: operation = .pending
            case .userCancelled: operation = .idle
            @unknown default: operation = .failed("购买结果未知，请恢复购买")
            }
        } catch { await fail(error) }
    }

    func restore() async {
        guard !closed, !operation.isBusy else { return }
        operation = .restoring
        do {
            try await AppStore.sync()
            var found = false
            var failure: Error?
            for await result in Transaction.currentEntitlements {
                guard !closed else { return }
                guard Plan(rawValue: result.unsafePayloadValue.productID) != nil else { continue }
                do {
                    try await submit(result, restore: true)
                    found = true
                } catch { failure = error }
            }
            await refresh()
            guard !closed else { return }
            if let failure { throw failure }
            operation = found && isPro ? .succeeded : .failed("未找到可恢复的有效订阅")
        } catch { await fail(error) }
    }

    func retryUnfinished() async {
        guard !closed else { return }
        for await result in Transaction.unfinished {
            guard !closed, !Task.isCancelled else { return }
            await receive(result)
        }
    }

    private func receive(_ result: VerificationResult<Transaction>) async {
        guard Plan(rawValue: result.unsafePayloadValue.productID) != nil else { return }
        do {
            try await submit(result)
            if !closed, !operation.isBusy { operation = isPro ? .succeeded : .idle }
        } catch {
            if !operation.isBusy { await fail(error) }
        }
    }

    private func submit(_ result: VerificationResult<Transaction>, restore: Bool = false) async throws {
        guard !closed, case .verified(let transaction) = result,
              Plan(rawValue: transaction.productID) != nil else { throw BackendAPIError.invalidResponse }
        if !restore, let owner = transaction.appAccountToken, let current = entitlements?.appAccountToken, owner != current {
            throw BackendAPIError.billing(.otherAccount)
        }
        let jws = result.jwsRepresentation
        let key = Delivery(id: transaction.id, restore: restore, revokedAt: transaction.revocationDate, expiresAt: transaction.expirationDate)
        if let existing = submissions[key] { return try await existing.value }
        let task = Task<Void, Error> {
            guard !closed else { throw CancellationError() }
            let snapshot = try await client.syncTransaction(jws, for: userId, restore: restore)
            guard !closed else { throw CancellationError() }
            revision += 1
            isRefreshing = false
            apply(snapshot)
            if isPro, prompt?.upgradeRequired == true { prompt = nil }
            usage = nil
            save()
            await transaction.finish()
            await refresh()
        }
        submissions[key] = task
        defer { submissions[key] = nil }
        try await task.value
    }

    private func fail(_ error: Error) async {
        await checkSession(error)
        guard !closed else { return }
        switch error {
        case StoreKitError.userCancelled, is CancellationError: operation = .idle
        case BackendAPIError.billing(.otherAccount):
            operation = .failed("该订阅已绑定到其他食不食账号，请切换原账号登录")
        case BackendAPIError.billing(.unavailable):
            operation = .failed("订阅服务暂时不可用，请稍后重试")
        default:
            operation = .failed(operation == .purchasing ? "购买失败，请重试" : "同步权益失败，请重试或恢复购买")
        }
    }
}
