/**
 * [INPUT]: 依赖场景状态、账号目录、媒体下载、原图贴纸渲染器和盘图合成器。
 * [OUTPUT]: 提供原图和盘图请求、完整成品缓存、共用显示门控和成品就绪回调。
 * [POS]: 合并同键合成请求。成品落盘并完成解码后更新界面。回到前台时重试未完成的请求。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CryptoKit
import ImageIO
import SwiftUI
import UIKit

protocol DerivedArtworkRequest: Sendable {
    var key: String { get }
    var localURL: URL? { get }
    var descriptor: MediaDownloadDescriptor? { get }
    var sourceData: Data? { get }
    var transitionSourceKey: String? { get }

    func compose(source: Data) async throws -> Data
}

extension DerivedArtworkRequest {
    var sourceData: Data? { nil }
    var transitionSourceKey: String? { nil }
}

struct OriginalStickerRequest: DerivedArtworkRequest {
    private static let composerVersion = "3"
    let key: String
    let localURL: URL?
    let descriptor: MediaDownloadDescriptor?
    let sourceData: Data?

    init?(localURL: URL?, assetID: UUID? = nil, descriptor: MediaDownloadDescriptor? = nil) {
        let sourceKey: String
        if let id = descriptor?.assetId ?? assetID {
            sourceKey = id.uuidString
        } else if let url = localURL?.standardizedFileURL,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let modified = attributes[.modificationDate] as? Date,
                  let size = attributes[.size] as? NSNumber {
            sourceKey = "\(url.path)|\(modified.timeIntervalSinceReferenceDate)|\(size)"
        } else {
            return nil
        }
        self.init(sourceKey: sourceKey, localURL: localURL, descriptor: descriptor, sourceData: nil)
    }

    init(captureData: Data) {
        self.init(sourceKey: artworkDigest(captureData), localURL: nil, descriptor: nil, sourceData: captureData)
    }

    private init(sourceKey: String, localURL: URL?, descriptor: MediaDownloadDescriptor?, sourceData: Data?) {
        key = artworkDigest(Data("\(sourceKey)|originalSticker|\(Self.composerVersion)".utf8))
        self.localURL = localURL
        self.descriptor = descriptor
        self.sourceData = sourceData
    }

    @concurrent func compose(source data: Data) async throws -> Data {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw PlateCompositionError.invalidImage
        }
        try Task.checkCancellation()
        let sticker = try StickerImageRenderer.renderOriginalPhoto(photo)
        try Task.checkCancellation()
        guard let png = UIImage(cgImage: sticker).pngData() else { throw PlateCompositionError.invalidImage }
        return png
    }
}

private func artworkDigest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

struct PlatedArtworkRequest: Equatable, DerivedArtworkRequest {
    let recipeID: UUID
    let selection: PlateSelection
    let foodPath: String?
    let localURL: URL?
    let descriptor: MediaDownloadDescriptor?

    init?(id: UUID, vesselID: String?, placement: PlatePlacement?, foodPath: String?,
          localURL: URL?, descriptor: MediaDownloadDescriptor?) {
        guard let vesselID, let vessel = PlateTemplate.resolve(id: vesselID),
              localURL != nil || descriptor != nil else { return nil }
        recipeID = id
        selection = placement.map { PlateSelection(template: vessel, placement: $0) } ?? PlateSelection(template: vessel)
        self.foodPath = foodPath
        self.localURL = localURL
        self.descriptor = descriptor
    }

    var sourceKey: String { descriptor?.assetId.uuidString ?? localURL?.path ?? "" }

    var transitionSourceKey: String? { sourceKey }

    var key: String {
        let placement = selection.placement
        let parameters = [placement.offsetX, placement.offsetY, placement.foodScale, placement.plateAngle].map {
            let value: Double = abs($0) < 0.0000005 ? 0 : $0
            return String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        var components = [sourceKey, selection.template.id] + parameters + ["3"]
        if let sha = selection.template.sha256, !sha.isEmpty {
            components.append(sha)
        } else if selection.template.isRemote {
            components.append(selection.template.imageUrl)
        }
        let value = components.joined(separator: "|")
        return artworkDigest(Data(value.utf8))
    }

    func compose(source: Data) async throws -> Data {
        try await compose(food: source)
    }

    func compose(food: Data) async throws -> Data {
        var photo = PhotoCaptureResult(id: UUID(), originalData: Data(), workingImage: Data())
        photo.editableFoodImage = food
        return try await PlateImageComposer().compose(photo, selection: selection)
    }
}

@MainActor
@Observable
final class DerivedDisplayCache {
    @ObservationIgnored private let entries = NSCache<NSString, UIImage>()
    @ObservationIgnored private var tasks: [String: Task<UIImage, Error>] = [:]
    private let directory: URL?
    private(set) var closed = false
    @ObservationIgnored var onDiskWrite: (() -> Void)?

    init(directory: URL? = nil) {
        self.directory = directory
        entries.countLimit = 12
        entries.totalCostLimit = 32 * 1024 * 1024
    }

    func image(for request: (any DerivedArtworkRequest)?) -> UIImage? {
        guard !closed, let request else { return nil }
        return entries.object(forKey: request.key as NSString)
    }

    func seed(_ data: Data, for request: any DerivedArtworkRequest) async {
        guard !closed else { return }
        guard let image = await Self.prepareImage(data) else { return }
        guard !closed else { return }
        let key = request.key
        remember(image, key: key)
        if let output = directory?.appending(path: "\(key).png") {
            try? await Self.write(data, to: output)
            onDiskWrite?()
        }
    }

    func load(_ request: any DerivedArtworkRequest, download: MediaDownloadCoordinator?) async throws -> UIImage {
        guard !closed else { throw CancellationError() }
        let key = request.key
        let output = directory?.appending(path: "\(key).png")
        if let image = image(for: request) {
            if let output { await Self.touch(output) }
            try Task.checkCancellation()
            guard !closed else { throw CancellationError() }
            return image
        }
        if let task = tasks[key] { return try await task.value }
        let task = Task { [self] in
            defer { tasks[key] = nil }
            if let output, let image = await Self.readImage(at: output) {
                try Task.checkCancellation()
                await Self.touch(output)
                try Task.checkCancellation()
                remember(image, key: key)
                return image
            }

            let data: Data
            if let source = request.sourceData {
                data = source
            } else {
                let file: URL
                if let descriptor = request.descriptor, let download {
                    file = try await download.ensureLocalFile(for: descriptor, priority: .high)
                } else if let localURL = request.localURL {
                    file = localURL
                } else {
                    throw MediaDownloadError.unavailable
                }
                try Task.checkCancellation()
                data = try await Self.read(file)
            }
            try Task.checkCancellation()
            let composite = try await request.compose(source: data)
            try Task.checkCancellation()
            guard let image = await Self.prepareImage(composite) else {
                throw PlateCompositionError.invalidImage
            }
            try Task.checkCancellation()
            if let output {
                try await Self.write(composite, to: output)
                try Task.checkCancellation()
                onDiskWrite?()
            }
            remember(image, key: key)
            return image
        }
        tasks[key] = task
        return try await task.value
    }

    func close() {
        closed = true
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        entries.removeAllObjects()
        onDiskWrite = nil
    }

    private func remember(_ image: UIImage, key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        entries.setObject(image, forKey: key as NSString, cost: cost)
    }

    @concurrent private static func read(_ file: URL) async throws -> Data {
        try Data(contentsOf: file)
    }

    @concurrent private static func readImage(at file: URL) async -> UIImage? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return await prepareImage(data)
    }

    @concurrent private static func prepareImage(_ data: Data) async -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay()
    }

    @concurrent private static func touch(_ file: URL) async {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    }

    @concurrent private static func write(_ data: Data, to file: URL) async throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

struct DerivedArtworkImage: View {
    let request: any DerivedArtworkRequest
    var retry = 0
    var onReady: (() -> Void)?
    var onLoadFailure: () -> Void = {}
    @Environment(DerivedDisplayCache.self) private var cache: DerivedDisplayCache?
    @Environment(MediaDownloadCoordinator.self) private var download: MediaDownloadCoordinator?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundRetry = 0
    @State private var rendered: RenderedArtwork?

    struct RenderedArtwork {
        let key: String
        let transitionSourceKey: String?
        let image: UIImage
    }

    static func visibleArtwork(for request: any DerivedArtworkRequest, cache: DerivedDisplayCache?,
                               rendered: RenderedArtwork?) -> RenderedArtwork? {
        guard let cache, !cache.closed else { return nil }
        if let rendered, rendered.key == request.key { return rendered }
        if let cached = cache.image(for: request) {
            return RenderedArtwork(key: request.key, transitionSourceKey: request.transitionSourceKey, image: cached)
        }
        if let rendered, let source = request.transitionSourceKey, rendered.transitionSourceKey == source {
            return rendered
        }
        return nil
    }

    var body: some View {
        ZStack {
            if let visible = Self.visibleArtwork(for: request, cache: cache, rendered: rendered) {
                Image(uiImage: visible.image).resizable().scaledToFit()
                    .onAppear { onReady?() }
                    .id(visible.key)
                    .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, rendered?.key != request.key else { return }
            foregroundRetry += 1
        }
        .task(id: "\(request.key)|\(retry)|\(foregroundRetry)") {
            guard let cache else { return }
            if let cached = cache.image(for: request) {
                rendered = RenderedArtwork(key: request.key, transitionSourceKey: request.transitionSourceKey, image: cached)
                return
            }
            do {
                let image = try await cache.load(request, download: download)
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: AppMotion.transitionDuration)) {
                    rendered = RenderedArtwork(key: request.key, transitionSourceKey: request.transitionSourceKey, image: image)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                onLoadFailure()
            }
        }
    }
}
