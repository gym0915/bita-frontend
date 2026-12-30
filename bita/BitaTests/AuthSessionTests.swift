/**
 * [INPUT]: 依赖会话存储、认证与任务客户端和会话协调器。
 * [OUTPUT]: 验证后端地址、认证错误、会话收口顺序和未同步提示清除。
 * [POS]: 使用独立 Keychain 服务和可控 HTTP 响应检查认证边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation
import Security
import Testing
import Synchronization
@testable import Bita

private let testUser = AuthUser(userId: "user", account: "dev_user", displayName: "测试账号")
private let testSession = AuthSession(
    user: testUser, sessionId: "sid", accessToken: "expired-access", refreshToken: "old-refresh"
)
private let baseURL = URL(string: "https://auth.example.test")!
private let identity = """
    {"userId":"user","account":"dev_user","displayName":"测试账号","sessionId":"sid"}
    """
private let acceptedLogin = """
    {"user":{"userId":"user","account":"dev_user","displayName":"测试账号"},
    "sessionId":"sid","accessToken":"access","refreshToken":"refresh","expiresIn":900}
    """

struct AuthSessionTests {
    @Test @MainActor func appleNonceAndDigest() throws {
        let nonce = try AppleSignInCoordinator.rawNonce()
        #expect(nonce.count == 64)
        #expect(nonce.allSatisfy { "0123456789abcdef".contains($0) })
        #expect(try AppleSignInCoordinator.rawNonce() != nonce)
        #expect(AppleSignInCoordinator.digest("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test(arguments: [0, 200, 409, 401])
    @MainActor func appleLoginAndTakeover(status: Int) async throws {
        let store = InMemoryAuthSessionStore()
        let success = """
        {"user":{"userId":"user","account":null,"displayName":"小厨","provider":"apple","email":"a@privaterelay.appleid.com"},
        "sessionId":"sid","accessToken":"access","refreshToken":"refresh","expiresIn":900}
        """
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            let body = try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())
            #expect(request.httpMethod == "POST")
            #expect(body["installationId"] == store.installationID())
            if request.url?.path == "/api/v1/auth/apple" {
                #expect(body["identityToken"] == "jwt")
                #expect(body["rawNonce"] == "nonce")
                #expect(body["displayName"] == nil)
                if status == 0 { return response(request, 200, success) }
                return response(request, 409, #"{"code":"TAKEOVER_REQUIRED","takeoverToken":"ticket","expiresIn":300}"#)
            }
            #expect(request.url?.path == "/api/v1/auth/takeover")
            #expect(body["takeoverToken"] == "ticket")
            if status == 409 { return response(request, status, #"{"code":"TAKEOVER_CONFLICT"}"#) }
            if status == 401 { return response(request, status, #"{"code":"TAKEOVER_TOKEN_INVALID"}"#) }
            return response(request, 200, success)
        }
        let session = SessionCoordinator(store: store, client: client, monitorNetwork: false)
        await session.start()
        #expect(session.beginAppleLogin())
        #expect(!session.beginAppleLogin())
        await session.loginWithApple(.init(identityToken: "jwt", rawNonce: "nonce", userIdentifier: "apple-id",
                                           displayName: nil, authorizationCode: nil))
        if status != 0 {
            #expect(session.state == .awaitingTakeover)
            #expect(store.loadSession() == nil)
            await session.confirmTakeover()
        }
        if status >= 400 {
            #expect(session.state == .unauthenticated)
            #expect(session.loginMessage == "登录状态已变化，请重新通过 Apple 登录")
            #expect(store.loadSession() == nil)
        } else {
            let saved = try #require(store.loadSession())
            #expect(saved.appleUserIdentifier == "apple-id")
            #expect(saved.user.provider == .apple)
            #expect(saved.user.isPrivateEmail)
            #expect(saved.accessTokenExpiresAt != nil)
            #expect(session.state == .authenticated(isOffline: false))
        }
    }

    @Test(arguments: [true, false])
    func logoutRefreshesExpiredAccessToken(localExpiry: Bool) async throws {
        var saved = testSession
        saved.accessTokenExpiresAt = localExpiry ? .distantPast : nil
        saved.appleUserIdentifier = "apple-id"
        let store = InMemoryAuthSessionStore(session: saved)
        let paths = Mutex<[String]>([])
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            paths.withLock { $0.append(request.url!.lastPathComponent) }
            #expect(request.httpMethod == "POST")
            if request.url?.path == "/api/v1/auth/refresh" {
                return response(request, 200, #"{"accessToken":"fresh","refreshToken":"next","expiresIn":900}"#)
            }
            let bearer = request.value(forHTTPHeaderField: "Authorization")
            if bearer == "Bearer expired-access" { return response(request, 401, #"{"code":"TOKEN_EXPIRED"}"#) }
            #expect(bearer == "Bearer fresh")
            return response(request, 200, #"{"ok":true}"#)
        }
        try await client.logout(deadline: .now + .seconds(3))
        let requests = paths.withLock { $0 }
        #expect(requests == (localExpiry ? ["refresh", "logout"] : ["logout", "refresh", "logout"]))
        #expect(store.loadSession()?.appleUserIdentifier == "apple-id")
    }

    @Test @MainActor func revokedAppleCredentialClearsTimersAndSessionDespiteServerFailure() async {
        let saved = AuthSession(
            user: AuthUser(userId: "user", account: "apple", displayName: "小厨", provider: .apple),
            sessionId: "sid", accessToken: "access", refreshToken: "refresh", appleUserIdentifier: "apple-id"
        )
        let store = InMemoryAuthSessionStore(session: saved)
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            #expect(request.url?.path == "/api/v1/auth/logout")
            throw URLError(.notConnectedToInternet)
        }
        let timers = CookingCountdownStore()
        timers.toggle("step", duration: 60)
        #expect(!timers.entries.isEmpty)
        let session = SessionCoordinator(store: store, client: client, monitorNetwork: false)
        session.credentialRevoked = { $0 == "apple-id" }
        session.pendingChangesCounter = { _ in 2 }
        session.onWillEndSession = { timers.cancelAll() }
        var unbound = false
        session.onWillLogout = { unbound = true }
        await session.start()
        #expect(unbound)
        #expect(timers.entries.isEmpty)
        #expect(store.loadSession() == nil)
        #expect(session.state == .unauthenticated)
        #expect(session.pendingChangesNotice?.count == 2)
        #expect(session.loginMessage == "你的 Apple 登录授权已撤销，请重新登录")
    }

    @Test @MainActor func invalidationClosesBeforeCountingAndRunsOnce() async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let client = BackendAPIClient(baseURL: nil, store: store)
        let session = SessionCoordinator(store: store, client: client, monitorNetwork: false)
        await session.start()
        var events: [String] = []
        session.onWillEndSession = {
            events.append("close")
            #expect(session.user?.userId == "user")
            #expect(store.loadSession() != nil)
        }
        session.pendingChangesCounter = { userId in
            events.append("count:" + userId)
            #expect(store.loadSession() != nil)
            return 2
        }
        async let first: Void = session.handleSessionInvalidated()
        async let second: Void = session.handleSessionInvalidated()
        _ = await (first, second)
        #expect(events == ["close", "count:user"])
        #expect(store.loadSession() == nil)
        #expect(session.state == .unauthenticated)
        #expect(session.pendingChangesNotice?.count == 2)
    }

    @Test @MainActor func signingIntoAnotherAccountClearsPendingNotice() async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let otherLogin = #"{"user":{"userId":"other","account":"other","displayName":"Other"},"sessionId":"other-session","accessToken":"access","refreshToken":"refresh","expiresIn":900}"#
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            response(request, 200, otherLogin)
        }
        let coordinator = SessionCoordinator(store: store, client: client, monitorNetwork: false,
                                             initialNetworkAvailable: false)
        await coordinator.start()
        coordinator.pendingChangesCounter = { _ in 2 }
        await coordinator.handleSessionInvalidated()
        coordinator.networkDidChange(isAvailable: true)
        await coordinator.login(account: "other", password: "password")
        #expect(coordinator.user?.userId == "other")
        #expect(coordinator.pendingChangesNotice == nil)
    }

    @Test func keychainAndMemoryKeepInstallationIDAfterClearingSession() throws {
        let service = "app.auth.tests.\(UUID().uuidString)"
        defer {
            SecItemDelete([
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
            ] as CFDictionary)
        }

        for store: any AuthSessionStoring in [KeychainAuthSessionStore(service: service), InMemoryAuthSessionStore()] {
            let installation = try store.installationID()
            #expect(UUID(uuidString: installation) != nil)
            #expect(try store.loadSession() == nil)
            try store.saveSession(testSession)
            #expect(try store.loadSession() == testSession)
            try store.clearSession()
            try store.clearSession()
            #expect(try store.loadSession() == nil)
            #expect(try store.installationID() == installation)
        }
        #expect(try KeychainAuthSessionStore(service: service).loadSession() == nil)
    }

    @Test @MainActor func concurrentExpiredRequestsRefreshOnceAndReplay() async throws {
        let store = InMemoryAuthSessionStore(session: testSession)
        let transport = RefreshTransport()
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            try await transport.respond(request)
        }
        let session = SessionCoordinator(store: store, client: client, monitorNetwork: false)
        let jobs = AppDependencies.makeLive(authSession: session).recipeJobAPI
        let jobID = UUID()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<11 {
                group.addTask {
                    let identity = try await session.client.me(deadline: .now + .seconds(3))
                    #expect(identity.user == testUser)
                }
            }
            group.addTask {
                let detail = try await jobs.fetchJobDetail(id: jobID, deadline: .now + .seconds(3))
                #expect(detail.job.id == jobID)
            }
            try await group.waitForAll()
        }
        #expect(await transport.refreshCount == 1)
        #expect(await transport.replayCount == 12)
        #expect(store.loadSession()?.refreshToken == "fresh-refresh")
    }

    @Test(arguments: [
        ErrorCase(status: 400, code: "VALIDATION_ERROR", expected: .validationError(message: "请求无效"), message: "请求无效"),
        ErrorCase(status: 404, code: "JOB_NOT_FOUND", expected: .jobNotFound),
        ErrorCase(status: 409, code: "IDEMPOTENCY_CONFLICT", expected: .idempotencyConflict),
        ErrorCase(status: 409, code: "JOB_RETRY_NOT_ALLOWED", expected: .jobRetryNotAllowed),
        ErrorCase(status: 401, code: "INVALID_CREDENTIALS", expected: .invalidCredentials),
        ErrorCase(status: 401, code: "SESSION_REVOKED", expected: .sessionRevoked),
        ErrorCase(status: 401, code: "TOKEN_INVALID", expected: .tokenInvalid),
        ErrorCase(status: 401, code: "INVALID_REFRESH_TOKEN", expected: .invalidRefreshToken),
        ErrorCase(status: 401, code: "TAKEOVER_TOKEN_INVALID", expected: .takeoverTokenInvalid),
        ErrorCase(status: 409, code: "TAKEOVER_CONFLICT", expected: .takeoverConflict),
        ErrorCase(status: 503, code: "SESSION_REVOKED", expected: .serverError(503)),
    ])
    func mapsContractError(_ item: ErrorCase) async {
        let client = BackendAPIClient(baseURL: baseURL, store: InMemoryAuthSessionStore()) { request in
            let data = try JSONEncoder().encode(["code": item.code, "message": item.message])
            return response(request, item.status, String(decoding: data, as: UTF8.self))
        }
        do {
            _ = try await client.login(account: "dev_user", password: "test-password")
            Issue.record("预期认证接口返回错误")
        } catch let error as BackendAPIError {
            #expect(error == item.expected)
        } catch {
            Issue.record("收到非预期错误类型")
        }
    }

    struct ErrorCase: Sendable {
        let status: Int
        let code: String
        let expected: BackendAPIError
        var message: String? = nil
    }

    @Test @MainActor func offlineStartupAndLogoutSkipRequests() async throws {
        let store = InMemoryAuthSessionStore(session: testSession)
        let id = store.installationID()
        let client = BackendAPIClient(baseURL: baseURL, store: store) { _ in
            Issue.record("明确断网时不应请求后端")
            throw URLError(.notConnectedToInternet)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: false
        )
        await coordinator.start()
        #expect(coordinator.state == .authenticated(isOffline: true))
        await coordinator.logout()
        #expect(coordinator.state == .unauthenticated)
        #expect(store.loadSession() == nil)
        #expect(store.installationID() == id)

        let reopened = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: false
        )
        await reopened.start()
        #expect(reopened.state == .unauthenticated)
        await reopened.login(account: "dev_user", password: "password")
        #expect(reopened.state == .unauthenticated)
        #expect(reopened.loginMessage == "auth.login.offline")
    }

    @Test @MainActor func reconnectCoalescesProbeAndEndsRevokedSession() async throws {
        let store = InMemoryAuthSessionStore(session: testSession)
        let probe = RevokedTransport()
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            await probe.respond(request)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: false,
            debounce: .milliseconds(15), probeInterval: .milliseconds(50)
        )
        await coordinator.start()
        coordinator.networkDidChange(isAvailable: true)
        coordinator.handleSceneBecameActive()
        coordinator.handleSceneBecameActive()
        let deadline = ContinuousClock.now + .seconds(2)
        while coordinator.state != .unauthenticated, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await probe.count == 1)
        #expect(coordinator.state == .unauthenticated)
        #expect(coordinator.pendingSessionRevokedNotice)
        #expect(store.loadSession() == nil)
    }

    @Test @MainActor func revokedColdStartCountsSavedAccountChanges() async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            response(request, 401, #"{"code":"SESSION_REVOKED"}"#)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        var countedUserId: String?
        coordinator.pendingChangesCounter = { userId in
            countedUserId = userId
            return 3
        }
        #expect(coordinator.state == .booting)
        #expect(coordinator.user == nil)
        await coordinator.start()
        #expect(countedUserId == testUser.userId)
        #expect(coordinator.pendingChangesNotice?.count == 3)
        #expect(coordinator.state == .unauthenticated)
        #expect(store.loadSession() == nil)
    }

    @Test @MainActor func startupRefreshRejectionEndsSession() async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            let code = request.url?.path.hasSuffix("/refresh") == true ? "INVALID_REFRESH_TOKEN" : "TOKEN_EXPIRED"
            return response(request, 401, "{\"code\":\"\(code)\"}")
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        await coordinator.start()
        #expect(coordinator.state == .unauthenticated)
        #expect(coordinator.pendingSessionRevokedNotice)
        #expect(store.loadSession() == nil)
    }

    @Test @MainActor func startupServerErrorKeepsSessionAndLogoutClearsItAfterServerError() async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            #expect(["/api/v1/me", "/api/v1/auth/logout"].contains(request.url?.path ?? ""))
            return response(request, 503, "{}")
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        await coordinator.start()
        #expect(coordinator.state == .authenticated(isOffline: true))
        #expect(store.loadSession() == testSession)
        await coordinator.logout()
        #expect(coordinator.state == .unauthenticated)
        #expect(store.loadSession() == nil)
    }

    @Test(arguments: [
        ErrorCase(status: 401, code: "TAKEOVER_TOKEN_INVALID", expected: .takeoverTokenInvalid),
        ErrorCase(status: 409, code: "TAKEOVER_CONFLICT", expected: .takeoverConflict),
        ErrorCase(status: 503, code: "INTERNAL_ERROR", expected: .serverError(503)),
    ])
    @MainActor func takeoverFailureDiscardsConfirmation(_ item: ErrorCase) async {
        let store = InMemoryAuthSessionStore()
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            if request.url?.path.hasSuffix("/takeover") == true {
                return response(request, item.status, "{\"code\":\"\(item.code)\"}")
            }
            return response(request, 409, """
                {"code":"TAKEOVER_REQUIRED","takeoverToken":"test-token","expiresIn":120}
                """)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        await coordinator.start()
        await coordinator.login(account: "dev_user", password: "password")
        #expect(coordinator.state == .awaitingTakeover)
        await coordinator.confirmTakeover()
        #expect(coordinator.state == .unauthenticated)
        switch item.expected {
        case .takeoverTokenInvalid: #expect(coordinator.loginMessage == "auth.takeover.expired")
        case .takeoverConflict: #expect(coordinator.loginMessage == "auth.takeover.conflict")
        default: #expect(coordinator.loginMessage == "auth.takeover.network")
        }
        coordinator.cancelTakeover()
        await coordinator.confirmTakeover()
        #expect(store.loadSession() == nil)
    }

    @Test @MainActor func startupDeadlineCoversRefreshAndPreservesTokens() async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            if request.url?.path.hasSuffix("/refresh") == true {
                try await Task.sleep(for: .seconds(20))
            }
            return response(request, 401, "{\"code\":\"TOKEN_EXPIRED\"}")
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        let start = ContinuousClock.now
        await coordinator.start()
        #expect(start.duration(to: .now) < .seconds(4))
        #expect(coordinator.state == .authenticated(isOffline: true))
        #expect(store.loadSession() == testSession)
    }

    @Test @MainActor func logoutDeadlineClearsLocalSessionWhenServerStalls() async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            if request.url?.path.hasSuffix("/logout") == true {
                try await Task.sleep(for: .seconds(20))
                return response(request, 200, "{\"ok\":true}")
            }
            return response(request, 200, identity)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        await coordinator.start()
        let start = ContinuousClock.now
        await coordinator.logout()
        #expect(start.duration(to: .now) < .milliseconds(3_500))
        #expect(coordinator.state == .unauthenticated)
        #expect(store.loadSession() == nil)
    }

    @Test @MainActor func takeoverCancelKeepsSessionEmptyAndConfirmationCanSucceed() async {
        let store = InMemoryAuthSessionStore()
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            if request.url?.path.hasSuffix("/takeover") == true {
                return response(request, 200, acceptedLogin)
            }
            return response(request, 409, """
                {"code":"TAKEOVER_REQUIRED","takeoverToken":"test-token","expiresIn":120}
                """)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        await coordinator.start()
        await coordinator.login(account: "dev_user", password: "password")
        coordinator.cancelTakeover()
        #expect(coordinator.state == .unauthenticated)
        #expect(store.loadSession() == nil)
        await coordinator.login(account: "dev_user", password: "password")
        await coordinator.confirmTakeover()
        #expect(coordinator.state == .authenticated(isOffline: false))
        #expect(store.loadSession()?.user == testUser)
    }

    @Test @MainActor func loginActivatesAccount() async {
        let store = InMemoryAuthSessionStore()
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            response(request, 200, acceptedLogin)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: true
        )
        await coordinator.start()
        await coordinator.login(account: "dev_user", password: "password")
        #expect(coordinator.state == .authenticated(isOffline: false))
        #expect(coordinator.user == testUser)
        #expect(store.loadSession()?.user == testUser)
        coordinator.pendingChangesCounter = { _ in 2 }
        await coordinator.handleSessionInvalidated()
        #expect(coordinator.pendingChangesNotice?.count == 2)
        await coordinator.login(account: "dev_user", password: "password")
        #expect(coordinator.pendingChangesNotice == nil)
    }

    @Test(arguments: [200, 503])
    @MainActor func verifySessionDistinguishesValidAndUnavailableServer(status: Int) async {
        let store = InMemoryAuthSessionStore(session: testSession)
        let client = BackendAPIClient(baseURL: baseURL, store: store) { request in
            #expect(request.httpMethod == "GET")
            #expect(request.url?.path == "/api/v1/me")
            return response(request, status, identity)
        }
        let coordinator = SessionCoordinator(
            store: store, client: client, monitorNetwork: false, initialNetworkAvailable: false
        )
        await coordinator.start()
        #expect(await coordinator.verifySessionNow() == .offline)
        coordinator.networkDidChange(isAvailable: true)

        #expect(await coordinator.verifySessionNow() == (status == 200 ? .valid : .offline))
        #expect(coordinator.state == .authenticated(isOffline: status != 200))
        #expect(!coordinator.pendingSessionRevokedNotice)
        #expect(store.loadSession() == testSession)
    }

    @Test func debugBundleDefaultsToStagingAndReleaseIgnoresIt() {
        let staging = Bundle.main.object(forInfoDictionaryKey: "DevBackendURL") as? String
        #expect(staging == "https://staging-api.bita.net.cn")
        if ProcessInfo.processInfo.environment["DEV_BACKEND_URL"] == nil {
            #expect(BackendConfiguration.current.baseURL?.absoluteString == staging)
        }

        let release = BackendConfiguration.resolve(
            devURL: staging,
            releaseURL: "https://api.bita.net.cn",
            allowInsecureDevURL: false
        )
        #expect(release.baseURL?.absoluteString == "https://api.bita.net.cn")
    }

    @Test func backendConfigurationEnforcesReleaseHTTPSAndDebugFallback() {
        let releaseValid = BackendConfiguration.resolve(
            devURL: "http://127.0.0.1:8000",
            releaseURL: "https://api.bita.net.cn",
            allowInsecureDevURL: false
        )
        #expect(releaseValid.baseURL?.absoluteString == "https://api.bita.net.cn")

        let releaseHTTP = BackendConfiguration.resolve(
            devURL: "http://127.0.0.1:8000",
            releaseURL: "http://api.bita.net.cn",
            allowInsecureDevURL: false
        )
        #expect(releaseHTTP.baseURL == nil)

        let releaseUnexpanded = BackendConfiguration.resolve(
            devURL: nil,
            releaseURL: "$(BACKEND_URL)",
            allowInsecureDevURL: false
        )
        #expect(releaseUnexpanded.baseURL == nil)

        let releaseWithQuery = BackendConfiguration.resolve(
            devURL: nil,
            releaseURL: "https://api.bita.net.cn?token=leak",
            allowInsecureDevURL: false
        )
        #expect(releaseWithQuery.baseURL == nil)

        let debugLocal = BackendConfiguration.resolve(
            devURL: "http://127.0.0.1:8000",
            releaseURL: "https://api.bita.net.cn",
            allowInsecureDevURL: true
        )
        #expect(debugLocal.baseURL?.absoluteString == "http://127.0.0.1:8000")

        let debugFallback = BackendConfiguration.resolve(
            devURL: nil,
            releaseURL: "https://api.bita.net.cn",
            allowInsecureDevURL: true
        )
        #expect(debugFallback.baseURL?.absoluteString == "https://api.bita.net.cn")
    }

}

private actor RefreshTransport {
    private(set) var refreshCount = 0
    private(set) var replayCount = 0

    func respond(_ request: URLRequest) async throws -> (Data, URLResponse) {
        if request.url?.path == "/api/v1/auth/refresh" {
            refreshCount += 1
            try await Task.sleep(for: .milliseconds(50))
            return response(request, 200, """
                {"accessToken":"fresh-access","refreshToken":"fresh-refresh","expiresIn":900}
                """)
        }
        if request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh-access" {
            replayCount += 1
            if let url = request.url, url.path.hasPrefix("/api/v1/jobs/") {
                let id = url.lastPathComponent
                return response(request, 200, """
                    {"job":{"id":"\(id)","type":"recipe_generate","status":"queued",
                     "clientRequestId":"\(id)","attemptCount":0,"maxAttempts":1,
                     "createdAt":"2026-10-09T12:00:00.000Z","updatedAt":"2026-10-09T12:00:00.000Z"}}
                    """)
            }
            return response(request, 200, identity)
        }
        return response(request, 401, "{\"code\":\"TOKEN_EXPIRED\"}")
    }
}

private actor RevokedTransport {
    private(set) var count = 0

    func respond(_ request: URLRequest) -> (Data, URLResponse) {
        count += 1
        return response(request, 401, "{\"code\":\"SESSION_REVOKED\"}")
    }
}

private func response(_ request: URLRequest, _ status: Int, _ json: String) -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
}
#endif
