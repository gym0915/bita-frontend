import Foundation
import Vision
import CoreImage
import ImageIO
import UniformTypeIdentifiers

protocol PhotoSubjectExtracting: Sendable {
    func prepare(_ data: Data) async throws -> Data
    func extract(_ image: Data, id: UUID, instance: Int?) async throws -> PhotoSubject
    func discard() async
}

/// Vision 只负责提供同画布前景候选，最终菜品语义和边界由后续 LLM 与 MobileSAM 决定。
protocol ForegroundCandidateGenerating: Sendable {
    func generate(from photo: PreparedPhoto, id: UUID) async throws -> ForegroundCandidate
    func discard() async
}

struct ForegroundCandidate: Sendable, Equatable {
    let visionSubjectImage: Data
    /// 主体确认页专用的全部 Vision 前景，不参与 LLM 或 SAM 输入。
    var fullForegroundImage: Data
    let mask: Data
    /// Vision 主要实例在完整工作画布中的归一化范围，仅用于诊断和测试。
    let bounds: CGRect
}

enum PhotoSubjectError: Error, Sendable, Equatable { case invalidImage, noSubject }

/// Vision 与图像编解码在独立 actor 执行，跨 actor 仅传递压缩数据与值类型。
actor PhotoSubjectExtractor: PhotoSubjectExtracting, PhotoPreparing, ForegroundCandidateGenerating {
    private var cached: (UUID, VNInstanceMaskObservation, VNImageRequestHandler, CGImage)?
    private lazy var context = CIContext()
    private let makeRequest: @Sendable () -> any ForegroundRequesting

    init(makeRequest: @escaping @Sendable () -> any ForegroundRequesting = { ForegroundRequest() }) {
        self.makeRequest = makeRequest
    }

    func prepare(_ data: Data) throws -> Data {
        try preparePhoto(data).data
    }

    func preparePhoto(_ data: Data) throws -> PreparedPhoto {
        try Self.prepareImage(data, maxPixelSize: 2048)
    }

    /// 读取方向校正后的画布尺寸，不解码完整图片。
    static func orientedPixelSize(of data: Data) throws -> PixelSize {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw PhotoSubjectError.invalidImage }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (5...8).contains(orientation)
            ? PixelSize(width: height, height: width)
            : PixelSize(width: width, height: height)
    }

    /// 按指定的最长边生成方向校正后的画布；未指定时保留源图分辨率。
    static func prepareImage(_ data: Data, maxPixelSize: Int? = nil) throws -> PreparedPhoto {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize ?? max(width, height)
              ] as CFDictionary) else { throw PhotoSubjectError.invalidImage }
        return PreparedPhoto(data: try encode(image), pixelWidth: image.width, pixelHeight: image.height)
    }

    func generate(from photo: PreparedPhoto, id: UUID) async throws -> ForegroundCandidate {
        guard photo.pixelSize.isValid else { throw PhotoSubjectError.invalidImage }
        return try await generate(from: photo.data, expectedSize: photo.pixelSize, id: id, instance: nil).candidate
    }

    /// 拍照确认只需要选中的主体，不生成全部实例的前景图。
    func generateSelected(from photo: PreparedPhoto, id: UUID) async throws -> ForegroundCandidate {
        guard photo.pixelSize.isValid else { throw PhotoSubjectError.invalidImage }
        return try await generate(from: photo.data, expectedSize: photo.pixelSize, id: id,
                                  instance: nil, includeAllForeground: false).candidate
    }

    /// 兼容旧的主体提取入口；当前拍照入口使用 `generateSelected(from:id:)`。
    func extract(_ data: Data, id: UUID, instance: Int?) async throws -> PhotoSubject {
        let output = try await generate(from: data, expectedSize: nil, id: id, instance: instance)
        let candidate = output.candidate
        return PhotoSubject(
            image: candidate.visionSubjectImage,
            mask: candidate.mask,
            bounds: candidate.bounds,
            selectedInstance: output.selectedInstance,
            instances: output.instances,
            labels: output.labels,
            labelWidth: output.labelWidth,
            labelHeight: output.labelHeight,
            outline: try PhotoSubjectOutline.make(maskData: candidate.mask)
        )
    }

    private func generate(
        from data: Data,
        expectedSize: PixelSize?,
        id: UUID,
        instance: Int?,
        includeAllForeground: Bool = true
    ) async throws -> VisionCandidateOutput {
        try Task.checkCancellation()
        let observation: VNInstanceMaskObservation
        let handler: VNImageRequestHandler
        let image: CGImage
        if let cache = cached, cache.0 == id {
            (_, observation, handler, image) = cache
        } else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw PhotoSubjectError.invalidImage }
            image = decoded
            if let expectedSize,
               image.width != expectedSize.width || image.height != expectedSize.height {
                throw PhotoSubjectError.invalidImage
            }
            handler = VNImageRequestHandler(cgImage: image)
            let request = makeRequest()
            let result: VNInstanceMaskObservation?
            do {
                let timing = QiShiLogInterval(.vision, "Vision 前景识别", id: id.uuidString)
                defer { timing.end() }
                result = try await withTaskCancellationHandler {
                    try request.perform(handler: handler)
                } onCancel: {
                    request.cancel()
                }
            }
            try Task.checkCancellation()
            guard let result, !result.allInstances.isEmpty else { throw PhotoSubjectError.noSubject }
            observation = result
            cached = (id, observation, handler, image)
        }
        if let expectedSize,
           image.width != expectedSize.width || image.height != expectedSize.height {
            throw PhotoSubjectError.invalidImage
        }
        let buffer = observation.instanceMask
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw PhotoSubjectError.noSubject }
        let bytes = address.assumingMemoryBound(to: UInt8.self)
        var labels = Data(count: width * height)
        var scores: [Int: Double] = [:]
        var boxes: [Int: CGRect] = [:]
        for y in 0..<height {
            for x in 0..<width {
                let label = Int(bytes[y * stride + x])
                labels[y * width + x] = UInt8(label)
                guard label > 0 else { continue }
                let px = Double(x) / Double(width), py = Double(y) / Double(height)
                // 中央定位区的重叠优先，外围面积只提供较低权重，不按实例编号猜主体。
                scores[label, default: 0] += (0.12...0.88).contains(px) && (0.22...0.70).contains(py) ? 4 : 0.25
                let pixel = CGRect(x: px, y: py, width: 1 / Double(width), height: 1 / Double(height))
                boxes[label] = boxes[label]?.union(pixel) ?? pixel
            }
        }
        let selected = instance ?? scores.max(by: { $0.value < $1.value })?.key
        guard let selected, observation.allInstances.contains(selected), let bounds = boxes[selected] else { throw PhotoSubjectError.noSubject }
        let conversion = QiShiLogInterval(.subjectImage, "Vision 主体转换（含 PNG 编码）", id: id.uuidString)
        defer { conversion.end() }
        let maskBuffer = try observation.generateScaledMaskForImage(forInstances: IndexSet(integer: selected), from: handler)
        let mask = CIImage(cvPixelBuffer: maskBuffer)
        let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let subject = CIImage(cgImage: image).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: extent),
            kCIInputMaskImageKey: mask
        ]).cropped(to: extent)
        try Task.checkCancellation()
        var candidate = try ForegroundCandidateRenderer.render(
            subject: subject,
            mask: mask,
            bounds: bounds,
            pixelSize: PixelSize(width: image.width, height: image.height),
            context: context
        )
        if includeAllForeground {
            // 直接导出请求发现的全部前景实例；确认页不复用中央实例候选或 SAM 可食图。
            let foregroundBuffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances,
                from: handler,
                croppedToInstancesExtent: false
            )
            let foreground = CIImage(cvPixelBuffer: foregroundBuffer)
            guard let foregroundImage = context.createCGImage(foreground, from: extent) else {
                throw PhotoSubjectError.invalidImage
            }
            candidate.fullForegroundImage = try encode(foregroundImage)
        }
        try Task.checkCancellation()
        return VisionCandidateOutput(
            candidate: candidate,
            selectedInstance: selected,
            instances: Array(observation.allInstances),
            labels: labels,
            labelWidth: width,
            labelHeight: height
        )
    }

    func discard() { cached = nil }


}

