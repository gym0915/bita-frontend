/**
 * [INPUT]: 依赖 UIKit、UserNotifications 与 PushNotificationCoordinator。
 * [OUTPUT]: 提供 AppPushDelegate，接收 APNs Device Token、前台静默分流与通知点击路由。
 * [POS]: 挂载在 SwiftUI App 入口的 UIApplicationDelegateAdaptor，兼容本地烹饪计时通知与远端 APNs 推送。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import os
import UIKit
import UserNotifications

final class AppPushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static weak var coordinator: PushNotificationCoordinator?
    @MainActor private static var pendingTokenData: Data?
    @MainActor private static var pendingRoute: PushNotificationRoute?

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.guqinghua.bita",
        category: "Push"
    )

    @MainActor
    static func bind(_ coordinator: PushNotificationCoordinator) {
        self.coordinator = coordinator
        if let token = pendingTokenData {
            pendingTokenData = nil
            coordinator.handleDeviceToken(token)
        }
        if let route = pendingRoute {
            pendingRoute = nil
            coordinator.handleNotificationTap(route: route)
        }
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            if let coordinator = Self.coordinator {
                coordinator.handleDeviceToken(deviceToken)
            } else {
                Self.pendingTokenData = deviceToken
            }
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
#if DEBUG
        let nsError = error as NSError
        Self.logger.debug("APNs register failed domain=\(nsError.domain, privacy: .public) code=\(nsError.code)")
#endif
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if PushNotificationRoute.isRemotePushPayload(notification.request.content.userInfo) {
            Task { @MainActor in
                Self.coordinator?.handleForegroundRemotePush()
            }
            completionHandler([])
        } else {
            completionHandler([.banner, .sound])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let route = PushNotificationRoute.parse(userInfo: response.notification.request.content.userInfo) {
            Task { @MainActor in
                if let coordinator = Self.coordinator {
                    coordinator.handleNotificationTap(route: route)
                } else {
                    Self.pendingRoute = route
                }
            }
        }
        completionHandler()
    }
}
