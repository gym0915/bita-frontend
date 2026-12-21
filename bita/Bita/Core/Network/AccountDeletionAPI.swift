/**
 * [INPUT]: 依赖共享鉴权客户端、Apple 重认证凭证和注销回执。
 * [OUTPUT]: 提供注销提交、错误说明和限时清理进度查询。
 * [POS]: 提交时使用当前会话。受理后仅使用本次注销的查询凭证。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum DeletionOutcome: Equatable, Sendable { case completed, pending, failed, unknown }

struct DeletionProgress: Decodable, Sendable {
    enum Status: String, Decodable, Sendable { case cleaning = "cleaning_data", completed, failed }
    let id: UUID
    let status: Status
}

struct DeletionReceipt: Decodable, Sendable {
    let deletion: DeletionProgress
    let statusToken: String
}

enum DeletionRequestError: LocalizedError, Equatable, Sendable {
    case expired, mismatch, revokeFailed, unavailable, offline, invalidSession, unknown

    static func decode(_ data: Data) -> Self? {
        struct Payload: Decodable { let code: String }
        switch try? JSONDecoder().decode(Payload.self, from: data).code {
        case "APPLE_REAUTH_EXPIRED", "APPLE_TOKEN_INVALID", "ACCOUNT_REAUTH_REQUIRED", "APPLE_NONCE_MISMATCH":
            return .expired
        case "ACCOUNT_REAUTH_MISMATCH": return .mismatch
        case "APPLE_REVOKE_FAILED": return .revokeFailed
        case "APPLE_AUTH_UNAVAILABLE": return .unavailable
        default: return nil
        }
    }

    var errorDescription: String? {
        switch self {
        case .expired: "Apple 身份验证已失效，请重新验证后再注销。"
        case .mismatch: "验证的 Apple 账号与当前登录账号不一致。"
        case .revokeFailed: "Apple 授权撤销失败，请稍后重试。"
        case .unavailable: "暂时无法验证 Apple 身份，请稍后重试。"
        case .offline: "无法连接服务器，请检查网络后重试。"
        case .invalidSession: "当前登录已失效，请先确认账号状态。"
        case .unknown: "暂时无法确认注销是否已受理。本机数据已保留，请联网后核实账号状态。"
        }
    }
}

extension BackendAPIClient {
    func deleteAccount(credential: AppleSignInCoordinator.Credential?) async throws -> DeletionReceipt {
        struct Body: Encodable, Sendable {
            var appleReauth: [String: String]?
            var confirm: Bool?
        }
        var body = Body()
        if let credential {
            guard let code = credential.authorizationCode, !code.isEmpty else { throw DeletionRequestError.expired }
            body.appleReauth = ["identityToken": credential.identityToken, "rawNonce": credential.rawNonce,
                                "authorizationCode": code]
        } else {
#if DEBUG
            body.confirm = true
#else
            throw DeletionRequestError.expired
#endif
        }
        do {
            return try await authorized("me", method: "DELETE", body: body, deadline: .now + .seconds(25))
        } catch let error as DeletionRequestError {
            throw error
        } catch BackendAPIError.networkUnavailable {
            throw DeletionRequestError.offline
        } catch let error as BackendAPIError where error.invalidatesSession || error == .noSession {
            throw DeletionRequestError.invalidSession
        } catch {
            throw DeletionRequestError.unknown
        }
    }

    func deletionOutcome(_ receipt: DeletionReceipt) async -> DeletionOutcome {
        struct StatusResponse: Decodable, Sendable { let deletion: DeletionProgress }
        let deadline = ContinuousClock.now + .seconds(8)
        var progress = receipt.deletion
        do {
            while progress.status == .cleaning {
                let response: StatusResponse = try await request(
                    "account-deletions/\(progress.id.uuidString.lowercased())", method: "GET",
                    body: Optional<String>.none, deletionStatusToken: receipt.statusToken, deadline: deadline
                )
                guard response.deletion.id == receipt.deletion.id else { return .unknown }
                progress = response.deletion
                if progress.status == .cleaning {
                    guard ContinuousClock.now + .seconds(1) < deadline else { return .pending }
                    try await Task.sleep(for: .seconds(1))
                }
            }
            return progress.status == .completed ? .completed : .failed
        } catch {
            return .unknown
        }
    }
}
