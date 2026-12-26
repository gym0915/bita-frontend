import CoreGraphics
import Foundation
import ImageIO
import SAMKit
import UniformTypeIdentifiers

/// 拍摄页面唯一依赖的菜品主体提取接口。
protocol FoodSubjectExtracting: Sendable {
    func warmUp() async throws
    func prepare(_ originalData: Data) async throws -> PreparedPhoto
    func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction
    func currentCoordinateDiagnostics() async -> FoodSubjectCoordinateDiagnostics?
    func discard() async
}

extension FoodSubjectExtracting {
    func warmUp() async throws {}
    func currentCoordinateDiagnostics() async -> FoodSubjectCoordinateDiagnostics? { nil }
}

protocol PhotoPreparing: Sendable {
    func preparePhoto(_ data: Data) async throws -> PreparedPhoto
}

/// 拍照确认只运行本地 Vision，不启动区域判断或 MobileSAM。
actor VisionStickerExtractor: FoodSubjectExtracting {
    private let vision = PhotoSubjectExtractor()

    func prepare(_ originalData: Data) async throws -> PreparedPhoto {
        try await vision.preparePhoto(originalData)
    }

    func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction {
        let candidate = try await vision.generateSelected(from: photo, id: id)
        try Task.checkCancellation()
        let subject = PhotoSubject(image: candidate.visionSubjectImage,
                                   mask: candidate.mask, bounds: candidate.bounds)
        return FoodSubjectExtraction(subject: subject,
                                     visionSubjectImage: candidate.visionSubjectImage)

    }

    func discard() async { await vision.discard() }
}

struct FoodSubjectExtraction: Sendable {
    let subject: PhotoSubject?
    let visionSubjectImage: Data
    var visionSticker: VisionStickerFile? = nil
    var landingImage: Data? = nil
}

/// 临时验证面板所需的两套坐标；点序固定为左上、右上、右下、左下。
struct FoodSubjectCoordinateDiagnostics: Sendable, Equatable {
    typealias Point = ImagePixelPoint

    let llmPoints: [Point]
    let llmCanvasSize: PixelSize
    let mobileSAMPoints: [Point]
    let mobileSAMCanvasSize: PixelSize

    var llmCopyText: String { Self.copyText(points: llmPoints, canvasSize: llmCanvasSize) }
    var mobileSAMCopyText: String { Self.copyText(points: mobileSAMPoints, canvasSize: mobileSAMCanvasSize) }

    private static func copyText(points: [Point], canvasSize: PixelSize) -> String {
        let coordinates = points.map { "[\($0.x),\($0.y)]" }.joined(separator: ",")
        return "{\"canvas\":[\(canvasSize.width),\(canvasSize.height)],\"points\":[\(coordinates)]}"
    }
}

enum FoodSubjectExtractionError: Error, Sendable, Equatable {
    case invalidImage
    case noVisionForeground
    case notPlatable
    case llmUnavailable
    case invalidLLMResponse
    case invalidCoordinates
    case mobileSAMUnavailable
    case noMask
    case outputEncodingFailed
    case timeout
    case cancelled
}

enum FoodSubjectExtractionStage: Sendable, Equatable {
    case idle
    case preparingImage
    case extractingVisionForeground
    case analyzingDishRegion
    case encodingAndDecodingMobileSAM
    case buildingSubject
    case completed
}

