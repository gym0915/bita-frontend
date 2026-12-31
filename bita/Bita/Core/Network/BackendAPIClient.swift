/**
 * [INPUT]: 依赖认证存储、单飞刷新与 URLSession。
 * [OUTPUT]: 提供 Apple 登录、通用接管、鉴权请求、注销进度查询凭证传递、构建地址配置和后端错误类型。
 * [POS]: 从 /me 同步当前会话的短 ID。统一鉴权请求、食记与任务错误映射。向账号订阅服务发送任务事件。分诊配额错误保留剩余名额。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct BackendConfiguration {
    let baseURL: URL?

    static var current: Self {
#if DEBUG
        let devURL = ProcessInfo.processInfo.environment["DEV_BACKEND_URL"]
            ?? Bundle.main.object(forInfoDictionaryKey: "DevBackendURL") as? String
        let allowInsecureDevURL = true
#else
        let devURL: String? = nil
        let allowInsecureDevURL = false
#endif
        let releaseURL = Bundle.main.object(forInfoDictionaryKey: "BackendURL") as? String
        return resolve(devURL: devURL, releaseURL: releaseURL, allowInsecureDevURL: allowInsecureDevURL)
    }

    static func resolve(devURL: String?, releaseURL: String?, allowInsecureDevURL: Bool) -> Self {
        if allowInsecureDevURL, let url = validatedURL(devURL, allowedSchemes: ["http", "https"]) {
            return Self(baseURL: url)
        }
        if let url = validatedURL(releaseURL, allowedSchemes: ["https"]) {
            return Self(baseURL: url)
        }
        return Self(baseURL: nil)
    }

    private static func validatedURL(_ raw: String?, allowedSchemes: Set<String>) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              allowedSchemes.contains(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
            return nil
        }
        return url
    }
}

enum BackendAPIError: Error, Equatable, Sendable {
    case appleTokenInvalid, appleAuthUnavailable, accountDeleted
    case networkUnavailable, timeout, serverError(Int), invalidResponse, notConfigured
    case noSession, tokenExpired, tokenInvalid, sessionRevoked, invalidRefreshToken
    case invalidCredentials, validationError(message: String?), takeoverTokenInvalid, takeoverConflict
    case billing(BillingIssue)
    case jobNotFound, idempotencyConflict, jobRetryNotAllowed, mealAlreadyAnalyzed
    case mealNotFound, mealSnapshotConflict, mealEditInProgress, mealNoNutritionSnapshot
    case mediaNotFound, mediaDeleted, mediaObjectMissing, mediaVerificationFailed
    case mediaInUse(referenceCount: Int?)
    case tooManyActiveJobs(message: String?)
    case triageTooManyActiveJobs(message: String?, remainingSlots: Int)
    case triageAlreadyConfirmed
    case takeoverRequired(takeoverToken: String, expiresIn: Int)
    case unexpectedStatus(Int)

    var invalidatesSession: Bool {
        switch self {
        case .sessionRevoked, .invalidRefreshToken, .tokenInvalid: true
        default: false
        }
    }

    fileprivate static func decode(status: Int, data: Data) -> Self {
        let payload = try? JSONDecoder().decode(ErrorPayload.self, from: data)
        if let issue = BillingIssue.decode(status: status, code: payload?.code, data: data) { return .billing(issue) }
        switch (status, payload?.code) {
        case (_, "APPLE_TOKEN_INVALID"): return .appleTokenInvalid
        case (_, "APPLE_AUTH_UNAVAILABLE"): return .appleAuthUnavailable
        case (_, "ACCOUNT_DELETED"): return .accountDeleted
        case (500...599, _): return .serverError(status)
        case (400, "VALIDATION_ERROR"): return .validationError(message: payload?.message)
        case (404, "MEAL_NOT_FOUND"): return .mealNotFound
        case (404, "JOB_NOT_FOUND"): return .jobNotFound
        case (404, "MEDIA_NOT_FOUND"): return .mediaNotFound
        case (409, "MEDIA_DELETED"): return .mediaDeleted
        case (409, "MEDIA_OBJECT_MISSING"): return .mediaObjectMissing
        case (422, "MEDIA_VERIFICATION_FAILED"): return .mediaVerificationFailed
        case (409, "MEDIA_IN_USE"): return .mediaInUse(referenceCount: payload?.details?.referenceCount)
        case (409, "IDEMPOTENCY_CONFLICT"): return .idempotencyConflict
        case (409, "JOB_RETRY_NOT_ALLOWED"): return .jobRetryNotAllowed
        case (409, "MEAL_SNAPSHOT_CONFLICT"): return .mealSnapshotConflict
        case (409, "MEAL_EDIT_IN_PROGRESS"): return .mealEditInProgress
        case (409, "MEAL_NO_NUTRITION_SNAPSHOT"): return .mealNoNutritionSnapshot
        case (409, "MEAL_ALREADY_ANALYZED"): return .mealAlreadyAnalyzed
        case (409, "TRIAGE_ALREADY_CONFIRMED"): return .triageAlreadyConfirmed
        case (429, "TOO_MANY_ACTIVE_JOBS"):
            if let slots = payload?.details?.remainingSlots { return .triageTooManyActiveJobs(message: payload?.message, remainingSlots: slots) }
            return .tooManyActiveJobs(message: payload?.message)
        case (401, "INVALID_CREDENTIALS"): return .invalidCredentials
        case (401, "TOKEN_EXPIRED"): return .tokenExpired
        case (401, "TOKEN_INVALID"), (401, "TOKEN_MISSING"): return .tokenInvalid
        case (401, "SESSION_REVOKED"): return .sessionRevoked
        case (401, "INVALID_REFRESH_TOKEN"): return .invalidRefreshToken
        case (401, "TAKEOVER_TOKEN_INVALID"): return .takeoverTokenInvalid
        case (409, "TAKEOVER_CONFLICT"): return .takeoverConflict
        case (409, "TAKEOVER_REQUIRED"):
            guard let token = payload?.takeoverToken, let expiresIn = payload?.expiresIn else {
                return .invalidResponse
            }
            return .takeoverRequired(takeoverToken: token, expiresIn: expiresIn)
        default: return .unexpectedStatus(status)
        }
    }

    private struct ErrorPayload: Decodable {
        let code: String
        let message: String?
        let takeoverToken: String?
        let expiresIn: Int?
        let details: Details?

        private enum CodingKeys: String, CodingKey { case code, message, takeoverToken, expiresIn, details }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            code = try fields.decode(String.self, forKey: .code)
            message = try fields.decodeIfPresent(String.self, forKey: .message)
            takeoverToken = try fields.decodeIfPresent(String.self, forKey: .takeoverToken)
            expiresIn = try fields.decodeIfPresent(Int.self, forKey: .expiresIn)
            details = try? fields.decode(Details.self, forKey: .details)
        }

        struct Details: Decodable {
            let referenceCount: Int?
            let remainingSlots: Int?
        }
    }
}

struct BackendTokenPair: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
    var expiresIn: Int?

    var expiration: Date? { expiresIn.map { Date().addingTimeInterval(Double($0)) } }
}

private struct LoginResponse: Decodable, Sendable {
    let user: AuthUser
    let sessionId: String
    let tokens: BackendTokenPair

    init(from decoder: Decoder) throws {
        enum Keys: CodingKey { case user, sessionId }
        let fields = try decoder.container(keyedBy: Keys.self)
        user = try fields.decode(AuthUser.self, forKey: .user)
        sessionId = try fields.decode(String.self, forKey: .sessionId)
        tokens = try BackendTokenPair(from: decoder)
    }

    var session: AuthSession {
        AuthSession(user: user, sessionId: sessionId, accessToken: tokens.accessToken,
                    refreshToken: tokens.refreshToken, accessTokenExpiresAt: tokens.expiration)
    }
}

struct BackendIdentity: Decodable, Sendable {
    let user: AuthUser
    let sessionId: String

    init(from decoder: Decoder) throws {
        enum Keys: CodingKey { case sessionId }
        user = try AuthUser(from: decoder)
        sessionId = try decoder.container(keyedBy: Keys.self).decode(String.self, forKey: .sessionId)
    }
}

struct BackendAPIClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let billingEvents = BillingEvents()
    let baseURL: URL?
    private let transport: Transport
    private let refresher: SingleFlightTokenRefresher
    private let store: any AuthSessionStoring

    init(baseURL: URL?, store: any AuthSessionStoring, transport: Transport? = nil) {
        self.baseURL = baseURL
        self.store = store
        refresher = SingleFlightTokenRefresher(store: store)
        if let transport {
            self.transport = transport
        } else {
            let session = URLSession(configuration: .ephemeral, delegate: BackendRedirectPolicy(), delegateQueue: nil)
            self.transport = { try await session.data(for: $0) }
        }
    }

    func activate(_ session: AuthSession) async throws { try await refresher.activate(session) }
    func clearSession() async throws { try await refresher.clear() }

#if DEBUG
    func login(account: String, password: String) async throws -> AuthSession {
        let response: LoginResponse = try await request(
            "auth/dev-login", body: ["account": account, "password": password, "installationId": store.installationID()]
        )
        return response.session
    }
#endif

    func loginWithApple(identityToken: String, rawNonce: String, displayName: String?) async throws -> AuthSession {
        var body = ["identityToken": identityToken, "rawNonce": rawNonce, "installationId": try store.installationID()]
        body["displayName"] = displayName
        let response: LoginResponse = try await request("auth/apple", body: body)
        return response.session
    }

    func confirmTakeover(takeoverToken: String) async throws -> AuthSession {
        let response: LoginResponse = try await request(
            "auth/takeover", body: ["takeoverToken": takeoverToken, "installationId": store.installationID()]
        )
        return response.session
    }

    func me(deadline: ContinuousClock.Instant) async throws -> BackendIdentity {
        let identity: BackendIdentity = try await authorized("me", deadline: deadline)
        try? await refresher.cacheShortId(from: identity)
        return identity
    }

    func logout(deadline: ContinuousClock.Instant) async throws {
        let result: LogoutResponse = try await authorized(
            "auth/logout", method: "POST", body: [String: String](), deadline: deadline
        )
        guard result.ok else { throw BackendAPIError.invalidResponse }
    }

    private struct LogoutResponse: Decodable, Sendable {
        let ok: Bool
    }

    struct EmptyResponse: Decodable, Sendable {}

    func authorized<Response: Decodable & Sendable>(
        _ path: String, deadline: ContinuousClock.Instant
    ) async throws -> Response {
        try await authorized(path, body: Optional<String>.none, deadline: deadline)
    }

    func authorized<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ path: String,
        method: String = "GET",
        body: Body?,
        query: [URLQueryItem] = [],
        expectedUser: String? = nil,
        deadline: ContinuousClock.Instant
    ) async throws -> Response {
        let original = try await refresher.current()
        if let expectedUser, original.session.user.userId != expectedUser { throw BackendAPIError.noSession }
        do {
            if let expiry = original.session.accessTokenExpiresAt, expiry <= .now {
                throw BackendAPIError.tokenExpired
            }
            return try await send(using: original)
        } catch BackendAPIError.tokenExpired {
            try Task.checkCancellation()
            let fresh = try await refresher.refresh(original) { token in
                try await request("auth/refresh", body: ["refreshToken": token], deadline: deadline)
            }
            return try await send(using: fresh)
        }

        func send(using snapshot: SingleFlightTokenRefresher.Snapshot) async throws -> Response {
            do {
                let result: Response = try await request(
                    path, method: method, body: body, query: query, accessToken: snapshot.session.accessToken, deadline: deadline
                )
                try await refresher.checkCurrent(snapshot)
                let status = (result as? BackendJobDetailResponse)?.job.status
                if (method == "POST" && path.hasPrefix("jobs/")) || status == .succeeded || status == .failed {
                    await billingEvents.report(userId: snapshot.session.user.userId)
                }
                return result
            } catch {
                try await refresher.checkCurrent(snapshot)
                if method == "POST", path.hasPrefix("jobs/") {
                    var issue: BillingIssue?
                    if case BackendAPIError.billing(let reason) = error { issue = reason }
                    await billingEvents.report(userId: snapshot.session.user.userId, issue: issue)
                }
                throw error
            }
        }
    }

    func request<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ path: String,
        method: String = "POST",
        body: Body?,
        query: [URLQueryItem] = [],
        accessToken: String? = nil,
        deletionStatusToken: String? = nil,
        deadline: ContinuousClock.Instant = .now + .seconds(10)
    ) async throws -> Response {
        guard let baseURL else { throw BackendAPIError.notConfigured }
        try Task.checkCancellation()
        let remaining = ContinuousClock.now.duration(to: deadline)
        guard remaining > .zero else { throw BackendAPIError.timeout }
        let time = remaining.components
        let endpoint = baseURL.appending(path: "api/v1/\(path)")
        var request = URLRequest(
            url: query.isEmpty ? endpoint : endpoint.appending(queryItems: query),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: Double(time.seconds) + Double(time.attoseconds) / 1e18
        )
        request.httpMethod = method
        if let body {
            request.httpBody = try Self.requestEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        if let deletionStatusToken {
            request.setValue(deletionStatusToken, forHTTPHeaderField: "X-Deletion-Status-Token")
        }
        let outbound = request
        do {
            return try await withThrowingTaskGroup(of: Response.self) { group in
                group.addTask {
                    let (data, response) = try await transport(outbound)
                    guard let http = response as? HTTPURLResponse else { throw BackendAPIError.invalidResponse }
                    guard (200...299).contains(http.statusCode) else {
                        if Response.self == DeletionReceipt.self,
                           let reason = DeletionRequestError.decode(data) { throw reason }
                        throw BackendAPIError.decode(status: http.statusCode, data: data)
                    }
                    if path == "billing/apple/transactions", http.statusCode != 200 { throw BackendAPIError.invalidResponse }
                    if Response.self == DeletionReceipt.self, http.statusCode != 202 {
                        throw BackendAPIError.invalidResponse
                    }
                    if Response.self == EmptyResponse.self, data.isEmpty, let empty = EmptyResponse() as? Response {
                        return empty
                    }
                    guard let value = try? Self.responseDecoder().decode(Response.self, from: data) else {
                        throw BackendAPIError.invalidResponse
                    }
                    return value
                }
                group.addTask {
                    try await ContinuousClock().sleep(until: deadline)
                    throw BackendAPIError.timeout
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw BackendAPIError.invalidResponse }
                return result
            }
        } catch let error as URLError {
            switch error.code {
            case .cancelled where Task.isCancelled:
                throw CancellationError()
            case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                 .dataNotAllowed, .internationalRoamingOff, .callIsActive:
                throw BackendAPIError.networkUnavailable
            default:
                // 超时和连接中断等错误无法确认服务器是否收到请求。
                throw BackendAPIError.timeout
            }
        }
    }
    enum ConditionalGetResponse<Response: Decodable & Sendable>: Sendable {
        case notModified(etag: String?)
        case modified(Response, etag: String?)
    }

    /// 公开只读条件 GET（不携带鉴权头），支持 If-None-Match / 304 与 ETag 提取。
    func publicConditionalGet<Response: Decodable & Sendable>(
        _ path: String,
        ifNoneMatch etag: String? = nil,
        deadline: ContinuousClock.Instant = .now + .seconds(15)
    ) async throws -> ConditionalGetResponse<Response> {
        guard let baseURL else { throw BackendAPIError.notConfigured }
        try Task.checkCancellation()
        let remaining = ContinuousClock.now.duration(to: deadline)
        guard remaining > .zero else { throw BackendAPIError.timeout }
        let time = remaining.components
        let endpoint = baseURL.appending(path: "api/v1/\(path)")
        var request = URLRequest(
            url: endpoint,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: Double(time.seconds) + Double(time.attoseconds) / 1e18
        )
        request.httpMethod = "GET"
        if let cleanETag = etag?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanETag.isEmpty {
            request.setValue(cleanETag, forHTTPHeaderField: "If-None-Match")
        }
        let outbound = request
        do {
            return try await withThrowingTaskGroup(of: ConditionalGetResponse<Response>.self) { group in
                group.addTask {
                    let (data, response) = try await transport(outbound)
                    guard let http = response as? HTTPURLResponse else { throw BackendAPIError.invalidResponse }
                    let responseETag = http.value(forHTTPHeaderField: "ETag")
                    if http.statusCode == 304 {
                        return .notModified(etag: responseETag ?? etag)
                    }
                    guard http.statusCode == 200 else {
                        throw BackendAPIError.decode(status: http.statusCode, data: data)
                    }
                    guard let value = try? Self.responseDecoder().decode(Response.self, from: data) else {
                        throw BackendAPIError.invalidResponse
                    }
                    return .modified(value, etag: responseETag)
                }
                group.addTask {
                    try await ContinuousClock().sleep(until: deadline)
                    throw BackendAPIError.timeout
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw BackendAPIError.invalidResponse }
                return result
            }
        } catch let error as URLError {
            switch error.code {
            case .cancelled where Task.isCancelled:
                throw CancellationError()
            case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
                 .dataNotAllowed, .internationalRoamingOff, .callIsActive:
                throw BackendAPIError.networkUnavailable
            default:
                throw BackendAPIError.timeout
            }
        }
    }

    static func requestEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
        }
        return encoder
    }

    static func responseDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(value) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date")
        }
        return decoder
    }
}

private final class BackendRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
