/**
 * [INPUT]: 依赖 PushNotificationCoordinator 与测试替身。
 * [OUTPUT]: 验证通知前置引导条件、Token 去重上报、载荷解析路由与登出/失效收口。
 * [POS]: Story 7.3 核心单元测试。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Testing
import UserNotifications
@testable import Bita

private final class StubPushDeviceAPI: PushDeviceAPIProviding, @unchecked Sendable {
    var registeredRequests: [RegisterPushDeviceRequest] = []
    var unboundDeviceIds: [String] = []
    var nextDeviceId = "device-uuid-1"

    func registerDevice(
        _ request: RegisterPushDeviceRequest,
        deadline: ContinuousClock.Instant
    ) async throws -> RegisteredPushDevice {
        registeredRequests.append(request)
        return RegisteredPushDevice(
            id: nextDeviceId,
            installationId: "install-1",
            apnsEnvironment: request.apnsEnvironment,
            enabled: true,
            updatedAt: Date()
        )
    }

    func unbindDevice(id: String, deadline: ContinuousClock.Instant) async throws {
        unboundDeviceIds.append(id)
    }
}

private final class StubPushNotificationCenter: PushNotificationCenterProviding, @unchecked Sendable {
    var status: UNAuthorizationStatus = .notDetermined
    var grantOnRequest = true
    var registerCount = 0
    var clearBadgeCountCalls = 0

    func authorizationStatus() async -> UNAuthorizationStatus { status }

    func requestAuthorization() async -> Bool {
        status = grantOnRequest ? .authorized : .denied
        return grantOnRequest
    }

    func clearBadgeCount() async {
        clearBadgeCountCalls += 1
    }

    @MainActor
    func registerForRemoteNotifications() {
        registerCount += 1
    }
}

@MainActor
struct PushNotificationCoordinatorTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "bita.push.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test("前置引导仅在未决定且未拒绝过时触发")
    func prePromptConditions() async {
        let center = StubPushNotificationCenter()
        let coordinator = PushNotificationCoordinator(api: StubPushDeviceAPI(), center: center, defaults: makeDefaults())

        await coordinator.presentPrePromptIfNeeded()
        #expect(coordinator.showsPrePrompt == true)

        coordinator.dismissPrePrompt()
        #expect(coordinator.showsPrePrompt == false)
        await coordinator.presentPrePromptIfNeeded()
        #expect(coordinator.showsPrePrompt == false)

        let authorizedCenter = StubPushNotificationCenter()
        authorizedCenter.status = .authorized
        let authorizedCoordinator = PushNotificationCoordinator(
            api: StubPushDeviceAPI(),
            center: authorizedCenter,
            defaults: makeDefaults()
        )
        await authorizedCoordinator.presentPrePromptIfNeeded()
        #expect(authorizedCoordinator.showsPrePrompt == false)
    }

    @Test("Token 同账号去重上报，切换账号后立即重新上报")
    func tokenUploadDeduplicationAndAccountSwitch() async {
        let api = StubPushDeviceAPI()
        let center = StubPushNotificationCenter()
        center.status = .authorized
        let coordinator = PushNotificationCoordinator(
            api: api,
            center: center,
            defaults: makeDefaults(),
            bundleId: "com.guqinghua.bita",
            apnsEnvironment: .sandbox
        )
        let token = String(repeating: "a", count: 64)

        await coordinator.handleSignedIn(userId: "user-1")
        await coordinator.uploadTokenIfNeeded(tokenHex: token, userId: "user-1")
        await coordinator.uploadTokenIfNeeded(tokenHex: token, userId: "user-1")
        #expect(api.registeredRequests.count == 1)
        #expect(coordinator.registeredDeviceId == "device-uuid-1")

        api.nextDeviceId = "device-uuid-2"
        await coordinator.handleSignedIn(userId: "user-2")
        await coordinator.uploadTokenIfNeeded(tokenHex: token, userId: "user-2")
        #expect(api.registeredRequests.count == 2)
        #expect(coordinator.registeredDeviceId == "device-uuid-2")
    }

    @Test("推送载荷解析与未登录态丢弃路由")
    func payloadParsingAndUnauthenticatedDrop() async {
        let recipeId = UUID()
        let mealId = UUID()
        let jobId = UUID()

        let recipeRoute = PushNotificationRoute.parse(userInfo: [
            "route": [
                "entityType": "recipe",
                "entityId": recipeId.uuidString.lowercased(),
                "jobId": jobId.uuidString.lowercased(),
            ]
        ])
        #expect(recipeRoute == PushNotificationRoute(entityType: .recipe, entityId: recipeId, mealLocalDate: nil, jobId: jobId))

        let mealRoute = PushNotificationRoute.parse(userInfo: [
            "route": [
                "entityType": "meal",
                "entityId": mealId.uuidString.lowercased(),
                "mealLocalDate": "2026-12-18",
            ]
        ])
        #expect(mealRoute == PushNotificationRoute(entityType: .meal, entityId: mealId, mealLocalDate: "2026-12-18", jobId: nil))
        #expect(PushNotificationRoute.parse(userInfo: ["foo": "bar"]) == nil)

        let coordinator = PushNotificationCoordinator(api: StubPushDeviceAPI(), center: StubPushNotificationCenter(), defaults: makeDefaults())
        coordinator.handleNotificationTap(userInfo: [
            "route": ["entityType": "recipe", "entityId": recipeId.uuidString]
        ])
        // 未登录态消费路由时应安全丢弃
        #expect(coordinator.consumePendingRoute() == nil)
        #expect(coordinator.pendingRoute == nil)
    }

    @Test("退出登录解绑设备并清角标，会话失效清理本地状态")
    func logoutAndSessionInvalidationCleanup() async {
        let api = StubPushDeviceAPI()
        let center = StubPushNotificationCenter()
        let coordinator = PushNotificationCoordinator(api: api, center: center, defaults: makeDefaults())
        let token = String(repeating: "b", count: 64)

        await coordinator.handleSignedIn(userId: "user-1")
        await coordinator.uploadTokenIfNeeded(tokenHex: token, userId: "user-1")
        #expect(coordinator.registeredDeviceId == "device-uuid-1")

        await coordinator.unbindCurrentDeviceBeforeLogout()
        #expect(api.unboundDeviceIds == ["device-uuid-1"])
        #expect(coordinator.registeredDeviceId == nil)
        #expect(center.clearBadgeCountCalls == 1)

        await coordinator.handleSignedIn(userId: "user-1")
        await coordinator.uploadTokenIfNeeded(tokenHex: token, userId: "user-1")
        coordinator.handleNotificationTap(userInfo: ["route": ["entityType": "recipe", "entityId": UUID().uuidString]])
        await coordinator.handleSessionInvalidated()
        #expect(coordinator.registeredDeviceId == nil)
        #expect(coordinator.pendingRoute == nil)
        #expect(center.clearBadgeCountCalls == 2)
    }
}
