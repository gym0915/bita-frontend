@preconcurrency import BackgroundTasks
import Foundation
import UserNotifications
import UIKit

@MainActor
final class RecipeBackgroundExecution {
    let progress: Progress
    private let completion: (Bool) -> Void
    private let presentationUpdate: (String, String) -> Void
    private var didComplete = false
    var expirationHandler: (() -> Void)?

    init(
        progress: Progress,
        completion: @escaping (Bool) -> Void,
        presentationUpdate: @escaping (String, String) -> Void = { _, _ in }
    ) {
        self.progress = progress
        self.completion = completion
        self.presentationUpdate = presentationUpdate
    }

    func update(title: String, subtitle: String) {
        guard !didComplete else { return }
        presentationUpdate(title, subtitle)
    }

    func expire() {
        expirationHandler?()
    }

    func finish(success: Bool) {
        guard !didComplete else { return }
        didComplete = true
        completion(success)
    }
}

enum RecipeBackgroundActivityError: Error {
    case registrationFailed
}

@MainActor
protocol RecipeBackgroundActivityManaging: AnyObject {
    func submit(
        taskID: UUID,
        attempt: Int,
        title: String,
        subtitle: String,
        launch: @escaping @MainActor (RecipeBackgroundExecution) -> Void
    ) throws
}

@MainActor
final class SystemRecipeBackgroundActivityManager: RecipeBackgroundActivityManaging {
    static let permittedIdentifier = "com.guqinghua.youpu.mobilesam.recipe-generation.*"
    private static let identifierPrefix = "com.guqinghua.youpu.mobilesam.recipe-generation"

    func submit(
        taskID: UUID,
        attempt: Int,
        title: String,
        subtitle: String,
        launch: @escaping @MainActor (RecipeBackgroundExecution) -> Void
    ) throws {
        let identifier = "\(Self.identifierPrefix).\(taskID.uuidString.lowercased())-\(attempt)"
        // Swift 6 下回调不能继承主 actor 后再由系统后台队列直接调用。
        // 明确主队列与可跨线程闭包，所有协调器操作再进入 MainActor。
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identifier,
            using: .main
        ) { @Sendable task in
            guard let task = task as? BGContinuedProcessingTask else {
                QiShiLogger.error(.recipeGeneration, "system.unexpectedTask session=\(taskID) identifier=\(identifier)")
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                QiShiLogger.debugLifecycle(.recipeGeneration, .info, "system.launched session=\(taskID) identifier=\(identifier)")
                let execution = RecipeBackgroundExecution(
                    progress: task.progress,
                    completion: { success in
                        QiShiLogger.debugLifecycle(.recipeGeneration, .info, "system.completeCalled session=\(taskID) success=\(success) progress=\(task.progress.completedUnitCount)/\(task.progress.totalUnitCount)")
                        task.setTaskCompleted(success: success)
                        QiShiLogger.debugLifecycle(.recipeGeneration, .info, "system.completeReturned session=\(taskID) success=\(success)")
                    },
                    presentationUpdate: { title, subtitle in
                        task.updateTitle(title, subtitle: subtitle)
                    }
                )
                task.expirationHandler = Self.expirationCallback(for: execution, sessionID: taskID)
                launch(execution)
            }
        }
        guard registered else {
            QiShiLogger.error(.recipeGeneration, "system.registrationFailed session=\(taskID) identifier=\(identifier)")
            throw RecipeBackgroundActivityError.registrationFailed
        }

        let request = BGContinuedProcessingTaskRequest(
            identifier: identifier,
            title: title,
            subtitle: subtitle
        )
        // 生成是用户刚刚明确发起的任务；无法立即获得后台资源时由前台降级继续。
        request.strategy = .fail
        try BGTaskScheduler.shared.submit(request)
        QiShiLogger.debugLifecycle(.recipeGeneration, .info, "system.requestSubmitted session=\(taskID) identifier=\(identifier)")
    }

    nonisolated static func expirationCallback(
        for execution: RecipeBackgroundExecution
    ) -> @Sendable () -> Void {
        expirationCallback(for: execution, sessionID: nil)
    }

    nonisolated private static func expirationCallback(
        for execution: RecipeBackgroundExecution,
        sessionID: UUID?
    ) -> @Sendable () -> Void {
        { @Sendable in
            Task { @MainActor in
                QiShiLogger.warning(.recipeGeneration, "system.expirationCallback session=\(sessionID?.uuidString ?? "unknown")")
                execution.expire()
            }
        }
    }
}

#if DEBUG
@MainActor
final class ImmediateRecipeBackgroundActivityManager: RecipeBackgroundActivityManaging {
    func submit(
        taskID: UUID,
        attempt: Int,
        title: String,
        subtitle: String,
        launch: @escaping @MainActor (RecipeBackgroundExecution) -> Void
    ) throws {
        launch(RecipeBackgroundExecution(progress: Progress(totalUnitCount: 4), completion: { _ in }))
    }
}
#endif

