import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import os
import SAMKit
import UIKit
import UniformTypeIdentifiers

protocol BoxPromptSegmenting: Sendable {
    func warmUp() async throws
    func segment(_ photo: PreparedPhoto, box: MobileSAMBox, id: UUID, negativePoints: [[Int]]) async throws -> MobileSAMSegmentation
    func discard() async
}

extension BoxPromptSegmenting {
    func warmUp() async throws {}
}

struct MobileSAMSegmentation: Sendable, Equatable {
    /// 与工作图像素尺寸一致的 8-bit 灰度 PNG。
    let mask: Data
    let pixelSize: PixelSize
    let selectedScore: Float
    /// 仅供诊断与验证，不向业务 UI 暴露候选切换能力。
    let candidateScores: [Float]
    /// 保留 SAMKit 原生掩码，主体导出与 Demo 一样在缩放前进行阈值化。
    var nativeMask: MobileSAMRawMask? = nil
}

enum MobileSAMSegmentationError: Error, Sendable, Equatable {
    case invalidImage
    case invalidBox
    case noMask
    case emptyMask
    case staleResult
}

struct MobileSAMRawMask: Sendable, Equatable {
    let width: Int
    let height: Int
    let alpha: Data
    let score: Float
}

protocol MobileSAMSessionOperating: Sendable {
    func setImage(_ image: CGImage) throws
    func predict(points: [SamPoint], box: SamBox) throws -> [MobileSAMRawMask]
    func clear()
}

/// `SamSession` 只由串行 worker 访问；unchecked Sendable 用于表达这项外部同步约束。
final class SAMKitMobileSAMSession: MobileSAMSessionOperating, @unchecked Sendable {
    private let session: SamSession

    init(config: RuntimeConfig = .bestAvailable) throws {
        session = try SamSession(model: .bundled(.mobileSam), config: config)
    }

    func setImage(_ image: CGImage) throws {
        try session.setImage(image)
    }

    func predict(points: [SamPoint], box: SamBox) throws -> [MobileSAMRawMask] {
        try session.predict(points: points, box: box).masks.map {
            MobileSAMRawMask(width: $0.width, height: $0.height, alpha: $0.alpha, score: $0.score)
        }
    }

    func clear() {
        session.clear()
    }
}

/// Core ML 推理由串行队列持有；actor 保持请求身份与迟到结果判定可重入。
actor MobileSAMBoxSegmenter: BoxPromptSegmenting {
    typealias SessionFactory = @Sendable () throws -> any MobileSAMSessionOperating

    /// 全局共享实例，确保按需预热与相机/摆盘分割复用同一份 Core ML 会话。
    static let shared = MobileSAMBoxSegmenter()

    /// 默认闲置 120 秒后自动卸载 Core ML 模型以回收内存与 ANE/GPU 资源。
    static let defaultIdleUnloadTimeout: TimeInterval = 120

    private let worker: MobileSAMInferenceWorker
    private var requestGeneration: UInt64 = 0

    init(
        idleUnloadTimeout: TimeInterval? = defaultIdleUnloadTimeout,
        sessionFactory: @escaping SessionFactory = { try SAMKitMobileSAMSession() }
    ) {
        worker = MobileSAMInferenceWorker(idleUnloadTimeout: idleUnloadTimeout, sessionFactory: sessionFactory)
    }

    func warmUp() async throws {
        try await worker.warmUp()
    }

    func segment(
        _ photo: PreparedPhoto, box: MobileSAMBox, id: UUID, negativePoints: [[Int]]
    ) async throws -> MobileSAMSegmentation {
        try Task.checkCancellation()
        requestGeneration &+= 1
        let generation = requestGeneration
        let output = try await worker.segment(photo, box: box, id: id, negativePoints: negativePoints)
        try Task.checkCancellation()
        guard generation == requestGeneration else {
            throw MobileSAMSegmentationError.staleResult
        }
        return output
    }

    func discard() async {
        requestGeneration &+= 1
        await worker.clear()
    }

    /// 主动卸载模型会话并归还 Core ML / Embedding 内存；下次推理或预热时会自动重建。
    func unload(reason: String = "主动释放") async {
        requestGeneration &+= 1
        await worker.unload(reason: reason)
    }
}

