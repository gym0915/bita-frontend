/**
 * [INPUT]: 依赖账号路径、认证存储、入谱草稿与系统通知。
 * [OUTPUT]: 提供注销受理标记、重启恢复和本机清理。
 * [POS]: 会话协调器关闭账号作用域后调用。清理完成后移除受理标记。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
struct AccountDeletionCleanup {
    private let applicationSupport: URL
    private let defaults: UserDefaults
    private let clearNotifications: () async -> Void

    init(
        applicationSupport: URL = .applicationSupportDirectory,
        defaults: UserDefaults = .standard,
        clearNotifications: @escaping () async -> Void = {
            let center = SystemPushNotificationCenter()
            await center.removeDeliveredRemoteNotifications()
            await center.clearBadgeCount()
        }
    ) {
        self.applicationSupport = applicationSupport
        self.defaults = defaults
        self.clearNotifications = clearNotifications
    }

    private var marker: URL { applicationSupport.appending(path: "pending-account-deletion") }

    var pendingUserId: String? {
        try? String(contentsOf: marker, encoding: .utf8)
    }

    func markAccepted(userId: String) throws {
        guard !userId.isEmpty, pendingUserId.map({ $0 == userId }) ?? true else {
            throw AuthSessionStoreError.invalidData
        }
        try FileManager.default.createDirectory(at: applicationSupport, withIntermediateDirectories: true)
        try Data(userId.utf8).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func finish(userId: String, store: any AuthSessionStoring) async throws {
        guard !userId.isEmpty, pendingUserId == userId else { throw AuthSessionStoreError.invalidData }
        let layout = AccountStorageLayout(userId: userId, applicationSupport: applicationSupport)
        let current = try store.loadSession()
        if current == nil || current?.user.userId == userId {
            try store.clearSession()
            try store.clearInstallationID()
            await clearNotifications()
        }
        RecipeEntryDraftStore(
            replacingFailedTaskID: nil, accountStorageKey: layout.directory.lastPathComponent, defaults: defaults
        )?.flush("")
        try await Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.removeItem(at: layout.directory)
            } catch CocoaError.fileNoSuchFile {
                // 上次清理已删除目录，或该账号尚未创建业务库。
            }
        }.value
        try FileManager.default.removeItem(at: marker)
    }
}