/// 把 Vision、多模态 LLM 和 MobileSAM 收敛在一个可取消的深模块内。
actor FoodSubjectExtractor: FoodSubjectExtracting {
    private let preparer: any PhotoPreparing
    private let foregroundGenerator: any ForegroundCandidateGenerating
    private let regionAnalyzer: any DishRegionAnalyzing
    private let segmenter: any BoxPromptSegmenting
    private let coordinateMapper: MobileSAMCoordinateMapper
    private var requestGeneration: UInt64 = 0
    private(set) var stage: FoodSubjectExtractionStage = .idle
    private var retainedVisionSubjectImage: Data?
    private var coordinateDiagnostics: FoodSubjectCoordinateDiagnostics?

    init(
        preparer: any PhotoPreparing,
        foregroundGenerator: any ForegroundCandidateGenerating,
        regionAnalyzer: any DishRegionAnalyzing,
        segmenter: any BoxPromptSegmenting,
        coordinateMapper: MobileSAMCoordinateMapper = MobileSAMCoordinateMapper()
    ) {
        self.preparer = preparer
        self.foregroundGenerator = foregroundGenerator
        self.regionAnalyzer = regionAnalyzer
        self.segmenter = segmenter
        self.coordinateMapper = coordinateMapper
    }

    static func live(regionAnalyzer: any DishRegionAnalyzing) -> FoodSubjectExtractor {
        let vision = PhotoSubjectExtractor()
        return FoodSubjectExtractor(
            preparer: vision,
            foregroundGenerator: vision,
            regionAnalyzer: regionAnalyzer,
            segmenter: MobileSAMBoxSegmenter.shared
        )
    }

    func warmUp() async throws {
        try await segmenter.warmUp()
    }

    func prepare(_ originalData: Data) async throws -> PreparedPhoto {
        requestGeneration &+= 1
        let generation = requestGeneration
        stage = .preparingImage
        retainedVisionSubjectImage = nil
        coordinateDiagnostics = nil
        do {
            try Task.checkCancellation()
            let photo = try await preparer.preparePhoto(originalData)
            try checkCurrent(generation)
            guard photo.pixelSize.isValid, !photo.data.isEmpty else {
                throw FoodSubjectExtractionError.invalidImage
            }
            return photo
        } catch {
            let mappedError = Self.map(error, stage: stage)
            if generation == requestGeneration {
                stage = .idle
            }
            throw mappedError
        }
    }

    func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction {
        requestGeneration &+= 1
        let generation = requestGeneration
        retainedVisionSubjectImage = nil
        coordinateDiagnostics = nil

        do {
            stage = .extractingVisionForeground
            QiShiLogger.info(
                .vision,
                "Vision 原图主体提取开始，照片ID=\(id.uuidString)，画布=\(photo.pixelWidth)x\(photo.pixelHeight)"
            )
            let candidate = try await foregroundGenerator.generate(from: photo, id: id)
            try checkCurrent(generation)
            let visionSticker = try await VisionStickerStore.shared.save(
                candidate.visionSubjectImage, bounds: candidate.bounds
            )
            try checkCurrent(generation)
            retainedVisionSubjectImage = candidate.visionSubjectImage
            QiShiLogger.info(
                .vision,
                "Vision 原图主体提取结束，照片ID=\(id.uuidString)，输出字节数=\(candidate.visionSubjectImage.count)，范围=\(candidate.bounds)"
            )

            stage = .analyzingDishRegion
            // 上传仍使用受控画布，SAM 和最终导出则保留 Demo 的原图分辨率。
            var llmPhoto: PreparedPhoto?
            var decision: DishRegionDecision = .notPlatable
            do {
                let uploadPhoto = try PhotoSubjectExtractor.prepareImage(
                    candidate.visionSubjectImage, maxPixelSize: 1536
                )
                llmPhoto = uploadPhoto
                decision = try await regionAnalyzer.analyzeDishRegion(in: uploadPhoto)
                try checkCurrent(generation)
            } catch {
                // 用户主动离开或丢弃照片时保持取消语义，避免迟到结果更新页面。
                if error is CancellationError ||
                    (error as? QiShiAIError) == .cancelled ||
                    (error as? FoodSubjectExtractionError) == .cancelled {
                    throw error
                }
                QiShiLogger.notice(.llm, "可摆盘识别失败，按不可摆盘处理，错误=\(QiShiLogger.describe(error))")
            }

            guard case .platable(let rectangle) = decision, let llmPhoto else {
                stage = .completed
                return FoodSubjectExtraction(
                    subject: nil,
                    visionSubjectImage: candidate.fullForegroundImage,
                    visionSticker: visionSticker
                )
            }

            coordinateDiagnostics = FoodSubjectCoordinateDiagnostics(
                llmPoints: rectangle.orderedPoints,
                llmCanvasSize: llmPhoto.pixelSize,
                mobileSAMPoints: [],
                mobileSAMCanvasSize: photo.pixelSize
            )

            let box: MobileSAMBox
            do {
                box = try coordinateMapper.map(
                    rectangle.cgRect,
                    from: llmPhoto.pixelSize,
                    to: photo.pixelSize
                )
            } catch {
                throw FoodSubjectExtractionError.invalidCoordinates
            }
            coordinateDiagnostics = FoodSubjectCoordinateDiagnostics(
                llmPoints: rectangle.orderedPoints,
                llmCanvasSize: llmPhoto.pixelSize,
                mobileSAMPoints: box.orderedPoints,
                mobileSAMCanvasSize: photo.pixelSize
            )

            stage = .encodingAndDecodingMobileSAM
            let mobileSAMStartedAt = Date()
            QiShiLogger.info(
                .mobileSAM,
                "MobileSAM 提取开始，照片ID=\(id.uuidString)，坐标=[\(box.x0),\(box.y0),\(box.x1),\(box.y1)]"
            )
            let segmentation = try await segmenter.segment(photo, box: box, id: id, negativePoints: rectangle.negativePoints)
            try checkCurrent(generation)
            QiShiLogger.info(
                .mobileSAM,
                "MobileSAM 提取结束，照片ID=\(id.uuidString)，耗时=\(Self.milliseconds(since: mobileSAMStartedAt))ms，分数=\(segmentation.selectedScore)，候选数=\(segmentation.candidateScores.count)"
            )

            stage = .buildingSubject
            QiShiLogger.info(.subjectImage, "可食整体图片生成开始，照片ID=\(id.uuidString)")
            let subject = try PhotoSubjectBuilder.build(photo: photo, segmentation: segmentation)
            try checkCurrent(generation)
            QiShiLogger.info(
                .subjectImage,
                "可食整体图片生成结束，照片ID=\(id.uuidString)，图片字节数=\(subject.image.count)，范围=\(subject.bounds)"
            )
            stage = .completed
            return FoodSubjectExtraction(
                subject: subject,
                visionSubjectImage: candidate.fullForegroundImage,
                visionSticker: visionSticker
            )
        } catch {
            let mappedError = Self.map(error, stage: stage)
            QiShiLogger.error(
                Self.logCategory(for: stage),
                "主体提取异常，照片ID=\(id.uuidString)，阶段=\(stage)，错误=\(QiShiLogger.describe(error))，映射错误=\(mappedError)"
            )
            if generation == requestGeneration {
                stage = .idle
            }
            throw mappedError
        }
    }

    func currentCoordinateDiagnostics() async -> FoodSubjectCoordinateDiagnostics? {
        coordinateDiagnostics
    }

    func discard() async {
        requestGeneration &+= 1
        retainedVisionSubjectImage = nil
        coordinateDiagnostics = nil
        stage = .idle
        await foregroundGenerator.discard()
        await segmenter.discard()
    }

    private func checkCurrent(_ generation: UInt64) throws {
        try Task.checkCancellation()
        guard generation == requestGeneration else {
            throw FoodSubjectExtractionError.cancelled
        }
    }

    private static func logCategory(for stage: FoodSubjectExtractionStage) -> QiShiLogCategory {
        switch stage {
        case .preparingImage, .idle: .photoCapture
        case .extractingVisionForeground: .vision
        case .analyzingDishRegion: .llm
        case .encodingAndDecodingMobileSAM: .mobileSAM
        case .buildingSubject, .completed: .subjectImage
        }
    }

    private static func milliseconds(since start: Date) -> Int {
        max(0, Int(Date().timeIntervalSince(start) * 1_000))
    }

    private static func map(
        _ error: Error,
        stage: FoodSubjectExtractionStage
    ) -> FoodSubjectExtractionError {
        if let error = error as? FoodSubjectExtractionError { return error }
        if error is CancellationError { return .cancelled }
        if let error = error as? PhotoSubjectError {
            switch error {
            case .invalidImage: return .invalidImage
            case .noSubject: return .noVisionForeground
            }
        }
        if let error = error as? QiShiAIError {
            switch error {
            case .cancelled: return .cancelled
            case .timeout: return .timeout
            case .invalidResponse, .emptyResponse, .validationFailed: return .invalidLLMResponse
            default: return .llmUnavailable
            }
        }
        if error is DishRegionValidationError { return .invalidLLMResponse }
        if error is MobileSAMCoordinateMappingError { return .invalidCoordinates }
        if let error = error as? MobileSAMSegmentationError {
            switch error {
            case .noMask, .emptyMask: return .noMask
            case .staleResult: return .cancelled
            case .invalidBox: return .invalidCoordinates
            case .invalidImage: return .mobileSAMUnavailable
            }
        }
        return switch stage {
        case .preparingImage: .invalidImage
        case .extractingVisionForeground: .noVisionForeground
        case .analyzingDishRegion: .llmUnavailable
        case .encodingAndDecodingMobileSAM: .mobileSAMUnavailable
        case .buildingSubject, .completed, .idle: .outputEncodingFailed
        }
    }
}

