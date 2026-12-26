/**
 * [INPUT]: 依赖 Foundation UserDefaults 本地偏好存储。
 * [OUTPUT]: 提供 OnboardingStore（按安装维度记录引导页是否已完成展示）。
 * [POS]: Features/Onboarding 的持久化边界；由 AppStartupView 读取并在进入登录或已登录态时落盘，卸载重装后随 UserDefaults 自动重置。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

/// 按应用安装生命周期记录新客引导完成态；卸载重装后随 UserDefaults 清空自动重新展示。
struct OnboardingStore {
    static let storageKey = "app.onboarding.completed"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasCompleted: Bool {
        defaults.bool(forKey: Self.storageKey)
    }

    /// 识别全新安装或卸载重装（未完成引导且沙盒无历史账号目录），用于区分覆盖升级与卸载重装。
    func isFreshInstall(applicationSupport: URL = .applicationSupportDirectory) -> Bool {
        guard !hasCompleted else { return false }
        let accountsDirectory = applicationSupport.appending(path: "Accounts", directoryHint: .isDirectory)
        return !FileManager.default.fileExists(atPath: accountsDirectory.path)
    }

    func markCompleted() {
        defaults.set(true, forKey: Self.storageKey)
    }

    func reset() {
        defaults.removeObject(forKey: Self.storageKey)
    }
}
