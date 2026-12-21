/**
 * [INPUT]: 依赖内存会话和可控的 HTTP 响应。
 * [OUTPUT]: 验证注销请求、错误映射和独立查询凭证。
 * [POS]: 覆盖注销网络边界与会话隔离。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation
import Synchronization
import Testing
@testable import Bita

private let endpoint = URL(string: "https://account.example.test")!
private let jobID = "40cf6cf8-e48e-4362-9673-d19e0597649b"
private let saved = AuthSession(user: AuthUser(userId: "user", account: "test", displayName: "测试"),
                                sessionId: "sid", accessToken: "access", refreshToken: "refresh")

private func reply(_ request: URLRequest, _ status: Int, _ json: String) -> (Data, URLResponse) {
    (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
}

struct DeletionNetworkTests {
    @Test(arguments: [true, false])
    @MainActor func submission(apple: Bool) async throws {
        let store = InMemoryAuthSessionStore(session: saved)
        let client = BackendAPIClient(baseURL: endpoint, store: store) { request in
            #expect(request.httpMethod == "DELETE")
            #expect(request.url?.path == "/api/v1/me")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
            let data = try #require(request.httpBody)
            if apple {
                let body = try JSONDecoder().decode([String: [String: String]].self, from: data)
                #expect(body == ["appleReauth": ["identityToken": "jwt", "rawNonce": "nonce", "authorizationCode": "code"]])
            } else {
                let body = try JSONDecoder().decode([String: Bool].self, from: data)
                #expect(body == ["confirm": true])
            }
            return reply(request, 202, """
                {"deletion":{"id":"\(jobID)","status":"cleaning_data"},"statusToken":"ticket","statusTokenExpiresIn":900}
                """)
        }
        let receipt = try await client.deleteAccount(credential: apple ? .init(
            identityToken: "jwt", rawNonce: "nonce", userIdentifier: "apple", displayName: nil, authorizationCode: "code"
        ) : nil)
        #expect(receipt.deletion.id.uuidString.lowercased() == jobID)
        #expect(receipt.statusToken == "ticket")
    }

    @Test(arguments: [401, 403, 502, 200, 0])
    func rejectionKeepsSession(status: Int) async {
        let store = InMemoryAuthSessionStore(session: saved)
        let client = BackendAPIClient(baseURL: endpoint, store: store) { request in
            switch status {
            case 401: return reply(request, status, #"{"code":"APPLE_REAUTH_EXPIRED"}"#)
            case 403: return reply(request, status, #"{"code":"ACCOUNT_REAUTH_MISMATCH"}"#)
            case 502: return reply(request, status, #"{"code":"APPLE_REVOKE_FAILED"}"#)
            case 200: return reply(request, status, #"{"ok":true}"#)
            default: throw URLError(.timedOut)
            }
        }
        let expected: DeletionRequestError = [401: .expired, 403: .mismatch, 502: .revokeFailed][status] ?? .unknown
        await #expect(throws: expected) { try await client.deleteAccount(credential: nil) }
        #expect(store.loadSession() == saved)
    }

    @Test(arguments: ["completed", "failed", "expired", "timeout"])
    func pollAfterSessionCleared(result: String) async {
        let calls = Mutex(0)
        let client = BackendAPIClient(baseURL: endpoint, store: InMemoryAuthSessionStore()) { request in
            #expect(request.url?.path == "/api/v1/account-deletions/\(jobID)")
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "X-Deletion-Status-Token") == "ticket")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            if result == "expired" { return reply(request, 401, #"{"code":"DELETION_STATUS_TOKEN_INVALID"}"#) }
            if result == "timeout" { throw URLError(.timedOut) }
            let first = calls.withLock { $0 += 1; return $0 == 1 }
            let status = first ? "cleaning_data" : result
            return reply(request, 200, """
                {"deletion":{"id":"\(jobID)","status":"\(status)"}}
                """)
        }
        let receipt = DeletionReceipt(deletion: .init(id: UUID(uuidString: jobID)!, status: .cleaning), statusToken: "ticket")
        let outcome = await client.deletionOutcome(receipt)
        let expected: DeletionOutcome = ["completed": .completed, "failed": .failed][result] ?? .unknown
        #expect(outcome == expected)
    }
}
#endif
