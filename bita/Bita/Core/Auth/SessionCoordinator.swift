/**
 * [INPUT]: 依赖共享后端客户端、认证存储和网络可达状态。
 * [OUTPUT]: 提供会话状态、未同步提示与失效收口。
 * [POS]: 启动、探活和任务 API 共用会话失效流程。冷启动使用已保存账号统计未同步实体。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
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
        case loggingOut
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
#if DEBUG
    private var pendingTakeoverToken: String?
#endif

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

        guard let session = try? store.loadSession() else {
            state = .unauthenticated
            return
        }

        let deadline = ContinuousClock.now + .seconds(3)
        while monitor != nil, networkAvailable == nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        if networkAvailable == false || client.baseURL == nil {
            showMain(for: session.user, offline: true)
            return
        }
        _ = await validate(fallback: session.user, deadline: deadline)
    }

    func networkDidChange(isAvailable: Bool) {
        let previous = networkAvailable
        networkAvailable = isAvailable
        if !isAvailable, case .authenticated = state {
            state = .authenticated(isOffline: true)
            scheduledProbe?.cancel()
        } else if isAvailable, previous == false {
            scheduleProbe()
        }
    }

    func handleSceneBecameActive() { scheduleProbe() }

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
        do {
            try await accept(client.login(account: account, password: password))
        } catch BackendAPIError.takeoverRequired(let token, _) {
            pendingTakeoverToken = token
            state = .awaitingTakeover
        } catch {
            loginMessage = loginErrorMessage(error)
            state = .unauthenticated
        }
    }

    func cancelTakeover() {
        guard state == .awaitingTakeover else { return }
        pendingTakeoverToken = nil
        state = .unauthenticated
    }

    func confirmTakeover() async {
        guard state == .awaitingTakeover, let token = pendingTakeoverToken else { return }
        pendingTakeoverToken = nil
        state = .confirmingTakeover
        do {
            guard networkAvailable != false else { throw BackendAPIError.networkUnavailable }
            try await accept(client.confirmTakeover(token: token))
        } catch BackendAPIError.takeoverTokenInvalid {
            failTakeover("auth.takeover.expired")
        } catch BackendAPIError.takeoverConflict {
            failTakeover("auth.takeover.conflict")
        } catch {
            failTakeover("auth.takeover.network")
        }
    }

    private func failTakeover(_ message: String) {
        loginMessage = message
        state = .unauthenticated
    }

    private func accept(_ session: AuthSession) async throws {
        try await client.activate(session)
        pendingChangesNotice = nil
        showMain(for: session.user, offline: networkAvailable == false)
    }

    private func loginErrorMessage(_ error: Error) -> String {
        switch error as? BackendAPIError {
        case .invalidCredentials: "auth.login.credentials"
        case .validationError: "auth.login.validation"
        case .networkUnavailable: "auth.login.network"
        case .timeout: "auth.login.timeout"
        case .notConfigured: "auth.login.configuration"
        default: "auth.login.server"
        }
    }
#endif

    func logout() async {
        guard case .authenticated = state else { return }
        state = .loggingOut
        sessionRevision += 1
        scheduledProbe?.cancel()
        scheduledProbe = nil
        onWillEndSession?()
        await onWillLogout?()
        if networkAvailable != false, client.baseURL != nil {
            try? await client.logout(deadline: .now + .milliseconds(2_500))
        }
        await endSession(revoked: false)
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
