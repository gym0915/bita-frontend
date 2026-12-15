/**
 * [INPUT]: 依赖 ImageIO、AlphaTightCropper、CryptoKit 和 QiShiImagePipeline。
 * [OUTPUT]: 提供持久图与前景编码、文件元数据和流式 SHA-256。
 * [POS]: 供保存入库与上传预处理共用。校验候选文件后原子覆写，并刷新本地解码缓存。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MediaImageLimits {
    static let originalMaxLongEdge = 1_280
    static let foregroundMaxLongEdge = 1_280
    static let transparentMaxLongEdge = 1_024
    static let persistentQuality = 0.80
    static let safeTargetMaxBytes = 9_500_000
    static let hardMaxBytes = 10_485_760
    static let stepScaleFactor = 0.80
    static let maxScaleIterations = 6
    static let minLongEdge = 256
    static let maxPixelDimension = 16_384
}

enum MediaPreparationError: LocalizedError, Equatable, Sendable {
    case fileNotFound
    case invalidImage
    case unsupportedMimeType
    case invalidDimensions
    case fileTooLarge(byteSize: Int, maxBytes: Int)
    case oversizedCoordinateLockedAsset
    case fileIO

    var code: String {
        switch self {
        case .fileNotFound: "LOCAL_FILE_NOT_FOUND"
        case .invalidImage: "INVALID_IMAGE"
        case .unsupportedMimeType: "UNSUPPORTED_IMAGE_FORMAT"
        case .invalidDimensions: "INVALID_IMAGE_DIMENSIONS"
        case .fileTooLarge: "IMAGE_TOO_LARGE"
        case .oversizedCoordinateLockedAsset: "OVERSIZED_COORDINATE_LOCKED_ASSET"
        case .fileIO: "LOCAL_FILE_IO"
        }
    }

    var errorDescription: String? {
        switch self {
        case .fileNotFound: "本地图片已丢失"
        case .invalidImage: "无法读取本地图片"
        case .unsupportedMimeType: "图片格式不支持同步"
        case .invalidDimensions: "图片尺寸不符合要求"
        case .fileTooLarge, .oversizedCoordinateLockedAsset: "图片过大无法同步"
        case .fileIO: "无法读写本地图片"
        }
    }
}

struct NormalizedMediaFile: Equatable, Sendable {
    let fileURL: URL
    let mimeType: MediaMimeType
    let byteSize: Int
    let width: Int
    let height: Int
    let sha256: String
    let didMutateFile: Bool
}

struct MediaImageNormalizer: Sendable {
    private let temporaryDirectory: URL?

    init(temporaryDirectory: URL? = nil) {
        self.temporaryDirectory = temporaryDirectory
    }

    func normalizeOriginalForStorage(at fileURL: URL) throws -> NormalizedMediaFile {
        let input = try ImageInput(fileURL)
        if input.mimeType == .jpeg && input.longEdge <= MediaImageLimits.originalMaxLongEdge
            && input.byteSize <= 350_000 {
            return try input.metadata(finalURL: fileURL)
        }
        return try replace(input) { output in
            try encodePersistent(input.thumbnail(longEdge: MediaImageLimits.originalMaxLongEdge),
                                 type: .jpeg, budget: 350_000, to: output)
        }
    }

    func normalizePersistentAlpha(at fileURL: URL) throws -> NormalizedMediaFile {
        let input = try ImageInput(fileURL)
        if input.mimeType == .heic && input.hasAlpha && input.longEdge <= MediaImageLimits.transparentMaxLongEdge
            && input.byteSize <= 250_000 {
            return try input.metadata(finalURL: fileURL)
        }
        let image = AlphaTightCropper.crop(try input.thumbnail(longEdge: input.longEdge))
        return try replace(input) { output in
            do {
                try encodePersistent(image, type: .heic, budget: 250_000, to: output)
                guard try ImageInput(output).hasAlpha else { throw MediaPreparationError.invalidImage }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                QiShiLogger.info(.recipeSync, "透明 HEIC 编码不可用，回退 PNG")
                try encodePersistent(image, type: .png, budget: 250_000, to: output)
            }
        }
    }

    func normalizeForegroundForStorage(at fileURL: URL) throws -> NormalizedMediaFile {
        try normalizePNG(ImageInput(fileURL), maxLongEdge: MediaImageLimits.foregroundMaxLongEdge)
    }

    private func encodePersistent(_ image: CGImage, type: UTType, budget: Int, to output: URL) throws {
        let maxEdge = type == .jpeg ? MediaImageLimits.originalMaxLongEdge : MediaImageLimits.transparentMaxLongEdge
        var edge = min(maxEdge, max(image.width, image.height))
        while true {
            let resized = try resize(image, longEdge: edge, opaque: type == .jpeg)
            try encode(resized, as: type, quality: MediaImageLimits.persistentQuality, to: output)
            let bytes = try localFileSize(output)
            if bytes <= budget { return }
            let next = max(1, Int(Double(edge) * MediaImageLimits.stepScaleFactor))
            guard next < edge else { throw MediaPreparationError.fileTooLarge(byteSize: bytes, maxBytes: budget) }
            edge = next
        }
    }

    private func resize(_ image: CGImage, longEdge: Int, opaque: Bool) throws -> CGImage {
        let factor = min(1, Double(longEdge) / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * factor).rounded()))
        let height = max(1, Int((Double(image.height) * factor).rounded()))
        if !opaque && width == image.width && height == image.height
            && [.first, .last, .premultipliedFirst, .premultipliedLast].contains(image.alphaInfo) { return image }
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: alpha.rawValue) else { throw MediaPreparationError.invalidImage }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if opaque {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(bounds)
        }
        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        guard let result = context.makeImage() else { throw MediaPreparationError.invalidImage }
        return result
    }

    func normalizeTransparentPNGForStorage(at fileURL: URL) throws -> NormalizedMediaFile {
        try normalizePNG(ImageInput(fileURL), maxLongEdge: MediaImageLimits.maxPixelDimension)
    }

    func readCoordinateLockedFile(at fileURL: URL) throws -> NormalizedMediaFile {
        let byteSize = try localFileSize(fileURL)
        guard byteSize <= MediaImageLimits.hardMaxBytes else {
            throw MediaPreparationError.oversizedCoordinateLockedAsset
        }
        let input = try ImageInput(fileURL)
        guard input.mimeType == .png || input.mimeType == .webp,
              input.longEdge <= MediaImageLimits.foregroundMaxLongEdge else {
            throw MediaPreparationError.oversizedCoordinateLockedAsset
        }
        return try input.metadata(finalURL: fileURL)
    }

    private func normalizePNG(_ input: ImageInput, maxLongEdge: Int) throws -> NormalizedMediaFile {
        if input.mimeType == .png && input.fits(maxLongEdge: maxLongEdge) {
            return try input.metadata(finalURL: input.url)
        }

        return try replace(input) { temporaryURL in
            var longEdge = input.longEdge
            var byteSize = input.byteSize
            for iteration in 0..<MediaImageLimits.maxScaleIterations {
                let needsScaling = byteSize > MediaImageLimits.safeTargetMaxBytes
                let nextEdge = min(needsScaling ? steppedEdge(from: longEdge) : longEdge, maxLongEdge)
                if iteration > 0 && nextEdge == longEdge { break }
                longEdge = nextEdge
                try encode(input.thumbnail(longEdge: longEdge), as: .png, to: temporaryURL)
                byteSize = try localFileSize(temporaryURL)
                if byteSize <= MediaImageLimits.safeTargetMaxBytes { return }
            }
            throw MediaPreparationError.fileTooLarge(byteSize: byteSize, maxBytes: MediaImageLimits.safeTargetMaxBytes)
        }
    }

    private func replace(
        _ input: ImageInput,
        encoding: (URL) throws -> Void
    ) throws -> NormalizedMediaFile {
        let manager = FileManager.default
        let directory = temporaryDirectory ?? input.url.deletingLastPathComponent()
        let temporaryURL = directory.appending(path: "normalize-\(UUID().uuidString).part")
        defer { try? manager.removeItem(at: temporaryURL) }

        do {
            try Task.checkCancellation()
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoding(temporaryURL)
            let metadata = try ImageInput(temporaryURL).metadata(finalURL: input.url, mutated: true)
            try Task.checkCancellation()
            _ = try manager.replaceItemAt(input.url, withItemAt: temporaryURL, options: .usingNewMetadataOnly)
            QiShiImagePipeline.shared.invalidate(url: input.url)
            return metadata
        } catch let error as MediaPreparationError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MediaPreparationError.fileIO
        }
    }

    private func steppedEdge(from edge: Int) -> Int {
        min(edge, max(Int(Double(edge) * MediaImageLimits.stepScaleFactor), MediaImageLimits.minLongEdge))
    }

    private func encode(
        _ image: CGImage, as type: UTType, quality: Double? = nil, to output: URL
    ) throws {
        try Task.checkCancellation()
        let manager = FileManager.default
        if manager.fileExists(atPath: output.path) { try manager.removeItem(at: output) }
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw MediaPreparationError.fileIO
        }
        let properties = quality.map { [kCGImageDestinationLossyCompressionQuality: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw MediaPreparationError.fileIO }
    }
}

private struct ImageInput {
    let source: CGImageSource
    let url: URL
    let mimeType: MediaMimeType?
    let byteSize: Int
    let width: Int
    let height: Int
    let hasAlpha: Bool

    var longEdge: Int { max(width, height) }

    init(_ url: URL) throws {
        self.url = url
        byteSize = try localFileSize(url)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw MediaPreparationError.invalidImage
        }
        guard width > 0, height > 0 else { throw MediaPreparationError.invalidDimensions }
        self.source = source
        mimeType = UTType(type as String)?.preferredMIMEType.flatMap(MediaMimeType.init(rawValue:))
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let swapsAxes = (5...8).contains(orientation)
        self.width = swapsAxes ? height : width
        self.height = swapsAxes ? width : height
        hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool ?? false
    }

    func fits(maxLongEdge: Int) -> Bool {
        longEdge <= maxLongEdge && byteSize <= MediaImageLimits.safeTargetMaxBytes
    }

    func thumbnail(longEdge: Int) throws -> CGImage {
        try Task.checkCancellation()
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw MediaPreparationError.invalidImage
        }
        return image
    }

    func metadata(finalURL: URL, mutated: Bool = false) throws -> NormalizedMediaFile {
        guard let mimeType else { throw MediaPreparationError.unsupportedMimeType }
        guard longEdge <= MediaImageLimits.maxPixelDimension else { throw MediaPreparationError.invalidDimensions }
        guard byteSize <= MediaImageLimits.hardMaxBytes else {
            throw MediaPreparationError.fileTooLarge(byteSize: byteSize, maxBytes: MediaImageLimits.hardMaxBytes)
        }
        return try NormalizedMediaFile(
            fileURL: finalURL, mimeType: mimeType, byteSize: byteSize,
            width: width, height: height, sha256: MediaFileDigest.sha256(of: url), didMutateFile: mutated
        )
    }
}

private func localFileSize(_ url: URL) throws -> Int {
    do {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        guard values[.type] as? FileAttributeType == .typeRegular,
              let byteSize = values[.size] as? Int, byteSize > 0 else {
            throw MediaPreparationError.invalidImage
        }
        return byteSize
    } catch let error as MediaPreparationError {
        throw error
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
        throw MediaPreparationError.fileNotFound
    } catch {
        throw MediaPreparationError.fileIO
    }
}

enum MediaFileDigest {
    private static let chunkSize = 64 * 1024

    static func sha256(of url: URL) throws -> String {
        do {
            try Task.checkCancellation()
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            var hash = SHA256()
            while let data = try file.read(upToCount: chunkSize), !data.isEmpty {
                try Task.checkCancellation()
                hash.update(data: data)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw MediaPreparationError.fileNotFound
        } catch {
            throw MediaPreparationError.fileIO
        }
    }
}
