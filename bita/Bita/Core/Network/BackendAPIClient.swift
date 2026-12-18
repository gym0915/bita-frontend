/**
 * [INPUT]: 依赖认证存储、单飞刷新与 URLSession。
 * [OUTPUT]: 提供鉴权请求、构建地址配置和后端错误类型。
 * [POS]: 统一鉴权请求和错误映射。分诊配额错误保留剩余名额。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct BackendConfiguration {
    let baseURL: URL?

    static var current: Self {
#if DEBUG
        let value = ProcessInfo.processInfo.environment["YOUPU_DEV_BACKEND_URL"]
            ?? Bundle.main.object(forInfoDictionaryKey: "YouPuDevBackendURL") as? String
        if let value, let url = URL(string: value), url.host != nil,
           ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           url.user == nil, url.password == nil, url.query == nil, url.fragment == nil {
            return Self(baseURL: url)
        }
#endif
        return Self(baseURL: nil)
    }
}

enum BackendAPIError: Error, Equatable, Sendable {
    case networkUnavailable, timeout, serverError(Int), invalidResponse, notConfigured
    case noSession, tokenExpired, tokenInvalid, sessionRevoked, invalidRefreshToken
    case invalidCredentials, validationError(message: String?), takeoverTokenInvalid, takeoverConflict
    case jobNotFound, idempotencyConflict, jobRetryNotAllowed, mealAlreadyAnalyzed
    case mealSnapshotConflict, mealEditInProgress, mealNoNutritionSnapshot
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
        if (500...599).contains(status) { return .serverError(status) }
        let payload = try? JSONDecoder().decode(ErrorPayload.self, from: data)
        switch (status, payload?.code) {
        case (400, "VALIDATION_ERROR"): return .validationError(message: payload?.message)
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
}

struct BackendIdentity: Decodable, Sendable {
    let userId: String
    let account: String
    let displayName: String
    let sessionId: String

    var user: AuthUser { AuthUser(userId: userId, account: account, displayName: displayName) }
}

struct BackendAPIClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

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
        try await request(
            "auth/dev-login", body: ["account": account, "password": password, "installationId": store.installationID()]
        )
    }

    func confirmTakeover(token: String) async throws -> AuthSession {
        try await request(
            "auth/dev-login/takeover", body: ["takeoverToken": token, "installationId": store.installationID()]
        )
    }
#endif

    func me(deadline: ContinuousClock.Instant) async throws -> BackendIdentity {
        try await authorized("me", deadline: deadline)
    }

    func logout(deadline: ContinuousClock.Instant) async throws {
        let snapshot = try await refresher.current()
        let _: LogoutResponse = try await request(
            "auth/logout", body: [String: String](), accessToken: snapshot.session.accessToken, deadline: deadline
        )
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
        deadline: ContinuousClock.Instant
    ) async throws -> Response {
        let original = try await refresher.current()
        do {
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
                return result
            } catch {
                try await refresher.checkCurrent(snapshot)
                throw error
            }
        }
    }

    private func request<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        _ path: String,
        method: String = "POST",
        body: Body?,
        query: [URLQueryItem] = [],
        accessToken: String? = nil,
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
        let outbound = request
        do {
            return try await withThrowingTaskGroup(of: Response.self) { group in
                group.addTask {
                    let (data, response) = try await transport(outbound)
                    guard let http = response as? HTTPURLResponse else { throw BackendAPIError.invalidResponse }
                    guard (200...299).contains(http.statusCode) else {
                        throw BackendAPIError.decode(status: http.statusCode, data: data)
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
