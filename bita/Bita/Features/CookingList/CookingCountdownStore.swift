/**
 * [INPUT]: 依赖 AlarmKit、时间和灶单步骤定位。
 * [OUTPUT]: 提供倒计时、步骤定位和 AlarmKit 提醒的调度与清理。
 * [POS]: 根视图与灶单共用此存储。旧账号上下文关闭时清空计时。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
@preconcurrency import AlarmKit
import SwiftUI

@MainActor @Observable
final class CookingCountdownStore {
    struct Destination: Equatable {
        enum Phase: Equatable {
            case preparation
            case cooking
        }

        let dishID: UUID
        let stepID: UUID
        let phase: Phase

        var scrollID: String { "timer-step-\(dishID)-\(stepID)" }
    }

    struct NavigationRequest: Equatable {
        let id = UUID()
        let destination: Destination
    }

    /// 灶台倒计时支持的单次最长时长（6 小时）。超长静置/腌制不进入倒计时与 AlarmKit。
    nonisolated static let maxCountdownDurationSeconds = 6 * 3_600

    struct Entry {
        var label: String
        var totalDuration: TimeInterval
        var remainingSeconds: TimeInterval
        var deadline: Date?
        var alarmID: UUID?
        var destination: Destination?

        func remaining(at date: Date) -> TimeInterval {
            max(0, deadline.map { $0.timeIntervalSince(date) } ?? remainingSeconds)
        }
    }

    private let alarmManager = AlarmManager.shared
#if DEBUG
    // UI 测试只验证页面定位，使用进程内计时避免系统闹钟授权影响结果。
    private let usesInMemoryTimers = ProcessInfo.processInfo.arguments.contains("--ui-testing")
        && ProcessInfo.processInfo.arguments.contains("--in-memory-timers")
#else
    private let usesInMemoryTimers = false
#endif
    private(set) var entries: [String: Entry] = [:]
    private(set) var pendingKeys: Set<String> = []
    private(set) var alarmIssueKey: String?
    private var authorizationRequest: Task<Bool, Never>?
    private var pendingDestinations: [String: Destination] = [:]
    private var invalidatedKeys: Set<String> = []
    private var alarmGeneration = UUID()

    struct RunningTimer: Equatable {
        let label: String
        let remainingSeconds: Int
        let totalSeconds: Int
        let queueCount: Int
        let destination: Destination?

        var remainingProgress: Double {
            guard totalSeconds > 0 else { return 0 }
            return min(1, max(0, Double(remainingSeconds) / Double(totalSeconds)))
        }
    }

    /// 是否存在尚未清理的计时截止点；为 false 时底部胶囊无需挂载 1 秒 TimelineView。
    var hasScheduledDeadlines: Bool {
        entries.values.contains { $0.deadline != nil }
    }

    /// 清理已超过 5 秒展示宽限期的过期截止点，让定时视图自动卸载归零。
    func pruneExpiredDeadlines(at date: Date = .now) {
        for (key, var entry) in entries {
            guard let deadline = entry.deadline, deadline.addingTimeInterval(5) <= date else { continue }
            entry.deadline = nil
            entry.remainingSeconds = 0
            entries[key] = entry
        }
    }

    func nextRunningTimer(at date: Date) -> RunningTimer? {
        let upcoming = entries.values.compactMap { entry -> (entry: Entry, deadline: Date)? in
            guard let deadline = entry.deadline,
                  deadline.addingTimeInterval(5) > date else { return nil }
            return (entry, deadline)
        }
        guard let entry = upcoming.min(by: { $0.deadline < $1.deadline })?.entry else { return nil }
        return RunningTimer(
            label: entry.label,
            remainingSeconds: Int(ceil(entry.remaining(at: date))),
            totalSeconds: max(1, Int(ceil(entry.totalDuration))),
            queueCount: upcoming.count,
            destination: entry.destination
        )
    }

    static func cancelScheduledAlarms() {
        let manager = AlarmManager.shared
        guard let alarms = try? manager.alarms else { return }
        for alarm in alarms {
            try? manager.cancel(id: alarm.id)
        }
    }

    func toggle(_ key: String, duration: Int, label: String = "", destination: Destination? = nil, at date: Date = .now) {
        guard duration > 0, duration <= Self.maxCountdownDurationSeconds else { return }
        let entry = entries[key] ?? Entry(label: label, totalDuration: TimeInterval(duration),
                                          remainingSeconds: TimeInterval(duration), deadline: nil,
                                          alarmID: nil, destination: destination)
        if entry.deadline != nil && entry.remaining(at: date) > 0 {
            entries[key] = Entry(label: label, totalDuration: entry.totalDuration,
                                 remainingSeconds: entry.remaining(at: date), deadline: nil,
                                 alarmID: entry.alarmID, destination: destination ?? entry.destination)
        } else {
            let isResuming = entry.deadline == nil && entry.remainingSeconds > 0
            let remaining = isResuming ? entry.remainingSeconds : TimeInterval(duration)
            let total = isResuming ? entry.totalDuration : TimeInterval(duration)
            entries[key] = Entry(label: label, totalDuration: total, remainingSeconds: remaining,
                                 deadline: date.addingTimeInterval(remaining),
                                 alarmID: entry.alarmID, destination: destination ?? entry.destination)
        }
    }

    func restart(_ key: String, duration: Int, label: String = "", destination: Destination? = nil, at date: Date = .now) {
        guard duration > 0, duration <= Self.maxCountdownDurationSeconds else { return }
        let duration = TimeInterval(duration)
        entries[key] = Entry(label: label, totalDuration: duration, remainingSeconds: duration,
                             deadline: date.addingTimeInterval(duration),
                             alarmID: entries[key]?.alarmID, destination: destination ?? entries[key]?.destination)
    }

    func cancel(_ key: String) {
        entries.removeValue(forKey: key)
    }

    func cancelAll() {
        alarmGeneration = UUID()
        entries.removeAll()
        pendingKeys.removeAll()
        pendingDestinations.removeAll()
        invalidatedKeys.removeAll()
        alarmIssueKey = nil
        Self.cancelScheduledAlarms()
    }

    func toggleAlarm(_ key: String, duration: Int, label: String, destination: Destination) async {
        if usesInMemoryTimers {
            toggle(key, duration: duration, label: label, destination: destination)
            return
        }
        guard duration > 0, duration <= Self.maxCountdownDurationSeconds, !pendingKeys.contains(key) else { return }
        let generation = alarmGeneration
        invalidatedKeys.remove(key)
        pendingKeys.insert(key)
        pendingDestinations[key] = destination
        defer {
            if generation == alarmGeneration {
                pendingKeys.remove(key)
                pendingDestinations.removeValue(forKey: key)
            }
        }

        guard let entry = entries[key] else {
            await scheduleAlarm(key, duration: TimeInterval(duration), totalDuration: TimeInterval(duration),
                                label: label, destination: destination, replacing: nil)
            return
        }

        let remaining = entry.remaining(at: .now)
        if entry.deadline != nil, remaining > 0 {
            guard let alarmID = entry.alarmID else {
                entries[key] = Entry(label: label, totalDuration: entry.totalDuration,
                                     remainingSeconds: remaining, deadline: nil,
                                     alarmID: nil, destination: destination)
                return
            }
            do {
                try alarmManager.pause(id: alarmID)
                entries[key] = Entry(label: label, totalDuration: entry.totalDuration,
                                     remainingSeconds: remaining, deadline: nil,
                                     alarmID: alarmID, destination: destination)
            } catch {
                showAlarmFailure()
            }
        } else if entry.deadline == nil, remaining > 0 {
            guard let alarmID = entry.alarmID else {
                await scheduleAlarm(key, duration: remaining, totalDuration: entry.totalDuration,
                                    label: label, destination: destination, replacing: nil)
                return
            }
            do {
                try alarmManager.resume(id: alarmID)
                entries[key] = Entry(label: label, totalDuration: entry.totalDuration, remainingSeconds: remaining,
                                     deadline: .now.addingTimeInterval(remaining), alarmID: alarmID, destination: destination)
            } catch {
                showAlarmFailure()
            }
        } else {
            await scheduleAlarm(key, duration: TimeInterval(duration), totalDuration: TimeInterval(duration),
                                label: label, destination: destination, replacing: entry.alarmID)
        }
    }

    func restartAlarm(_ key: String, duration: Int, label: String, destination: Destination) async {
        if usesInMemoryTimers {
            restart(key, duration: duration, label: label, destination: destination)
            return
        }
        guard duration > 0, duration <= Self.maxCountdownDurationSeconds, !pendingKeys.contains(key) else { return }
        let generation = alarmGeneration
        invalidatedKeys.remove(key)
        pendingKeys.insert(key)
        pendingDestinations[key] = destination
        defer {
            if generation == alarmGeneration {
                pendingKeys.remove(key)
                pendingDestinations.removeValue(forKey: key)
            }
        }
        await scheduleAlarm(key, duration: TimeInterval(duration), totalDuration: TimeInterval(duration),
                            label: label, destination: destination, replacing: entries[key]?.alarmID)
    }

    func cancelAlarms(forDishID dishID: UUID) async {
        let keys = Set(entries.compactMap { $0.value.destination?.dishID == dishID ? $0.key : nil })
            .union(pendingDestinations.compactMap { $0.value.dishID == dishID ? $0.key : nil })
        let alarmIDs = keys.compactMap { entries[$0]?.alarmID }
        for key in keys {
            invalidatedKeys.insert(key)
            entries.removeValue(forKey: key)
        }
        for alarmID in alarmIDs {
            do {
                if try alarmManager.alarms.contains(where: { $0.id == alarmID }) {
                    try alarmManager.cancel(id: alarmID)
                }
            } catch {
                showAlarmFailure()
            }
        }
    }

    func cancelAlarm(_ key: String) async {
        if usesInMemoryTimers {
            cancel(key)
            return
        }
        guard !pendingKeys.contains(key), let entry = entries[key] else { return }
        pendingKeys.insert(key)
        defer { pendingKeys.remove(key) }

        do {
            if let alarmID = entry.alarmID,
               try alarmManager.alarms.contains(where: { $0.id == alarmID }) {
                try alarmManager.cancel(id: alarmID)
            }
            entries.removeValue(forKey: key)
        } catch {
            showAlarmFailure()
        }
    }

    func dismissAlarmIssue() {
        alarmIssueKey = nil
    }

    private func scheduleAlarm(
        _ key: String,
        duration: TimeInterval,
        totalDuration: TimeInterval,
        label: String,
        destination: Destination,
        replacing oldAlarmID: UUID?
    ) async {
        let generation = alarmGeneration
        let isAuthorized = await requestAlarmAuthorization()
        guard generation == alarmGeneration, !invalidatedKeys.contains(key) else { return }
        guard isAuthorized else {
            alarmIssueKey = "cookingList.timer.alarm.permission"
            return
        }

        let alarmID = UUID()
        do {
            let attributes = AlarmAttributes<CookingTimerAlarmMetadata>(
                presentation: AlarmPresentation(
                    alert: AlarmPresentation.Alert(
                        title: LocalizedStringResource("cookingList.timer.alarm.finished"),
                        stopButton: AlarmButton(
                            text: LocalizedStringResource("common.done"),
                            textColor: QiShiColor.textInverse,
                            systemImageName: "xmark"
                        )
                    )
                ),
                metadata: CookingTimerAlarmMetadata(),
                tintColor: QiShiColor.brandPrimary
            )
            let configuration = AlarmManager.AlarmConfiguration<CookingTimerAlarmMetadata>.timer(
                duration: duration,
                attributes: attributes,
                sound: .default
            )
            _ = try await alarmManager.schedule(id: alarmID, configuration: configuration)

            guard generation == alarmGeneration, !invalidatedKeys.contains(key) else {
                try? alarmManager.cancel(id: alarmID)
                return
            }

            if let oldAlarmID,
               try alarmManager.alarms.contains(where: { $0.id == oldAlarmID }) {
                do {
                    try alarmManager.cancel(id: oldAlarmID)
                } catch {
                    try? alarmManager.cancel(id: alarmID)
                    throw error
                }
            }

            entries[key] = Entry(
                label: label,
                totalDuration: totalDuration,
                remainingSeconds: duration,
                deadline: .now.addingTimeInterval(duration),
                alarmID: alarmID,
                destination: destination
            )
        } catch {
            if generation == alarmGeneration, !invalidatedKeys.contains(key) {
                showAlarmFailure()
            }
        }
    }

    private func requestAlarmAuthorization() async -> Bool {
        switch alarmManager.authorizationState {
        case .authorized:
            return true
        case .denied:
            return false
        case .notDetermined:
            if let authorizationRequest { return await authorizationRequest.value }
            let manager = alarmManager
            let request = Task { @MainActor in
                (try? await manager.requestAuthorization()) == .authorized
            }
            authorizationRequest = request
            let isAuthorized = await request.value
            authorizationRequest = nil
            return isAuthorized
        @unknown default:
            return false
        }
    }

    private func showAlarmFailure() {
        alarmIssueKey = alarmManager.authorizationState == .authorized
            ? "cookingList.timer.alarm.failure"
            : "cookingList.timer.alarm.permission"
    }
}

private struct CookingTimerAlarmMetadata: AlarmMetadata {}
