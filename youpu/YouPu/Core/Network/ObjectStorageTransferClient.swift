/**
 * [INPUT]: 依赖对象存储预签名 URL、签名请求头和本地文件。
 * [OUTPUT]: 提供流式 PUT、GET 和脱敏错误。
 * [POS]: 使用独立会话执行签名请求。拒绝重定向及携带凭据的请求。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum ObjectStorageTransferError: Error, Equatable, Sendable {
    case insecureURLInRelease
    case invalidRequest
    case invalidResponse
    case fileTransferFailed
    case presignedExpired
    case objectNotFound
    case preconditionAlreadyExists
    case retryableHTTPStatus(Int)
    case nonRetryableHTTPStatus(Int)
    case networkFailure(URLError.Code)
    case cancelled
}

protocol ObjectStorageTransferring: Sendable {
    func uploadFile(
        fileURL: URL, to presignedURL: URL, method: String, headers: [String: String], timeout: TimeInterval
    ) async throws

    func downloadFile(from presignedURL: URL, toTemporaryURL destinationURL: URL, timeout: TimeInterval) async throws
}

struct ObjectStorageTransferClient: ObjectStorageTransferring {
    static let shared = ObjectStorageTransferClient()

    typealias Upload = @Sendable (URLRequest, URL) async throws -> URLResponse
    typealias Download = @Sendable (URLRequest) async throws -> (URL, URLResponse)

    private static let requestTimeout: TimeInterval = 60
    private static let resourceTimeout: TimeInterval = 120
    private static let credentialHeaders: Set<String> = ["authorization", "proxy-authorization", "cookie", "cookie2"]

    private let upload: Upload
    private let download: Download

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = Self.requestTimeout
        configuration.timeoutIntervalForResource = Self.resourceTimeout
        let session = URLSession(
            configuration: configuration, delegate: ObjectStorageRedirectPolicy(), delegateQueue: nil
        )
        self.init(
            upload: { request, file in
                let (_, response) = try await session.upload(for: request, fromFile: file)
                return response
            },
            download: { try await session.download(for: $0) }
        )
    }

    init(upload: @escaping Upload, download: @escaping Download) {
        self.upload = upload
        self.download = download
    }

    func uploadFile(
        fileURL: URL, to presignedURL: URL, method: String, headers: [String: String], timeout: TimeInterval = 60
    ) async throws {
        guard method == "PUT", fileURL.isFileURL,
              headers.keys.allSatisfy({ !Self.credentialHeaders.contains($0.lowercased()) }) else {
            throw ObjectStorageTransferError.invalidRequest
        }
        var request = try Self.makeRequest(for: presignedURL, method: method, timeout: timeout)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        assert(request.value(forHTTPHeaderField: "Authorization") == nil)
        do {
            try Task.checkCancellation()
            try Self.validateResponse(try await upload(request, fileURL), isUpload: true)
        } catch {
            throw Self.sanitized(error)
        }
    }

    func downloadFile(
        from presignedURL: URL, toTemporaryURL destinationURL: URL, timeout: TimeInterval = 60
    ) async throws {
        guard destinationURL.isFileURL else { throw ObjectStorageTransferError.invalidRequest }
        let request = try Self.makeRequest(for: presignedURL, method: "GET", timeout: timeout)
        do {
            try Task.checkCancellation()
            let (location, response) = try await download(request)
            defer { try? FileManager.default.removeItem(at: location) }
            try Task.checkCancellation()
            try Self.validateResponse(response, isUpload: false)
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.moveItem(at: location, to: destinationURL)
        } catch {
            throw Self.sanitized(error)
        }
    }

    static func validatePresignedURL(_ url: URL, requiresHTTPS: Bool) throws {
        let scheme = url.scheme?.lowercased()
        if requiresHTTPS, scheme != "https" { throw ObjectStorageTransferError.insecureURLInRelease }
        guard scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil else {
            throw ObjectStorageTransferError.invalidRequest
        }
    }

    private static func makeRequest(for url: URL, method: String, timeout: TimeInterval) throws -> URLRequest {
#if DEBUG
        try validatePresignedURL(url, requiresHTTPS: false)
#else
        try validatePresignedURL(url, requiresHTTPS: true)
#endif
        guard timeout.isFinite, timeout > 0 else { throw ObjectStorageTransferError.invalidRequest }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        return request
    }

    private static func validateResponse(_ response: URLResponse, isUpload: Bool) throws {
        guard let response = response as? HTTPURLResponse else { throw ObjectStorageTransferError.invalidResponse }
        switch response.statusCode {
        case 200...299: return
        case 403: throw ObjectStorageTransferError.presignedExpired
        case 404 where !isUpload: throw ObjectStorageTransferError.objectNotFound
        case 412 where isUpload: throw ObjectStorageTransferError.preconditionAlreadyExists
        case 408, 429, 500...599: throw ObjectStorageTransferError.retryableHTTPStatus(response.statusCode)
        default: throw ObjectStorageTransferError.nonRetryableHTTPStatus(response.statusCode)
        }
    }

    private static func sanitized(_ error: Error) -> ObjectStorageTransferError {
        if let transfer = error as? ObjectStorageTransferError { return transfer }
        if error is CancellationError { return .cancelled }
        if let network = error as? URLError {
            return network.code == .cancelled ? .cancelled : .networkFailure(network.code)
        }
        return .fileTransferFailed
    }
}

private final class ObjectStorageRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            return (.performDefaultHandling, nil)
        }
        return (.cancelAuthenticationChallenge, nil)
    }
}
