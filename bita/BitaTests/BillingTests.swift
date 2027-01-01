/**
 * [INPUT]: 使用内存会话、测试传输和独立偏好存储。
 * [OUTPUT]: 验证订阅接口、基础与活动券余额、离线权益、配额提示和账号隔离。
 * [POS]: 覆盖服务端快照驱动的会员状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import StoreKit
import StoreKitTest
@testable import Bita

@MainActor
struct BillingTests {
    private func client(offline: Bool = false, transactions: TransactionServer? = nil) -> BackendAPIClient {
        let store = InMemoryAuthSessionStore(session: .init(
            user: .init(userId: "a", account: "a", displayName: "A"),
            sessionId: "s", accessToken: "access", refreshToken: "refresh"
        ))
        return BackendAPIClient(baseURL: URL(string: "https://billing.example.test"), store: store) { request in
            if offline { throw URLError(.notConnectedToInternet) }
            let url = try #require(request.url)
            var json: String
            if url.path == "/api/v1/usage" {
                json = """
                {"tier":"free","isTrial":false,"freeAiEnabled":true,"periodKey":"2026-12","used":3,"reserved":1,
                "remaining":31,"limit":35,"baseLimit":20,"bonusLimit":15,"resetsAt":"2027-01-01T00:00:00+08:00",
                "activeRecipeJobs":1,"maxActiveRecipeJobs":1,"mealEditDailyUsed":0}
                """
            } else {
                if request.httpMethod == "POST" {
                    #expect(url.path == "/api/v1/billing/apple/transactions")
                    struct Delivery: Decodable {
                        let signedTransactionInfo: String
                        let restore: Bool?
                    }
                    let body = try JSONDecoder().decode(Delivery.self, from: #require(request.httpBody))
                    if let transactions {
                        let jws = body.signedTransactionInfo
                        try await transactions.submit(jws)
                    } else {
                        if body.signedTransactionInfo == "restore-fixture" {
                            #expect(body.restore == true)
                        } else {
                            #expect(body.signedTransactionInfo == "fixture")
                            #expect(body.restore == nil)
                        }
                    }
                } else { #expect(url.path == "/api/v1/entitlements") }
                json = """
                {"tier":"free","status":"none","isTrial":false,"freeAiEnabled":true,
                "appAccountToken":"2735569b-9528-4125-89f7-d3d7b30c4ba5",
                "limits":{"maxActiveRecipeJobs":1,"maxRecipeSelectionCount":3,"maxMealPhotoBurstCount":4,
                "monthlyAiQuota":20,"firstMonthBonusQuota":15,"freeMealEditBonusPerMeal":1},
                "features":{"nutritionStatsScope":"today_only","plateSkins":"basic"}}
                """
            }
            if await transactions?.active == true {
                json = json.replacingOccurrences(of: ##""free""##, with: ##""pro""##)
                    .replacingOccurrences(of: ##""none""##, with: ##""active","expiresAt":"2099-01-01T00:00:00Z""##)
            }
            return (Data(json.utf8), try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
    }

    @Test func accountBoundSnapshotAndOfflineRecovery() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let api = client()
        let manager = SubscriptionManager(userId: "a", client: api, defaults: defaults)
        await manager.refresh()
        #expect(manager.usage?.remaining == 31)
        #expect(manager.allowRecipeSelection(count: 3))
        #expect(!manager.allowRecipeSelection(count: 4))
        #expect(manager.prompt?.upgradeRequired == true)
        #expect(manager.allowMealPhoto(count: 4))
        #expect(!manager.allowMealPhoto(count: 5))
        #expect(manager.allowPlateSave(isPremium: false))
        #expect(!manager.allowPlateSave(isPremium: true))
        #expect(!manager.hasFullNutritionHistory)
        let cached = SubscriptionManager(userId: "a", client: client(offline: true), defaults: defaults)
        await cached.refresh()
        #expect(cached.isStale && cached.usage?.remaining == 31)
        #expect(SubscriptionManager(userId: "b", client: api, defaults: defaults).usage == nil)
        let rights = try await api.syncTransaction("fixture", for: "a")
        _ = try await api.syncTransaction("restore-fixture", for: "a", restore: true)
        #expect(rights.appAccountToken != nil)
        await #expect(throws: BackendAPIError.noSession) { try await api.syncTransaction("fixture", for: "b") }
        manager.close()
        #expect(manager.entitlements == nil)
        #expect(SubscriptionManager(userId: "a", client: api, defaults: defaults).usage == nil)
    }

    private actor TransactionServer {
        var attempts = 0
        var active = false

        func submit(_ jws: String) throws {
            let parts = jws.split(separator: ".").count
            #expect(parts == 3)
            attempts += 1
            if attempts == 1 {
                throw URLError(.notConnectedToInternet)
            }
            active = true
        }
    }

    @Test func localStoreCatalog() async throws {
        let session = try SKTestSession(configurationFileNamed: "BitaStoreKit")
        session.disableDialogs = true
        session.clearTransactions()
        defer {
            session.clearTransactions()
            session.resetToDefaultState()
        }
        let server = TransactionServer()
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let manager = SubscriptionManager(userId: "a", client: client(transactions: server), defaults: defaults)
        defer { manager.close() }
        await manager.loadProducts()
        #expect(manager.catalog == .loaded)
        #expect(manager.products[.monthly]?.subscription?.introductoryOffer == nil)
        let annual = try #require(manager.products[.yearly])
        #expect(!annual.displayPrice.isEmpty)
        #expect(annual.subscription?.introductoryOffer?.paymentMode == .freeTrial)
        #expect(annual.subscription?.introductoryOffer?.period.unit == .week)
        await manager.purchase()
        guard case .failed = manager.operation else {
            Issue.record("断网后应提示同步失败")
            return
        }
        #expect(!manager.isPro)
        var pending: Transaction?
        for await result in Transaction.unfinished { pending = try result.payloadValue }
        let transaction = try #require(pending)
        #expect(transaction.appAccountToken == manager.entitlements?.appAccountToken)
        await manager.retryUnfinished()
        #expect(manager.isPro)
        #expect(manager.operation == .succeeded)
        #expect(await server.attempts == 2)
        for await result in Transaction.unfinished {
            #expect(result.unsafePayloadValue.id != transaction.id)
        }
    }

    @Test func trialExpiryKeepsVoucherBalance() throws {
        for trial in [true, false] {
            let data = Data("""
            {"tier":"\(trial ? "pro" : "free")","isTrial":\(trial),"freeAiEnabled":true,
             "periodKey":"2027-01","used":\(trial ? 77 : 7),"reserved":0,
             "remaining":\(trial ? 8 : 28),"limit":\(trial ? 85 : 35),"baseLimit":\(trial ? 70 : 20),
             "bonusLimit":15,"baseRemaining":\(trial ? 0 : 20),"bonusRemaining":8,
             "resetsAt":"2027-01-15T06:20:00Z","activeRecipeJobs":0,"maxActiveRecipeJobs":1,"mealEditDailyUsed":0}
            """.utf8)
            let usage = try BackendAPIClient.responseDecoder().decode(UsageSnapshot.self, from: data)
            #expect(usage.baseRemaining == (trial ? 0 : 20))
            #expect(usage.bonusRemaining == 8)
            #expect(usage.remaining == (trial ? 8 : 28))
            let caption = MembershipFormatting.quotaCaption(usage, graceUntil: nil)
            #expect(caption.contains("活动券 8 次"))
            #expect(caption.contains(trial ? "试用结束" : "免费额度重置"))
            #expect(caption.contains("14:20"))
        }
    }

    @Test func quotaAndConcurrency() throws {
        let data = Data(#"{"details":{"tier":"free","isTrial":false,"resetsAt":"2026-12-31T16:00:00.000Z"}}"#.utf8)
        let issue = try #require(BillingIssue.decode(status: 402, code: "QUOTA_EXCEEDED", data: data))
        let prompt = try #require(MembershipPrompt(issue: issue, snapshot: nil, usage: nil))
        #expect(prompt.upgradeRequired && prompt.message.contains("2027-01-01"))
        for issue in [BillingIssue.subscriberConcurrency, .dailyMealEdit,
                      .quota(tier: .pro, isTrial: true, resetsAt: nil, limit: 9),
                      .quota(tier: .pro, isTrial: false, resetsAt: nil, limit: nil)] {
            #expect(MembershipPrompt(issue: issue, snapshot: nil, usage: nil)?.upgradeRequired == false)
        }
        #expect(BillingIssue.decode(status: 429, code: "FREE_CONCURRENCY_LIMIT", data: data) == .freeConcurrency)
        #expect(BillingIssue.decode(status: 402, code: "FREE_AI_DISABLED", data: data) == .freeAIDisabled)
        #expect(BillingIssue.decode(status: 409, code: "TRANSACTION_OWNED_BY_ANOTHER_ACCOUNT", data: data) == .otherAccount)
    }

    @Test func presentationStackTracksTopmostHostAndLegalLinksValid() {
        let stack = MembershipPromptPresentationStack()
        let rootID = UUID()
        let sheetID = UUID()
        let nestedID = UUID()

        #expect(stack.topHostID == nil)
        stack.register(rootID)
        #expect(stack.topHostID == rootID)
        stack.register(sheetID)
        #expect(stack.topHostID == sheetID)
        stack.register(nestedID)
        #expect(stack.topHostID == nestedID)
        stack.unregister(nestedID)
        #expect(stack.topHostID == sheetID)
        stack.unregister(sheetID)
        #expect(stack.topHostID == rootID)
        stack.unregister(rootID)
        #expect(stack.topHostID == nil)

        #expect(MembershipLegalLinks.termsURL.scheme == "https")
        #expect(MembershipLegalLinks.privacyURL.scheme == "https")
        #expect(MembershipFormatting.planTitle(for: SubscriptionManager.Plan.yearly.rawValue, products: [:]) == "Pro 年度")
        #expect(MembershipFormatting.planTitle(for: SubscriptionManager.Plan.monthly.rawValue, products: [:]) == "Pro 月度")
    }
}
