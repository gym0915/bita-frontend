/**
 * [INPUT]: 依赖媒体管线、可控 API、对象传输和临时账号目录。
 * [OUTPUT]: 验证预处理、上传断点、下载校验、会话失效和请求安全。
 * [POS]: 使用本地生成的图像和可控传输验证端侧管线。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CryptoKit
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import YouPu

@MainActor
@Suite(.serialized)
struct MediaPipelineTests {
    @Test func originalUsesOrientedPixelsAndOverwritesWithJPEG() async throws {
        let fixture = try MediaTestDirectory()
        let file = fixture.layout.mealImages.appending(path: "capture.jpg")
        try writeImage(at: file, type: .jpeg, width: 3_000, height: 2_000, orientation: 6)
        let initial = try Data(contentsOf: file)
        let cached = try #require(await QiShiImagePipeline.shared.load(url: file))
        #expect(cached.originalPixelSize == CGSize(width: 2_000, height: 3_000))
        let result = try MediaUploadPreparer(temporaryDirectory: fixture.layout.mediaTempDirectory)
            .prepare(fileURL: file, role: .original)

        #expect(result.didMutateLocalFile)
        #expect(result.mimeType == .jpeg)
        #expect(result.width == 1_024)
        #expect(result.height == 1_536)
        let written = try Data(contentsOf: file)
        #expect(written != initial)
        #expect(result.byteSize == written.count)
        #expect(result.sha256 == digest(written))
        #expect(QiShiImagePipeline.shared.cachedImage(for: file) == nil)
        let refreshed = try #require(await QiShiImagePipeline.shared.load(url: file))
        #expect(refreshed.originalPixelSize == CGSize(width: 1_024, height: 1_536))
    }

    @Test(arguments: [MediaPurpose.display, .foreground, .platingForeground, .edible, .crop, .visionSticker])
    func normalPNGPreservesBytesAndAlpha(role: MediaPurpose) throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let initial = try Data(contentsOf: file)
        let result = try MediaUploadPreparer().prepare(fileURL: file, role: role)

        #expect(!result.didMutateLocalFile)
        #expect(result.mimeType == .png)
        #expect(result.width == 32 && result.height == 24)
        #expect(result.sha256 == digest(initial))
        #expect(try Data(contentsOf: file) == initial)
        #expect(try hasAlpha(file))
    }

    @Test(arguments: [MediaPurpose.display, .edible])
    func oversizedPNGScalesInStepsAndPreservesAlpha(role: MediaPurpose) throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png(width: 2_048, height: 1_600)
        let initial = try Data(contentsOf: file)
        try #require(initial.count > 9_500_000)
        let result = try MediaUploadPreparer(temporaryDirectory: fixture.layout.mediaTempDirectory)
            .prepare(fileURL: file, role: role)

        #expect(result.didMutateLocalFile)
        #expect(result.width == Int(2_048.0 * 0.80))
        #expect(abs(result.height - Int(1_600.0 * 0.80)) <= 1)
        #expect(result.mimeType == .png)
        #expect(result.byteSize <= 9_500_000)
        let written = try Data(contentsOf: file)
        #expect(written != initial)
        #expect(result.byteSize == written.count)
        #expect(result.sha256 == digest(written))
        #expect(try hasAlpha(file))
    }

    @Test func foregroundStaysLockedDuringUploadAndCanScaleBeforeCoordinates() throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png(width: 2_048, height: 1_600)
        let before = try Data(contentsOf: file)
        try #require(before.count > 10_485_760)
        for role in [MediaPurpose.foreground, .platingForeground] {
            do {
                _ = try MediaUploadPreparer().prepare(fileURL: file, role: role)
                Issue.record("坐标锁定图进入了上传")
            } catch MediaPreparationError.oversizedCoordinateLockedAsset {
                #expect(try Data(contentsOf: file) == before)
            }
        }

        let normalized = try MediaImageNormalizer(temporaryDirectory: fixture.layout.mediaTempDirectory)
            .normalizeTransparentPNGForStorage(at: file)
        #expect(normalized.didMutateFile)
        #expect(normalized.byteSize <= 9_500_000)
        #expect(normalized.width < 2_048)
        #expect(normalized.mimeType == .png)
        #expect(try hasAlpha(file))
        let prepared = try MediaUploadPreparer().prepare(fileURL: file, role: .foreground)
        #expect(!prepared.didMutateLocalFile)
        #expect(prepared.width == normalized.width && prepared.height == normalized.height)
        #expect(prepared.sha256 == normalized.sha256)
    }

    @Test func normalUploadSendsExactHeadersAndNotifiesWhenReady() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let id = UUID()
        let api = FakeMediaAPI(upload: { request, _ in .required(assetID: id, request: request) })
        let transfer = ObjectStorageTransferClient(upload: { request, sentFile in
            let url = try #require(request.url)
            #expect(sentFile == file)
            #expect(request.httpMethod == "PUT")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/png")
            #expect(request.value(forHTTPHeaderField: "Content-Length") == String(try Data(contentsOf: file).count))
            #expect(request.value(forHTTPHeaderField: "If-None-Match") == "*")
            return http(url, status: 200)
        }, download: { _ in throw TestFailure.unexpectedCall })
        let coordinator = MediaUploadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let owner = UUID()
        var notified: [UUID] = []
        coordinator.onEntityReadyForSync = { notified.append($0) }
        try enqueue(file, for: owner, using: coordinator)
        try await waitUntil { coordinator.entityUploadState(for: owner) == .completed }

        #expect(await api.uploadRequests.count == 1)
        #expect(await api.completedIDs == [id])
        #expect(try fixture.queue.load().first?.assetId == id)
        #expect(notified == [owner])
        #expect(!coordinator.hasPendingOrFailedUploads)
        coordinator.markEntitySynced(ownerEntityId: owner)
        #expect(try fixture.queue.load().isEmpty)
    }

    @Test(arguments: [false, true])
    func reusedOrDeduplicatedUploadsAdoptServerAsset(reused: Bool) async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let pendingID = UUID()
        let finalID = UUID()
        let api = FakeMediaAPI(upload: { request, _ in
            reused ? .reused(assetID: finalID, request: request) : .required(assetID: pendingID, request: request)
        }, complete: { _, request, _ in
            .init(asset: makeAsset(finalID, request: request, status: .ready), deduplicated: true)
        })
        let transfer = FakeObjectStorageTransferClient()
        let coordinator = MediaUploadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let owner = UUID()
        var notifiedAsset: UUID?
        coordinator.onEntityReadyForSync = { [weak coordinator] _ in notifiedAsset = coordinator?.items.first?.assetId }
        try enqueue(file, for: owner, using: coordinator)
        try await waitUntil { coordinator.entityUploadState(for: owner) == .completed }

        #expect(await transfer.uploads.count == (reused ? 0 : 1))
        #expect(await api.completedIDs == (reused ? [] : [pendingID]))
        #expect(try fixture.queue.load().first?.assetId == finalID)
        #expect(notifiedAsset == finalID)
    }

    @Test func preconditionExistingObjectGoesStraightToComplete() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let api = FakeMediaAPI()
        let transfer = FakeObjectStorageTransferClient(upload: { _ in
            throw ObjectStorageTransferError.preconditionAlreadyExists
        })
        let coordinator = MediaUploadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let owner = UUID()
        try enqueue(file, for: owner, using: coordinator)
        try await waitUntil { coordinator.entityUploadState(for: owner) == .completed }
        #expect(await api.uploadRequests.count == 1)
        #expect(await transfer.uploads.count == 1)
        #expect(await api.completedIDs.count == 1)
    }

    @Test func completeAfterAppRestartUsesStoredAssetWithoutRepeatingPUT() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let api = FakeMediaAPI(complete: { id, request, attempt in
            if attempt == 1 { throw BackendAPIError.networkUnavailable }
            return .init(asset: makeAsset(id, request: request, status: .ready), deduplicated: false)
        })
        let transfer = FakeObjectStorageTransferClient()
        let owner = UUID()
        let first = MediaUploadCoordinator(
            layout: fixture.layout, api: api, transfer: transfer,
            sleep: { _ in try await Task.sleep(for: .seconds(30)) }
        )
        defer { first.close() }
        try enqueue(file, for: owner, using: first)
        try await waitUntil { await api.completedIDs.count == 1 }
        first.close()
        let saved = try #require(fixture.queue.load().first)
        #expect(saved.state == .confirming)
        let originalID = try #require(saved.assetId)

        let resumed = MediaUploadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { resumed.close() }
        resumed.handleSceneBecameActive()
        try await waitUntil { resumed.entityUploadState(for: owner) == .completed }
        #expect(await api.uploadRequests.count == 1)
        #expect(await transfer.uploads.count == 1)
        #expect(await api.completedIDs == [originalID, originalID])
    }

    @Test(arguments: [false, true])
    func retryStopsAfterTwoBackoffsAndResumesOnDemand(manual: Bool) async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let api = FakeMediaAPI()
        let transfer = FakeObjectStorageTransferClient(upload: { attempt in
            if attempt <= 3 { throw ObjectStorageTransferError.networkFailure(.networkConnectionLost) }
        })
        let backoffs = MediaBackoffRecorder()
        let coordinator = MediaUploadCoordinator(
            layout: fixture.layout, api: api, transfer: transfer, sleep: { await backoffs.append($0) }
        )
        defer { coordinator.close() }
        let owner = UUID()
        try enqueue(file, for: owner, using: coordinator)
        try await waitUntil {
            if case .failed(_, true) = coordinator.entityUploadState(for: owner) { return true }
            return false
        }
        #expect(await transfer.uploads.count == 3)
        #expect(await backoffs.delays == [.seconds(2), .seconds(6)])
        #expect(try fixture.queue.load().first?.attemptCount == 2)
        #expect(coordinator.hasPendingOrFailedUploads)

        if manual {
            coordinator.retryFailed(for: owner)
        } else {
            coordinator.handleNetworkRestored()
        }
        try await waitUntil { coordinator.entityUploadState(for: owner) == .completed }
        #expect(await transfer.uploads.count == 4)
        #expect(await api.completedIDs.count == 1)
    }

    @Test func completeMissingObjectRenewsAssetAndRepeatsPUT() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let firstID = UUID()
        let secondID = UUID()
        let api = FakeMediaAPI(upload: { request, attempt in
            .required(assetID: attempt == 1 ? firstID : secondID, request: request)
        }, complete: { id, request, _ in
            if id == firstID { throw BackendAPIError.mediaObjectMissing }
            return .init(asset: makeAsset(id, request: request, status: .ready), deduplicated: false)
        })
        let transfer = FakeObjectStorageTransferClient()
        let coordinator = MediaUploadCoordinator(layout: fixture.layout, api: api, transfer: transfer, sleep: { _ in })
        defer { coordinator.close() }
        let owner = UUID()
        try enqueue(file, for: owner, using: coordinator)
        try await waitUntil { coordinator.entityUploadState(for: owner) == .completed }
        #expect(await api.completedIDs == [firstID, secondID])
        #expect(await transfer.uploads.count == 2)
        #expect(try fixture.queue.load().first?.assetId == secondID)
    }

    @Test(arguments: [false, true])
    func backgroundExpirationPersistsTheCorrectCheckpoint(beforeComplete: Bool) async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let background = FakeBackgroundTaskController()
        let api = FakeMediaAPI(complete: { id, request, attempt in
            if beforeComplete && attempt == 1 { try await Task.sleep(for: .seconds(30)) }
            return .init(asset: makeAsset(id, request: request, status: .ready), deduplicated: false)
        })
        let transfer = FakeObjectStorageTransferClient(upload: { attempt in
            if !beforeComplete && attempt == 1 { try await Task.sleep(for: .seconds(30)) }
        })
        let coordinator = MediaUploadCoordinator(
            layout: fixture.layout, api: api, transfer: transfer, backgroundTasks: background
        )
        defer { coordinator.close() }
        let owner = UUID()
        try enqueue(file, for: owner, using: coordinator)
        try await waitUntil {
            if beforeComplete { return await api.completedIDs.count == 1 }
            return await transfer.uploads.count == 1
        }

        coordinator.handleSceneDidEnterBackground()
        #expect(background.begins == 1)
        let expiration = try #require(background.expiration)
        expiration()
        #expect(try fixture.queue.load().first?.state == (beforeComplete ? .confirming : .pending))
        #expect(background.ended == [background.identifier])

        coordinator.handleSceneBecameActive()
        try await waitUntil { coordinator.entityUploadState(for: owner) == .completed }
        #expect(await transfer.uploads.count == (beforeComplete ? 1 : 2))
    }

    @Test func identicalHashesShareOnePUT() async throws {
        let fixture = try MediaTestDirectory()
        let first = try fixture.png()
        let second = fixture.layout.mealImages.appending(path: "copy.png")
        try FileManager.default.copyItem(at: first, to: second)
        let id = UUID()
        let firstPUT = MediaTestGate()
        let confirmed = MediaTestGate()
        let api = FakeMediaAPI(upload: { request, attempt in
            if attempt == 1 { return .required(assetID: id, request: request) }
            #expect(await confirmed.released)
            return .reused(assetID: id, request: request)
        }, complete: { id, request, _ in
            await confirmed.open()
            return .init(asset: makeAsset(id, request: request, status: .ready), deduplicated: false)
        })
        let transfer = FakeObjectStorageTransferClient(upload: { _ in try await firstPUT.wait() })
        let coordinator = MediaUploadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let ownerA = UUID()
        let ownerB = UUID()
        try enqueue(first, for: ownerA, using: coordinator)
        try enqueue(second, for: ownerB, using: coordinator)
        try await waitUntil { await transfer.uploads.count == 1 }
        await firstPUT.open()
        try await waitUntil {
            coordinator.entityUploadState(for: ownerA) == .completed &&
            coordinator.entityUploadState(for: ownerB) == .completed
        }

        let requests = await api.uploadRequests
        #expect(requests.count == 2)
        #expect(requests.first?.sha256 == requests.last?.sha256)
        #expect(await transfer.uploads.count == 1)
        #expect(await api.completedIDs == [id])
    }

    @Test func preferredFileAssetIDAndSHA256HitLocalStorage() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let content = try Data(contentsOf: file)
        let api = FakeMediaAPI()
        let transfer = FakeObjectStorageTransferClient()
        let id = UUID()
        let index = AccountMediaCacheIndex(layout: fixture.layout)
        try index.record(assetId: id, entry: .init(
            fileName: file.lastPathComponent, sha256: digest(content), byteSize: content.count, mimeType: .png
        ))
        let coordinator = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let descriptors = [
            descriptor(expected: content, fileName: file.lastPathComponent),
            descriptor(id: id),
            descriptor(expected: content)
        ]
        for item in descriptors {
            #expect(try await coordinator.ensureLocalFile(for: item, priority: .high) == file)
        }
        #expect(await api.downloadBatches.isEmpty)
        #expect(await transfer.downloads.isEmpty)
    }

    @Test func fiveConcurrentWaitersShareSignatureAndTransfer() async throws {
        let fixture = try MediaTestDirectory()
        let content = Data("image bytes".utf8)
        let (api, transfer) = downloadFakes(content: content)
        let coordinator = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let item = descriptor(expected: content)
        let urls = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<5 {
                group.addTask { try await coordinator.ensureLocalFile(for: item, priority: .high) }
            }
            var results: [URL] = []
            for try await url in group { results.append(url) }
            return results
        }
        #expect(Set(urls).count == 1)
        #expect(urls.count == 5)
        let file = try #require(urls.first)
        #expect(try Data(contentsOf: file) == content)
        #expect(await api.downloadBatches == [[item.assetId]])
        #expect(await transfer.downloads.count == 1)
    }

    @Test func forbiddenDownloadRefreshesSignatureOnce() async throws {
        let fixture = try MediaTestDirectory()
        let content = Data("image bytes".utf8)
        let (api, transfer) = downloadFakes(content: content) { attempt in
            if attempt == 1 { throw ObjectStorageTransferError.presignedExpired }
            return content
        }
        let coordinator = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let item = descriptor(expected: content)
        let url = try await coordinator.ensureLocalFile(for: item, priority: .high)
        #expect(try Data(contentsOf: url) == content)
        #expect(await api.downloadBatches == [[item.assetId], [item.assetId]])
        let downloads = await transfer.downloads
        #expect(downloads.count == 2)
        #expect(downloads.first != downloads.last)
    }

    @Test(arguments: [false, true])
    func corruptDownloadClearsPartWithoutCommitting(corruptSHA: Bool) async throws {
        let fixture = try MediaTestDirectory()
        let expected = Data("expected data".utf8)
        let corrupted = corruptSHA ? Data(repeating: 0, count: expected.count) : Data(expected.dropLast())
        let (api, transfer) = downloadFakes(content: expected) { _ in corrupted }
        let coordinator = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let item = descriptor(expected: expected, fileName: "missing.png")

        await #expect(throws: MediaDownloadError.corruptedPayload) {
            try await coordinator.ensureLocalFile(for: item, priority: .high)
        }
        if case .failed = coordinator.downloadStates[item.assetId] {} else {
            Issue.record("损坏下载未进入失败状态")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.layout.mealImages.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.layout.mediaTempDirectory.path).isEmpty)
        #expect(try AccountMediaCacheIndex(layout: fixture.layout).lookup(item) == nil)
    }

    @Test func prefetchBatchesDisplayAndSkipsOriginalAndLocalHits() async throws {
        let fixture = try MediaTestDirectory()
        let local = try fixture.png()
        let api = FakeMediaAPI(download: { ids, _ in
            .init(items: ids.map { id in
                let content = Data(id.uuidString.utf8)
                return .ok(assetId: id, url: URL(string: "https://objects.example.test/\(id)")!,
                           expiresAt: .now.addingTimeInterval(600), mimeType: .png, byteSize: content.count,
                           width: 32, height: 24, sha256: digest(content))
            })
        })
        let transfer = FakeObjectStorageTransferClient(download: { url, _ in Data(url.lastPathComponent.utf8) })
        let coordinator = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let display = (0..<53).map { _ in descriptor() }
        let original = descriptor(role: .original)
        let localHit = descriptor(fileName: local.lastPathComponent)
        await coordinator.prefetchDisplayImages(display + [original, localHit])

        let batches = await api.downloadBatches
        #expect(batches.map(\.count).sorted() == [3, 50])
        #expect(Set(batches.flatMap { $0 }) == Set(display.map(\.assetId)))
        #expect(await transfer.downloads.count == display.count)
        #expect(coordinator.downloadStates[original.assetId] == nil)
    }

    @Test(arguments: [false, true])
    func revocationStopsUploadsAndPreservesQueue(duringComplete: Bool) async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let api = FakeMediaAPI(upload: { request, _ in
            if !duringComplete { throw BackendAPIError.sessionRevoked }
            return .required(assetID: UUID(), request: request)
        }, complete: { _, _, _ in throw BackendAPIError.sessionRevoked })
        let transfer = FakeObjectStorageTransferClient()
        var revoked = 0
        let reachability = MediaTestReachability()
        let coordinator = MediaUploadCoordinator(
            layout: fixture.layout, api: api, transfer: transfer,
            isNetworkAvailable: { reachability.online }, onSessionInvalidated: { revoked += 1 }
        )
        defer { coordinator.close() }
        try enqueue(file, for: UUID(), using: coordinator)
        try enqueue(file, for: UUID(), using: coordinator)
        reachability.online = true
        coordinator.handleNetworkRestored()
        try await waitUntil { revoked == 1 }
        coordinator.handleSceneBecameActive()
        coordinator.handleNetworkRestored()
        let retained = try fixture.queue.load()
        #expect(retained.count == 2)
        #expect(retained.filter { $0.state == .confirming }.count == (duringComplete ? 1 : 0))
        #expect(retained.filter { $0.state == .pending }.count == (duringComplete ? 1 : 2))
        #expect(await transfer.uploads.count == (duringComplete ? 1 : 0))
        #expect(await api.uploadRequests.count == 1)
    }

    @Test func revokedDownloadStopsSubsequentSigningAndPreservesPendingUploads() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let api = FakeMediaAPI(download: { _, _ in throw BackendAPIError.sessionRevoked })
        let transfer = FakeObjectStorageTransferClient()
        let uploader = MediaUploadCoordinator(
            layout: fixture.layout, api: api, transfer: transfer, isNetworkAvailable: { false }
        )
        defer { uploader.close() }
        try enqueue(file, for: UUID(), using: uploader)
        let queueBefore = try Data(contentsOf: fixture.layout.pendingMediaUploads)
        var revoked = 0
        let downloader = MediaDownloadCoordinator(
            layout: fixture.layout, api: api, transfer: transfer,
            onSessionInvalidated: { revoked += 1; uploader.close() }
        )
        defer { downloader.close() }
        await #expect(throws: (any Error).self) { try await downloader.ensureLocalFile(for: descriptor(), priority: .high) }
        await #expect(throws: (any Error).self) { try await downloader.ensureLocalFile(for: descriptor(), priority: .high) }
        #expect(revoked == 1)
        #expect(await api.downloadBatches.count == 1)
        #expect(await transfer.downloads.isEmpty)
        #expect(try Data(contentsOf: fixture.layout.pendingMediaUploads) == queueBefore)
    }

    @Test func transferClassifiesHTTPAndRedactsPresignedURLs() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let url = URL(string: "https://objects.example.test/photo?X-Amz-Signature=secret&X-Amz-Credential=private")!
        let existing = ObjectStorageTransferClient(upload: { _, _ in http(url, status: 412) },
                                                   download: { _ in throw TestFailure.unexpectedCall })
        await #expect(throws: ObjectStorageTransferError.preconditionAlreadyExists) {
            try await existing.uploadFile(fileURL: file, to: url, method: "PUT", headers: [:], timeout: 60)
        }

        let networkError = URLError(.timedOut, userInfo: [NSURLErrorFailingURLErrorKey: url])
        let failed = ObjectStorageTransferClient(upload: { _, _ in throw networkError },
                                                  download: { _ in throw networkError })
        do {
            try await failed.uploadFile(fileURL: file, to: url, method: "PUT", headers: [:], timeout: 60)
            Issue.record("对象传输吞掉了网络错误")
        } catch {
            #expect(error as? ObjectStorageTransferError == .networkFailure(.timedOut))
            #expect(!error.localizedDescription.contains("X-Amz-"))
            #expect(!error.localizedDescription.contains("objects.example.test"))
        }

        let insecure = URL(string: "http://objects.example.test/photo?X-Amz-Signature=secret")!
        #expect(throws: ObjectStorageTransferError.insecureURLInRelease) {
            try ObjectStorageTransferClient.validatePresignedURL(insecure, requiresHTTPS: true)
        }
        try ObjectStorageTransferClient.validatePresignedURL(url, requiresHTTPS: true)
    }

#if DEBUG
    @Test(arguments: [
        (404, "MEDIA_NOT_FOUND", BackendAPIError.mediaNotFound),
        (409, "MEDIA_DELETED", .mediaDeleted),
        (409, "MEDIA_OBJECT_MISSING", .mediaObjectMissing),
        (422, "MEDIA_VERIFICATION_FAILED", .mediaVerificationFailed),
        (409, "MEDIA_IN_USE", .mediaInUse(referenceCount: 2)),
        (400, "VALIDATION_ERROR", .validationError(message: nil)),
        (401, "SESSION_REVOKED", .sessionRevoked)
    ])
    func backendDecodesMediaErrors(status: Int, code: String, expected: BackendAPIError) async throws {
        let id = UUID()
        let store = InMemoryAuthSessionStore(session: .init(
            user: .init(userId: "test", account: "test", displayName: "测试"),
            sessionId: "session", accessToken: "access", refreshToken: "refresh"
        ))
        let client = BackendAPIClient(baseURL: URL(string: "https://api.example.test"), store: store) { request in
            let url = try #require(request.url)
            #expect(url.path == "/api/v1/media/\(id.uuidString.lowercased())")
            #expect(request.httpMethod == "DELETE")
            let body = Data(#"{"code":"\#(code)","details":{"referenceCount":2}}"#.utf8)
            return (body, http(url, status: status))
        }
        await #expect(throws: expected) { try await client.deleteMedia(assetId: id) }
    }
#endif

    @Test func reEnqueuingSameFailedFileRevivesUpload() async throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let entityId = UUID()
        let api = FakeMediaAPI()
        let transfer = FakeObjectStorageTransferClient(upload: { attempt in
            if attempt <= 3 { throw ObjectStorageTransferError.networkFailure(.timedOut) }
        })
        let coordinator = MediaUploadCoordinator(
            layout: fixture.layout, api: api, transfer: transfer, sleep: { _ in }
        )
        defer { coordinator.close() }
        try enqueue(file, for: entityId, using: coordinator)
        try await waitUntil {
            if case .failed(_, true) = coordinator.entityUploadState(for: entityId) { return true }
            return false
        }
        try enqueue(file, for: entityId, using: coordinator)
        try await waitUntil { coordinator.entityUploadState(for: entityId) == .completed }
        #expect(await transfer.uploads.count == 4)
    }

    @Test func freshShortLivedDownloadSignatureStillDownloads() async throws {
        let fixture = try MediaTestDirectory()
        let content = Data("short-ttl-bytes".utf8)
        let item = descriptor(expected: content)
        let sha = try #require(item.expectedSha256)
        let api = FakeMediaAPI(download: { ids, _ in
            MediaDownloadURLsResponseDTO(items: ids.map { id in
                .ok(
                    assetId: id,
                    url: URL(string: "https://storage.example.test/\(id.uuidString.lowercased()).png?X-Amz-Signature=short")!,
                    expiresAt: Date().addingTimeInterval(30),
                    mimeType: .png, byteSize: content.count, width: 10, height: 10, sha256: sha
                )
            })
        })
        let transfer = FakeObjectStorageTransferClient(download: { _, _ in content })
        let coordinator = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: transfer)
        defer { coordinator.close() }
        let file = try await coordinator.ensureLocalFile(for: item, priority: .high)
        #expect(try Data(contentsOf: file) == content)
    }

    private func enqueue(_ file: URL, for id: UUID, using coordinator: MediaUploadCoordinator) throws {
        try coordinator.enqueue(ownerEntityType: .meal, ownerEntityId: id, role: .display, localFileName: file.lastPathComponent)
    }

    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("媒体协调器未在测试期限内进入预期状态")
        throw TestFailure.timedOut
    }
}

@MainActor private final class MediaTestReachability { var online = false }

private enum TestFailure: Error { case unexpectedCall, timedOut }

private final class MediaTestDirectory {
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

private func writeImage(at file: URL, type: UTType, width: Int, height: Int, orientation: Int = 1) throws {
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

private func hasAlpha(_ url: URL) throws -> Bool {
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return [.first, .last, .premultipliedFirst, .premultipliedLast].contains(image.alphaInfo)
}

private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func http(_ url: URL, status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
}

private func makeAsset(_ id: UUID, request: MediaUploadRequestDTO, status: MediaAssetStatus) -> MediaAssetDTO {
    .init(id: id, sha256: request.sha256, mimeType: request.mimeType, byteSize: request.byteSize,
          width: request.width, height: request.height, purpose: request.purpose, status: status,
          verifiedAt: status == .ready ? .now : nil, createdAt: .now)
}

private extension MediaUploadResponseDTO {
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

private func descriptor(
    id: UUID = UUID(), role: MediaPurpose = .display, expected: Data? = nil, fileName: String? = nil
) -> MediaDownloadDescriptor {
    .init(assetId: id, role: role, expectedSha256: expected.map(digest), expectedByteSize: expected?.count,
          mimeType: .png, preferredFileName: fileName)
}

private func downloadFakes(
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

private actor FakeMediaAPI: MediaAPIProviding {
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

private actor FakeObjectStorageTransferClient: ObjectStorageTransferring {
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
private final class FakeBackgroundTaskController: BackgroundTaskControlling {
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

private actor MediaBackoffRecorder {
    private(set) var delays: [Duration] = []
    func append(_ value: Duration) { delays.append(value) }
}

private actor MediaTestGate {
    private(set) var released = false

    func wait() async throws {
        while !released { try await Task.sleep(for: .milliseconds(5)) }
    }

    func open() { released = true }
}
