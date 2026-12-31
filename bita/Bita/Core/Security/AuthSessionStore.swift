/**
 * [INPUT]: 依赖 Security 和 Synchronization。
 * [OUTPUT]: 提供含可选短 ID 的用户模型、登录来源、Apple 标识、令牌有效期和认证会话、安装标识和两种会话存储。
 * [POS]: 隔离激活会话与安装标识。退出保留安装标识，注销清除安装标识。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Security
#if DEBUG
import Synchronization
#endif

enum AuthProvider: String, Codable, Sendable {
    case apple
    case devPassword = "dev_password"
}

struct AuthUser: Codable, Equatable, Sendable {
    let userId: String
    var shortId: String?
    let account: String
    let displayName: String
    var provider: AuthProvider = .devPassword
    var email: String?
    var isPrivateEmail = false
}

extension AuthUser {
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        userId = try fields.decode(String.self, forKey: .userId)
        let id = try fields.decodeIfPresent(String.self, forKey: .shortId)
        shortId = id.flatMap { value in
            value.utf8.count == 8 && value.utf8.allSatisfy { (48...57).contains($0) } ? value : nil
        }
        displayName = try fields.decode(String.self, forKey: .displayName)
        provider = try fields.decodeIfPresent(AuthProvider.self, forKey: .provider) ?? .devPassword
        email = try fields.decodeIfPresent(String.self, forKey: .email)
        account = try fields.decodeIfPresent(String.self, forKey: .account) ?? email ?? displayName
        isPrivateEmail = try fields.decodeIfPresent(Bool.self, forKey: .isPrivateEmail)
            ?? (email?.lowercased().hasSuffix("@privaterelay.appleid.com") == true)
    }
}

struct AuthSession: Codable, Equatable, Sendable {
    var user: AuthUser
    let sessionId: String
    let accessToken: String
    let refreshToken: String
    var appleUserIdentifier: String?
    var accessTokenExpiresAt: Date?
}

enum AuthSessionStoreError: Error, Equatable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidData
}

protocol AuthSessionStoring: Sendable {
    func loadSession() throws -> AuthSession?
    func saveSession(_ session: AuthSession) throws
    func clearSession() throws
    func installationID() throws -> String
    func clearInstallationID() throws
}

struct KeychainAuthSessionStore: AuthSessionStoring {
    private enum Record: String {
        case session = "auth-session"
        case installation = "installation-id"
    }

    private let service: String

    init(service: String = (Bundle.main.bundleIdentifier ?? "com.guqinghua.bita") + ".auth") {
        self.service = service
    }

    func loadSession() throws -> AuthSession? {
        guard let data = try read(.session) else { return nil }
        return try JSONDecoder().decode(AuthSession.self, from: data)
    }

    func saveSession(_ session: AuthSession) throws {
        let bytes = try JSONEncoder().encode(session)
        let addStatus = insert(bytes, into: .session)
        if addStatus == errSecDuplicateItem {
            try check(SecItemUpdate(query(.session) as CFDictionary, [kSecValueData as String: bytes] as CFDictionary))
        } else {
            try check(addStatus)
        }
    }

    func clearSession() throws {
        try delete(.session)
    }

    func clearInstallationID() throws {
        try delete(.installation)
    }

    private func delete(_ record: Record) throws {
        let status = SecItemDelete(query(record) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    func installationID() throws -> String {
        if let data = try read(.installation) { return try decodeInstallationID(data) }
        let id = UUID().uuidString
        let status = insert(Data(id.utf8), into: .installation)
        if status == errSecDuplicateItem, let data = try read(.installation) {
            return try decodeInstallationID(data)
        }
        try check(status)
        return id
    }

    private func decodeInstallationID(_ data: Data) throws -> String {
        guard let id = String(data: data, encoding: .utf8), UUID(uuidString: id) != nil else {
            throw AuthSessionStoreError.invalidData
        }
        return id
    }

    private func read(_ record: Record) throws -> Data? {
        var attributes = query(record)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data else { throw AuthSessionStoreError.invalidData }
        return data
    }

    private func insert(_ bytes: Data, into record: Record) -> OSStatus {
        var attributes = query(record)
        attributes[kSecValueData as String] = bytes
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private func query(_ record: Record) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: record.rawValue,
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw AuthSessionStoreError.unexpectedStatus(status) }
    }
}

#if DEBUG
final class InMemoryAuthSessionStore: AuthSessionStoring {
    private let session: Mutex<AuthSession?>
    private let id: Mutex<String>

    init(session: AuthSession? = nil, installationID: String = UUID().uuidString) {
        self.session = Mutex(session)
        id = Mutex(installationID)
    }

    func loadSession() -> AuthSession? { session.withLock { $0 } }
    func saveSession(_ value: AuthSession) { session.withLock { $0 = value } }
    func clearSession() { session.withLock { $0 = nil } }
    func installationID() -> String { id.withLock { $0 } }
    func clearInstallationID() { id.withLock { $0 = UUID().uuidString } }
}
#endif
