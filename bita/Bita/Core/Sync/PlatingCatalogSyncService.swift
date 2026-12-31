/**
 * [INPUT]: 依赖 Foundation、Observation、PlatingCatalogAPIProviding、PlatingCatalogStore 与 AppLogger。
 * [OUTPUT]: 提供 PlatingCatalogSyncService，在启动、切前台（默认 5 分钟节流）和打开选盘页时条件拉取远端摆盘目录并持久化。
 * [POS]: 动态摆盘目录同步协调器，执行单飞去重与节流策略，落盘后驱动选盘页与历史摆盘实时刷新。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation

enum PlatingCatalogSyncTrigger: String, Sendable {
    case launch
    case foreground
    case platePicker
    case networkRestored
    case manual
}

enum PlatingCatalogSyncOutcome: Equatable, Sendable {
    case updated(catalogVersion: String?)
    case notModified
    case throttled
    case unavailable
    case failed
}

@MainActor
@Observable
final class PlatingCatalogSyncService {
    let store: PlatingCatalogStore
    private let api: (any PlatingCatalogAPIProviding)?
    private let foregroundThrottleInterval: TimeInterval
    private let platePickerThrottleInterval: TimeInterval
    private let requestTimeout: Duration
    private let now: @Sendable () -> Date

    private(set) var isSyncing = false
    private(set) var lastSyncedAt: Date?
    @ObservationIgnored private var inFlightTask: Task<PlatingCatalogSyncOutcome, Never>?

    init(
        api: (any PlatingCatalogAPIProviding)?,
        store: PlatingCatalogStore = .shared,
        foregroundThrottleInterval: TimeInterval = 5 * 60,
        platePickerThrottleInterval: TimeInterval = 5,
        requestTimeout: Duration = .seconds(15),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.api = api
        self.store = store
        self.foregroundThrottleInterval = foregroundThrottleInterval
        self.platePickerThrottleInterval = platePickerThrottleInterval
        self.requestTimeout = requestTimeout
        self.now = now
    }

    @discardableResult
    func syncIfNeeded(trigger: PlatingCatalogSyncTrigger) async -> PlatingCatalogSyncOutcome {
        guard let api else { return .unavailable }

        if let inFlightTask {
            return await inFlightTask.value
        }

        if shouldThrottle(trigger: trigger) {
            return .throttled
        }

        let currentETag = store.etag
        let timeout = requestTimeout
        let storeRef = store
        let nowProvider = now

        isSyncing = true
        let task = Task<PlatingCatalogSyncOutcome, Never> { @MainActor [weak self] in
            defer {
                self?.isSyncing = false
                self?.inFlightTask = nil
            }
            do {
                let result = try await api.fetchPlatingAssets(
                    ifNoneMatch: currentETag,
                    deadline: .now + timeout
                )
                try Task.checkCancellation()
                let syncedAt = nowProvider()
                switch result {
                case .notModified(let etag):
                    try storeRef.updateETagIfPresent(etag)
                    self?.lastSyncedAt = syncedAt
                    AppLogger.info(.plating, "摆盘目录同步完成 trigger=\(trigger.rawValue) status=304")
                    return .notModified
                case .modified(let payload, let etag):
                    guard payload.schemaVersion == 2 else {
                        AppLogger.warning(.plating, "忽略不兼容的摆盘目录版本 schemaVersion=\(payload.schemaVersion)")
                        return .failed
                    }
                    let merged = try storeRef.applyRemoteCatalog(
                        payload,
                        etag: etag,
                        baseURL: api.assetBaseURL,
                        savedAt: syncedAt
                    )
                    self?.lastSyncedAt = syncedAt
                    AppLogger.info(
                        .plating,
                        "摆盘目录已更新 trigger=\(trigger.rawValue) version=\(merged.catalogVersion ?? "-") vessels=\(merged.vessels.count) retired=\(merged.retiredUrls.count)"
                    )
                    return .updated(catalogVersion: merged.catalogVersion)
                }
            } catch is CancellationError {
                return .failed
            } catch {
                AppLogger.warning(
                    .plating,
                    "摆盘目录同步失败，继续使用本地目录 trigger=\(trigger.rawValue) \(AppLogger.diagnosticFields(error))"
                )
                return .failed
            }
        }
        inFlightTask = task
        return await task.value
    }

    private func shouldThrottle(trigger: PlatingCatalogSyncTrigger) -> Bool {
        guard let lastSyncedAt else { return false }
        let elapsed = now().timeIntervalSince(lastSyncedAt)
        switch trigger {
        case .manual, .launch:
            return false
        case .foreground, .networkRestored:
            return elapsed >= 0 && elapsed < foregroundThrottleInterval
        case .platePicker:
            return elapsed >= 0 && elapsed < platePickerThrottleInterval
        }
    }
}
