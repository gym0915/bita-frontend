/**
 * [INPUT]: 依赖 PushDeviceAPIProviding、UNUserNotificationCenter 与 UserDefaults。
 * [OUTPUT]: 提供远程推送权限管理、价值前置引导、Token 去重上报、登出/失效解绑及点击路由暂存。
 * [POS]: 推送通知核心协调器，由 AppPushDelegate、SessionCoordinator、RootView 与 SettingsView 共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import UIKit
import UserNotifications

struct PushNotificationRoute: Equatable, Sendable {
    enum EntityType: String, Equatable, Sendable {
        case recipe
        case meal
    }

    let entityType: EntityType
    let entityId: UUID
    let mealLocalDate: String?
    let jobId: UUID?

    static func parse(userInfo: [AnyHashable: Any]) -> PushNotificationRoute? {
        let source = (userInfo["route"] as? [AnyHashable: Any]) ?? userInfo
        guard let rawType = source["entityType"] as? String,
              let entityType = EntityType(rawValue: rawType),
              let rawId = source["entityId"] as? String,
              let entityId = UUID(uuidString: rawId) else {
            return nil
        }
        let mealLocalDate = (source["mealLocalDate"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let jobId = (source["jobId"] as? String).flatMap(UUID.init(uuidString:))
        return PushNotificationRoute(
            entityType: entityType,
            entityId: entityId,
            mealLocalDate: mealLocalDate?.isEmpty == true ? nil : mealLocalDate,
            jobId: jobId
        )
    }

    static func isRemotePushPayload(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo["route"] != nil || parse(userInfo: userInfo) != nil
    }
}

protocol PushNotificationCenterProviding: Sendable {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func clearBadgeCount() async
    func removeDeliveredRemoteNotifications() async
    @MainActor func registerForRemoteNotifications()
}

extension PushNotificationCenterProviding {
    func removeDeliveredRemoteNotifications() async {}
}

struct SystemPushNotificationCenter: PushNotificationCenterProviding {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func clearBadgeCount() async {
        try? await UNUserNotificationCenter.current().setBadgeCount(0)
    }

    func removeDeliveredRemoteNotifications() async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let remoteIdentifiers = delivered
            .filter { PushNotificationRoute.isRemotePushPayload($0.request.content.userInfo) }
            .map(\.request.identifier)
        guard !remoteIdentifiers.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: remoteIdentifiers)
    }

    @MainActor
    func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }
}

@MainActor
@Observable
final class PushNotificationCoordinator {
    private enum StorageKey {
        static let dismissedPrePrompt = "bita.push.preprompt.dismissed"
        static let registeredDeviceId = "bita.push.registered.deviceId"
        static let lastUploadedToken = "bita.push.uploaded.token"
        static let lastUploadedUserId = "bita.push.uploaded.userId"
        static let lastUploadedAt = "bita.push.uploaded.at"
    }

    private static let reuploadInterval: TimeInterval = 24 * 60 * 60

    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    private(set) var pendingRoute: PushNotificationRoute?
    var showsPrePrompt = false

    var onForegroundRemotePush: (() -> Void)?

    private let api: (any PushDeviceAPIProviding)?
    private let center: any PushNotificationCenterProviding
    private let defaults: UserDefaults
    private let bundleId: String
    private let apnsEnvironment: APNsEnvironment
    private let now: () -> Date

    private var activeUserId: String?
    private var cachedTokenHex: String?
    private var isUploading = false

    private(set) var registeredDeviceId: String? {
        didSet { defaults.set(registeredDeviceId, forKey: StorageKey.registeredDeviceId) }
    }

    init(
        api: (any PushDeviceAPIProviding)?,
        center: any PushNotificationCenterProviding = SystemPushNotificationCenter(),
        defaults: UserDefaults = .standard,
        bundleId: String = Bundle.main.bundleIdentifier ?? "com.guqinghua.bita",
        apnsEnvironment: APNsEnvironment = .current,
        now: @escaping () -> Date = Date.init
    ) {
        self.api = api
        self.center = center
        self.defaults = defaults
        self.bundleId = bundleId
        self.apnsEnvironment = apnsEnvironment
        self.now = now
        self.registeredDeviceId = defaults.string(forKey: StorageKey.registeredDeviceId)
    }

    var isAuthorized: Bool {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    var hasDismissedPrePrompt: Bool {
        defaults.bool(forKey: StorageKey.dismissedPrePrompt)
    }

    func shouldShowPrePrompt() -> Bool {
        authorizationStatus == .notDetermined && !hasDismissedPrePrompt
    }

    func refreshAuthorizationStatus() async {
        let status = await center.authorizationStatus()
        authorizationStatus = status
        await center.removeDeliveredRemoteNotifications()
        if isAuthorized, activeUserId != nil {
            center.registerForRemoteNotifications()
        }
    }

    func presentPrePromptIfNeeded() async {
        await refreshAuthorizationStatus()
        if shouldShowPrePrompt() {
            showsPrePrompt = true
        }
    }

    func acceptPrePrompt() async {
        showsPrePrompt = false
        let granted = await center.requestAuthorization()
        await refreshAuthorizationStatus()
        if granted {
            center.registerForRemoteNotifications()
        }
    }

    func dismissPrePrompt() {
        defaults.set(true, forKey: StorageKey.dismissedPrePrompt)
        showsPrePrompt = false
    }

    func requestPermissionFromSettings() async {
        if authorizationStatus == .notDetermined {
            let granted = await center.requestAuthorization()
            await refreshAuthorizationStatus()
            if granted {
                center.registerForRemoteNotifications()
            }
        }
    }

    func handleSignedIn(userId: String) async {
        activeUserId = userId
        await refreshAuthorizationStatus()
        if let tokenHex = cachedTokenHex {
            await uploadTokenIfNeeded(tokenHex: tokenHex, userId: userId)
        }
    }

    func handleDeviceToken(_ tokenData: Data) {
        let tokenHex = tokenData.map { String(format: "%02x", $0) }.joined()
        handleDeviceTokenHex(tokenHex)
    }

    func handleDeviceTokenHex(_ tokenHex: String) {
        let normalized = tokenHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.count >= 64 else { return }
        cachedTokenHex = normalized
        guard let userId = activeUserId else { return }
        Task { await uploadTokenIfNeeded(tokenHex: normalized, userId: userId) }
    }

    func uploadTokenIfNeeded(tokenHex: String, userId: String) async {
        guard let api, !isUploading else { return }
        let lastToken = defaults.string(forKey: StorageKey.lastUploadedToken)
        let lastUser = defaults.string(forKey: StorageKey.lastUploadedUserId)
        let lastDate = defaults.object(forKey: StorageKey.lastUploadedAt) as? Date
        let isFresh = lastDate.map { now().timeIntervalSince($0) < Self.reuploadInterval } ?? false
        if lastToken == tokenHex, lastUser == userId, isFresh, registeredDeviceId != nil {
            return
        }

        isUploading = true
        defer { isUploading = false }
        let request = RegisterPushDeviceRequest(
            pushToken: tokenHex,
            apnsEnvironment: apnsEnvironment,
            bundleId: bundleId
        )
        if let device = try? await api.registerDevice(request, deadline: .now + .seconds(5)) {
            registeredDeviceId = device.id
            defaults.set(tokenHex, forKey: StorageKey.lastUploadedToken)
            defaults.set(userId, forKey: StorageKey.lastUploadedUserId)
            defaults.set(now(), forKey: StorageKey.lastUploadedAt)
        }
    }

    func unbindCurrentDeviceBeforeLogout() async {
        let deviceId = registeredDeviceId
        clearLocalRegistrationState()
        if let api, let deviceId {
            try? await api.unbindDevice(id: deviceId, deadline: .now + .seconds(3))
        }
        await center.clearBadgeCount()
    }

    func handleSessionInvalidated() async {
        clearLocalRegistrationState()
        await center.clearBadgeCount()
    }

    func handleNotificationTap(userInfo: [AnyHashable: Any]) {
        guard let route = PushNotificationRoute.parse(userInfo: userInfo) else { return }
        handleNotificationTap(route: route)
    }

    func handleNotificationTap(route: PushNotificationRoute) {
        pendingRoute = route
        Task { await center.removeDeliveredRemoteNotifications() }
    }

    func handleForegroundRemotePush() {
        onForegroundRemotePush?()
    }

    func consumePendingRoute() -> PushNotificationRoute? {
        guard activeUserId != nil else {
            pendingRoute = nil
            return nil
        }
        let route = pendingRoute
        pendingRoute = nil
        return route
    }

    private func clearLocalRegistrationState() {
        pendingRoute = nil
        activeUserId = nil
        registeredDeviceId = nil
        defaults.removeObject(forKey: StorageKey.lastUploadedToken)
        defaults.removeObject(forKey: StorageKey.lastUploadedUserId)
        defaults.removeObject(forKey: StorageKey.lastUploadedAt)
    }
}