private struct VisionCandidateOutput {
    let candidate: ForegroundCandidate
    let selectedInstance: Int
    let instances: [Int]
    let labels: Data
    let labelWidth: Int
    let labelHeight: Int
}

/// 将 Vision mask 应用到完整工作画布；这里不生成或合成任何贴纸 backing。
enum ForegroundCandidateRenderer {
    static func render(
        source: CGImage,
        mask: CIImage,
        bounds: CGRect,
        context: CIContext = CIContext()
    ) throws -> ForegroundCandidate {
        let extent = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let subject = CIImage(cgImage: source).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: extent),
            kCIInputMaskImageKey: mask
        ]).cropped(to: extent)
        return try render(
            subject: subject,
            mask: mask,
            bounds: bounds,
            pixelSize: PixelSize(width: source.width, height: source.height),
            context: context
        )
    }

    static func render(
        subject: CIImage,
        mask: CIImage,
        bounds: CGRect,
        pixelSize: PixelSize,
        context: CIContext
    ) throws -> ForegroundCandidate {
        guard pixelSize.isValid else { throw PhotoSubjectError.invalidImage }
        let extent = CGRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height)
        guard subject.extent.integral == extent,
              mask.extent.integral == extent,
              let subjectImage = context.createCGImage(subject, from: extent),
              let maskImage = context.createCGImage(mask, from: extent) else {
            throw PhotoSubjectError.invalidImage
        }
        let encodedSubject = try encode(subjectImage)
        return ForegroundCandidate(
            visionSubjectImage: encodedSubject,
            fullForegroundImage: encodedSubject,
            mask: try encode(maskImage),
            bounds: bounds
        )
    }
}

