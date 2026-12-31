/**
 * [INPUT]: 依赖激活会话存储和令牌刷新请求。
 * [OUTPUT]: 提供短 ID 缓存、单飞刷新与会话代际校验。
 * [POS]: 串行提交激活会话。拒绝退出后返回的刷新结果。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */

actor SingleFlightTokenRefresher {
    struct Snapshot: Sendable {
        let session: AuthSession
        fileprivate let generation: Int
    }

    private let store: any AuthSessionStoring
    private var generation = 0
    private var flight: Task<Snapshot, Error>?
    private var terminalError: BackendAPIError?

    init(store: any AuthSessionStoring) {
        self.store = store
    }

    func current() throws -> Snapshot {
        guard let session = try store.loadSession() else { throw BackendAPIError.noSession }
        return Snapshot(session: session, generation: generation)
    }

    func checkCurrent(_ snapshot: Snapshot) throws {
        guard snapshot.generation == generation else { throw BackendAPIError.noSession }
    }

    func cacheShortId(from identity: BackendIdentity) throws {
        guard let shortId = identity.user.shortId,
              var session = try store.loadSession(),
              session.sessionId == identity.sessionId,
              session.user.userId == identity.user.userId,
              session.user.shortId != shortId else { return }
        session.user.shortId = shortId
        try store.saveSession(session)
    }

    func activate(_ session: AuthSession) throws {
        try store.saveSession(session)
        advanceGeneration()
    }

    func clear() throws {
        advanceGeneration()
        try store.clearSession()
    }

    func refresh(
        _ expired: Snapshot,
        using request: @escaping @Sendable (String) async throws -> BackendTokenPair
    ) async throws -> Snapshot {
        try checkCurrent(expired)
        let latest = try current()
        if latest.session.accessToken != expired.session.accessToken { return latest }
        if let terminalError { throw terminalError }
        if let flight { return try await flight.value }

        let task = Task {
            defer { if expired.generation == generation { flight = nil } }
            let tokens: BackendTokenPair
            do {
                tokens = try await request(expired.session.refreshToken)
            } catch {
                try checkCurrent(expired)
                if let error = error as? BackendAPIError, error.invalidatesSession {
                    terminalError = error
                }
                throw error
            }
            try checkCurrent(expired)
            let session = AuthSession(
                user: try current().session.user, sessionId: expired.session.sessionId,
                accessToken: tokens.accessToken, refreshToken: tokens.refreshToken,
                appleUserIdentifier: expired.session.appleUserIdentifier, accessTokenExpiresAt: tokens.expiration
            )
            try store.saveSession(session)
            return Snapshot(session: session, generation: generation)
        }
        flight = task
        return try await task.value
    }

    private func advanceGeneration() {
        generation += 1
        terminalError = nil
        flight?.cancel()
        flight = nil
    }
}