@MainActor
protocol RecipeCompletionNotifying: AnyObject {
    func prepareAuthorization() async
    func notifyRecipeCompleted(name: String, taskID: UUID) async
    func notifySessionCompleted(recipeCount: Int, sessionID: UUID) async
    func notifyRecipeUnfinished(taskID: UUID, attempt: Int) async
}

extension RecipeCompletionNotifying {
    func notifySessionCompleted(recipeCount: Int, sessionID: UUID) async {
        await notifyRecipeCompleted(name: String(recipeCount), taskID: sessionID)
    }
}

@MainActor
protocol RecipeNotificationTransport: AnyObject {
    var isAppActive: Bool { get }
    func authorizationStatus() async -> UNAuthorizationStatus
    func alertSetting() async -> UNNotificationSetting
    func requestAuthorization() async
    func contains(identifier: String) async -> Bool
    func add(_ request: UNNotificationRequest) async throws
}

@MainActor
final class SystemRecipeNotificationTransport: RecipeNotificationTransport {
    var isAppActive: Bool { UIApplication.shared.applicationState == .active }

    func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    func alertSetting() async -> UNNotificationSetting {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.alertSetting
    }

    func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func contains(identifier: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        if delivered.contains(where: { $0.request.identifier == identifier }) { return true }
        let pending = await center.pendingNotificationRequests()
        return pending.contains(where: { $0.identifier == identifier })
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }
}

@MainActor
final class LocalRecipeCompletionNotifier: RecipeCompletionNotifying {
    private let transport: any RecipeNotificationTransport
    private var scheduledIdentifiers = Set<String>()

    init(transport: any RecipeNotificationTransport = SystemRecipeNotificationTransport()) {
        self.transport = transport
    }

    func prepareAuthorization() async {
        guard await transport.authorizationStatus() == .notDetermined else { return }
        await transport.requestAuthorization()
    }

    func notifyRecipeCompleted(name: String, taskID: UUID) async {
        guard await canNotifyInBackground() else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "recipeGeneration.notification.title")
        content.body = String(localized: "recipeGeneration.notification.body")
        content.sound = .default
        await addOnce(UNNotificationRequest(
            identifier: "recipe-generation-\(taskID.uuidString)-completed",
            content: content,
            trigger: nil
        ))
    }

    func notifySessionCompleted(recipeCount: Int, sessionID: UUID) async {
        guard await canNotifyInBackground() else {
            QiShiLogger.debugLifecycle(.recipeGeneration, .info, "notification.completionSkipped session=\(sessionID) foreground=\(transport.isAppActive)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "recipeGeneration.notification.title")
        content.body = String(localized: "recipeGeneration.notification.batch.body")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "recipe-generation-session-\(sessionID.uuidString)-completed",
            content: content,
            trigger: nil
        )
        QiShiLogger.debugLifecycle(.recipeGeneration, .info, "notification.completionSubmitting session=\(sessionID) count=\(recipeCount) identifier=\(request.identifier)")
        await addOnce(request)
    }

    func notifyRecipeUnfinished(taskID: UUID, attempt: Int) async {
        guard await canNotifyInBackground() else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "recipeGeneration.notification.unfinished.title")
        content.body = String(localized: "recipeGeneration.notification.unfinished.body")
        content.sound = .default
        await addOnce(UNNotificationRequest(
            identifier: "recipe-generation-\(taskID.uuidString)-unfinished-\(attempt)",
            content: content,
            trigger: nil
        ))
    }

    private func canNotifyInBackground() async -> Bool {
        guard !transport.isAppActive else { return false }
        let status = await transport.authorizationStatus()
        if status == .provisional { return true }
        guard status == .authorized else { return false }
        return await transport.alertSetting() == .enabled
    }

    private func addOnce(_ request: UNNotificationRequest) async {
        guard !scheduledIdentifiers.contains(request.identifier) else {
            QiShiLogger.debugLifecycle(.recipeGeneration, .info, "notification.duplicateInMemory identifier=\(request.identifier)")
            return
        }
        guard !(await transport.contains(identifier: request.identifier)) else {
            QiShiLogger.debugLifecycle(.recipeGeneration, .info, "notification.alreadyPresent identifier=\(request.identifier)")
            return
        }
        scheduledIdentifiers.insert(request.identifier)
        do {
            try await transport.add(request)
            QiShiLogger.debugLifecycle(.recipeGeneration, .info, "notification.added identifier=\(request.identifier)")
        } catch {
            scheduledIdentifiers.remove(request.identifier)
            QiShiLogger.error(.recipeGeneration, "notification.addFailed identifier=\(request.identifier) error=\(QiShiLogger.describe(error))")
        }
    }
}

#if DEBUG
@MainActor
final class NoopRecipeCompletionNotifier: RecipeCompletionNotifying {
    func prepareAuthorization() async {}
    func notifyRecipeCompleted(name: String, taskID: UUID) async {}
    func notifyRecipeUnfinished(taskID: UUID, attempt: Int) async {}
}
#endif