#if DEBUG
/// UI 与管线测试使用固定候选，不触发 Vision 或图片上传。
actor FixtureForegroundCandidateGenerator: ForegroundCandidateGenerating {
    private let result: Result<ForegroundCandidate, PhotoSubjectError>
    private(set) var requestedIDs: [UUID] = []
    private(set) var discardCount = 0

    init(candidate: ForegroundCandidate) {
        result = .success(candidate)
    }

    init(error: PhotoSubjectError) {
        result = .failure(error)
    }

    func generate(from photo: PreparedPhoto, id: UUID) throws -> ForegroundCandidate {
        try Task.checkCancellation()
        guard photo.pixelSize.isValid else { throw PhotoSubjectError.invalidImage }
        requestedIDs.append(id)
        return try result.get()
    }

    func discard() {
        discardCount += 1
        requestedIDs.removeAll(keepingCapacity: true)
    }
}

actor FixturePhotoSubjectExtractor: PhotoSubjectExtracting {
    let fails: Bool
    let sampleDirectory: String?
    init(fails: Bool = false, sampleDirectory: String? = nil) {
        self.fails = fails
        self.sampleDirectory = sampleDirectory
    }
    func prepare(_ data: Data) async throws -> Data {
        return try await PhotoSubjectExtractor().prepare(data)
    }
    func extract(_ image: Data, id: UUID, instance: Int?) throws -> PhotoSubject {
        if fails { throw PhotoSubjectError.noSubject }
        if let sampleDirectory {
            let directory = URL(fileURLWithPath: sampleDirectory)
            let fullMask = try Data(contentsOf: directory.appendingPathComponent("mask.png"))
            let fullSubject = try Data(contentsOf: directory.appendingPathComponent("subject.png"))
            let fullBounds = try JSONDecoder().decode(CGRect.self, from: Data(contentsOf: directory.appendingPathComponent("bounds.json")))
            guard let source = CGImageSourceCreateWithData(fullMask as CFData, nil),
                  let maskImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let subjectSource = CGImageSourceCreateWithData(fullSubject as CFData, nil),
                  let subjectImage = CGImageSourceCreateImageAtIndex(subjectSource, 0, nil) else { throw PhotoSubjectError.invalidImage }
            let maskData = try encode(maskImage)
            return PhotoSubject(image: try encode(subjectImage), mask: maskData, bounds: fullBounds,
                                selectedInstance: 1, instances: [1], labels: Data([1]), labelWidth: 1, labelHeight: 1,
                                outline: try PhotoSubjectOutline.make(maskData: maskData))
        }
        guard let source = CGImageSourceCreateWithData(image as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw PhotoSubjectError.invalidImage }
        let mask = CIImage(cgImage: cgImage).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        let extent = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        guard let maskImage = CIContext().createCGImage(mask.cropped(to: extent), from: extent) else { throw PhotoSubjectError.invalidImage }
        return PhotoSubject(image: image, mask: try encode(maskImage), bounds: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
                            selectedInstance: 1, instances: [1], labels: Data([1]), labelWidth: 1, labelHeight: 1,
                            outline: try PhotoSubjectOutline.make(mask: mask, extent: extent, context: CIContext()))
    }
    func discard() {}
}
#endif

private func encode(_ image: CGImage) throws -> Data {
    let timing = QiShiLogInterval(.subjectImage, "图片 PNG 编码")
    defer { timing.end() }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw PhotoSubjectError.invalidImage }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw PhotoSubjectError.invalidImage }
    return output as Data
}

/// 取消入口仅调用 Vision 的 cancel；请求由一次提取独占，perform 只调用一次。
/// 不跨 actor 传递 observation、handler 或 UIKit 图像，也不修改请求配置。
protocol ForegroundRequesting: Sendable {
    func perform(handler: VNImageRequestHandler) throws -> VNInstanceMaskObservation?
    func cancel()
}

private final class ForegroundRequest: ForegroundRequesting, @unchecked Sendable {
    private let request = VNGenerateForegroundInstanceMaskRequest()
    func perform(handler: VNImageRequestHandler) throws -> VNInstanceMaskObservation? {
        try handler.perform([request])
        return request.results?.first
    }
    func cancel() { request.cancel() }
}

/// 完整模切底图垫在主体下方；审核着色显示，保存时与主体合成。
enum PhotoSubjectOutline {
    static func make(maskData: Data) throws -> Data {
        guard let mask = CIImage(data: maskData) else { throw PhotoSubjectError.invalidImage }
        return try make(mask: mask, extent: mask.extent, context: CIContext())
    }

    static func make(mask: CIImage, extent: CGRect, context: CIContext) throws -> Data {
        let base = RecipeStickerBacking.make(mask: mask, extent: extent)
        guard let image = context.createCGImage(base, from: extent) else { throw PhotoSubjectError.invalidImage }
        return try encode(image)
    }

}
