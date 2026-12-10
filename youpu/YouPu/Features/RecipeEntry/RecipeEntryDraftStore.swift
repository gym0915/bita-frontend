/**
 * [INPUT]: 依赖 UserDefaults 和入谱编辑状态。
 * [OUTPUT]: 提供普通入谱的草稿恢复、防抖写入和立即落盘。
 * [POS]: 按账号读写普通草稿。失败任务编辑不创建存储。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
final class RecipeEntryDraftStore {
    private let defaults: UserDefaults
    private let key: String
    private var pendingSave: Task<Void, Never>?

    init?(replacingFailedTaskID: UUID?, accountStorageKey: String? = nil, defaults: UserDefaults = .standard) {
        guard replacingFailedTaskID == nil else { return nil }
        self.defaults = defaults
        let prefix = "recipeEntry.unsubmittedSource"
        key = accountStorageKey.map { "\(prefix).\($0)" } ?? prefix
    }

    func restore() -> String? {
        defaults.string(forKey: key)
    }

    @discardableResult
    func scheduleSave(_ text: String) -> Task<Void, Never> {
        pendingSave?.cancel()
        let save = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch { return }
            guard !Task.isCancelled else { return }
            self?.flush(text)
        }
        pendingSave = save
        return save
    }

    private func cancelPendingSave() {
        pendingSave?.cancel()
        pendingSave = nil
    }

    func flush(_ text: String) {
        cancelPendingSave()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(text, forKey: key)
        }
    }
}
