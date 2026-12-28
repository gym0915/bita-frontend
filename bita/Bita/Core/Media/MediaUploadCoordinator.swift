/**
 * [INPUT]: 依赖账号媒体队列、缓存索引和对象存储传输及 AppLogger。
 * [OUTPUT]: 提供三步上传、上传权限、断点恢复、实体状态和同步回调。
 * [POS]: 串行提交队列变更。按文件与哈希约束上传，清除过期角色与重传资产索引。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import UIKit

@MainActor
protocol BackgroundTaskControlling {
    func begin(expirationHandler: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    func end(_ id: UIBackgroundTaskIdentifier)
}

@MainActor
struct SystemBackgroundTaskController: BackgroundTaskControlling {
    /// 将系统可能在非主线程触发的过期回调安全切回主隔离区，避免运行时主线程断言崩溃。
    nonisolated static func makeExpirationBridge(
        _ expirationHandler: @escaping @MainActor @Sendable () -> Void
    ) -> @Sendable () -> Void {
        {
            Task { @MainActor in
                expirationHandler()
            }
        }
    }

    func begin(expirationHandler: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(
            withName: "MediaUpload",
            expirationHandler: Self.makeExpirationBridge(expirationHandler)
        )
    }

    func end(_ id: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(id)
    }
}

enum EntityMediaUploadState: Equatable, Sendable {
    case idle
    case uploading(completed: Int, total: Int)
    case failed(message: String, retryable: Bool)
    case completed
}

@MainActor
@Observable
final class MediaUploadCoordinator {
    private(set) var items: [PendingMediaUploadItem] = []
    private(set) var queueUnavailable = false
    var canUploadItem: ((PendingMediaUploadItem) -> Bool)?
    var failsImmediately: ((PendingMediaUploadItem) -> Bool)?
    var onEntityReadyForSync: ((UUID) -> Void)?
    var onRecipeReadyForSync: ((UUID) -> Void)?
    var onLocalFileNormalized: ((UUID, MediaPurpose, NormalizedMediaFile) -> Void)?

    private let store: AccountPendingMediaUploadStore
    private let cacheIndex: AccountMediaCacheIndex
    private let api: any MediaAPIProviding
    private let transfer: any ObjectStorageTransferring
    private let backgroundTasks: any BackgroundTaskControlling
    private let isNetworkAvailable: @MainActor () -> Bool
    private let onSessionInvalidated: @MainActor () async -> Void
    private let sleep: @Sendable (Duration) async throws -> Void

    private struct RunningUpload {
        let fileName: String
        let task: Task<Void, Never>
    }

    @ObservationIgnored private var running: [UUID: RunningUpload] = [:]
    @ObservationIgnored private var retryTimers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var hashOwners: [String: UUID] = [:]
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var paused = false
    private var closed = false

    private static let retryDelays: [Duration] = [.seconds(2), .seconds(6)]
    private static let requestTimeout: Duration = .seconds(20)
    private static let transferTimeout: TimeInterval = 60

    init(
        layout: AccountStorageLayout,
        api: any MediaAPIProviding,
        transfer: any ObjectStorageTransferring,
        cacheIndex: AccountMediaCacheIndex? = nil,
        backgroundTasks: any BackgroundTaskControlling = SystemBackgroundTaskController(),
        isNetworkAvailable: @escaping @MainActor () -> Bool = { true },
        onSessionInvalidated: @escaping @MainActor () async -> Void = {},
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        store = AccountPendingMediaUploadStore(layout: layout)
        self.cacheIndex = cacheIndex ?? AccountMediaCacheIndex(layout: layout)
        self.api = api
        self.transfer = transfer
        self.backgroundTasks = backgroundTasks
        self.isNetworkAvailable = isNetworkAvailable
        self.onSessionInvalidated = onSessionInvalidated
        self.sleep = sleep

        do {
            items = try store.load()
            try recoverInterruptedPUTs()
        } catch {
            queueUnavailable = true
        }
    }

    var networkAvailable: Bool { isNetworkAvailable() }

    var hasPendingOrFailedUploads: Bool {
        items.contains { $0.state != .ready }
    }

    func entityUploadState(for ownerEntityId: UUID) -> EntityMediaUploadState {
        let entityItems = items.filter { $0.ownerEntityId == ownerEntityId }
        guard !entityItems.isEmpty else { return .idle }
        let completed = entityItems.count { $0.state == .ready }
        if completed == entityItems.count { return .completed }
        if queueUnavailable { return .failed(message: "无法保存图片上传队列", retryable: true) }
        if let failure = entityItems.first(where: {
            if case .failed = $0.state { return true }
            return false
        }), case let .failed(retryable, _, message) = failure.state {
            return .failed(message: message, retryable: retryable)
        }
        return .uploading(completed: completed, total: entityItems.count)
    }

    func enqueue(ownerEntityType: MediaOwnerEntityType, ownerEntityId: UUID, role: MediaPurpose,
                 localFileName: String) throws {
        guard !closed, !queueUnavailable else { throw CocoaError(.fileWriteUnknown) }
        guard let url = store.layout.mediaFileURL(named: localFileName) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let previous = items.first { $0.ownerEntityId == ownerEntityId && $0.ownerEntityType == ownerEntityType && $0.role == role }
        if let previous, previous.localFileName == localFileName,
           let size = previous.byteSize, (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size,
           let hash = previous.sha256, (try? MediaUploadPreparer.sha256(of: url)) == hash {
            if case let .failed(retryable, _, _) = previous.state {
                let revivedState: MediaUploadItemState = retryable && previous.assetId != nil ? .confirming : .pending
                _ = update(previous.id) {
                    $0.state = revivedState
                    if revivedState == .pending { $0.assetId = nil }
                    $0.attemptCount = 0
                }
            }
            schedule()
            return
        }
        var next = items
        let item = PendingMediaUploadItem(ownerEntityType: ownerEntityType, ownerEntityId: ownerEntityId,
                                          role: role, localFileName: localFileName,
                                          createdAt: previous?.createdAt ?? .now)
        AccountPendingMediaUploadStore.merge(item, into: &next)
        try save(next)
        if let previous { cancel(previous.id) }
        schedule()
    }

    func discardObsolete(for ownerEntityId: UUID, ownerEntityType: MediaOwnerEntityType = .meal,
                         filesByRole: [MediaPurpose: String]) {
        let removed = items.filter {
            $0.ownerEntityType == ownerEntityType && $0.ownerEntityId == ownerEntityId && filesByRole[$0.role] != $0.localFileName
        }
        guard !removed.isEmpty else { return }
        let ids = Set(removed.map(\.id))
        guard persist({ $0.removeAll { ids.contains($0.id) } }) else { return }
        for item in removed { cancel(item.id) }
        schedule()
    }

    func cancelAndPurge(for ownerEntityId: UUID, ownerEntityType: MediaOwnerEntityType? = nil) {
        guard !closed, !queueUnavailable else { return }
        let removed = items.filter { $0.ownerEntityId == ownerEntityId &&
            (ownerEntityType == nil || $0.ownerEntityType == ownerEntityType) }
        let ids = Set(removed.map(\.id))
        guard persist({ $0.removeAll { ids.contains($0.id) } }) else { return }
        for item in removed { cancel(item.id) }
        schedule()
    }

    func resetRejectedMealUploads(ownerEntityId: UUID, assets: Set<UUID>) throws {
        try cacheIndex.forgetAssets(assets)
        cancelAndPurge(for: ownerEntityId, ownerEntityType: .meal)
    }

    func markEntitySynced(ownerEntityId: UUID, ownerEntityType: MediaOwnerEntityType = .meal) {
        guard !closed, !queueUnavailable else { return }
        _ = persist { $0.removeAll { $0.ownerEntityId == ownerEntityId && $0.ownerEntityType == ownerEntityType && $0.state == .ready } }
    }

    func retryFailed(for ownerEntityId: UUID? = nil) {
        resumeFailed(for: ownerEntityId, includePermanent: true)
    }

    func handleNetworkRestored() {
        resumeFailed(for: nil, includePermanent: false)
    }

    func handleSceneBecameActive() {
        paused = false
        endBackgroundTask()
        handleNetworkRestored()
    }

    func handleSceneDidEnterBackground() {
        guard !closed, !paused, backgroundTask == .invalid,
              !running.isEmpty || !retryTimers.isEmpty || items.contains(where: Self.isQueued) else { return }
        backgroundTask = backgroundTasks.begin { [weak self] in self?.expireBackgroundTask() }
        if backgroundTask == .invalid {
            expireBackgroundTask()
        } else {
            schedule()
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        cancelAllWork()
        endBackgroundTask()
        items.removeAll()
        onEntityReadyForSync = nil
        onRecipeReadyForSync = nil
        onLocalFileNormalized = nil
    }

    private func expireBackgroundTask() {
        paused = true
        cancelAllWork()
        do {
            try recoverInterruptedPUTs()
        } catch {
            queueUnavailable = true
        }
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        let id = backgroundTask
        backgroundTask = .invalid
        backgroundTasks.end(id)
    }

    private func recoverInterruptedPUTs() throws {
        let recovered = items.map { item in
            var item = item
            if item.state == .uploading || (item.state == .confirming && item.assetId == nil) {
                item.state = .pending
                item.assetId = nil
                item.updatedAt = .now
            }
            return item
        }
        try save(recovered)
    }

    private func resumeFailed(for ownerEntityId: UUID?, includePermanent: Bool) {
        guard !closed, !queueUnavailable else { return }
        _ = persist { items in
            for index in items.indices {
                let item = items[index]
                guard canUploadItem?(item) != false,
                      ownerEntityId == nil || item.ownerEntityId == ownerEntityId,
                      case let .failed(retryable, _, _) = item.state, retryable || includePermanent else { continue }
                items[index].state = retryable && item.assetId != nil ? .confirming : .pending
                if items[index].state == .pending { items[index].assetId = nil }
                items[index].attemptCount = 0
                items[index].updatedAt = .now
            }
        }
        schedule()
    }

    private func schedule() {
        guard !closed, !paused, !queueUnavailable, isNetworkAvailable() else {
            finishBackgroundTaskIfIdle()
            return
        }
        let candidates = items.filter { Self.isQueued($0) && canUploadItem?($0) != false }.sorted {
            if $0.state != $1.state { return $0.state == .confirming }
            return $0.createdAt < $1.createdAt
        }
        for item in candidates {
            guard running.count < 3 else { break }
            let fileName = item.localFileName.lowercased()
            guard running[item.id] == nil, retryTimers[item.id] == nil,
                  !running.values.contains(where: { $0.fileName == fileName }),
                  item.sha256.flatMap({ hashOwners[$0] }).map({ $0 == item.id }) ?? true else { continue }
            let task = Task { [weak self] in await self?.run(item.id) ?? () }
            running[item.id] = RunningUpload(fileName: fileName, task: task)
        }
        finishBackgroundTaskIfIdle()
    }

    private func finishBackgroundTaskIfIdle() {
        if running.isEmpty && retryTimers.isEmpty { endBackgroundTask() }
    }

    private nonisolated static func isQueued(_ item: PendingMediaUploadItem) -> Bool {
        item.state == .pending || item.state == .confirming
    }

    private func run(_ id: UUID) async {
        defer {
            running[id] = nil
            if retryTimers[id] == nil { releaseHash(for: id) }
            schedule()
        }
        guard let item = items.first(where: { $0.id == id }), canContinue(id) else { return }
        do {
            trace("upload.begin", id: id)
            if item.state == .confirming, let assetId = item.assetId {
                if let sha = item.sha256, !claimHash(sha, for: id) { return }
                try await confirm(id, assetId: assetId)
                return
            }
            guard let fileURL = store.layout.mediaFileURL(named: item.localFileName) else {
                throw MediaPreparationError.fileNotFound
            }
            let preparer = MediaUploadPreparer(temporaryDirectory: store.layout.mediaTempDirectory)
            let prepared = try await prepare(preparer, fileURL: fileURL, role: item.role)
            guard canContinue(id), update(id, {
                $0.sha256 = prepared.request.sha256
                $0.mimeType = prepared.request.mimeType
                $0.byteSize = prepared.request.byteSize
                $0.width = prepared.request.width
                $0.height = prepared.request.height
            }) else { return }
            if prepared.didMutateLocalFile, item.ownerEntityType == .meal {
                onLocalFileNormalized?(item.ownerEntityId, item.role, prepared.normalizedFile)
            }
            guard canContinue(id), claimHash(prepared.request.sha256, for: id) else { return }

            if item.ownerEntityType == .recipe,
               let cachedAsset = cacheIndex.uploadedAsset(for: prepared.normalizedFile) {
                try cacheIndex.record(assetId: cachedAsset, entry: .init(fileName: item.localFileName,
                    sha256: prepared.sha256, byteSize: prepared.byteSize, mimeType: prepared.mimeType))
                completeLocally(id, assetId: cachedAsset)
                return
            }
            trace("requestUpload.begin", id: id)
            let response = try await api.requestUpload(prepared.request, deadline: .now + Self.requestTimeout)
            guard canContinue(id) else { return }
            trace("requestUpload.received", id: id)
            switch response.status {
            case .reused:
                try ready(id, asset: response.asset)
            case .uploadRequired:
                guard let upload = response.upload else { throw BackendAPIError.invalidResponse }
                let assetId = response.asset.id
                guard update(id, { $0.assetId = assetId; $0.state = .uploading }) else { return }
                do {
                    trace("oss.begin", id: id)
                    try await transfer.uploadFile(fileURL: fileURL, to: upload.url, method: upload.method,
                                                  headers: upload.headers, timeout: Self.transferTimeout)
                } catch ObjectStorageTransferError.preconditionAlreadyExists {
                    trace("oss.alreadyExists httpStatusCode=412", id: id)
                }
                trace("oss.finished", id: id)
                guard canContinue(id), update(id, { $0.state = .confirming }) else { return }
                try await confirm(id, assetId: assetId)
            }
        } catch let error as BackendAPIError where error.invalidatesSession {
            guard canContinue(id) else { return }
            trace("upload.sessionInvalidated", id: id, error: error)
            close()
            await onSessionInvalidated()
        } catch {
            guard canContinue(id) else { return }
            recordFailure(error, for: id)
        }
    }

    private func prepare(_ preparer: MediaUploadPreparer, fileURL: URL,
                         role: MediaPurpose) async throws -> PreparedMediaUpload {
        try Task.checkCancellation()
        let task = Task.detached(priority: .utility) { try preparer.prepare(fileURL: fileURL, role: role) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func confirm(_ id: UUID, assetId: UUID) async throws {
        trace("completeUpload.begin", id: id)
        let response = try await api.completeUpload(assetId: assetId, deadline: .now + Self.requestTimeout)
        guard canContinue(id) else { return }
        try ready(id, asset: response.asset)
    }

    private func ready(_ id: UUID, asset: MediaAssetDTO) throws {
        guard asset.status == .ready else { throw BackendAPIError.invalidResponse }
        if let item = items.first(where: { $0.id == id }), item.ownerEntityType != .recipeAnalysis {
            try cacheIndex.record(assetId: asset.id, entry: .init(fileName: item.localFileName,
                sha256: asset.sha256, byteSize: asset.byteSize, mimeType: asset.mimeType))
        }
        completeLocally(id, assetId: asset.id)
    }

    private func completeLocally(_ id: UUID, assetId: UUID) {
        guard update(id, { $0.assetId = assetId; $0.state = .ready }),
              let item = items.first(where: { $0.id == id }) else { return }
        trace("upload.ready", id: id)
        let ready = items.allSatisfy {
            $0.ownerEntityType != item.ownerEntityType || $0.ownerEntityId != item.ownerEntityId || $0.state == .ready
        }
        guard ready else { return }
        switch item.ownerEntityType {
        case .recipe: onRecipeReadyForSync?(item.ownerEntityId)
        case .meal: onEntityReadyForSync?(item.ownerEntityId)
        case .recipeAnalysis: break
        }
    }

    private func trace(_ event: String, id: UUID, error: Error? = nil) {
        guard AppLogger.isEnabled, let item = items.first(where: { $0.id == id }) else { return }
        let state = switch item.state {
        case .pending: "pending"
        case .uploading: "uploading"
        case .confirming: "confirming"
        case .ready: "ready"
        case .failed: "failed"
        }
        let ownerKey = item.ownerEntityType == .meal ? "mealId" : "recipeId"
        let fields = "step=\(event) \(ownerKey)=\(item.ownerEntityId) assetId=\(item.assetId?.uuidString ?? "-") " +
            "itemId=\(id) ownerEntityType=\(item.ownerEntityType.rawValue) " +
            "role=\(item.role.rawValue) state=\(state) attemptCount=\(item.attemptCount)"
        if let error {
            AppLogger.error(.mediaUpload, "\(fields) \(AppLogger.diagnosticFields(error))")
        } else {
            AppLogger.info(.mediaUpload, fields)
        }
    }

    private func recordFailure(_ error: Error, for id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let failure = Failure(error)
        trace("upload.failed retryable=\(failure.retryable)", id: id, error: error)
        let keepsConfirmation = item.state == .confirming && failure.retryable && !failure.restartsUpload
        if failsImmediately?(item) != true, failure.retryable, item.attemptCount < Self.retryDelays.count {
            guard update(id, {
                if !keepsConfirmation { $0.assetId = nil }
                $0.state = keepsConfirmation ? .confirming : .pending
                $0.attemptCount += 1
            }) else { return }
            let delay = Self.retryDelays[item.attemptCount]
            retryTimers[id] = Task { [weak self, sleep] in
                do {
                    try await sleep(delay)
                    try Task.checkCancellation()
                } catch { return }
                self?.retryTimers[id] = nil
                self?.schedule()
            }
        } else {
            _ = update(id) {
                if !keepsConfirmation { $0.assetId = nil }
                $0.state = .failed(retryable: failure.retryable, code: failure.code, message: failure.message)
            }
        }
    }

    private func claimHash(_ hash: String, for id: UUID) -> Bool {
        if let owner = hashOwners[hash], owner != id { return false }
        hashOwners[hash] = id
        return true
    }

    private func releaseHash(for id: UUID) {
        hashOwners = hashOwners.filter { $0.value != id }
    }

    private func canContinue(_ id: UUID) -> Bool {
        !closed && !paused && !queueUnavailable && !Task.isCancelled &&
        items.contains { $0.id == id && canUploadItem?($0) != false }
    }

    private func cancel(_ id: UUID) {
        running[id]?.task.cancel()
        retryTimers.removeValue(forKey: id)?.cancel()
        if running[id] == nil { releaseHash(for: id) }
    }

    private func cancelAllWork() {
        for upload in running.values { upload.task.cancel() }
        for timer in retryTimers.values { timer.cancel() }
        retryTimers.removeAll()
        hashOwners = hashOwners.filter { running[$0.value] != nil }
    }

    private func update(_ id: UUID, _ mutate: (inout PendingMediaUploadItem) -> Void) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        return persist {
            mutate(&$0[index])
            $0[index].updatedAt = .now
        }
    }

    private func persist(_ mutate: (inout [PendingMediaUploadItem]) -> Void) -> Bool {
        var next = items
        mutate(&next)
        do {
            try save(next)
            return true
        } catch {
            queueUnavailable = true
            return false
        }
    }

    private func save(_ next: [PendingMediaUploadItem]) throws {
        guard next != items else { return }
        try store.save(next)
        items = next
    }

    private struct Failure {
        let code: String
        let message: String
        var retryable = false
        var restartsUpload = false

        init(_ error: Error) {
            if let preparation = error as? MediaPreparationError {
                code = preparation.code
                message = preparation.localizedDescription
                return
            }

            let backend = error as? BackendAPIError
            let object = error as? ObjectStorageTransferError
            switch backend {
            case .mediaObjectMissing, .mediaNotFound, .mediaDeleted:
                restartsUpload = true
                retryable = true
                code = switch backend {
                case .mediaDeleted: "MEDIA_DELETED"
                case .mediaNotFound: "MEDIA_NOT_FOUND"
                default: "MEDIA_OBJECT_MISSING"
                }
                message = "图片尚未确认，请重试上传"
            case .mediaVerificationFailed:
                code = "MEDIA_VERIFICATION_FAILED"
                message = "图片核验失败"
            case .networkUnavailable, .timeout, .serverError, .unexpectedStatus(408), .unexpectedStatus(429):
                retryable = true
                code = "MEDIA_NETWORK_ERROR"
                message = "图片上传连接中断，请重试"
            default:
                switch object {
                case .presignedExpired:
                    retryable = true
                    restartsUpload = true
                    code = "MEDIA_UPLOAD_URL_EXPIRED"
                    message = "图片上传地址已过期，请重试"
                case .networkFailure, .retryableHTTPStatus, .cancelled:
                    retryable = true
                    code = "MEDIA_NETWORK_ERROR"
                    message = "图片上传连接中断，请重试"
                default:
                    code = "MEDIA_UPLOAD_FAILED"
                    message = "图片上传失败"
                }
            }
        }
    }
}
