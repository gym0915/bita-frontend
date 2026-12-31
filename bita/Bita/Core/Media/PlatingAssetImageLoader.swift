/**
 * [INPUT]: 依赖 CryptoKit、Foundation、SwiftUI、UIKit、PlatingCatalog 资产源模型与 AppLogger。
 * [OUTPUT]: 提供 PlatingAssetImageVariant、PlatingAssetImageLoader 双源图片加载与磁盘缓存器，以及 PlatingAssetImageView 复用视图。
 * [POS]: 统一解析 asset://、http(s):// 与相对路径摆盘素材（含完整盘、缩略图、素盘与纹理），下架盘按原图地址复用磁盘缓存，列表优先 thumbUrl（回退 imageUrl），摆盘合成使用 imageUrl，磁盘缓存落于 Caches/PlatingAssets/。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CryptoKit
import Foundation
import SwiftUI
import UIKit

enum PlatingAssetImageVariant: String, Sendable {
    case thumb
    case full
    case plain
    case texture
}

private actor PlatingAssetDownloadGate {
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    func run(key: String, operation: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
        if let existing = inFlight[key] {
            return await existing.value
        }
        let task = Task { await operation() }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }
}

/// 摆盘素材双源加载器：asset:// 同步读取 Bundle Assets；http(s):// 或相对路径走内存缓存 + Caches/PlatingAssets/ 磁盘缓存。
final class PlatingAssetImageLoader: @unchecked Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let shared = PlatingAssetImageLoader()

    let cacheDirectory: URL
    let baseURL: URL?
    private let memoryCache: NSCache<NSString, UIImage>
    private let downloadGate = PlatingAssetDownloadGate()
    private let transport: Transport
    private let requestTimeout: TimeInterval

    init(
        cacheDirectory: URL = PlatingAssetImageLoader.defaultCacheDirectory,
        baseURL: URL? = nil,
        requestTimeout: TimeInterval = 20,
        transport: Transport? = nil
    ) {
        self.cacheDirectory = cacheDirectory
        self.baseURL = baseURL
        self.requestTimeout = requestTimeout
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 48 * 1024 * 1024
        self.memoryCache = cache
        if let transport {
            self.transport = transport
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = requestTimeout
            configuration.timeoutIntervalForResource = requestTimeout * 2
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            let session = URLSession(configuration: configuration)
            self.transport = { try await session.data(for: $0) }
        }
    }

    static var defaultCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        return caches.appending(path: "PlatingAssets", directoryHint: .isDirectory)
    }

    // ------------------------------------------------------------------
    // 便捷入口：单盘三图（完整盘 / 缩略图 / 素盘 / 纹理）
    // ------------------------------------------------------------------

    func cachedImage(for template: VesselTemplate, variant: PlatingAssetImageVariant) -> UIImage? {
        guard let spec = targetSpec(for: template, variant: variant) else { return nil }
        return cachedImage(
            urlString: spec.urlString,
            assetID: template.id,
            sha256: spec.sha256,
            variantTag: spec.tag
        )
    }

    func loadImage(for template: VesselTemplate, variant: PlatingAssetImageVariant) async -> UIImage? {
        guard let spec = targetSpec(for: template, variant: variant) else { return nil }
        if let image = await loadImage(
            urlString: spec.urlString,
            assetID: template.id,
            sha256: spec.sha256,
            variantTag: spec.tag,
            isRetired: template.isRetired
        ) {
            return image
        }
        if variant == .thumb, spec.urlString != template.imageUrl {
            return await loadFullImage(for: template)
        }
        return nil
    }

    func loadFullImage(for template: VesselTemplate) async -> UIImage? {
        await loadImage(
            urlString: template.imageUrl,
            assetID: template.id,
            sha256: template.sha256,
            variantTag: PlatingAssetImageVariant.full.rawValue,
            isRetired: template.isRetired
        )
    }

    private func targetSpec(
        for template: VesselTemplate,
        variant: PlatingAssetImageVariant
    ) -> (urlString: String, sha256: String?, tag: String)? {
        switch variant {
        case .full:
            return (template.imageUrl, template.sha256, PlatingAssetImageVariant.full.rawValue)
        case .thumb:
            let preferred = template.effectiveThumbUrl
            let usesFull = preferred == template.imageUrl
            return (
                preferred,
                usesFull ? template.sha256 : nil,
                usesFull ? PlatingAssetImageVariant.full.rawValue : PlatingAssetImageVariant.thumb.rawValue
            )
        case .plain:
            guard let plainURL = template.plainImageUrl else { return nil }
            return (plainURL, template.plainSha256, PlatingAssetImageVariant.plain.rawValue)
        case .texture:
            guard let textureURL = template.textureImageUrl else { return nil }
            return (textureURL, template.textureSha256, PlatingAssetImageVariant.texture.rawValue)
        }
    }

    // ------------------------------------------------------------------
    // 核心解析：同步内存/Bundle 读取 + 异步磁盘/网络加载
    // ------------------------------------------------------------------

    func cachedImage(
        urlString: String,
        assetID: String,
        sha256: String?,
        variantTag: String = PlatingAssetImageVariant.full.rawValue
    ) -> UIImage? {
        guard let source = PlatingAssetSource(rawValue: urlString, baseURL: baseURL) else { return nil }
        switch source {
        case .bundle(let name):
            return UIImage(named: name)
        case .remote(let url):
            let key = Self.cacheFileName(assetID: assetID, url: url, sha256: sha256, variantTag: variantTag)
            return memoryCache.object(forKey: key as NSString)
        }
    }

    func loadImage(
        urlString: String,
        assetID: String,
        sha256: String?,
        variantTag: String = PlatingAssetImageVariant.full.rawValue,
        isRetired: Bool = false
    ) async -> UIImage? {
        guard let source = PlatingAssetSource(rawValue: urlString, baseURL: baseURL) else { return nil }
        switch source {
        case .bundle(let name):
            return UIImage(named: name)
        case .remote(let url):
            let fileName = Self.cacheFileName(assetID: assetID, url: url, sha256: sha256, variantTag: variantTag)
            if let cached = memoryCache.object(forKey: fileName as NSString) {
                return cached
            }
            return await downloadGate.run(key: fileName) { [self] in
                if let cached = memoryCache.object(forKey: fileName as NSString) {
                    return cached
                }
                let fileURL = cacheDirectory.appending(path: fileName, directoryHint: .notDirectory)
                if let diskImage = Self.readDiskImage(at: fileURL) {
                    remember(diskImage, key: fileName)
                    return diskImage
                }
                if isRetired, variantTag == PlatingAssetImageVariant.full.rawValue,
                   let image = retiredFullImage(assetID: assetID, url: url) {
                    remember(image, key: fileName)
                    return image
                }
                return await fetchAndCache(url: url, fileURL: fileURL, cacheKey: fileName)
            }
        }
    }

    // 下架目录只含 URL。按盘子、完整图槽位和 URL 摘要查找带 SHA 的旧文件。
    private func retiredFullImage(assetID: String, url: URL) -> UIImage? {
        let prefix = "\(Self.sanitizePathComponent(assetID))_full_"
        let suffix = "_\(Self.shortSHA256(url.absoluteString)).img"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path) else {
            return nil
        }
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(suffix) {
            if let image = Self.readDiskImage(at: cacheDirectory.appending(path: name)) {
                return image
            }
        }
        return nil
    }

    func diskFileURL(
        urlString: String,
        assetID: String,
        sha256: String?,
        variantTag: String = PlatingAssetImageVariant.full.rawValue
    ) -> URL? {
        guard let url = PlatingAssetSource.remoteURL(from: urlString, baseURL: baseURL) else { return nil }
        let fileName = Self.cacheFileName(assetID: assetID, url: url, sha256: sha256, variantTag: variantTag)
        return cacheDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    func removeMemoryCache() {
        memoryCache.removeAllObjects()
    }

    static func cacheFileName(
        assetID: String,
        url: URL,
        sha256: String?,
        variantTag: String
    ) -> String {
        let safeID = sanitizePathComponent(assetID)
        let safeTag = sanitizePathComponent(variantTag)
        let urlDigest = shortSHA256(url.absoluteString)
        let cleanSha = sha256?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleanSha, !cleanSha.isEmpty {
            let safeSha = sanitizePathComponent(String(cleanSha.prefix(24)))
            return "\(safeID)_\(safeTag)_\(safeSha)_\(urlDigest).img"
        }
        return "\(safeID)_\(safeTag)_\(urlDigest).img"
    }

    private func fetchAndCache(url: URL, fileURL: URL, cacheKey: String) async -> UIImage? {
        var request = URLRequest(
            url: url,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: requestTimeout
        )
        request.httpMethod = "GET"
        do {
            try Task.checkCancellation()
            let (data, response) = try await transport(request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty,
                  let image = UIImage(data: data) else {
                AppLogger.warning(.plating, "云端摆盘素材下载响应无效 url=\(url.absoluteString)")
                return nil
            }
            let prepared = await image.byPreparingForDisplay() ?? image
            try Self.writeDiskCache(data: data, to: fileURL)
            remember(prepared, key: cacheKey)
            return prepared
        } catch is CancellationError {
            return nil
        } catch {
            AppLogger.warning(.plating, "云端摆盘素材下载失败 url=\(url.absoluteString) error=\(AppLogger.describe(error))")
            return nil
        }
    }

    private func remember(_ image: UIImage, key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        memoryCache.setObject(image, forKey: key as NSString, cost: cost)
    }

    private static func readDiskImage(at fileURL: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return nil }
        return UIImage(data: data)
    }

    private static func writeDiskCache(data: Data, to fileURL: URL) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }

    private static func sanitizePathComponent(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let value = String(cleaned)
        return value.isEmpty ? "asset" : String(value.prefix(48))
    }

    private static func shortSHA256(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

/// 列表与详情共用的双源器皿图片视图：asset:// 零延迟渲染，http(s):// 自动走磁盘缓存并支持缩略图回退。
struct PlatingAssetImageView: View {
    let template: VesselTemplate
    let variant: PlatingAssetImageVariant
    var loader: PlatingAssetImageLoader = .shared

    @State private var loadedImage: UIImage?
    @State private var loadedKey: String?

    private var taskKey: String {
        let urlKey: String
        switch variant {
        case .full: urlKey = template.imageUrl
        case .thumb: urlKey = template.effectiveThumbUrl
        case .plain: urlKey = template.plainImageUrl ?? ""
        case .texture: urlKey = template.textureImageUrl ?? ""
        }
        return "\(template.id)|\(variant.rawValue)|\(urlKey)|\(template.sha256 ?? "")|\(template.plainSha256 ?? "")|\(template.textureSha256 ?? "")"
    }

    private var currentImage: UIImage? {
        if loadedKey == taskKey, let loadedImage {
            return loadedImage
        }
        return loader.cachedImage(for: template, variant: variant)
    }

    private var directBundleAssetName: String? {
        switch variant {
        case .full:
            return template.assetName
        case .thumb:
            return template.effectiveThumbUrl == template.imageUrl ? template.assetName : nil
        case .plain:
            return template.plainImageUrl.flatMap(PlatingAssetSource.bundleAssetName(from:))
        case .texture:
            return template.textureImageUrl.flatMap(PlatingAssetSource.bundleAssetName(from:))
        }
    }

    var body: some View {
        Group {
            if let assetName = directBundleAssetName {
                Image(assetName)
                    .resizable()
                    .scaledToFit()
            } else if let image = currentImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                AppImageLoadingSkeleton(isRound: true)
            }
        }
        .task(id: taskKey) {
            guard directBundleAssetName == nil else { return }
            if let cached = loader.cachedImage(for: template, variant: variant) {
                loadedImage = cached
                loadedKey = taskKey
                return
            }
            let image = await loader.loadImage(for: template, variant: variant)
            guard !Task.isCancelled else { return }
            loadedImage = image
            loadedKey = taskKey
        }
    }
}