private final class MobileSAMInferenceWorker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.guqinghua.youpu.mobilesam.inference", qos: .userInitiated)
    private let sessionFactory: MobileSAMBoxSegmenter.SessionFactory
    private let idleUnloadTimeout: TimeInterval?
    private let signposter = OSSignposter(
        subsystem: "com.guqinghua.youpu.mobilesam",
        category: "MobileSAM"
    )
    private var session: (any MobileSAMSessionOperating)?
    private var cachedPhotoID: UUID?
    private var idleUnloadWorkItem: DispatchWorkItem?
    private var lifecycleObservers: [NSObjectProtocol] = []

    init(
        idleUnloadTimeout: TimeInterval?,
        sessionFactory: @escaping MobileSAMBoxSegmenter.SessionFactory
    ) {
        self.idleUnloadTimeout = idleUnloadTimeout
        self.sessionFactory = sessionFactory

        let center = NotificationCenter.default
        let memoryObserver = center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleUnload(reason: "系统内存告警")
        }
        let backgroundObserver = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleUnload(reason: "应用退入后台")
        }
        lifecycleObservers = [memoryObserver, backgroundObserver]
    }

    deinit {
        idleUnloadWorkItem?.cancel()
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func warmUp() async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    self.cancelIdleUnloadOnQueue()
                    _ = try self.loadSession(trigger: "相机/摆盘按需预热")
                    self.scheduleIdleUnloadOnQueue()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func segment(
        _ photo: PreparedPhoto,
        box: MobileSAMBox,
        id: UUID, negativePoints: [[Int]]
    ) async throws -> MobileSAMSegmentation {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.cancelIdleUnloadOnQueue()
                defer { self.scheduleIdleUnloadOnQueue() }
                do {
                    continuation.resume(returning: try self.perform(photo, box: box, id: id, negativePoints: negativePoints))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func clear() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.session?.clear()
                self.cachedPhotoID = nil
                continuation.resume()
            }
        }
    }

    func unload(reason: String) async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.unloadSessionOnQueue(reason: reason)
                continuation.resume()
            }
        }
    }

    private func scheduleUnload(reason: String) {
        queue.async { [weak self] in
            self?.unloadSessionOnQueue(reason: reason)
        }
    }

    private func cancelIdleUnloadOnQueue() {
        idleUnloadWorkItem?.cancel()
        idleUnloadWorkItem = nil
    }

    private func scheduleIdleUnloadOnQueue() {
        cancelIdleUnloadOnQueue()
        guard session != nil, let timeout = idleUnloadTimeout, timeout > 0 else { return }
        let workItem = DispatchWorkItem { [weak self] in
            self?.unloadSessionOnQueue(reason: "闲置超时")
        }
        idleUnloadWorkItem = workItem
        queue.asyncAfter(deadline: .now() + timeout, execute: workItem)
    }

    private func unloadSessionOnQueue(reason: String) {
        cancelIdleUnloadOnQueue()
        guard let activeSession = session else { return }
        activeSession.clear()
        session = nil
        cachedPhotoID = nil
        QiShiLogger.info(.samKit, "SAMKit 模型会话已卸载，原因=\(reason)")
    }

    private func perform(
        _ photo: PreparedPhoto,
        box: MobileSAMBox,
        id: UUID, negativePoints: [[Int]]
    ) throws -> MobileSAMSegmentation {
        let startedAt = Date()
        QiShiLogger.info(
            .samKit,
            "SAMKit 推理开始，照片ID=\(id.uuidString)，画布=\(photo.pixelWidth)x\(photo.pixelHeight)，坐标=[\(box.x0),\(box.y0),\(box.x1),\(box.y1)]"
        )
        do {
            let output = try performInference(photo, box: box, id: id, negativePoints: negativePoints)
            QiShiLogger.info(
                .samKit,
                "SAMKit 推理结束，照片ID=\(id.uuidString)，耗时=\(Self.milliseconds(since: startedAt))ms，候选数=\(output.candidateScores.count)"
            )
            return output
        } catch {
            QiShiLogger.error(
                .samKit,
                "SAMKit 推理异常，照片ID=\(id.uuidString)，耗时=\(Self.milliseconds(since: startedAt))ms，错误=\(QiShiLogger.describe(error))"
            )
            throw error
        }
    }

    private func performInference(
        _ photo: PreparedPhoto,
        box: MobileSAMBox,
        id: UUID, negativePoints: [[Int]]
    ) throws -> MobileSAMSegmentation {
        guard photo.pixelSize.isValid else { throw MobileSAMSegmentationError.invalidImage }
        guard box.x0 >= 0, box.y0 >= 0,
              box.x0 < box.x1, box.y0 < box.y1,
              box.x1 <= photo.pixelWidth, box.y1 <= photo.pixelHeight else {
            throw MobileSAMSegmentationError.invalidBox
        }

        let activeSession = try loadSession(trigger: "首次提取兜底，照片ID=\(id.uuidString)")

        if cachedPhotoID != id {
            guard let source = CGImageSourceCreateWithData(photo.data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width == photo.pixelWidth,
                  image.height == photo.pixelHeight else {
                throw MobileSAMSegmentationError.invalidImage
            }
            activeSession.clear()
            cachedPhotoID = nil
            let state = signposter.beginInterval("Encoder")
            do {
                try activeSession.setImage(image)
                signposter.endInterval("Encoder", state)
                cachedPhotoID = id
            } catch {
                signposter.endInterval("Encoder", state)
                activeSession.clear()
                throw error
            }
        }

        guard negativePoints.allSatisfy({ $0.count == 2 && $0.allSatisfy { (0...999).contains($0) } }) else {
            throw MobileSAMSegmentationError.invalidBox
        }
        let points = negativePoints.map { point in
            SamPoint(x: CGFloat(point[0]) / 999 * CGFloat(photo.pixelWidth - 1),
                     y: CGFloat(point[1]) / 999 * CGFloat(photo.pixelHeight - 1), label: .negative)
        }
        let decoderState = signposter.beginInterval("Decoder")
        let masks: [MobileSAMRawMask]
        do {
            masks = try activeSession.predict(points: points, box: box.samBox)
            signposter.endInterval("Decoder", decoderState)
        } catch {
            signposter.endInterval("Decoder", decoderState)
            throw error
        }
        guard let selected = masks.first else {
            throw MobileSAMSegmentationError.noMask
        }

        let postprocessState = signposter.beginInterval("Postprocess")
        defer { signposter.endInterval("Postprocess", postprocessState) }
        let resized = try Self.resizeAlpha(
            selected.alpha,
            sourceWidth: selected.width,
            sourceHeight: selected.height,
            targetSize: photo.pixelSize
        )
        guard resized.contains(where: { $0 >= 128 }) else {
            throw MobileSAMSegmentationError.emptyMask
        }
        return MobileSAMSegmentation(
            mask: try Self.encodeMask(resized, size: photo.pixelSize),
            pixelSize: photo.pixelSize,
            selectedScore: selected.score,
            candidateScores: masks.map(\.score),
            nativeMask: selected
        )
    }

    private func loadSession(trigger: String) throws -> any MobileSAMSessionOperating {
        if let session {
            return session
        }

        let modelLoadStartedAt = Date()
        QiShiLogger.info(.samKit, "SAMKit 模型加载开始，触发来源=\(trigger)")
        let state = signposter.beginInterval("Model Load")
        do {
            let loaded = try sessionFactory()
            signposter.endInterval("Model Load", state)
            session = loaded
            QiShiLogger.info(
                .samKit,
                "SAMKit 模型加载结束，触发来源=\(trigger)，耗时=\(Self.milliseconds(since: modelLoadStartedAt))ms"
            )
            return loaded
        } catch {
            signposter.endInterval("Model Load", state)
            QiShiLogger.error(
                .samKit,
                "SAMKit 模型加载异常，触发来源=\(trigger)，耗时=\(Self.milliseconds(since: modelLoadStartedAt))ms，错误=\(QiShiLogger.describe(error))"
            )
            throw error
        }
    }

    private static func milliseconds(since start: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(start) * 1_000))
    }

    private static func resizeAlpha(
        _ alpha: Data,
        sourceWidth: Int,
        sourceHeight: Int,
        targetSize: PixelSize
    ) throws -> Data {
        guard sourceWidth > 0, sourceHeight > 0,
              alpha.count == sourceWidth * sourceHeight,
              targetSize.isValid else {
            throw MobileSAMSegmentationError.invalidImage
        }
        if sourceWidth == targetSize.width, sourceHeight == targetSize.height {
            return alpha
        }

        var output = Data(count: targetSize.width * targetSize.height)
        let status = alpha.withUnsafeBytes { sourceBytes in
            output.withUnsafeMutableBytes { targetBytes in
                guard let source = sourceBytes.baseAddress,
                      let target = targetBytes.baseAddress else {
                    return kvImageNullPointerArgument
                }
                var sourceBuffer = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: source),
                    height: vImagePixelCount(sourceHeight),
                    width: vImagePixelCount(sourceWidth),
                    rowBytes: sourceWidth
                )
                var targetBuffer = vImage_Buffer(
                    data: target,
                    height: vImagePixelCount(targetSize.height),
                    width: vImagePixelCount(targetSize.width),
                    rowBytes: targetSize.width
                )
                return vImageScale_Planar8(
                    &sourceBuffer,
                    &targetBuffer,
                    nil,
                    vImage_Flags(kvImageHighQualityResampling)
                )
            }
        }
        guard status == kvImageNoError else {
            throw MobileSAMSegmentationError.invalidImage
        }
        return output
    }

    private static func encodeMask(_ alpha: Data, size: PixelSize) throws -> Data {
        guard let provider = CGDataProvider(data: alpha as CFData),
              let image = CGImage(
                width: size.width,
                height: size.height,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: size.width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            throw MobileSAMSegmentationError.invalidImage
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw MobileSAMSegmentationError.invalidImage
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw MobileSAMSegmentationError.invalidImage
        }
        return output as Data
    }
}
