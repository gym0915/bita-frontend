/**
 * [INPUT]: 依赖当前账号图片目录和系统图片编解码。
 * [OUTPUT]: 提供食谱图片路径、共享媒体路径、元数据和本地图片读写。
 * [POS]: 写入实例固定账号目录。原图模式只保存原图。摆盘前景按完整画布保存。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import os
import CoreImage
import ImageIO
import UniformTypeIdentifiers

protocol RecipeImageStoring: Sendable {
    func saveSubject(_ data: Data, bounds: CGRect) async throws -> String
    func savePhoto(_ result: PhotoCaptureResult) async throws -> RecipePhotoPaths
    func saveComposite(_ data: Data) async throws -> String
    func remove(_ path: String) async
    func read(_ path: String) async throws -> Data
}


struct RecipePhotoPaths: Sendable {
    let original: String
    let cropped: String?
    let sticker: String
    var food: String? = nil
    var foreground: String? = nil
    var visionSticker: String? = nil
    var all: [String] { Array(Set([original, sticker] + [cropped, food, foreground, visionSticker].compactMap { $0 })) }
}

/// 引用跨审核和选盘存活；最后一个引用释放后，只清理本次临时贴纸。
final class VisionStickerFile: Sendable {
    let url: URL
    private let store: LocalRecipeImageStore?
    private let path: String?

    init(url: URL, store: LocalRecipeImageStore? = nil, path: String? = nil) {
        self.url = url
        self.store = store
        self.path = path
    }

    deinit {
        if let store, let path {
            Task { await store.remove(path) }
        }
    }
}

/// 与永久菜品图片分目录，提取期间落盘不修改数据库。
actor VisionStickerStore {
    static let shared = VisionStickerStore()
    private let directory = URL.cachesDirectory.appendingPathComponent("VisionStickerSessions", isDirectory: true)

    func save(_ image: Data, bounds: CGRect) async throws -> VisionStickerFile {
        let store = LocalRecipeImageStore(directory: directory)
        let path = try await store.saveSubject(image, bounds: bounds)
        return VisionStickerFile(url: directory.appendingPathComponent(path), store: store, path: path)
    }

    func saveRendered(_ pngData: Data) async throws -> VisionStickerFile {
        let store = LocalRecipeImageStore(directory: directory)
        let path = try await store.savePreRenderedSticker(pngData)
        return VisionStickerFile(url: directory.appendingPathComponent(path), store: store, path: path)
    }

}

enum RecipeImageReference {
    private static let fallbackDirectory = URL.applicationSupportDirectory.appending(path: "RecipeImages", directoryHint: .isDirectory)
    private static let activeDirectory = OSAllocatedUnfairLock<URL?>(initialState: nil)

    static var defaultDirectory: URL {
        activeDirectory.withLock { $0 ?? fallbackDirectory }
    }

    static func setActiveDirectory(_ directory: URL?) {
        activeDirectory.withLock { $0 = directory }
    }

    static func sharedMediaPath(for fileName: String) -> String { "MealImages/\(fileName)" }

    static func sharedMediaFileName(for path: String) -> String? {
        let prefix = "MealImages/"
        guard path.hasPrefix(prefix) else { return nil }
        let name = String(path.dropFirst(prefix.count))
        guard !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\"), !name.contains("\0") else { return nil }
        return name
    }

    static func url(for path: String, directory: URL? = nil) -> URL {
        let active = activeDirectory.withLock { $0 }
        let directory = directory ?? active ?? fallbackDirectory
        let name = URL(fileURLWithPath: path).lastPathComponent
        if directory.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Accounts" {
            if let sharedName = sharedMediaFileName(for: path) {
                return directory.deletingLastPathComponent().appending(path: sharedMediaPath(for: sharedName))
            }
            return directory.appending(path: name == "." || name == ".." || name == "/" ? "" : name)
        }
        // 历史绝对路径仅重定位本服务管理的 UUID 图片，其他来源保持原路径。
        if UUID(uuidString: URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent) != nil,
           !path.hasPrefix("/") || path.contains("/RecipeImages/") {
            return directory.appendingPathComponent(name)
        }
        return URL(fileURLWithPath: path)
    }

    static func removeLocalImage(_ path: String, directory: URL) {
        let url = url(for: path, directory: directory).standardizedFileURL
        guard url.deletingLastPathComponent() == directory.standardizedFileURL,
              UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil else { return }
        try? FileManager.default.removeItem(at: url)
        AppImagePipeline.shared.invalidate(url: url)
    }
}

/// 只读取图片元数据，供列表在解码前预留稳定的布局空间。
enum RecipeImageMetadata {
    nonisolated static func aspectRatios(
        paths: [String], directory: URL = RecipeImageReference.defaultDirectory
    ) -> [String: CGFloat] {
        paths.reduce(into: [:]) { result, path in
            // 只读取文件头中的尺寸和 EXIF 方向，不在首页布局阶段解码整张照片。
            let url = RecipeImageReference.url(for: path, directory: directory)
            guard FileManager.default.fileExists(atPath: url.path),
                  let source = CGImageSourceCreateWithURL(url as CFURL,
                                                         [kCGImageSourceShouldCache: false] as CFDictionary),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.doubleValue > 0, height.doubleValue > 0 else { return }
            let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            result[path] = (5...8).contains(orientation)
                ? CGFloat(height.doubleValue / width.doubleValue)
                : CGFloat(width.doubleValue / height.doubleValue)
        }
    }
}

enum RecipeImageError: Error { case invalidSubject, sourceMissing }

/// PNG 编码和文件操作在独立 actor 执行；数据库只保留文件引用。
actor LocalRecipeImageStore: RecipeImageStoring {
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? RecipeImageReference.defaultDirectory
    }

    func savePhoto(_ result: PhotoCaptureResult) throws -> RecipePhotoPaths {
        guard result.usesOriginalDisplay || result.subject != nil || result.compositedImage != nil || result.visionSticker != nil else { throw RecipeImageError.invalidSubject }
        var saved: [String] = []
        do {
            let original = try saveSource(result.originalData)
            saved.append(original)
            if result.usesOriginalDisplay {
                try Task.checkCancellation()
                return RecipePhotoPaths(original: original, cropped: nil, sticker: original)
            }
            if !result.isPlatable {
                guard result.vesselID == nil, result.platePlacement == nil else { throw RecipeImageError.invalidSubject }
                let foreground = try result.subject.map { try saveForeground($0.image) }
                if let foreground { saved.append(foreground) }
                let sticker: String
                let styledPath: String?
                if let visionSticker = result.visionSticker {
                    sticker = try saveSource(Data(contentsOf: visionSticker.url))
                    saved.append(sticker)
                    styledPath = sticker
                } else if let foreground {
                    sticker = foreground
                    styledPath = nil
                } else {
                    throw RecipeImageError.invalidSubject
                }
                try Task.checkCancellation()
                return RecipePhotoPaths(original: original, cropped: foreground, sticker: sticker,
                                        foreground: foreground, visionSticker: styledPath)
            }
            let cropped = try saveSource(result.workingImage)
            saved.append(cropped)
            let foreground = try result.subject.map { try saveForeground($0.image) }
            if let foreground { saved.append(foreground) }
            let sticker: String
            if let composite = result.compositedImage {
                sticker = try saveSource(composite)
            } else if let visionSticker = result.visionSticker {
                sticker = try saveSource(Data(contentsOf: visionSticker.url))
            } else if let subject = result.subject {
                // 未经过选盘的透明主体也保持原 alpha，不在持久化时偷偷变成贴纸。
                sticker = try saveSource(subject.image)
            } else {
                throw RecipeImageError.invalidSubject
            }
            saved.append(sticker)
            var visionSticker: String?
            if let file = result.visionSticker {
                if result.compositedImage == nil && result.selectedOriginalSticker == nil {
                    visionSticker = sticker
                } else {
                    let path = try saveSource(Data(contentsOf: file.url))
                    visionSticker = path
                    saved.append(path)
                }
            }
            var food: String?
            if result.platePlacement != nil {
                let foodData = result.editableFoodImage
                    ?? result.subject.flatMap { PlateImageComposer.croppedFood($0)?.pngData() }
                guard let foodData else { throw RecipeImageError.invalidSubject }
                let foodPath = try saveSource(foodData)
                food = foodPath
                saved.append(foodPath)
            }
            try Task.checkCancellation()
            return RecipePhotoPaths(original: original, cropped: cropped, sticker: sticker, food: food, foreground: foreground, visionSticker: visionSticker)
        } catch {
            for path in saved { remove(path) }
            throw error
        }
    }

    func saveComposite(_ data: Data) throws -> String { try saveSource(data) }

    func read(_ path: String) async throws -> Data {
        try Data(contentsOf: RecipeImageReference.url(for: path, directory: directory))
    }

    private func saveForeground(_ data: Data) throws -> String {
        let path = try saveSource(data)
        let url = directory.appending(path: path)
        do {
            let result = try MediaImageNormalizer().normalizeForegroundForStorage(at: url)
            let renamed = url.deletingPathExtension().appendingPathExtension(result.mimeType.fileExtension)
            if renamed != url { try FileManager.default.moveItem(at: url, to: renamed) }
            return renamed.lastPathComponent
        } catch {
            remove(path)
            throw error
        }
    }

    private func saveSource(_ data: Data) throws -> String {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
              let type = CGImageSourceGetType(source),
              let suffix = UTType(type as String)?.preferredFilenameExtension else { throw RecipeImageError.invalidSubject }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix)
        do {
            let timing = AppLogInterval(.subjectImage, "图片文件保存")
            defer { timing.end() }
            try data.write(to: url, options: .atomic)
        }
        return url.lastPathComponent
    }

    func savePreRenderedSticker(_ data: Data) throws -> String {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        try data.write(to: url, options: .atomic)
        return url.lastPathComponent
    }

    func saveSubject(_ data: Data, bounds: CGRect) async throws -> String {
        let raw = try Self.renderSubject(data, bounds: bounds)
        guard let source = CGImageSourceCreateWithData(raw as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw RecipeImageError.invalidSubject }
        let rendered: CGImage
        do {
            let timing = AppLogInterval(.subjectImage, "贴纸描边与合成")
            defer { timing.end() }
            rendered = AlphaTightCropper.crop(try await StickerImageRenderer.render(image))
        }
        try Task.checkCancellation()
        let output = NSMutableData()
        do {
            let timing = AppLogInterval(.subjectImage, "贴纸 PNG 编码")
            defer { timing.end() }
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
                throw RecipeImageError.invalidSubject
            }
            CGImageDestinationAddImage(destination, rendered, nil)
            guard CGImageDestinationFinalize(destination) else { throw RecipeImageError.invalidSubject }
        }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        do {
            let timing = AppLogInterval(.subjectImage, "贴纸文件保存")
            defer { timing.end() }
            try (output as Data).write(to: url, options: .atomic)
        }
        return url.lastPathComponent
    }

    /// 主体和白边贴纸共用画布几何，移动后切换样式时不会跳位。
    nonisolated static func renderSubject(_ data: Data, bounds: CGRect) throws -> Data {
        let timing = AppLogInterval(.subjectImage, "主体裁切与转换（含 PNG 编码）")
        defer { timing.end() }
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw RecipeImageError.invalidSubject
        }
        guard let layout = StickerSubjectLayout(imageSize: CGSize(width: image.width, height: image.height), bounds: bounds) else {
            throw RecipeImageError.invalidSubject
        }
        let subjectRect = layout.crop
        let outputExtent = CGRect(origin: .zero, size: layout.canvas)
        let coreImageCrop = CGRect(x: subjectRect.minX,
                                   y: CGFloat(image.height) - subjectRect.maxY,
                                   width: subjectRect.width, height: subjectRect.height)
        let subject = CIImage(cgImage: image).cropped(to: coreImageCrop).transformed(by: CGAffineTransform(
            translationX: (outputExtent.width - subjectRect.width) / 2 - coreImageCrop.minX,
            y: (outputExtent.height - subjectRect.height) / 2 - coreImageCrop.minY))
        let transparent = CIImage(color: .clear).cropped(to: outputExtent)
        let positioned = subject.composited(over: transparent)
        guard let result = CIContext().createCGImage(positioned, from: outputExtent) else { throw RecipeImageError.invalidSubject }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw RecipeImageError.invalidSubject
        }
        do {
            let encoding = AppLogInterval(.subjectImage, "裁切主体 PNG 编码")
            defer { encoding.end() }
            CGImageDestinationAddImage(destination, result, nil)
            guard CGImageDestinationFinalize(destination) else { throw RecipeImageError.invalidSubject }
        }
        try Task.checkCancellation()
        return output as Data
    }

    func remove(_ path: String) {
        RecipeImageReference.removeLocalImage(path, directory: directory)
    }
}

/// 提取审核与持久化共用同一完整白色底图算法，避免轮廓环透底。
enum RecipeStickerBacking {
    static func make(mask: CIImage, extent: CGRect) -> CIImage {
        // 白边随画布同比缩放，先柔化细碎轮廓，主体本身不做模糊处理。
        let radius = max(extent.width, extent.height) / 32
        let smooth = mask.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": radius / 2])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 8, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 8, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 8, w: 0),
                "inputBiasVector": CIVector(x: -3.5, y: -3.5, z: -3.5, w: 0)
            ])
            .applyingFilter("CIColorClamp")
        // 单层白色底图避免灰色轮廓线；扩边后轻微柔化锯齿。
        let expanded = smooth.applyingFilter("CIMorphologyMaximum", parameters: ["inputRadius": radius])
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": max(0.5, radius / 8)])
        return colored(expanded, red: 1, green: 1, blue: 1).cropped(to: extent)
    }

    private static func colored(_ mask: CIImage, red: CGFloat, green: CGFloat, blue: CGFloat) -> CIImage {
        mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: red, y: green, z: blue, w: 0)
        ])
    }
}



extension RecipeImageStoring {
    func removeImages(of recipe: Recipe) async {
        for path in recipe.imagePaths { await remove(path) }
    }
}
