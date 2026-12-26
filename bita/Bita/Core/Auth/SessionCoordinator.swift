/**
 * [INPUT]: 依赖 Apple 授权、账号删除清理器、共享后端客户端、认证存储和网络可达状态。
 * [OUTPUT]: 提供会话状态、未同步提示与失效收口。
 * [POS]: 启动、探活和任务 API 共用会话失效流程。冷启动使用已保存账号统计未同步实体。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AuthenticationServices
import Foundation
import Network
import Observation

enum SessionVerificationResult: Equatable {
    case valid, offline, revoked
}

@MainActor @Observable
final class SessionCoordinator {
    enum State: Equatable {
        case booting, unauthenticated, authenticating, awaitingTakeover, confirmingTakeover
        case authenticated(isOffline: Bool)
        case loggingOut, deleting
    }

    private(set) var state: State = .booting
    private(set) var user: AuthUser?
    private(set) var loginMessage: String?
    struct PendingChangesNotice { let count: Int }
    private(set) var pendingChangesNotice: PendingChangesNotice?
    var onWillEndSession: (() -> Void)?
    var onWillLogout: (() async -> Void)?
    var onSessionInvalidatedCleanup: (() async -> Void)?
    var pendingChangesCounter: (String) -> Int = { AccountPendingChangesCounter.count(for: $0) }
    private(set) var pendingSessionRevokedNotice = false
    var serverURL: URL? { client.baseURL }
    var isNetworkAvailable: Bool { networkAvailable != false }

    private let cleanup = AccountDeletionCleanup()
    private(set) var submittingDeletion = false
    private(set) var deletionOutcome: DeletionOutcome?
    private(set) var cleanupRetryUser: String?

    private let store: any AuthSessionStoring
    let client: BackendAPIClient
    private let monitor: NWPathMonitor?
    private let debounce: Duration
    private let probeInterval: Duration
    private var networkAvailable: Bool?
    private var didStart = false
    private var lastProbe: ContinuousClock.Instant?
    private var scheduledProbe: Task<Void, Never>?
    private var isProbing = false
    private var sessionRevision = 0
    private var pendingTakeover: (token: String, appleID: String?)?
    var credentialRevoked: (String) async -> Bool = { id in
        (try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: id)) == .revoked
    }

    init(
        store: any AuthSessionStoring,
        client: BackendAPIClient,
        monitorNetwork: Bool = true,
        initialNetworkAvailable: Bool? = nil,
        debounce: Duration = .seconds(1),
        probeInterval: Duration = .seconds(10)
    ) {
        self.store = store
        self.client = client
        monitor = monitorNetwork ? NWPathMonitor() : nil
        networkAvailable = initialNetworkAvailable
        self.debounce = debounce
        self.probeInterval = probeInterval
    }

    deinit { monitor?.cancel() }

    func start() async {
        guard !didStart else { return }
        didStart = true
        monitor?.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in self?.networkDidChange(isAvailable: available) }
        }
        monitor?.start(queue: DispatchQueue(label: "com.youpu.auth.network"))

        if let id = cleanup.pendingUserId {
            await completeDeletion(userId: id, receipt: nil)
            return
        }
        guard let session = try? store.loadSession() else {
            state = .unauthenticated
            return
        }

        let deadline = ContinuousClock.now + .seconds(3)
        while monitor != nil, networkAvailable == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        await checkAppleCredential()
        guard state == .booting else { return }
        if networkAvailable == false || client.baseURL == nil {
            showMain(for: session.user, offline: true)
            return
        }
        _ = await validate(fallback: session.user, deadline: deadline)
    }

    func networkDidChange(isAvailable: Bool) {
        let previous = networkAvailable
        networkAvailable = isAvailable
        if isAvailable, loginMessage == "auth.login.offline" {
            loginMessage = nil
        }
        if !isAvailable, case .authenticated = state {
            state = .authenticated(isOffline: true)
            scheduledProbe?.cancel()
        } else if isAvailable, previous == false {
            scheduleProbe()
        }
    }

    func recheckNetwork() {
        guard let monitor else { return }
        networkDidChange(isAvailable: monitor.currentPath.status == .satisfied)
    }

    func handleSceneBecameActive() {
        Task {
            await checkAppleCredential()
            scheduleProbe()
        }
    }

    func checkAppleCredential() async {
        let revision = sessionRevision
        guard acceptsValidation, let session = try? store.loadSession(),
              session.user.provider == .apple, let id = session.appleUserIdentifier,
              await credentialRevoked(id), revision == sessionRevision, acceptsValidation else { return }
        await signOut(revokedAppleUser: session.user.userId)
    }

    func dismissRevokedNotice() { pendingSessionRevokedNotice = false }

#if DEBUG
    static func fixture(signedIn: Bool) -> SessionCoordinator {
        let example = AuthSession(
            user: AuthUser(userId: "fixture-user", account: "preview", displayName: "预览账号"),
            sessionId: "fixture-session", accessToken: "fixture-access", refreshToken: "fixture-refresh"
        )
        let store = InMemoryAuthSessionStore(session: signedIn ? example : nil)
        let coordinator = SessionCoordinator(
            store: store,
            client: BackendAPIClient(
                baseURL: signedIn ? nil : BackendConfiguration.current.baseURL,
                store: store
            ),
            monitorNetwork: !signedIn
        )
        if signedIn {
            coordinator.didStart = true
            coordinator.showMain(for: example.user, offline: false)
        }
        return coordinator
    }

    func login(account: String, password: String) async {
        let account = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state == .unauthenticated, !account.isEmpty, !password.isEmpty else { return }
        loginMessage = nil
        guard networkAvailable != false else {
            loginMessage = "auth.login.offline"
            return
        }
        state = .authenticating
        await authenticate(appleID: nil) { try await client.login(account: account, password: password) }
    }
#endif

    func beginAppleLogin() -> Bool {
        guard state == .unauthenticated else { return false }
        loginMessage = nil
        guard isNetworkAvailable else {
            loginMessage = "auth.login.offline"
            return false
        }
        state = .authenticating
        return true
    }

    func completeAppleLogin(_ result: Result<ASAuthorization, Error>, using apple: AppleSignInCoordinator) async {
        guard state == .authenticating else { return }
        do {
            await loginWithApple(try apple.finish(result))
        } catch {
            failAppleLogin(error)
        }
    }

    func failAppleLogin(_ error: Error) {
        guard state == .authenticating else { return }
        loginMessage = (error as? ASAuthorizationError)?.code == .canceled ? nil : "Apple 登录未完成，请重试"
        state = .unauthenticated
    }

    func loginWithApple(_ credential: AppleSignInCoordinator.Credential) async {
        guard state == .authenticating else { return }
        await authenticate(appleID: credential.userIdentifier) {
            try await client.loginWithApple(identityToken: credential.identityToken,
                                            rawNonce: credential.rawNonce, displayName: credential.displayName)
        }
    }

    private func authenticate(appleID: String?, request: () async throws -> AuthSession) async {
        do {
            try await accept(request(), appleID: appleID)
        } catch BackendAPIError.takeoverRequired(let token, _) {
            pendingTakeover = (token, appleID)
            state = .awaitingTakeover
        } catch {
            loginMessage = loginErrorMessage(error)
            state = .unauthenticated
        }
    }

    func cancelTakeover() {
        guard state == .awaitingTakeover else { return }
        pendingTakeover = nil
        state = .unauthenticated
    }

    func confirmTakeover() async {
        guard state == .awaitingTakeover, let pending = pendingTakeover else { return }
        pendingTakeover = nil
        state = .confirmingTakeover
        do {
            guard networkAvailable != false else { throw BackendAPIError.networkUnavailable }
            try await accept(client.confirmTakeover(takeoverToken: pending.token), appleID: pending.appleID)
        } catch BackendAPIError.takeoverTokenInvalid {
            failTakeover(pending.appleID == nil ? "auth.takeover.expired" : "登录状态已变化，请重新通过 Apple 登录")
        } catch BackendAPIError.takeoverConflict {
            failTakeover(pending.appleID == nil ? "auth.takeover.conflict" : "登录状态已变化，请重新通过 Apple 登录")
        } catch {
            failTakeover("auth.takeover.network")
        }
    }

    private func failTakeover(_ message: String) {
        loginMessage = message
        state = .unauthenticated
    }

    private func accept(_ session: AuthSession, appleID: String?) async throws {
        var session = session
        session.appleUserIdentifier = appleID
        try await client.activate(session)
        pendingChangesNotice = nil
        showMain(for: session.user, offline: networkAvailable == false)
    }

    private func loginErrorMessage(_ error: Error) -> String {
        switch error as? BackendAPIError {
#if DEBUG
        case .invalidCredentials: "auth.login.credentials"
        case .validationError: "auth.login.validation"
#endif
        case .networkUnavailable: "auth.login.offline"
        case .appleTokenInvalid: "Apple 登录凭证无效，请重新登录"
        case .appleAuthUnavailable: "Apple 登录服务暂时不可用，请稍后重试"
        case .accountDeleted: "该账号已注销"
        case .timeout: "auth.login.timeout"
        case .notConfigured: "登录服务尚未配置，请稍后重试"
        default: "auth.login.server"
        }
    }

    func deleteAccount(userId: String, credential: AppleSignInCoordinator.Credential?) async throws {
        guard case .authenticated = state, user?.userId == userId, !submittingDeletion,
              (user?.provider == .apple) == (credential != nil) else { throw BackendAPIError.appleTokenInvalid }
        submittingDeletion = true
        defer { submittingDeletion = false }
        sessionRevision += 1
        scheduledProbe?.cancel()
        let receipt = try await client.deleteAccount(credential: credential)
        await completeDeletion(userId: userId, receipt: receipt)
    }

    private func completeDeletion(userId: String, receipt: DeletionReceipt?) async {
        cleanupRetryUser = nil
        state = .deleting
        onWillEndSession?()
        user = nil
        pendingChangesNotice = nil
        pendingSessionRevokedNotice = false
        loginMessage = nil
        do {
            try cleanup.markAccepted(userId: userId)
            if let active = try store.loadSession(), active.user.userId != userId {
                try await cleanup.finish(userId: userId, store: store)
                showMain(for: active.user, offline: true)
                return
            }
            await onSessionInvalidatedCleanup?()
            try await client.clearSession()
            try await cleanup.finish(userId: userId, store: store)
        } catch {
            cleanupRetryUser = userId
            return
        }
        if let receipt {
            deletionOutcome = await client.deletionOutcome(receipt)
        } else {
            deletionOutcome = .unknown
        }
    }

    func retryDeletionCleanup() async {
        guard let id = cleanupRetryUser else { return }
        await completeDeletion(userId: id, receipt: nil)
    }

    func dismissDeletionResult() {
        guard deletionOutcome != nil else { return }
        deletionOutcome = nil
        state = .unauthenticated
    }

    func logout() async {
        guard case .authenticated = state, !submittingDeletion else { return }
        await signOut(revokedAppleUser: nil)
    }

    private func signOut(revokedAppleUser: String?) async {
        state = .loggingOut
        sessionRevision += 1
        scheduledProbe?.cancel()
        scheduledProbe = nil
        onWillEndSession?()
        if let userId = revokedAppleUser {
            let count = pendingChangesCounter(userId)
            pendingChangesNotice = count > 0 ? PendingChangesNotice(count: count) : nil
        }
        if isNetworkAvailable {
            await onWillLogout?()
        } else {
            await onSessionInvalidatedCleanup?()
        }
        if networkAvailable != false, client.baseURL != nil {
            try? await client.logout(deadline: .now + .milliseconds(2_500))
        }
        await endSession(revoked: false)
        if revokedAppleUser != nil { loginMessage = "你的 Apple 登录授权已撤销，请重新登录" }
    }

    private func showMain(for user: AuthUser, offline: Bool) {
        self.user = user
        state = .authenticated(isOffline: offline)
    }

    func verifySessionNow() async -> SessionVerificationResult {
        guard case .authenticated = state, let user else { return .revoked }
        guard networkAvailable != false, client.baseURL != nil else {
            showMain(for: user, offline: true)
            return .offline
        }
        scheduledProbe?.cancel()
        scheduledProbe = nil
        return await validate(fallback: user, deadline: .now + .seconds(3))
    }

    private func validate(
        fallback: AuthUser, deadline: ContinuousClock.Instant
    ) async -> SessionVerificationResult {
        lastProbe = .now
        let revision = sessionRevision
        do {
            let identity = try await client.me(deadline: deadline)
            guard revision == sessionRevision, acceptsValidation else { return .revoked }
            showMain(for: identity.user, offline: networkAvailable == false)
            return .valid
        } catch {
            guard revision == sessionRevision, acceptsValidation else { return .revoked }
            guard !Task.isCancelled else { return .offline }
            if let backendError = error as? BackendAPIError, backendError.invalidatesSession {
                await invalidateSession(userId: fallback.userId)
                return .revoked
            }
            showMain(for: fallback, offline: true)
            return .offline
        }
    }

    func handleSessionInvalidated() async {
        guard !submittingDeletion else { return }
        guard case .authenticated = state else { return }
        await invalidateSession()
    }

    private func invalidateSession(userId: String? = nil) async {
        sessionRevision += 1
        state = .loggingOut
        scheduledProbe?.cancel()
        scheduledProbe = nil
        onWillEndSession?()
        await onSessionInvalidatedCleanup?()
        let targetUserId = userId ?? user?.userId
        let count = targetUserId.map { pendingChangesCounter($0) } ?? 0
        pendingChangesNotice = count > 0 ? PendingChangesNotice(count: count) : nil
        await endSession(revoked: true)
    }

    private var acceptsValidation: Bool {
        guard !submittingDeletion else { return false }
        if case .authenticated = state { return true }
        return state == .booting
    }

    private func endSession(revoked: Bool) async {
        try? await client.clearSession()
        user = nil
        loginMessage = nil
        pendingSessionRevokedNotice = revoked
        state = .unauthenticated
    }

    private func scheduleProbe() {
        guard !submittingDeletion else { return }
        guard case .authenticated = state,
              networkAvailable != false, client.baseURL != nil, !isProbing else { return }
        scheduledProbe?.cancel()
        let now = ContinuousClock.now
        let nextAllowed = lastProbe.map { $0 + probeInterval } ?? now
        let deadline = max(now + debounce, nextAllowed)
        scheduledProbe = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: deadline) } catch { return }
            guard let self, case .authenticated = state,
                  networkAvailable != false, let user else { return }
            isProbing = true
            defer {
                isProbing = false
                scheduledProbe = nil
            }
            _ = await validate(fallback: user, deadline: .now + .seconds(3))
        }
    }
}