enum PhotoSubjectBuilder {
    /// 与 ios-sample 主体导出保持一致，使用 128 阈值排除低置信度背景。
    static let boundsAlphaThreshold: UInt8 = 128

    static func build(
        photo: PreparedPhoto,
        segmentation: MobileSAMSegmentation,
        cleanupEnabled: Bool = FoodMaskCleanup.isEnabled
    ) throws -> PhotoSubject {
        let segmentation = try FoodMaskCleanup.apply(to: segmentation, enabled: cleanupEnabled)
        guard photo.pixelSize.isValid,
              segmentation.pixelSize == photo.pixelSize,
              let source = decode(photo.data),
              let mask = decode(segmentation.mask),
              source.width == photo.pixelWidth,
              source.height == photo.pixelHeight,
              mask.width == photo.pixelWidth,
              mask.height == photo.pixelHeight else {
            throw FoodSubjectExtractionError.outputEncodingFailed
        }

        let width = photo.pixelWidth
        let height = photo.pixelHeight
        var maskBytes = Data(count: width * height)
        let maskRendered = maskBytes.withUnsafeMutableBytes { bytes -> Bool in
            guard let address = bytes.baseAddress,
                  let context = CGContext(
                    data: address,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return false }
            context.interpolationQuality = .none
            context.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard maskRendered else { throw FoodSubjectExtractionError.outputEncodingFailed }

        guard let bounds = normalizedBounds(
            alpha: maskBytes,
            width: width,
            height: height,
            threshold: boundsAlphaThreshold
        ) else {
            throw FoodSubjectExtractionError.noMask
        }

        // Demo 先在原生掩码分辨率上阈值化，再由 clip 缩放到源图，避免提前插值改变边界。
        let nativeMask = segmentation.nativeMask
        if let nativeMask {
            guard nativeMask.width > 0, nativeMask.height > 0,
                  nativeMask.alpha.count == nativeMask.width * nativeMask.height else {
                throw FoodSubjectExtractionError.outputEncodingFailed
            }
        }
        let samMask = SamMask(
            width: nativeMask?.width ?? width,
            height: nativeMask?.height ?? height,
            logits: nil,
            alpha: nativeMask?.alpha ?? maskBytes,
            score: segmentation.selectedScore,
            cgImage: mask
        )
        let subjectImage = samMask.extractObject(from: source)
        guard let subjectImage else { throw FoodSubjectExtractionError.outputEncodingFailed }

        // 仅补透明画布，不缩放或重新采样 SAM 边缘；主体范围同步映射到新画布。
        let side = max(width, height)
        let offsetX = (side - width) / 2
        let offsetY = (side - height) / 2
        guard let squareContext = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw FoodSubjectExtractionError.outputEncodingFailed }
        squareContext.draw(subjectImage, in: CGRect(x: offsetX, y: offsetY, width: width, height: height))
        guard let squareImage = squareContext.makeImage() else {
            throw FoodSubjectExtractionError.outputEncodingFailed
        }
        let squareBounds = CGRect(
            x: (bounds.minX * CGFloat(width) + CGFloat(offsetX)) / CGFloat(side),
            y: (bounds.minY * CGFloat(height) + CGFloat(side - height - offsetY)) / CGFloat(side),
            width: bounds.width * CGFloat(width) / CGFloat(side),
            height: bounds.height * CGFloat(height) / CGFloat(side)
        )

        return PhotoSubject(
            image: try encodePNG(squareImage),
            mask: segmentation.mask,
            bounds: squareBounds,
            outline: nil
        )
    }

