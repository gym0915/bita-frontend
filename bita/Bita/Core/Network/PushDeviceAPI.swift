/**
 * [INPUT]: 依赖 BackendAPIClient 鉴权请求通道。
 * [OUTPUT]: 提供推送设备登记（POST /api/v1/devices）与解绑（DELETE /api/v1/devices/:id）接口契约。
 * [POS]: 供 PushNotificationCoordinator 上报 APNs Device Token 与登出解绑使用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum APNsEnvironment: String, Codable, Equatable, Sendable {
    case sandbox
    case production

    static var current: APNsEnvironment {
#if DEBUG
        .sandbox
#else
        .production
#endif
    }
}

struct RegisterPushDeviceRequest: Encodable, Equatable, Sendable {
    let pushToken: String
    let apnsEnvironment: APNsEnvironment
    let bundleId: String
}

struct RegisteredPushDevice: Decodable, Equatable, Sendable {
    let id: String
    let installationId: String
    let apnsEnvironment: APNsEnvironment
    let enabled: Bool
    let updatedAt: Date
}

protocol PushDeviceAPIProviding: Sendable {
    func registerDevice(
        _ request: RegisterPushDeviceRequest,
        deadline: ContinuousClock.Instant
    ) async throws -> RegisteredPushDevice

    func unbindDevice(
        id: String,
        deadline: ContinuousClock.Instant
    ) async throws
}

extension BackendAPIClient: PushDeviceAPIProviding {
    func registerDevice(
        _ request: RegisterPushDeviceRequest,
        deadline: ContinuousClock.Instant
    ) async throws -> RegisteredPushDevice {
        let response: RegisterPushDeviceResponse = try await authorized(
            "devices",
            method: "POST",
            body: request,
            deadline: deadline
        )
        return response.device
    }

    func unbindDevice(
        id: String,
        deadline: ContinuousClock.Instant
    ) async throws {
        let _: EmptyResponse = try await authorized(
            "devices/\(id.lowercased())",
            method: "DELETE",
            body: Optional<String>.none,
            deadline: deadline
        )
    }

    private struct RegisterPushDeviceResponse: Decodable, Sendable {
        let device: RegisteredPushDevice
    }
}
