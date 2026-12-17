/**
 * [INPUT]: 依赖 BackendAPIClient 的鉴权请求、截止时间和日期解码。
 * [OUTPUT]: 提供媒体接口、DTO 和会话失效回调。
 * [POS]: 上传和下载协调器通过共享客户端访问媒体接口。下载签名每批最多 50 个资产。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

protocol MediaAPIProviding: Sendable {
    func requestUpload(
        _ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant
    ) async throws -> MediaUploadResponseDTO
    func completeUpload(
        assetId: UUID, deadline: ContinuousClock.Instant
    ) async throws -> MediaCompleteResponseDTO
    func fetchDownloadURLs(
        assetIds: [UUID], deadline: ContinuousClock.Instant
    ) async throws -> MediaDownloadURLsResponseDTO
    func deleteMedia(
        assetId: UUID, deadline: ContinuousClock.Instant
    ) async throws -> MediaDeleteResponseDTO
}

struct SessionReportingMediaAPI: MediaAPIProviding {
    private let api: any MediaAPIProviding
    private let isSessionActive: @MainActor @Sendable () -> Bool
    private let onSessionInvalidated: @MainActor @Sendable () async -> Void

    init(api: any MediaAPIProviding, isSessionActive: @escaping @MainActor @Sendable () -> Bool,
         onSessionInvalidated: @escaping @MainActor @Sendable () async -> Void) {
        self.api = api
        self.isSessionActive = isSessionActive
        self.onSessionInvalidated = onSessionInvalidated
    }

    func requestUpload(
        _ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant
    ) async throws -> MediaUploadResponseDTO {
        try await reportingRevocation { try await api.requestUpload(request, deadline: deadline) }
    }

    func completeUpload(
        assetId: UUID, deadline: ContinuousClock.Instant
    ) async throws -> MediaCompleteResponseDTO {
        try await reportingRevocation { try await api.completeUpload(assetId: assetId, deadline: deadline) }
    }

    func fetchDownloadURLs(
        assetIds: [UUID], deadline: ContinuousClock.Instant
    ) async throws -> MediaDownloadURLsResponseDTO {
        try await reportingRevocation { try await api.fetchDownloadURLs(assetIds: assetIds, deadline: deadline) }
    }

    func deleteMedia(
        assetId: UUID, deadline: ContinuousClock.Instant
    ) async throws -> MediaDeleteResponseDTO {
        try await reportingRevocation { try await api.deleteMedia(assetId: assetId, deadline: deadline) }
    }

    private func reportingRevocation<Response: Sendable>(
        _ operation: () async throws -> Response
    ) async throws -> Response {
        try Task.checkCancellation()
        guard await isSessionActive() else { throw BackendAPIError.noSession }
        do {
            return try await operation()
        } catch let error as BackendAPIError where error.invalidatesSession {
            await onSessionInvalidated()
            throw error
        }
    }
}

enum MediaPurpose: String, Codable, Sendable {
    case display, original, foreground, edible, crop
    case platingForeground = "plating_foreground"
    case visionSticker = "vision_sticker"
}

enum MediaMimeType: String, Codable, Sendable {
    case png = "image/png"
    case jpeg = "image/jpeg"
    case webp = "image/webp"
    case heic = "image/heic"

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .webp: "webp"
        case .heic: "heic"
        }
    }
}

enum MediaAssetStatus: String, Decodable, Sendable {
    case pending, ready, deleted
}

struct MediaAssetDTO: Decodable, Equatable, Sendable {
    let id: UUID
    let sha256: String
    let mimeType: MediaMimeType
    let byteSize: Int
    let width: Int
    let height: Int
    let purpose: MediaPurpose
    let status: MediaAssetStatus
    let verifiedAt: Date?
    let createdAt: Date
}

struct MediaUploadRequestDTO: Encodable, Equatable, Sendable {
    let sha256: String
    let mimeType: MediaMimeType
    let byteSize: Int
    let width: Int
    let height: Int
    let purpose: MediaPurpose
}

struct MediaPresignedUploadDTO: Decodable, Sendable {
    let method: String
    let url: URL
    let headers: [String: String]
    let expiresAt: Date
}

struct MediaUploadResponseDTO: Decodable, Sendable {
    enum Status: String, Decodable, Sendable {
        case reused
        case uploadRequired = "upload_required"
    }

    let status: Status
    let asset: MediaAssetDTO
    let upload: MediaPresignedUploadDTO?
}

struct MediaCompleteResponseDTO: Decodable, Sendable {
    let asset: MediaAssetDTO
    let deduplicated: Bool
}

enum MediaDownloadURLItemDTO: Decodable, Sendable {
    case ok(assetId: UUID, url: URL, expiresAt: Date, mimeType: MediaMimeType,
            byteSize: Int, width: Int, height: Int, sha256: String)
    case unavailable(assetId: UUID)

    var assetId: UUID {
        switch self {
        case let .ok(assetId, _, _, _, _, _, _, _), let .unavailable(assetId):
            return assetId
        }
    }

    private enum CodingKeys: String, CodingKey {
        case assetId, status, url, expiresAt, mimeType, byteSize, width, height, sha256
    }

    private enum Status: String, Decodable { case ok, unavailable }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let assetId = try fields.decode(UUID.self, forKey: .assetId)
        switch try fields.decode(Status.self, forKey: .status) {
        case .unavailable:
            self = .unavailable(assetId: assetId)
        case .ok:
            self = try .ok(
                assetId: assetId,
                url: fields.decode(URL.self, forKey: .url),
                expiresAt: fields.decode(Date.self, forKey: .expiresAt),
                mimeType: fields.decode(MediaMimeType.self, forKey: .mimeType),
                byteSize: fields.decode(Int.self, forKey: .byteSize),
                width: fields.decode(Int.self, forKey: .width),
                height: fields.decode(Int.self, forKey: .height),
                sha256: fields.decode(String.self, forKey: .sha256)
            )
        }
    }
}

struct MediaDownloadURLsResponseDTO: Decodable, Sendable {
    let items: [MediaDownloadURLItemDTO]
}

struct MediaDeleteResponseDTO: Decodable, Sendable {
    let assetId: UUID
    let status: String
}

extension BackendAPIClient: MediaAPIProviding {
    func requestUpload(
        _ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant = .now + .seconds(20)
    ) async throws -> MediaUploadResponseDTO {
        try await authorized("media/uploads", method: "POST", body: request, deadline: deadline)
    }

    func completeUpload(
        assetId: UUID, deadline: ContinuousClock.Instant = .now + .seconds(20)
    ) async throws -> MediaCompleteResponseDTO {
        try await authorized(
            "media/\(assetId.uuidString.lowercased())/complete",
            method: "POST", body: Optional<String>.none, deadline: deadline
        )
    }

    func fetchDownloadURLs(
        assetIds: [UUID], deadline: ContinuousClock.Instant = .now + .seconds(20)
    ) async throws -> MediaDownloadURLsResponseDTO {
        var seen: Set<UUID> = []
        let uniqueIds = assetIds.filter { seen.insert($0).inserted }
        let batchSize = 50
        var items: [MediaDownloadURLItemDTO] = []
        for start in stride(from: 0, to: uniqueIds.count, by: batchSize) {
            try Task.checkCancellation()
            let end = min(start + batchSize, uniqueIds.count)
            let body = DownloadURLsRequest(assetIds: uniqueIds[start..<end].map { $0.uuidString.lowercased() })
            let response: MediaDownloadURLsResponseDTO = try await authorized(
                "media/download-urls", method: "POST", body: body, deadline: deadline
            )
            items.append(contentsOf: response.items)
        }
        return MediaDownloadURLsResponseDTO(items: items)
    }

    func deleteMedia(
        assetId: UUID, deadline: ContinuousClock.Instant = .now + .seconds(20)
    ) async throws -> MediaDeleteResponseDTO {
        try await authorized(
            "media/\(assetId.uuidString.lowercased())",
            method: "DELETE", body: Optional<String>.none, deadline: deadline
        )
    }

    private struct DownloadURLsRequest: Encodable, Sendable {
        let assetIds: [String]
    }
}