    private static func normalizedBounds(
        alpha: Data,
        width: Int,
        height: Int,
        threshold: UInt8
    ) -> CGRect? {
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        alpha.withUnsafeBytes { bytes in
            guard let address = bytes.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in 0..<height {
                for x in 0..<width where address[y * width + x] >= threshold {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(
            x: Double(minX) / Double(width),
            y: Double(minY) / Double(height),
            width: Double(maxX - minX + 1) / Double(width),
            height: Double(maxY - minY + 1) / Double(height)
        )
    }

    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func encodePNG(_ image: CGImage) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw FoodSubjectExtractionError.outputEncodingFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FoodSubjectExtractionError.outputEncodingFailed
        }
        return output as Data
    }
}

#if DEBUG
/// Preview、UI 测试和 ViewModel 单测使用的确定性深模块替身。
actor FixtureFoodSubjectExtractor: FoodSubjectExtracting {
    private let processingDelay: Duration
    private let fails: Bool
    private let isNotPlatable: Bool
    private let sampleDirectory: String?
    private let preparer = PhotoSubjectExtractor()
    private(set) var discardCount = 0
    private var coordinateDiagnostics: FoodSubjectCoordinateDiagnostics?

    init(fails: Bool = false, isNotPlatable: Bool = false, sampleDirectory: String? = nil, processingDelay: Duration = .zero) {
        self.processingDelay = processingDelay
        self.fails = fails
        self.isNotPlatable = isNotPlatable
        self.sampleDirectory = sampleDirectory
    }

    func prepare(_ originalData: Data) async throws -> PreparedPhoto {
        coordinateDiagnostics = nil
        return try await preparer.preparePhoto(originalData)
    }

    func extractFood(from photo: PreparedPhoto, id: UUID) async throws -> FoodSubjectExtraction {
        try await Task.sleep(for: processingDelay)
        try Task.checkCancellation()
        if isNotPlatable {
            return FoodSubjectExtraction(
                subject: nil,
                visionSubjectImage: photo.data,
                visionSticker: try await VisionStickerStore.shared.save(
                    photo.data, bounds: CGRect(x: 0, y: 0, width: 1, height: 1)
                )
            )
        }
        if fails {
            // 失败 fixture 保留短暂处理态，便于 UI 测试稳定验证重试确实启动了新请求。
            try await Task.sleep(for: .milliseconds(250))
            throw FoodSubjectExtractionError.noVisionForeground
        }
        let fullImagePoints = [
            FoodSubjectCoordinateDiagnostics.Point(x: 0, y: 0),
            FoodSubjectCoordinateDiagnostics.Point(x: photo.pixelWidth, y: 0),
            FoodSubjectCoordinateDiagnostics.Point(x: photo.pixelWidth, y: photo.pixelHeight),
            FoodSubjectCoordinateDiagnostics.Point(x: 0, y: photo.pixelHeight),
        ]
        coordinateDiagnostics = FoodSubjectCoordinateDiagnostics(
            llmPoints: fullImagePoints,
            llmCanvasSize: photo.pixelSize,
            mobileSAMPoints: fullImagePoints,
            mobileSAMCanvasSize: photo.pixelSize
        )
        if let sampleDirectory {
            let directory = URL(fileURLWithPath: sampleDirectory)
            let mask = try Data(contentsOf: directory.appendingPathComponent("mask.png"))
            let image = try Data(contentsOf: directory.appendingPathComponent("subject.png"))
            let bounds = try JSONDecoder().decode(
                CGRect.self,
                from: Data(contentsOf: directory.appendingPathComponent("bounds.json"))
            )
            return FoodSubjectExtraction(
                subject: PhotoSubject(image: image, mask: mask, bounds: bounds, outline: nil),
                visionSubjectImage: image
            )
        }

        let alpha = Data(repeating: 255, count: photo.pixelWidth * photo.pixelHeight)
        let segmentation = MobileSAMSegmentation(
            mask: try makeMaskPNG(alpha: alpha, size: photo.pixelSize),
            pixelSize: photo.pixelSize,
            selectedScore: 1,
            candidateScores: [1]
        )
        return FoodSubjectExtraction(
            subject: try PhotoSubjectBuilder.build(photo: photo, segmentation: segmentation),
            visionSubjectImage: photo.data
        )
    }

    func currentCoordinateDiagnostics() async -> FoodSubjectCoordinateDiagnostics? {
        coordinateDiagnostics
    }

    func discard() async {
        discardCount += 1
        coordinateDiagnostics = nil
        await preparer.discard()
    }

    private func makeMaskPNG(alpha: Data, size: PixelSize) throws -> Data {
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
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            throw FoodSubjectExtractionError.outputEncodingFailed
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw FoodSubjectExtractionError.outputEncodingFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FoodSubjectExtractionError.outputEncodingFailed
        }
        return output as Data
    }
}
#endif
