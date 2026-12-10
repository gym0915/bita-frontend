/**
 * [INPUT]: 依赖 Security 与 DeepSeek 密钥。
 * [OUTPUT]: 提供 API 密钥读写与清除接口。
 * [POS]: 独立保存 DeepSeek 密钥，供模型客户端与设置页调用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Security

protocol APIKeyStoring: Sendable {
    func loadAPIKey() async throws -> String?
    func saveAPIKey(_ key: String) async throws
    func deleteAPIKey() async throws
}

enum APIKeyStoreError: Error, Equatable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidData
}

struct KeychainAPIKeyStore: APIKeyStoring, Sendable {
    private let service: String
    private let account: String

    init(
        service: String = "com.guqinghua.youpu.deepseek",
        account: String = "api-key"
    ) {
        self.service = service
        self.account = account
    }

    func loadAPIKey() async throws -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw APIKeyStoreError.unexpectedStatus(status) }
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw APIKeyStoreError.invalidData
        }
        return key
    }

    func saveAPIKey(_ key: String) async throws {
        let data = Data(key.utf8)
        let updateStatus = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw APIKeyStoreError.unexpectedStatus(updateStatus)
        }

        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(query as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw APIKeyStoreError.unexpectedStatus(addStatus) }
    }

    func deleteAPIKey() async throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw APIKeyStoreError.unexpectedStatus(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

#if DEBUG
actor InMemoryAPIKeyStore: APIKeyStoring {
    private var key: String?

    init(key: String? = nil) {
        self.key = key
    }

    func loadAPIKey() -> String? { key }
    func saveAPIKey(_ key: String) { self.key = key }
    func deleteAPIKey() { key = nil }
}
#endif
