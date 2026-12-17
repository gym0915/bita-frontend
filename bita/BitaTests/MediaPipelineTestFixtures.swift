/**
 * [INPUT]: 依赖媒体上传、下载契约和 ImageIO。
 * [OUTPUT]: 提供测试图片、对象传输和媒体 API 替身。
 * [POS]: 媒体单测共用的固定数据。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CryptoKit
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import YouPu

@MainActor final class MediaTestReachability { var online = false }

enum TestFailure: Error { case unexpectedCall, timedOut }

final class MediaTestDirectory {
    let support = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let layout: AccountStorageLayout

    var queue: AccountPendingMediaUploadStore { AccountPendingMediaUploadStore(layout: layout) }

    init() throws {
        layout = AccountStorageLayout(userId: "media-test", applicationSupport: support)
        try FileManager.default.createDirectory(at: layout.mealImages, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layout.mediaTempDirectory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: support) }

    func png(width: Int = 32, height: Int = 24) throws -> URL {
        let file = layout.mealImages.appending(path: "fixture.png")
        try writeImage(at: file, type: .png, width: width, height: height)
        return file
    }
}

func writeImage(at file: URL, type: UTType, width: Int, height: Int, orientation: Int = 1) throws {
    // 固定随机像素使大 PNG 的字节数在不同机器上保持超过限值。
    var pixels = Data(count: width * height * 4)
    pixels.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
        let words = bytes.bindMemory(to: UInt32.self)
        var state: UInt32 = 0x1a2b3c4d
        for i in words.indices {
            if type == .png {
                state ^= state << 13
                state ^= state >> 17
                state ^= state << 5
                words[i] = state
            } else {
                words[i] = 0xff_40_80_b0
            }
        }
    }
    let provider = try #require(CGDataProvider(data: pixels as CFData))
    let alpha: CGImageAlphaInfo = type == .png ? .last : .noneSkipLast
    let image = try #require(CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue).union(.byteOrder32Big),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    ))
    let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
}

func hasAlpha(_ url: URL) throws -> Bool {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return [.first, .last, .premultipliedFirst, .premultipliedLast].contains(image.alphaInfo)
}

func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func http(_ url: URL, status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
}

func makeAsset(_ id: UUID, request: MediaUploadRequestDTO, status: MediaAssetStatus) -> MediaAssetDTO {
    .init(id: id, sha256: request.sha256, mimeType: request.mimeType, byteSize: request.byteSize,
          width: request.width, height: request.height, purpose: request.purpose, status: status,
          verifiedAt: status == .ready ? .now : nil, createdAt: .now)
}

extension MediaUploadResponseDTO {
    static func required(assetID: UUID, request: MediaUploadRequestDTO) -> Self {
        .init(status: .uploadRequired, asset: makeAsset(assetID, request: request, status: .pending),
              upload: .init(method: "PUT", url: URL(string: "https://objects.example.test/upload")!,
                            headers: ["Content-Type": request.mimeType.rawValue,
                                      "Content-Length": String(request.byteSize), "If-None-Match": "*"],
                            expiresAt: .now.addingTimeInterval(600)))
    }

    static func reused(assetID: UUID, request: MediaUploadRequestDTO) -> Self {
        .init(status: .reused, asset: makeAsset(assetID, request: request, status: .ready), upload: nil)
    }
}

func descriptor(
    id: UUID = UUID(), role: MediaPurpose = .display, expected: Data? = nil, fileName: String? = nil
) -> MediaDownloadDescriptor {
    .init(assetId: id, role: role, expectedSha256: expected.map(digest), expectedByteSize: expected?.count,
          mimeType: .png, preferredFileName: fileName)
}

func downloadFakes(
    content: Data, download: (@Sendable (Int) throws -> Data)? = nil
) -> (FakeMediaAPI, FakeObjectStorageTransferClient) {
    let hash = digest(content)
    let api = FakeMediaAPI(download: { ids, call in
        .init(items: ids.map { id in
            .ok(assetId: id, url: URL(string: "https://objects.example.test/\(id)?signature=\(call)")!,
                expiresAt: .now.addingTimeInterval(600), mimeType: .png, byteSize: content.count,
                width: 32, height: 24, sha256: hash)
        })
    })
    let transfer = FakeObjectStorageTransferClient(download: { _, attempt in
        try download?(attempt) ?? content
    })
    return (api, transfer)
}

actor FakeMediaAPI: MediaAPIProviding {
    private(set) var uploadRequests: [MediaUploadRequestDTO] = []
    private(set) var completedIDs: [UUID] = []
    private(set) var downloadBatches: [[UUID]] = []
    private var requestsByID: [UUID: MediaUploadRequestDTO] = [:]

    private let upload: @Sendable (MediaUploadRequestDTO, Int) async throws -> MediaUploadResponseDTO
    private let complete: @Sendable (UUID, MediaUploadRequestDTO, Int) async throws -> MediaCompleteResponseDTO
    private let download: @Sendable ([UUID], Int) async throws -> MediaDownloadURLsResponseDTO

    init(
        upload: @escaping @Sendable (MediaUploadRequestDTO, Int) async throws -> MediaUploadResponseDTO = { request, _ in
            .required(assetID: UUID(), request: request)
        },
        complete: @escaping @Sendable (UUID, MediaUploadRequestDTO, Int) async throws -> MediaCompleteResponseDTO = { id, request, _ in
            .init(asset: makeAsset(id, request: request, status: .ready), deduplicated: false)
        },
        download: @escaping @Sendable ([UUID], Int) async throws -> MediaDownloadURLsResponseDTO = { ids, _ in
            .init(items: ids.map { .unavailable(assetId: $0) })
        }
    ) {
        self.upload = upload
        self.complete = complete
        self.download = download
    }

    func requestUpload(_ request: MediaUploadRequestDTO, deadline: ContinuousClock.Instant) async throws -> MediaUploadResponseDTO {
        uploadRequests.append(request)
        let response = try await upload(request, uploadRequests.count)
        requestsByID[response.asset.id] = request
        return response
    }

    func completeUpload(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaCompleteResponseDTO {
        completedIDs.append(assetId)
        let request = try #require(requestsByID[assetId])
        return try await complete(assetId, request, completedIDs.count)
    }

    func fetchDownloadURLs(assetIds: [UUID], deadline: ContinuousClock.Instant) async throws -> MediaDownloadURLsResponseDTO {
        downloadBatches.append(assetIds)
        return try await download(assetIds, downloadBatches.count)
    }

    func deleteMedia(assetId: UUID, deadline: ContinuousClock.Instant) async throws -> MediaDeleteResponseDTO {
        throw TestFailure.unexpectedCall
    }
}

actor FakeObjectStorageTransferClient: ObjectStorageTransferring {
    private(set) var uploads: [URL] = []
    private(set) var downloads: [URL] = []
    private let upload: @Sendable (Int) async throws -> Void
    private let download: @Sendable (URL, Int) async throws -> Data

    init(
        upload: @escaping @Sendable (Int) async throws -> Void = { _ in },
        download: @escaping @Sendable (URL, Int) async throws -> Data = { _, _ in throw TestFailure.unexpectedCall }
    ) {
        self.upload = upload
        self.download = download
    }

    func uploadFile(fileURL: URL, to presignedURL: URL, method: String, headers: [String: String],
                    timeout: TimeInterval) async throws {
        uploads.append(fileURL)
        try await upload(uploads.count)
    }

    func downloadFile(from presignedURL: URL, toTemporaryURL destinationURL: URL, timeout: TimeInterval) async throws {
        downloads.append(presignedURL)
        let data = try await download(presignedURL, downloads.count)
        try Task.checkCancellation()
        try data.write(to: destinationURL)
    }
}

@MainActor
final class FakeBackgroundTaskController: BackgroundTaskControlling {
    let identifier = UIBackgroundTaskIdentifier(rawValue: 7)
    private(set) var begins = 0
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    private(set) var expiration: (@MainActor @Sendable () -> Void)?

    func begin(expirationHandler: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier {
        begins += 1
        expiration = expirationHandler
        return identifier
    }

    func end(_ id: UIBackgroundTaskIdentifier) {
        ended.append(id)
        expiration = nil
    }
}

actor MediaBackoffRecorder {
    private(set) var delays: [Duration] = []
    func append(_ value: Duration) { delays.append(value) }
}

actor MediaTestGate {
    private(set) var released = false

    func wait() async throws {
        while !released { try await Task.sleep(for: .milliseconds(5)) }
    }

    func open() { released = true }
}
