/**
 * [INPUT]: 依赖 Foundation、ImageIO 和 UIKit。
 * [OUTPUT]: 提供 DecodedLocalImage 和 QiShiImagePipeline。
 * [POS]: 合并同路径与尺寸档位的图片解码。文件替换与账号退出撤销缓存和在途解码。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import ImageIO
import os
import UIKit

/// 已完成降采样和显示准备的本地图片产物，避免在视图状态中重复持有原始文件 Data。
struct DecodedLocalImage: Sendable {
    let image: UIImage
    let originalPixelSize: CGSize
    let hasAlpha: Bool
}

private final class CachedLocalImageBox: NSObject {
    let value: DecodedLocalImage
    init(_ value: DecodedLocalImage) {
        self.value = value
    }
}

/// 统一的本地图片降采样、内存缓存与并发去重管线。
final class QiShiImagePipeline: @unchecked Sendable {
    static let shared = QiShiImagePipeline()

    /// 像素分档：提高相近容器尺寸的缓存命中率，同时避免把大图按原分辨率解码进内存。
    private static let pixelBuckets: [Int] = [320, 640, 1024, 1600]

    private struct Flight {
        let id: UUID
        let task: Task<DecodedLocalImage?, Never>
    }

    private enum Lookup {
        case cached(DecodedLocalImage)
        case decoding(Task<DecodedLocalImage?, Never>)
    }

    private struct LockState {
        var inFlight: [String: Flight] = [:]
        var keysByPath: [String: Set<String>] = [:]
    }

    private let cache: NSCache<NSString, CachedLocalImageBox>
    private let lock = OSAllocatedUnfairLock(initialState: LockState())
    private var memoryWarningObserver: NSObjectProtocol?

    init(totalCostLimit: Int? = nil, countLimit: Int = 160) {
        let cache = NSCache<NSString, CachedLocalImageBox>()
        let physicalMemory = Int(min(ProcessInfo.processInfo.physicalMemory, UInt64(Int.max)))
        cache.totalCostLimit = totalCostLimit ?? min(80 * 1024 * 1024, max(32 * 1024 * 1024, physicalMemory / 10))
        cache.countLimit = countLimit
        self.cache = cache

        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.removeAll()
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 将任意像素上限对齐到离散档位；传入 nil 或非正值表示不做降采样上限。
    static func bucketedPixelDimension(for requested: CGFloat?) -> Int {
        guard let requested, requested.isFinite, requested > 0 else { return 0 }
        let ceiling = Int(ceil(requested))
        for bucket in pixelBuckets where ceiling <= bucket {
            return bucket
        }
        return ceiling
    }

    /// 同步查询内存缓存；命中时视图可在首帧直接渲染，消除列表复用闪烁。
    func cachedImage(for url: URL, maxPixelDimension: CGFloat? = nil) -> DecodedLocalImage? {
        let key = cacheKey(for: url, bucket: Self.bucketedPixelDimension(for: maxPixelDimension))
        return cache.object(forKey: key as NSString)?.value
    }

    /// 异步加载并按需降采样本地图片，自动合并同一路径与档位的并发请求。
    func load(url: URL, maxPixelDimension: CGFloat? = nil) async -> DecodedLocalImage? {
        let standardized = url.standardizedFileURL
        let bucket = Self.bucketedPixelDimension(for: maxPixelDimension)
        let key = cacheKey(for: standardized, bucket: bucket)

        let path = standardized.path
        let lookup: Lookup = lock.withLock { state in
            if let hit = cache.object(forKey: key as NSString)?.value {
                return .cached(hit)
            }
            if let existing = state.inFlight[key] {
                return .decoding(existing.task)
            }
            let id = UUID()
            let task = Task.detached(priority: .userInitiated) { [weak self] () -> DecodedLocalImage? in
                guard !Task.isCancelled else { return nil }
                let decoded = Self.decodeImage(at: standardized, maxPixelDimension: bucket)
                guard let self else { return decoded }
                return self.lock.withLock { state in
                    guard state.inFlight[key]?.id == id else { return nil }
                    state.inFlight.removeValue(forKey: key)
                    if let decoded {
                        self.cache.setObject(
                            CachedLocalImageBox(decoded), forKey: key as NSString,
                            cost: Self.bitmapCost(for: decoded.image)
                        )
                    } else {
                        state.keysByPath[path]?.remove(key)
                        if state.keysByPath[path]?.isEmpty == true {
                            state.keysByPath.removeValue(forKey: path)
                        }
                    }
                    return decoded
                }
            }
            state.inFlight[key] = Flight(id: id, task: task)
            state.keysByPath[path, default: []].insert(key)
            return .decoding(task)
        }

        switch lookup {
        case .cached(let image): return image
        case .decoding(let task): return await task.value
        }
    }

    /// 删除或覆盖文件后主动失效该路径下的所有像素档位缓存。
    func invalidate(url: URL) {
        let path = url.standardizedFileURL.path
        lock.withLock { state in
            let keys = state.keysByPath.removeValue(forKey: path) ?? []
            for key in keys {
                state.inFlight.removeValue(forKey: key)?.task.cancel()
                cache.removeObject(forKey: key as NSString)
            }
        }
    }

    /// 清空内存缓存。退出账号时取消在途解码。
    func removeAll(cancelInFlight: Bool = false) {
        lock.withLock { state in
            if cancelInFlight {
                for flight in state.inFlight.values { flight.task.cancel() }
                state.inFlight.removeAll()
            }
            let activeKeys = Set(state.inFlight.keys)
            state.keysByPath = state.keysByPath.compactMapValues { keys in
                let active = keys.intersection(activeKeys)
                return active.isEmpty ? nil : active
            }
            cache.removeAllObjects()
        }
    }

    private func cacheKey(for url: URL, bucket: Int) -> String {
        "\(url.standardizedFileURL.path)|\(bucket)"
    }

    private static func bitmapCost(for image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return max(1, cgImage.bytesPerRow * cgImage.height)
        }
        let width = Int(ceil(image.size.width * image.scale))
        let height = Int(ceil(image.size.height * image.scale))
        return max(1, width * height * 4)
    }

    /// 在后台线程通过 ImageIO 直接降采样解码并准备 GPU 纹理，避免原图全尺寸进内存。
    private static func decodeImage(at url: URL, maxPixelDimension: Int) -> DecodedLocalImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawWidth = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let rawHeight = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let orientedPixelSize: CGSize
        if (5...8).contains(orientation) {
            orientedPixelSize = CGSize(width: rawHeight, height: rawWidth)
        } else {
            orientedPixelSize = CGSize(width: rawWidth, height: rawHeight)
        }

        let largestEdge = max(orientedPixelSize.width, orientedPixelSize.height)
        let shouldDownsample = maxPixelDimension > 0 && largestEdge > CGFloat(maxPixelDimension)

        let cgImage: CGImage?
        if shouldDownsample {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelDimension
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }

        guard let cgImage else { return nil }
        let finalPixelSize = orientedPixelSize.width > 0 && orientedPixelSize.height > 0
            ? orientedPixelSize
            : CGSize(width: cgImage.width, height: cgImage.height)
        let alphaInfo = cgImage.alphaInfo
        let hasAlpha = alphaInfo != .none && alphaInfo != .noneSkipFirst && alphaInfo != .noneSkipLast
        let rawImage = UIImage(cgImage: cgImage, scale: 1, orientation: .up)
        let prepared = rawImage.preparingForDisplay() ?? rawImage
        return DecodedLocalImage(
            image: prepared,
            originalPixelSize: finalPixelSize,
            hasAlpha: hasAlpha
        )
    }
}
