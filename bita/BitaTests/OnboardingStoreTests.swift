/**
 * [INPUT]: 依赖 XCTest、Foundation UserDefaults 与 Bita OnboardingStore、OnboardingPage。
 * [OUTPUT]: 验证首次安装未完成、标记后只展示一次及重置后恢复展示的引导状态契约。
 * [POS]: BitaTests 中 Onboarding 模块的单元测试入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import XCTest
@testable import Bita

final class OnboardingStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "OnboardingStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testFreshInstallStartsIncompleteAndPersistsCompletionOnce() {
        let store = OnboardingStore(defaults: defaults)
        XCTAssertFalse(store.hasCompleted)

        store.markCompleted()
        XCTAssertTrue(store.hasCompleted)

        // 模拟重启后重新读取同一安装域
        let reopened = OnboardingStore(defaults: defaults)
        XCTAssertTrue(reopened.hasCompleted)
    }

    func testResetRestoresOnboardingForReinstallSimulation() {
        let store = OnboardingStore(defaults: defaults)
        store.markCompleted()
        XCTAssertTrue(store.hasCompleted)

        store.reset()
        XCTAssertFalse(store.hasCompleted)
    }

    func testOnboardingContainsThreeOrderedPages() {
        XCTAssertEqual(OnboardingPage.allCases, [.mealWall, .recipeEntry, .cookingList])
    }

    func testFreshInstallDetectionDistinguishesReinstallFromInPlaceUpgrade() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appending(path: "OnboardingFreshInstallTests.\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = OnboardingStore(defaults: defaults)
        // 空沙盒 + 未完成引导 -> 判定为全新安装/卸载重装
        XCTAssertTrue(store.isFreshInstall(applicationSupport: tempRoot))

        // 存在历史 Accounts 目录 -> 判定为覆盖升级，不误清旧会话
        let accountsDir = tempRoot.appending(path: "Accounts", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: accountsDir, withIntermediateDirectories: true)
        XCTAssertFalse(store.isFreshInstall(applicationSupport: tempRoot))

        // 移除目录但已标记完成引导 -> 非全新安装
        try FileManager.default.removeItem(at: accountsDir)
        store.markCompleted()
        XCTAssertFalse(store.isFreshInstall(applicationSupport: tempRoot))
    }
}
