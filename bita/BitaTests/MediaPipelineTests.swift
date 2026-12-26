/**
 * [INPUT]: 依赖媒体管线、可控 API、对象传输、临时账号目录、os 与 QiShiLogger。
 * [OUTPUT]: 验证预处理、上传断点、下载校验、不可用资产记忆、会话失效、后台过期主线程桥接与单次续体并发守卫。
 * [POS]: 使用本地生成的图像和可控传输验证端侧管线与并发安全边界。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CryptoKit
import Foundation
import ImageIO
import os
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Bita

@MainActor
@Suite(.serialized)
struct MediaPipelineTests {
    @Test func diagnosticFieldsExcludeCredentialsAndMessages() {
        let takeover = BackendAPIError.takeoverRequired(takeoverToken: "secret", expiresIn: 60)
        #expect(!QiShiLogger.diagnosticFields(takeover).contains("secret"))
        let invalid = BackendAPIError.validationError(message: "https://example.org/?signature=secret")
        #expect(QiShiLogger.diagnosticFields(invalid) == "errorType=BackendAPIError errorCode=validationError")
        let denied = ObjectStorageTransferError.nonRetryableHTTPStatus(400)
        #expect(QiShiLogger.diagnosticFields(denied) == "errorType=ObjectStorageTransferError httpStatusCode=400")
    }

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
        #expect(abs(result.width - 853) <= 1)
        #expect(result.height == 1_280)
        #expect(result.byteSize <= 350_000)
        print("Story66 JPEG \(initial.count) -> \(result.byteSize)")
        let written = try Data(contentsOf: file)
        #expect(written != initial)
        #expect(result.byteSize == written.count)
        #expect(result.sha256 == digest(written))
        #expect(QiShiImagePipeline.shared.cachedImage(for: file) == nil)
        let refreshed = try #require(await QiShiImagePipeline.shared.load(url: file))
        #expect(refreshed.originalPixelSize == CGSize(width: result.width, height: result.height))
    }

    @Test(arguments: [MediaPurpose.foreground, .platingForeground, .crop, .visionSticker])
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
        #expect(max(result.width, result.height) <= 1_024)
        #expect(result.mimeType == .heic || result.mimeType == .png)
        #expect(result.byteSize <= 250_000)
        print("Story66 \(role.rawValue) \(result.mimeType.rawValue) \(initial.count) -> \(result.byteSize)")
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
            .normalizeForegroundForStorage(at: file)
        #expect(normalized.didMutateFile)
        #expect(normalized.byteSize <= 9_500_000)
        #expect(normalized.width == 1_280 && normalized.height == 1_000)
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

    @Test(arguments: [false, true])
    func unavailableDisplayDoesNotRetryAfterReopening(throughTransfer: Bool) async throws {
        let fixture = try MediaTestDirectory()
        let item = descriptor()
        let (signedAPI, missingTransfer) = downloadFakes(content: Data([0x01])) { _ in
            throw ObjectStorageTransferError.objectNotFound
        }
        let api = throughTransfer ? signedAPI : FakeMediaAPI()
        let coordinator = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: missingTransfer)

        await #expect(throws: MediaDownloadError.deleted) {
            try await coordinator.ensureLocalFile(for: item, priority: .high)
        }
        #expect(coordinator.downloadState(for: item.assetId) == .unavailable)
        coordinator.close()

        let reopened = MediaDownloadCoordinator(layout: fixture.layout, api: api, transfer: missingTransfer)
        defer { reopened.close() }
        #expect(reopened.downloadState(for: item.assetId) == .unavailable)
        await #expect(throws: MediaDownloadError.deleted) {
            try await reopened.ensureLocalFile(for: item, priority: .high)
        }
        #expect(await api.downloadBatches == [[item.assetId]])
        #expect(await missingTransfer.downloads.count == (throughTransfer ? 1 : 0))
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

    @Test func backgroundExpirationBridgeHopsSafelyFromBackgroundThreadToMainActor() async throws {
        var executedOnMain = false
        let bridge = SystemBackgroundTaskController.makeExpirationBridge {
            executedOnMain = Thread.isMainThread
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                bridge()
                done.resume()
            }
        }
        try await waitUntil { executedOnMain }
        #expect(executedOnMain)
    }

    @Test func oneShotContinuationIgnoresConcurrentDuplicateResumes() async {
        let wins = OSAllocatedUnfairLock(initialState: 0)
        var workerTask: Task<Void, Never>?
        let delivered: Int = await withCheckedContinuation { continuation in
            let gate = OneShotContinuation(continuation)
            workerTask = Task.detached {
                await withTaskGroup(of: Void.self) { group in
                    for value in 1...16 {
                        group.addTask {
                            if gate.resume(returning: value) {
                                wins.withLock { $0 += 1 }
                            }
                        }
                    }
                }
            }
        }
        await workerTask?.value
        #expect((1...16).contains(delivered))
        #expect(wins.withLock { $0 } == 1)
    }

    private func enqueue(_ file: URL, for id: UUID, using coordinator: MediaUploadCoordinator) throws {
        try coordinator.enqueue(ownerEntityType: .meal, ownerEntityId: id, role: .foreground, localFileName: file.lastPathComponent)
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
