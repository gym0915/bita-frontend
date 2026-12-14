/**
 * [INPUT]: 依赖账号媒体签名、共用缓存索引及对象存储传输。
 * [OUTPUT]: 提供展示图批量预取、缓存查询、按需下载和加载状态。
 * [POS]: 同资产共享任务。校验临时文件后提交到账号图片目录。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation

enum MediaDownloadPriority: Int, Comparable, Sendable {
    case low, normal, high

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct MediaDownloadDescriptor: Hashable, Sendable {
    let assetId: UUID
    let role: MediaPurpose
    let expectedSha256: String?
    let expectedByteSize: Int?
    let mimeType: MediaMimeType
    let preferredFileName: String?
}

enum MediaDownloadState: Equatable, Sendable {
    case idle, loading, loaded(URL), failed(message: String)
}

enum MediaDownloadError: LocalizedError, Equatable, Sendable {
    case unavailable, corruptedPayload, invalidFileName, diskFailure, requestFailed, closed

    var errorDescription: String? {
        switch self {
        case .unavailable: "图片当前不可用"
        case .corruptedPayload: "下载的图片校验失败"
        case .invalidFileName: "图片文件名无效"
        case .diskFailure: "无法保存下载的图片"
        case .requestFailed: "图片下载失败，请重试"
        case .closed: "账号图片下载已停止"
        }
    }
}

@MainActor
@Observable
final class MediaDownloadCoordinator {
    private(set) var downloadStates: [UUID: MediaDownloadState] = [:]

    private struct Signature: Sendable {
        let url: URL
        let expiresAt: Date
        let sha256: String
        let byteSize: Int
        let mimeType: MediaMimeType

        init?(_ item: MediaDownloadURLItemDTO) {
            guard case let .ok(_, url, expiresAt, mimeType, byteSize, _, _, sha256) = item else { return nil }
            self.url = url
            self.expiresAt = expiresAt
            self.sha256 = sha256
            self.byteSize = byteSize
            self.mimeType = mimeType
        }
    }

    private typealias DownloadStart = Result<Signature, MediaDownloadError>

    private struct Flight {
        let descriptor: MediaDownloadDescriptor
        var priority: MediaDownloadPriority
        let sequence: Int
        let start: AsyncStream<DownloadStart>.Continuation
        let task: Task<URL, Error>
        var issuedSignature: Signature?
    }

    private let layout: AccountStorageLayout
    private let index: AccountMediaCacheIndex
    private let api: any MediaAPIProviding
    private let transfer: any ObjectStorageTransferring
    private let onSessionInvalidated: @MainActor () async -> Void
    private let now: @Sendable () -> Date

    @ObservationIgnored private var inFlightTasks: [UUID: Flight] = [:]
    @ObservationIgnored private var active: Set<UUID> = []
    @ObservationIgnored private var urlCache: [UUID: Signature] = [:]
    @ObservationIgnored private var signingTask: Task<Void, Never>?
    private var sequence = 0
    private var closed = false

    private static let maximumConcurrentDownloads = 4
    private static let signatureBatchSize = 50
    private static let expiryMargin: TimeInterval = 60
    private static let requestTimeout: Duration = .seconds(20)
    private static let downloadTimeout: TimeInterval = 60

    init(
        layout: AccountStorageLayout,
        api: any MediaAPIProviding,
        transfer: any ObjectStorageTransferring,
        cacheIndex: AccountMediaCacheIndex? = nil,
        onSessionInvalidated: @escaping @MainActor () async -> Void = {},
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.layout = layout
        index = cacheIndex ?? AccountMediaCacheIndex(layout: layout)
        self.api = api
        self.transfer = transfer
        self.onSessionInvalidated = onSessionInvalidated
        self.now = now
    }

    func cachedFile(for descriptor: MediaDownloadDescriptor) throws -> URL? {
        try index.lookup(descriptor)
    }

    func downloadState(for assetId: UUID) -> MediaDownloadState {
        downloadStates[assetId] ?? .idle
    }

    func prefetchDisplayImages(_ descriptors: [MediaDownloadDescriptor]) async {
        guard !Task.isCancelled, !closed else { return }
        var tasks: [Task<URL, Error>] = []
        for descriptor in descriptors where descriptor.role == .display {
            do {
                if try localFile(for: descriptor) == nil {
                    tasks.append(queue(descriptor, priority: .normal))
                }
            } catch {
                downloadStates[descriptor.assetId] = .failed(message: MediaDownloadError.diskFailure.localizedDescription)
            }
        }
        schedule()
        for task in tasks {
            guard !Task.isCancelled else { return }
            _ = await task.result
        }
    }

    func ensureLocalFile(for descriptor: MediaDownloadDescriptor, priority: MediaDownloadPriority) async throws -> URL {
        guard !closed else { throw MediaDownloadError.closed }
        try Task.checkCancellation()
        if let url = try localFile(for: descriptor) { return url }
        let task = queue(descriptor, priority: priority)
        schedule()
        let url = try await task.value
        try Task.checkCancellation()
        guard !closed else { throw MediaDownloadError.closed }
        return url
    }

    func removeUnusedFiles(_ candidateFileNames: [String], referencedFileNames: Set<String>) throws {
        guard !closed else { throw MediaDownloadError.closed }
        try index.removeUnusedFiles(candidateFileNames, referencedFileNames: referencedFileNames)
        let references = Set(referencedFileNames.map { $0.lowercased() })
        let candidates = Set(candidateFileNames.map { $0.lowercased() }).subtracting(references)
        downloadStates = downloadStates.filter { _, state in
            if case let .loaded(url) = state { return !candidates.contains(url.lastPathComponent.lowercased()) }
            return true
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        signingTask?.cancel()
        signingTask = nil
        for flight in inFlightTasks.values {
            flight.task.cancel()
            flight.start.finish()
        }
        inFlightTasks.removeAll()
        active.removeAll()
        urlCache.removeAll()
        downloadStates.removeAll()
    }

    private func localFile(for descriptor: MediaDownloadDescriptor) throws -> URL? {
        do {
            guard let url = try index.lookup(descriptor) else { return nil }
            downloadStates[descriptor.assetId] = .loaded(url)
            return url
        } catch {
            let failure = MediaDownloadError.diskFailure
            downloadStates[descriptor.assetId] = .failed(message: failure.localizedDescription)
            throw failure
        }
    }

    private func queue(_ descriptor: MediaDownloadDescriptor, priority: MediaDownloadPriority) -> Task<URL, Error> {
        let id = descriptor.assetId
        if let flight = inFlightTasks[id] {
            if flight.priority < priority { inFlightTasks[id]?.priority = priority }
            return flight.task
        }
        let (stream, start) = AsyncStream<DownloadStart>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self] () throws -> URL in
            for await result in stream {
                guard let self else { throw MediaDownloadError.closed }
                return try await self.download(descriptor, source: result.get())
            }
            try Task.checkCancellation()
            throw MediaDownloadError.unavailable
        }
        inFlightTasks[id] = Flight(descriptor: descriptor, priority: priority, sequence: sequence,
                                  start: start, task: task)
        sequence += 1
        downloadStates[id] = .loading
        return task
    }

    private func queuedFlights() -> [Flight] {
        inFlightTasks.values.filter { !active.contains($0.descriptor.assetId) }.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.sequence < $1.sequence
        }
    }

    private func schedule() {
        guard !closed, active.count < Self.maximumConcurrentDownloads else { return }
        let time = now()
        let cutoff = time.addingTimeInterval(Self.expiryMargin)
        urlCache = urlCache.filter { $0.value.expiresAt > cutoff }

        for flight in queuedFlights() {
            let id = flight.descriptor.assetId
            guard let signature = flight.issuedSignature ?? urlCache[id] else {
                if signingTask == nil {
                    signingTask = Task { [weak self] in await self?.signNextBatch() ?? () }
                }
                return
            }
            active.insert(id)
            inFlightTasks[id]?.issuedSignature = nil
            flight.start.yield(.success(signature))
            flight.start.finish()
            if active.count == Self.maximumConcurrentDownloads { return }
        }
    }

    private func signNextBatch() async {
        defer {
            signingTask = nil
            schedule()
        }
        guard !closed, !Task.isCancelled else { return }
        let time = now()
        let cutoff = time.addingTimeInterval(Self.expiryMargin)
        let ids = queuedFlights().filter {
            $0.issuedSignature == nil
                && (urlCache[$0.descriptor.assetId]?.expiresAt ?? .distantPast) <= cutoff
        }.prefix(Self.signatureBatchSize).map { $0.descriptor.assetId }
        guard !ids.isEmpty else { return }

        do {
            let result = try await api.fetchDownloadURLs(assetIds: ids, deadline: .now + Self.requestTimeout)
            guard !closed, !Task.isCancelled else { return }
            let sources = Dictionary(result.items.map { ($0.assetId, $0) }, uniquingKeysWith: { first, _ in first })
            let cacheCutoff = now().addingTimeInterval(Self.expiryMargin)
            for id in ids {
                guard let item = sources[id], let signature = Signature(item) else {
                    failQueued(id, with: .unavailable)
                    continue
                }
                if signature.expiresAt > cacheCutoff {
                    urlCache[id] = signature
                }
                inFlightTasks[id]?.issuedSignature = signature
            }
        } catch let error as BackendAPIError where error.invalidatesSession {
            await invalidateSession()
        } catch {
            guard !closed, !Task.isCancelled else { return }
            for id in ids { failQueued(id, with: .requestFailed) }
        }
    }

    private func failQueued(_ id: UUID, with error: MediaDownloadError) {
        if let flight = inFlightTasks.removeValue(forKey: id) {
            flight.start.yield(.failure(error))
            flight.start.finish()
        }
        downloadStates[id] = .failed(message: error.localizedDescription)
    }

    private func download(_ descriptor: MediaDownloadDescriptor, source: Signature) async throws -> URL {
        let id = descriptor.assetId
        defer {
            inFlightTasks[id] = nil
            active.remove(id)
            schedule()
        }
        do {
            let file: URL
            do {
                file = try await transferAndStore(descriptor, source: source)
            } catch ObjectStorageTransferError.presignedExpired {
                urlCache[id] = nil
                let result = try await api.fetchDownloadURLs(assetIds: [id], deadline: .now + Self.requestTimeout)
                try Task.checkCancellation()
                guard !closed, let item = result.items.first(where: { $0.assetId == id }),
                      let renewed = Signature(item) else {
                    throw MediaDownloadError.unavailable
                }
                if renewed.expiresAt > now().addingTimeInterval(Self.expiryMargin) {
                    urlCache[id] = renewed
                }
                file = try await transferAndStore(descriptor, source: renewed)
            }
            try Task.checkCancellation()
            downloadStates[id] = .loaded(file)
            return file
        } catch let error as BackendAPIError where error.invalidatesSession {
            await invalidateSession()
            throw MediaDownloadError.closed
        } catch {
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            let failure = error as? MediaDownloadError ?? .requestFailed
            downloadStates[id] = .failed(message: failure.localizedDescription)
            throw failure
        }
    }

    private func transferAndStore(_ descriptor: MediaDownloadDescriptor, source: Signature) async throws -> URL {
        try Task.checkCancellation()
        let size = descriptor.expectedByteSize ?? source.byteSize
        let sha = descriptor.expectedSha256 ?? source.sha256
        guard size > 0, size == source.byteSize, sha == source.sha256 else {
            throw MediaDownloadError.corruptedPayload
        }
        let assetId = descriptor.assetId.uuidString.lowercased()
        let name = descriptor.preferredFileName ?? "\(assetId).\(source.mimeType.fileExtension)"
        guard let file = layout.mediaFileURL(named: name) else { throw MediaDownloadError.invalidFileName }
        let part = layout.mediaTempDirectory.appending(path: "\(assetId)-\(UUID().uuidString.lowercased()).part")
        let manager = FileManager.default
        defer { try? manager.removeItem(at: part) }
        do {
            try manager.createDirectory(at: layout.mediaTempDirectory, withIntermediateDirectories: true)
        } catch {
            throw MediaDownloadError.diskFailure
        }
        try await transfer.downloadFile(from: source.url, toTemporaryURL: part, timeout: Self.downloadTimeout)
        try Task.checkCancellation()
        guard (try? part.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size else {
            throw MediaDownloadError.corruptedPayload
        }
        let hashTask = Task.detached(priority: .utility) { try MediaUploadPreparer.sha256(of: part) }
        let actualSHA = await withTaskCancellationHandler {
            try? await hashTask.value
        } onCancel: {
            hashTask.cancel()
        }
        try Task.checkCancellation()
        guard actualSHA == sha else { throw MediaDownloadError.corruptedPayload }
        do {
            try manager.createDirectory(at: layout.mealImages, withIntermediateDirectories: true)
            if manager.fileExists(atPath: file.path) {
                _ = try manager.replaceItemAt(file, withItemAt: part)
            } else {
                try manager.moveItem(at: part, to: file)
            }
            QiShiImagePipeline.shared.invalidate(url: file)
            try index.record(assetId: descriptor.assetId, entry: CachedMediaEntry(
                fileName: name, sha256: sha, byteSize: size, mimeType: source.mimeType
            ))
        } catch {
            throw MediaDownloadError.diskFailure
        }
        return file
    }

    private func invalidateSession() async {
        guard !closed, !Task.isCancelled else { return }
        close()
        await onSessionInvalidated()
    }
}
