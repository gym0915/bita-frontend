/**
 * [INPUT]: 依赖 AVFoundation、Photos、UIKit、CoreImage 和 os。
 * [OUTPUT]: 提供相机预览、拍照、对焦、变焦、一次性续体守卫和 Debug 测试照片。
 * [POS]: 拍照审核使用相机服务。相册缩略图受单次恢复守卫保护并在后台编码。Debug 测试在缺少样本时生成照片。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
@preconcurrency import AVFoundation
@preconcurrency import Photos
import UIKit
import CoreImage
import os

/// 一次性异步续体守卫：防止系统回调多次或并发触发时二次 resume 导致崩溃。
final class OneShotContinuation<Value: Sendable>: Sendable {
    private let state: OSAllocatedUnfairLock<CheckedContinuation<Value, Never>?>

    init(_ continuation: CheckedContinuation<Value, Never>) {
        state = OSAllocatedUnfairLock(initialState: continuation)
    }

    @discardableResult
    func resume(returning value: Value) -> Bool {
        let continuation = state.withLock { stored -> CheckedContinuation<Value, Never>? in
            let current = stored
            stored = nil
            return current
        }
        guard let continuation else { return false }
        continuation.resume(returning: value)
        return true
    }
}

enum PhotoCaptureError: Error {
    case denied, unavailable, failed
}

struct PhotoCameraZoom: Sendable {
    var factor: CGFloat = 1
    var range: ClosedRange<CGFloat> = 1...1
    var presets: [CGFloat] = [1]
}

protocol PhotoCaptureService: Sendable {
    @MainActor var usesLivePreview: Bool { get }
    @MainActor func connectPreview(_ layer: AVCaptureVideoPreviewLayer) async
    @MainActor func disconnectPreview(_ layer: AVCaptureVideoPreviewLayer) async
    @MainActor func start() async throws
    @MainActor func stop() async
    @MainActor func previewFrame() async -> Data?
    @MainActor func capture() async throws -> Data
    @MainActor func recentPhotos() async -> [Data]
    @MainActor func zoomConfiguration() async -> PhotoCameraZoom
    @MainActor func setZoom(_ factor: CGFloat) async throws -> CGFloat
    @MainActor func focus(at point: CGPoint) async -> Bool
}

extension PhotoCaptureService {
    @MainActor var usesLivePreview: Bool { false }
    @MainActor func connectPreview(_ layer: AVCaptureVideoPreviewLayer) async {}
    @MainActor func disconnectPreview(_ layer: AVCaptureVideoPreviewLayer) async {}

    @MainActor func focus(at point: CGPoint) async -> Bool { false }

    /// 无视频帧的替身或设备继续使用拍摄照片，不阻塞拍摄。
    @MainActor func previewFrame() async -> Data? { nil }
}

/// Session 与拍摄回调由相机队列管理；预览缓冲与编码使用独立队列，避免阻塞镜头控制。
final class LivePhotoCaptureService: NSObject, PhotoCaptureService, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private lazy var captureSession = AVCaptureSession()
    private lazy var output = AVCapturePhotoOutput()
    private lazy var videoOutput = AVCaptureVideoDataOutput()
    private lazy var imageContext = CIContext()
    private var latestPreviewBuffer: CVPixelBuffer?
    private let queue = DispatchQueue(label: "youpu.photo-capture", qos: .userInitiated)
    private let previewQueue = DispatchQueue(label: "youpu.photo-capture.preview", qos: .userInitiated)
    private var pending: CheckedContinuation<Data, Error>?
    private var configured = false
    private var pendingID: Int64?
    private var camera: AVCaptureDevice?

    private var previewLayer: AVCaptureVideoPreviewLayer?

    // 只跨队列传递引用；session 和 connection 均只在相机队列修改。
    private struct PreviewLayerReference: @unchecked Sendable {
        let layer: AVCaptureVideoPreviewLayer
    }

    @MainActor var usesLivePreview: Bool { true }

    // 连接和会话配置使用同一队列，主线程不等待相机锁。
    @MainActor
    func connectPreview(_ layer: AVCaptureVideoPreviewLayer) async {
        guard !Task.isCancelled else { return }
        let reference = PreviewLayerReference(layer: layer)
        await withCheckedContinuation { continuation in
            queue.async {
                let layer = reference.layer
                self.previewLayer?.session = nil
                self.previewLayer = layer
                layer.session = self.captureSession
                self.configurePreviewRotation()
                continuation.resume()
            }
        }
    }

    @MainActor
    func disconnectPreview(_ layer: AVCaptureVideoPreviewLayer) async {
        let reference = PreviewLayerReference(layer: layer)
        await withCheckedContinuation { continuation in
            queue.async {
                let layer = reference.layer
                if self.previewLayer === layer {
                    layer.session = nil
                    self.previewLayer = nil
                }
                continuation.resume()
            }
        }
    }

    private func configurePreviewRotation() {
        if let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
    }

    @MainActor
    func start() async throws {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var allowed = status == .authorized
        if status == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .video) }
        guard allowed else { throw PhotoCaptureError.denied }
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    if !self.configured {
                        guard let camera = [AVCaptureDevice.DeviceType.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera].lazy.compactMap({ AVCaptureDevice.default($0, for: .video, position: .back) }).first else {
                            throw PhotoCaptureError.unavailable
                        }
                        let input = try AVCaptureDeviceInput(device: camera)
                        self.captureSession.beginConfiguration()
                        defer {
                            if !self.configured {
                                self.captureSession.inputs.forEach { self.captureSession.removeInput($0) }
                                self.captureSession.outputs.forEach { self.captureSession.removeOutput($0) }
                            }
                            self.captureSession.commitConfiguration()
                        }
                        self.captureSession.sessionPreset = .photo
                        guard self.captureSession.canAddInput(input), self.captureSession.canAddOutput(self.output) else {
                            throw PhotoCaptureError.unavailable
                        }
                        self.captureSession.addInput(input)
                        self.captureSession.addOutput(self.output)
                        if self.captureSession.canAddOutput(self.videoOutput) {
                            self.videoOutput.alwaysDiscardsLateVideoFrames = true
                            self.videoOutput.automaticallyConfiguresOutputBufferDimensions = false
                            self.videoOutput.deliversPreviewSizedOutputBuffers = true
                            let format = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
                            if self.videoOutput.availableVideoPixelFormatTypes.contains(format) {
                                self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
                            }
                            self.videoOutput.setSampleBufferDelegate(self, queue: self.previewQueue)
                            self.captureSession.addOutput(self.videoOutput)
                            if let connection = self.videoOutput.connection(with: .video),
                               connection.isVideoRotationAngleSupported(90) {
                                connection.videoRotationAngle = 90
                            }
                        }
                        try camera.lockForConfiguration()
                        if camera.isFocusModeSupported(.continuousAutoFocus) {
                            camera.focusMode = .continuousAutoFocus
                        }
                        // 用户没有调整倍率时，避免因近距离对焦自动切换镜头。
                        if camera.primaryConstituentDeviceSwitchingBehavior != .unsupported {
                            camera.setPrimaryConstituentDeviceSwitchingBehavior(
                                .restricted, restrictedSwitchingBehaviorConditions: []
                            )
                        }
                        camera.videoZoomFactor = min(max(1 / camera.displayVideoZoomFactorMultiplier, camera.minAvailableVideoZoomFactor), camera.maxAvailableVideoZoomFactor)
                        camera.unlockForConfiguration()
                        self.camera = camera
                        self.configured = true
                    }
                    self.configurePreviewRotation()
                    if !self.captureSession.isRunning { self.captureSession.startRunning() }
                    guard self.captureSession.isRunning else { throw PhotoCaptureError.unavailable }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    @MainActor
    func zoomConfiguration() async -> PhotoCameraZoom {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let camera = self.camera else {
                    continuation.resume(returning: PhotoCameraZoom())
                    return
                }
                let multiplier = camera.displayVideoZoomFactorMultiplier
                let range = (camera.minAvailableVideoZoomFactor * multiplier)...(camera.maxAvailableVideoZoomFactor * multiplier)
                let switches = camera.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) * multiplier }
                let presets = ([range.lowerBound, 1] + switches + [2]).map { ($0 * 10).rounded() / 10 }
                    .filter { range.contains($0) && $0 <= 5.1 }
                continuation.resume(returning: PhotoCameraZoom(factor: camera.videoZoomFactor * multiplier,
                    range: range, presets: Array(Set(presets)).sorted()))
            }
        }
    }

    @MainActor
    func setZoom(_ factor: CGFloat) async throws -> CGFloat {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard factor.isFinite, let camera = self.camera, self.captureSession.isRunning,
                      self.pending == nil else {
                    continuation.resume(throwing: PhotoCaptureError.unavailable)
                    return
                }
                do {
                    try camera.lockForConfiguration()
                    defer { camera.unlockForConfiguration() }
                    camera.videoZoomFactor = min(max(factor / camera.displayVideoZoomFactorMultiplier, camera.minAvailableVideoZoomFactor), camera.maxAvailableVideoZoomFactor)
                    continuation.resume(returning: camera.videoZoomFactor * camera.displayVideoZoomFactorMultiplier)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    @MainActor
    func focus(at point: CGPoint) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                guard point.x.isFinite, point.y.isFinite,
                      (0...1).contains(point.x), (0...1).contains(point.y),
                      let camera = self.camera, self.captureSession.isRunning, self.pending == nil,
                      camera.isFocusPointOfInterestSupported else {
                    continuation.resume(returning: false)
                    return
                }
                let focusMode: AVCaptureDevice.FocusMode
                if camera.isFocusModeSupported(.continuousAutoFocus) {
                    focusMode = .continuousAutoFocus
                } else if camera.isFocusModeSupported(.autoFocus) {
                    focusMode = .autoFocus
                } else {
                    continuation.resume(returning: false)
                    return
                }
                do {
                    try camera.lockForConfiguration()
                    defer { camera.unlockForConfiguration() }
                    camera.focusPointOfInterest = point
                    camera.focusMode = focusMode
                    continuation.resume(returning: true)
                } catch { continuation.resume(returning: false) }
            }
        }
    }

    @MainActor
    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async {
                if self.configured, self.captureSession.isRunning { self.captureSession.stopRunning() }
                self.previewQueue.async { self.latestPreviewBuffer = nil }
                self.pending?.resume(throwing: CancellationError())
                self.pending = nil
                self.pendingID = nil
                continuation.resume()
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        // 仅保留最近一帧；不编码视频、不上传预览帧，也不累计整段拍摄数据。
        latestPreviewBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
    }

    @MainActor
    func previewFrame() async -> Data? {
        await withCheckedContinuation { continuation in
            previewQueue.async {
                guard let buffer = self.latestPreviewBuffer else {
                    continuation.resume(returning: nil)
                    return
                }
                let image = CIImage(cvPixelBuffer: buffer)
                let colorSpace = CGColorSpaceCreateDeviceRGB()
                continuation.resume(returning: self.imageContext.jpegRepresentation(
                    of: image, colorSpace: colorSpace, options: [:]
                ))
            }
        }
    }

    @MainActor
    func capture() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard self.captureSession.isRunning, self.pending == nil else {
                    continuation.resume(throwing: PhotoCaptureError.unavailable)
                    return
                }
                self.pending = continuation
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                if let connection = self.output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
                    connection.videoRotationAngle = 90
                }
                self.pendingID = settings.uniqueID
                self.output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        let id = photo.resolvedSettings.uniqueID
        queue.async {
            guard self.pendingID == id, let pending = self.pending else { return }
            self.pending = nil
            self.pendingID = nil
            if let error { pending.resume(throwing: error) }
            else if let data { pending.resume(returning: data) }
            else { pending.resume(throwing: PhotoCaptureError.failed) }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        guard let error else { return }
        let id = resolvedSettings.uniqueID
        queue.async {
            guard self.pendingID == id, let pending = self.pending else { return }
            self.pending = nil
            self.pendingID = nil
            pending.resume(throwing: error)
        }
    }

    @MainActor
    func recentPhotos() async -> [Data] {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard status == .authorized || status == .limited, !Task.isCancelled else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 3
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        var photos: [Data] = []
        for index in 0..<assets.count {
            guard !Task.isCancelled else { break }
            let image: UIImage? = await withCheckedContinuation { continuation in
                let gate = OneShotContinuation(continuation)
                let request = PHImageRequestOptions()
                request.deliveryMode = .highQualityFormat
                request.resizeMode = .exact
                request.isNetworkAccessAllowed = false
                PHImageManager.default().requestImage(
                    for: assets.object(at: index),
                    targetSize: CGSize(width: 180, height: 240),
                    contentMode: .aspectFill,
                    options: request
                ) { image, info in
                    let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
                    let isCancelled = (info?[PHImageCancelledKey] as? Bool) == true
                    let hasError = info?[PHImageErrorKey] != nil
                    if isDegraded && !isCancelled && !hasError { return }
                    gate.resume(returning: image)
                }
            }
            guard !Task.isCancelled else { break }
            if let image, let data = await Self.encodeThumbnailJPEG(image) {
                photos.append(data)
            }
        }
        return photos
    }

    private nonisolated static func encodeThumbnailJPEG(_ image: UIImage) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            image.jpegData(compressionQuality: 0.85)
        }.value
    }
}

#if DEBUG
@MainActor
final class FixturePhotoCaptureService: PhotoCaptureService {
    private let sampleURL: URL?
    init(sampleURL: URL? = nil) { self.sampleURL = sampleURL }
    private var zoom = PhotoCameraZoom(factor: 1, range: 0.5...6, presets: [0.5, 1, 2, 5])
    func zoomConfiguration() async -> PhotoCameraZoom { zoom }
    func setZoom(_ factor: CGFloat) async throws -> CGFloat {
        zoom.factor = min(max(factor, zoom.range.lowerBound), zoom.range.upperBound)
        return zoom.factor
    }
    func previewFrame() async -> Data? { try? await capture() }
    func start() async throws {}
    func stop() async {}
    func capture() async throws -> Data {
        if let sampleURL { return try Data(contentsOf: sampleURL) }
        let image = UIImage(named: "ShutterBamboo") ?? Self.generatedPhoto
        guard let data = image.pngData() else {
            throw PhotoCaptureError.failed
        }
        return data
    }
    private static let generatedPhoto = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 480)).image { context in
        UIColor.systemGray5.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 480))
        UIColor.systemOrange.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 48, y: 128, width: 224, height: 224))
    }

    func recentPhotos() async -> [Data] {
        guard let data = try? await capture() else { return [] }
        return [data, data, data]
    }
}
#endif
