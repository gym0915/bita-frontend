/**
 * [INPUT]: 依赖临时账号目录、独立偏好和内存会话。
 * [OUTPUT]: 验证重启续清、凭证移除、草稿与账号隔离。
 * [POS]: 覆盖注销受理后的本机清理边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
#if DEBUG
import Foundation
import Testing
@testable import Bita

@MainActor
struct DeletionCleanupTests {
    @Test func resumeOnlyAcceptedAccount() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let target = AccountStorageLayout(userId: "A", applicationSupport: root)
        let other = AccountStorageLayout(userId: "a", applicationSupport: root)
        for layout in [target, other] {
            try FileManager.default.createDirectory(at: layout.mealImages, withIntermediateDirectories: true)
            for url in [layout.mealStore, layout.recipeStore, layout.pendingSync, layout.mealImages.appending(path: "photo")] {
                try Data([1]).write(to: url)
            }
            RecipeEntryDraftStore(
                replacingFailedTaskID: nil, accountStorageKey: layout.directory.lastPathComponent, defaults: defaults
            )?.flush("draft")
        }
        let anonymous = root.appending(path: "anonymous.store")
        try Data([2]).write(to: anonymous)
        let store = InMemoryAuthSessionStore(session: AuthSession(
            user: AuthUser(userId: "A", account: "test", displayName: "test"),
            sessionId: "session", accessToken: "access", refreshToken: "refresh", appleUserIdentifier: "apple"
        ))
        let id = store.installationID()
        var cleared = false
        try AccountDeletionCleanup(applicationSupport: root, defaults: defaults).markAccepted(userId: "A")
        let cleanup = AccountDeletionCleanup(applicationSupport: root, defaults: defaults) { cleared = true }
        #expect(cleanup.pendingUserId == "A")
        await #expect(throws: AuthSessionStoreError.invalidData) {
            try await cleanup.finish(userId: "a", store: store)
        }
        #expect(store.loadSession() != nil)
        try await cleanup.finish(userId: "A", store: store)
        #expect(cleared)
        #expect(store.loadSession() == nil)
        #expect(store.installationID() != id)
        #expect(cleanup.pendingUserId == nil)
        #expect(!FileManager.default.fileExists(atPath: target.directory.path))
        #expect(try Data(contentsOf: other.pendingSync) == Data([1]))
        #expect(try Data(contentsOf: anonymous) == Data([2]))
        #expect(defaults.string(forKey: "recipeEntry.unsubmittedSource.\(target.directory.lastPathComponent)") == nil)
        #expect(defaults.string(forKey: "recipeEntry.unsubmittedSource.a") == "draft")
    }
}
#endif
