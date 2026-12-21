/**
 * [INPUT]: 依赖 AuthenticationServices、Security 和 CryptoKit。
 * [OUTPUT]: 从登录结果或系统 Apple ID 凭证生成重认证和登录参数。
 * [POS]: 将单次授权请求的随机串与系统返回的凭证配对。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import AuthenticationServices
import CryptoKit
import Security

@MainActor
final class AppleSignInCoordinator {
    enum Mode { case login, reauthentication }

    struct Credential {
        let identityToken: String
        let rawNonce: String
        let userIdentifier: String
        let displayName: String?
        let authorizationCode: String?
    }

    private var pending: (nonce: String, mode: Mode)?

    static func rawNonce() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw AuthSessionStoreError.unexpectedStatus(status) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func digest(_ nonce: String) -> String {
        SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func prepare(_ request: ASAuthorizationAppleIDRequest, mode: Mode = .login) throws {
        pending = nil
        let nonce = try Self.rawNonce()
        pending = (nonce, mode)
        request.nonce = Self.digest(nonce)
        if mode == .login { request.requestedScopes = [.fullName, .email] }
    }

    func finish(_ result: Result<ASAuthorization, Error>) throws -> Credential {
        defer { pending = nil }
        guard let credential = try result.get().credential as? ASAuthorizationAppleIDCredential else {
            throw BackendAPIError.appleTokenInvalid
        }
        return try finish(credential)
    }

    func finish(_ credential: ASAuthorizationAppleIDCredential) throws -> Credential {
        defer { pending = nil }
        guard let pending,
              let data = credential.identityToken, let token = String(data: data, encoding: .utf8),
              !token.isEmpty, !credential.user.isEmpty else { throw BackendAPIError.appleTokenInvalid }
        let name = credential.fullName.map {
            PersonNameComponentsFormatter().string(from: $0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        if pending.mode == .reauthentication, code?.isEmpty != false { throw BackendAPIError.appleTokenInvalid }
        return Credential(identityToken: token, rawNonce: pending.nonce, userIdentifier: credential.user,
                          displayName: pending.mode == .login && name?.isEmpty == false ? name : nil,
                          authorizationCode: pending.mode == .reauthentication ? code : nil)
    }
}
