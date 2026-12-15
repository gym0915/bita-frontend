/**
 * [INPUT]: 依赖相机服务、照片元数据、相册资产和本地主体提取器。
 * [OUTPUT]: 提供拍照审核状态、裁剪结果和原图拍摄时刻。
 * [POS]: 原图审核暂停主体提取。确认原图时丢弃提取数据。裁剪沿用原图拍摄时刻。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import Photos
import UIKit

@MainActor @Observable
final class PhotoCaptureViewModel {
    // 主体确认前保留背景消散过渡。
    private static let enablesBackgroundDissolve = true

    enum ReviewPhase { case live, capturing, extracting, dissolving, review, extractionFailed }
    enum Phase { case idle, loading, ready, denied, unavailable }
    enum ExtractionFailure: Equatable {
        case notPlatable
        case llmUnavailable
        case invalidLLMResponse
        case invalidCoordinates
        case noMask
        case timedOut
        case unavailable
    }
    let selectionLimit: Int
    let service: any PhotoCaptureService
    private(set) var phase = Phase.idle
    private(set) var isPreviewReady = false
    private(set) var photos: [UIImage] = []
    private(set) var isCapturing = false
    var captureFailed = false
    private var generation = 0
    private(set) var reviewPhase = ReviewPhase.live
    private(set) var result: PhotoCaptureResult?
    private(set) var extractionFailure: ExtractionFailure?
    private(set) var cameraPreviewImage: UIImage?
    private(set) var frozenPreviewImage: UIImage?
    private(set) var workingPreviewImage: UIImage?
    private(set) var previewFillsViewport = true
    private(set) var cropPreviewRect: CGRect?
    private(set) var foodPreviewImage: UIImage?
    private(set) var visionSubjectImage: Data?
    private(set) var coordinateDiagnostics: FoodSubjectCoordinateDiagnostics?
    private var preparedPhoto: PreparedPhoto?
    private var cropSource: PreparedPhoto?
    private var sourcePhotoTakenAt: Date?
    private(set) var cropRect: CGRect?
    var cropSourceImage: UIImage? { cropSource.flatMap { UIImage(data: $0.data) } }
    private var stagedOriginalURL: URL?
    private let extractor: any FoodSubjectExtracting
    private var processing: Task<Void, Never>?
    private var processingDeadline: Task<Void, Never>?
    private var delivered = false
    private var suspended = false
    private(set) var cameraZoom = PhotoCameraZoom()
    private var gestureZoom: CGFloat?
    private var requestedZoom: CGFloat?
    private var zoomTarget: CGFloat?
    private var zoomTask: Task<Void, Never>?

    init(
        selectionLimit: Int,
        service: any PhotoCaptureService,
        extractor: any FoodSubjectExtracting = VisionStickerExtractor()
    ) {
        self.selectionLimit = max(1, selectionLimit)
        self.service = service
        self.extractor = extractor
    }

    var canCapture: Bool { reviewPhase == .live && phase == .ready && (!service.usesLivePreview || isPreviewReady) && !isCapturing && photos.count < selectionLimit }

    var canSelectPhoto: Bool { reviewPhase == .live && !isCapturing && photos.count < selectionLimit }

    func focus(at point: CGPoint) async -> Bool {
        guard canCapture, point.x.isFinite, point.y.isFinite,
              (0...1).contains(point.x), (0...1).contains(point.y) else { return false }
        return await service.focus(at: point)
    }

    func previewStateChanged(_ isPreviewing: Bool) {
        guard phase == .loading || phase == .ready else { return }
        isPreviewReady = isPreviewing
    }

    func start() async {
        suspended = false
        if result != nil {
            if reviewPhase == .extracting { previewPresented() }
            return
        }
        guard phase != .loading, phase != .ready else { return }
        generation += 1
        let current = generation
        phase = .loading
        do {
            try await service.start()
            let zoom = await service.zoomConfiguration()
            guard current == generation else {
                if suspended { await service.stop() }
                return
            }
            guard !Task.isCancelled else {
                await stop()
                return
            }
            phase = .ready
            cameraZoom = zoom
            zoomTarget = nil
            if !service.usesLivePreview {
                let preview = await service.previewFrame()
                guard current == generation, !Task.isCancelled else { return }
                cameraPreviewImage = preview.flatMap(UIImage.init(data:))
            }
        } catch {
            guard current == generation else { return }
            guard !Task.isCancelled, !(error is CancellationError) else {
                await stop()
                return
            }
            phase = (error as? PhotoCaptureError) == .denied ? .denied : .unavailable
        }
    }

    func stop() async {
        endZoomGesture()
        requestedZoom = nil
        zoomTarget = nil
        zoomTask?.cancel()
        suspended = true
        generation += 1
        processingDeadline?.cancel()
        processing?.cancel()
        processing = nil
        if reviewPhase == .dissolving { reviewPhase = .review }
        if reviewPhase == .capturing {
            reviewPhase = .live
            frozenPreviewImage = nil
        }
        phase = .idle
        isPreviewReady = false
        await service.stop()
    }

    func updateZoom(magnification: CGFloat) {
        guard canCapture, magnification.isFinite, magnification > 0 else { return }
        if gestureZoom == nil { gestureZoom = zoomTarget ?? cameraZoom.factor }
        let factor = min(max((gestureZoom ?? cameraZoom.factor) * magnification,
                             cameraZoom.range.lowerBound), cameraZoom.range.upperBound)
        requestedZoom = factor
        zoomTarget = factor
        guard zoomTask == nil else { return }
        let current = generation
        // 合并高频手势更新；一次只发一个设备配置请求，避免旧倍率排队追赶手指。
        zoomTask = Task {
            defer { zoomTask = nil }
            while let factor = requestedZoom, current == generation, !Task.isCancelled {
                requestedZoom = nil
                do {
                    let applied = try await service.setZoom(factor)
                    guard current == generation, !Task.isCancelled else { return }
                    cameraZoom.factor = applied
                } catch {
                    guard current == generation, !Task.isCancelled else { return }
                    requestedZoom = nil
                    zoomTarget = nil
                    gestureZoom = nil
                    return
                }
            }
        }
    }

    func selectZoom(_ factor: CGFloat) {
        endZoomGesture()
        updateZoom(magnification: factor / (zoomTarget ?? cameraZoom.factor))
        endZoomGesture()
    }

    func endZoomGesture() { gestureZoom = nil }

    func capture() async {
        guard canCapture else { return }
        let shutterAt = Date()
        isCapturing = true
        reviewPhase = .capturing
        endZoomGesture()
        let current = generation
        defer { isCapturing = false }
        // 快门先等待最后一次变焦生效，预览与照片使用相同镜头倍率。
        await zoomTask?.value
        guard current == generation, !Task.isCancelled else { return }
        do {
            let preview = await service.previewFrame()
            guard current == generation, !Task.isCancelled else { return }
            frozenPreviewImage = preview.flatMap(UIImage.init(data:))
            let data = try await service.capture()
            guard current == generation, !Task.isCancelled else { return }
            QiShiLogger.info(.photoCapture, "拍照确认完成，原始图片字节数=\(data.count)")
            try await preparePhoto(data, generation: current, fillsViewport: true, shutterAt: shutterAt)
        } catch {
            QiShiLogger.error(.photoCapture, "拍照处理异常：\(QiShiLogger.describe(error))")
            if current == generation, !Task.isCancelled {
                frozenPreviewImage = nil
                captureFailed = true
                reviewPhase = .live
            }
        }
    }

    func selectPhoto(assetIdentifier: String? = nil, load: () async throws -> Data?) async {
        guard canSelectPhoto else { return }
        isCapturing = true
        reviewPhase = .capturing
        let current = generation
        defer { isCapturing = false }
        do {
            guard let data = try await load() else { throw PhotoCaptureError.failed }
            guard current == generation, !Task.isCancelled else { return }
            QiShiLogger.info(.photoCapture, "相册照片确认完成，原始图片字节数=\(data.count)")
            try await preparePhoto(data, generation: current, fillsViewport: false, assetIdentifier: assetIdentifier)
        } catch {
            QiShiLogger.error(.photoCapture, "相册照片处理异常：\(QiShiLogger.describe(error))")
            if current == generation, !Task.isCancelled {
                frozenPreviewImage = nil
                captureFailed = true
                reviewPhase = .live
            }
        }
    }

    private func preparePhoto(_ data: Data, generation current: Int, fillsViewport: Bool,
                              shutterAt: Date? = nil, assetIdentifier: String? = nil) async throws {
        if let stagedOriginalURL { try? FileManager.default.removeItem(at: stagedOriginalURL) }
        stagedOriginalURL = nil
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("YouPuPhotoSessions", isDirectory: true)
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("photo")
        let takenAt = try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: temporaryURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: temporaryURL, options: .atomic)
            return PhotoMetadataExtractor.extractTakenAt(from: data)
        }.value
        guard current == generation, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: temporaryURL)
            return
        }
        stagedOriginalURL = temporaryURL
        let prepared = try await extractor.prepare(data)
        guard current == generation, !Task.isCancelled else { return }
        guard let image = UIImage(data: prepared.data) else { throw PhotoCaptureError.failed }
        sourcePhotoTakenAt = takenAt ?? shutterAt ?? Self.assetCreationDate(for: assetIdentifier)
        photos.append(image)
        previewFillsViewport = fillsViewport
        workingPreviewImage = image
        frozenPreviewImage = nil
        result = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: prepared.data,
                                    photoTakenAt: sourcePhotoTakenAt)
        preparedPhoto = prepared
        cropSource = prepared
        cropRect = nil
        cropPreviewRect = nil
        extractionFailure = nil
        foodPreviewImage = nil
        visionSubjectImage = nil
        coordinateDiagnostics = nil
        delivered = false
        reviewPhase = .extracting
    }

    private static func assetCreationDate(for identifier: String?) -> Date? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard let identifier, status == .authorized || status == .limited else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject?.creationDate
    }

    func applyCrop(_ rect: CGRect, previewRect: CGRect? = nil) async throws {
        guard let source = cropSource, reviewPhase == .review || reviewPhase == .extractionFailed else { throw PhotoCaptureError.failed }
        let current = generation
        let data = try await Task.detached(priority: .userInitiated) {
            guard let image = UIImage(data: source.data)?.cgImage else { throw PhotoCaptureError.failed }
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            let pixels = CGRect(x: rect.minX * bounds.width, y: rect.minY * bounds.height,
                                width: rect.width * bounds.width, height: rect.height * bounds.height)
                .integral.intersection(bounds)
            guard pixels.width >= 1, pixels.height >= 1, let cropped = image.cropping(to: pixels),
                  let data = UIImage(cgImage: cropped).pngData() else { throw PhotoCaptureError.failed }
            return data
        }.value
        let prepared = try await extractor.prepare(data)
        guard current == generation, !Task.isCancelled, let image = UIImage(data: prepared.data) else {
            throw CancellationError()
        }
        await extractor.discard()
        guard current == generation, !Task.isCancelled else { throw CancellationError() }
        cropRect = rect
        cropPreviewRect = previewRect
        result = PhotoCaptureResult(id: UUID(), originalData: data, workingImage: prepared.data,
                                    photoTakenAt: sourcePhotoTakenAt)
        preparedPhoto = prepared
        workingPreviewImage = image
        visionSubjectImage = nil
        foodPreviewImage = nil
        coordinateDiagnostics = nil
        extractionFailure = nil
        reviewPhase = .extracting
    }

    var canReviewOriginal: Bool {
        result != nil && (reviewPhase == .extracting || reviewPhase == .dissolving
            || reviewPhase == .review || reviewPhase == .extractionFailed)
    }

    func setOriginalReview(_ isOriginal: Bool) {
        guard canReviewOriginal else { return }
        result?.useOriginalForRecognition = isOriginal
        if isOriginal && reviewPhase == .extracting {
            generation += 1
            processingDeadline?.cancel()
            processing?.cancel()
            processing = nil
        } else if !isOriginal {
            previewPresented()
        }
    }

    /// 原图图层挂载后才开始本地提取，避免快门处理阻塞预览。
    func previewPresented() {
        guard !suspended, reviewPhase == .extracting, processing == nil, let result, !result.usesOriginalDisplay else { return }
        let current = generation
        armProcessingDeadline(id: result.id)
        processing = Task {
            await service.stop()
            do {
                guard let prepared = preparedPhoto, prepared.data == result.workingImage else {
                    throw FoodSubjectExtractionError.invalidImage
                }
                let extraction = try await extractor.extractFood(from: prepared, id: result.id)
                guard current == generation, !Task.isCancelled else { return }
                self.result?.visionSticker = extraction.visionSticker
                self.result?.landingImage = extraction.landingImage
                visionSubjectImage = extraction.visionSubjectImage
                extractionFailure = nil
                guard let subject = extraction.subject else {
                    throw FoodSubjectExtractionError.outputEncodingFailed
                }
                self.result?.subject = subject
                self.result?.isPlatable = false
                reviewPhase = Self.enablesBackgroundDissolve ? .dissolving : .review
            } catch {
                guard current == generation, !Task.isCancelled else { return }
                coordinateDiagnostics = await extractor.currentCoordinateDiagnostics()
                extractionFailure = Self.failure(from: error)
                reviewPhase = .extractionFailed
            }
            processingDeadline?.cancel()
            processing = nil
        }
    }

    func dissolveCompleted(id: UUID) {
        guard !suspended, result?.id == id, reviewPhase == .dissolving else { return }
        reviewPhase = .review
    }

    func retry() {
        guard reviewPhase == .extractionFailed, extractionFailure != .notPlatable else { return }
        extractionFailure = nil
        coordinateDiagnostics = nil
        reviewPhase = .extracting
        previewPresented()
    }

    func selectInstance(at point: CGPoint) {
        // MobileSAM 结果不伪造 Vision instance metadata，因此本链路禁用点选切换。
    }

    func confirm(useOriginal: Bool = false) -> PhotoCaptureResult? {
        guard !delivered, var result else { return nil }
        if useOriginal {
            guard canReviewOriginal else { return nil }
            result.selectOriginal()
        } else {
            guard reviewPhase == .review, extractionFailure != .notPlatable else { return nil }
        }
        delivered = true
        processingDeadline?.cancel()
        processing?.cancel()
        cameraPreviewImage = nil
        frozenPreviewImage = nil
        workingPreviewImage = nil
        foodPreviewImage = nil
        visionSubjectImage = nil
        coordinateDiagnostics = nil
        preparedPhoto = nil
        cropSource = nil
        sourcePhotoTakenAt = nil
        cropRect = nil
        cropPreviewRect = nil
        photos = []
        Task { await extractor.discard() }
        return result
    }

    func retake() async {
        generation += 1
        processingDeadline?.cancel()
        processing?.cancel()
        processing = nil
        result = nil
        if let stagedOriginalURL { try? FileManager.default.removeItem(at: stagedOriginalURL) }
        stagedOriginalURL = nil
        preparedPhoto = nil
        cropSource = nil
        sourcePhotoTakenAt = nil
        cropRect = nil
        cropPreviewRect = nil
        extractionFailure = nil
        cameraPreviewImage = nil
        frozenPreviewImage = nil
        workingPreviewImage = nil
        foodPreviewImage = nil
        visionSubjectImage = nil
        coordinateDiagnostics = nil
        _ = photos.popLast()
        reviewPhase = .live
        phase = .idle
        await extractor.discard()
        await start()
    }

    func close() async {
        await stop()
        reviewPhase = .live
        if let stagedOriginalURL { try? FileManager.default.removeItem(at: stagedOriginalURL) }
        stagedOriginalURL = nil
        result = nil
        photos = []
        preparedPhoto = nil
        cropSource = nil
        sourcePhotoTakenAt = nil
        cropRect = nil
        cropPreviewRect = nil
        extractionFailure = nil
        cameraPreviewImage = nil
        frozenPreviewImage = nil
        workingPreviewImage = nil
        foodPreviewImage = nil
        visionSubjectImage = nil
        coordinateDiagnostics = nil
        await extractor.discard()
    }

    /// 本地提取超时后拒绝迟到结果。
    private func armProcessingDeadline(id: UUID) {
        processingDeadline?.cancel()
        processingDeadline = Task {
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard result?.id == id, reviewPhase == .extracting else { return }
            generation += 1
            processing?.cancel()
            processing = nil
            coordinateDiagnostics = await extractor.currentCoordinateDiagnostics()
            QiShiLogger.error(.subjectImage, "菜品主体提取超时，照片ID=\(id.uuidString)")
            extractionFailure = .timedOut
            reviewPhase = .extractionFailed
        }
    }

    func removeLastPhoto() async {
        generation += 1
        processingDeadline?.cancel()
        processing?.cancel()
        processing = nil
        result = nil
        if let stagedOriginalURL { try? FileManager.default.removeItem(at: stagedOriginalURL) }
        stagedOriginalURL = nil
        preparedPhoto = nil
        cropSource = nil
        sourcePhotoTakenAt = nil
        cropRect = nil
        cropPreviewRect = nil
        extractionFailure = nil
        frozenPreviewImage = nil
        workingPreviewImage = nil
        foodPreviewImage = nil
        visionSubjectImage = nil
        coordinateDiagnostics = nil
        _ = photos.popLast()
        reviewPhase = .live
        await extractor.discard()
    }

    private static func failure(from error: Error) -> ExtractionFailure {
        guard let error = error as? FoodSubjectExtractionError else { return .unavailable }
        switch error {
        case .notPlatable: return .notPlatable
        case .llmUnavailable: return .llmUnavailable
        case .invalidLLMResponse: return .invalidLLMResponse
        case .invalidCoordinates: return .invalidCoordinates
        case .noMask: return .noMask
        case .timeout: return .timedOut
        case .invalidImage, .noVisionForeground, .mobileSAMUnavailable,
             .outputEncodingFailed, .cancelled:
            return .unavailable
        }
    }
}
