/**
 * [INPUT]: 依赖透明图裁切、派生成品缓存和账号媒体索引。
 * [OUTPUT]: 验证透明边距、原图贴纸成品门控、成品落盘、缓存键及淘汰保护。
 * [POS]: 覆盖 Story 6.6 的端侧媒体约束。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import ImageIO
import Testing
import UIKit
@testable import Bita

@MainActor
struct Story66MediaTests {
    @Test func cropKeepsVisiblePixelsAndThreePixelMargin() throws {
        let image = try #require(foreground().cgImage)
        let trimmed = AlphaTightCropper.crop(image)
        #expect(trimmed.width == 16)
        #expect(trimmed.height == 13)
        let mask = try #require(CGContext(data: nil, width: trimmed.width, height: trimmed.height,
            bitsPerComponent: 8, bytesPerRow: trimmed.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        mask.draw(trimmed, in: CGRect(x: 0, y: 0, width: trimmed.width, height: trimmed.height))
        let pixels = try #require(mask.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<trimmed.height {
            for x in 0..<trimmed.width {
                let visible = (3..<13).contains(x) && (3..<10).contains(y)
                #expect(pixels[y * mask.bytesPerRow + x * 4 + 3] == (visible ? 255 : 0))
            }
        }
    }

    @Test func platedImageIsOnlyAvailableAfterCompleteComposition() async throws {
        let fixture = try MediaTestDirectory()
        let source = fixture.layout.mealImages.appending(path: "food.png")
        try #require(foreground().pngData()).write(to: source)
        let vessel = try #require(PlateTemplate.options.first)
        let id = UUID()
        let placement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 0)
        let rotated = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: 15)
        let request = try #require(PlatedArtworkRequest(id: id, vesselID: vessel.id, placement: placement,
            foodPath: nil, localURL: source, descriptor: nil))
        let update = try #require(PlatedArtworkRequest(id: id, vesselID: vessel.id, placement: rotated,
            foodPath: nil, localURL: source, descriptor: nil))
        let directory = fixture.layout.derivedDisplayDirectory
        let cache = DerivedDisplayCache(directory: directory)
        #expect(request.key != update.key)
        #expect(cache.image(for: request) == nil)
        _ = try await cache.load(request, download: nil)
        #expect(cache.image(for: request) != nil)
        #expect(cache.image(for: update) == nil)
        let first = try Data(contentsOf: directory.appending(path: "\(request.key).png"))
        _ = try await cache.load(update, download: nil)
        let next = try Data(contentsOf: directory.appending(path: "\(update.key).png"))
        #expect(first != next)
        try FileManager.default.removeItem(at: source)
        cache.close()
        #expect(cache.image(for: request) == nil)
        let reopened = DerivedDisplayCache(directory: directory)
        #expect(try await reopened.load(request, download: nil).size.width > 0)
        do {
            _ = try await cache.load(request, download: nil)
            Issue.record("关闭账号后仍返回成品图")
        } catch is CancellationError {}
    }

    @Test func originalStickerCacheKeysTrackTheSource() throws {
        let fixture = try MediaTestDirectory()
        let file = try fixture.png()
        let sameFile = file.deletingLastPathComponent().appending(path: "./fixture.png")
        let initial = try #require(OriginalStickerRequest(localURL: file))
        let reconstructed = try #require(OriginalStickerRequest(localURL: sameFile))
        #expect(initial.key == reconstructed.key)

        let asset = UUID()
        let withFile = try #require(OriginalStickerRequest(localURL: file, assetID: asset))
        let withoutFile = try #require(OriginalStickerRequest(localURL: nil, assetID: asset))
        #expect(withFile.key == withoutFile.key)
        #expect(withFile.key != initial.key)
        #expect(withFile.key.count == 64)

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 123)], ofItemAtPath: file.path)
        let replaced = try #require(OriginalStickerRequest(localURL: file))
        #expect(initial.key != replaced.key)
    }

    @Test func originalStickerGateUsesTheCompleteBitmapAndReopensFromDisk() async throws {
        let fixture = try MediaTestDirectory()
        let file = fixture.layout.mealImages.appending(path: "original.png")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 160), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 200, height: 160))
        }
        let photoBytes = try #require(photo.pngData())
        let id = UUID()
        let request = try #require(OriginalStickerRequest(localURL: file, assetID: id))
        let other = try #require(OriginalStickerRequest(localURL: file, assetID: UUID()))
        let directory = fixture.layout.derivedDisplayDirectory
        let cache = DerivedDisplayCache(directory: directory)
        #expect(DerivedArtworkImage.visibleArtwork(for: request, cache: cache, rendered: nil) == nil)

        await #expect(throws: (any Error).self) {
            try await cache.load(request, download: nil)
        }
        #expect(DerivedArtworkImage.visibleArtwork(for: request, cache: cache, rendered: nil) == nil)
        try photoBytes.write(to: file)
        let composited = try await cache.load(request, download: nil)
        let visible = try #require(DerivedArtworkImage.visibleArtwork(for: request, cache: cache, rendered: nil))
        #expect(visible.image === composited)
        #expect(DerivedArtworkImage.visibleArtwork(for: other, cache: cache, rendered: visible) == nil)

        let output = directory.appending(path: "\(request.key).png")
        let persisted = try Data(contentsOf: output)
        let bitmap = try #require(UIImage(data: persisted)?.cgImage)
        try checkOriginalStickerLayers(bitmap)
        try FileManager.default.removeItem(at: file)
        cache.close()
        #expect(DerivedArtworkImage.visibleArtwork(for: request, cache: cache, rendered: visible) == nil)

        let reopened = DerivedDisplayCache(directory: directory)
        let withoutSource = try #require(OriginalStickerRequest(localURL: nil, assetID: id))
        let reopenedImage = try await reopened.load(withoutSource, download: nil)
        #expect(DerivedArtworkImage.visibleArtwork(for: withoutSource, cache: reopened, rendered: nil)?.image === reopenedImage)
        #expect(try Data(contentsOf: output) == persisted)
    }

    private func checkOriginalStickerLayers(_ bitmap: CGImage) throws {
        let context = try #require(CGContext(data: nil, width: bitmap.width, height: bitmap.height,
            bitsPerComponent: 8, bytesPerRow: bitmap.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func pixel(x: Int, y: Int) -> [UInt8] {
            let offset = y * context.bytesPerRow + x * 4
            return Array(UnsafeBufferPointer(start: bytes + offset, count: 4))
        }
        let center = pixel(x: bitmap.width / 2, y: bitmap.height / 2)
        // 紧致裁切后左边缘为 3px 透明安全边距，紧接着是模切白纸边。
        let paperX = AlphaTightCropper.defaultMargin + 3
        let paper = pixel(x: paperX, y: bitmap.height / 2)
        let corner = pixel(x: 0, y: 0)
        #expect(center[0] < 10 && center[2] > 245 && center[3] == 255)
        #expect(paper[0] > 245 && paper[1] > 245 && paper[3] == 255)
        #expect(corner[3] == 0)
        let centerColumn = (0..<bitmap.height).map { pixel(x: bitmap.width / 2, y: $0) }
        #expect(centerColumn.first?[3] == 0)
        #expect(centerColumn.last?[3] == 0)
    }

    @Test func allStickerExportsShareTightTrimmedGeometryAndAreIdempotent() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let subject = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 160), format: format).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 160, height: 160))
        }
        let source = try #require(subject.cgImage)

        let platedSticker = try DieCutStickerRenderer.renderTightlyTrimmedSticker(source, appearance: .foodDieCut)
        let originalSticker = try DieCutStickerRenderer.renderOriginalPhoto(source)
        let multiCaptureSticker = try #require(MealMultiCaptureViewModel.renderTightSticker(from: source)?.cgImage)

        for export in [platedSticker, originalSticker, multiCaptureSticker] {
            let recropped = AlphaTightCropper.crop(export)
            #expect(recropped.width == export.width)
            #expect(recropped.height == export.height)
        }
        #expect(platedSticker.width == multiCaptureSticker.width)
        #expect(platedSticker.height == multiCaptureSticker.height)
    }

    @Test func encodedEdibleDownloadsOnceAndKeepsItsMIMEAndHash() async throws {
        let sender = try MediaTestDirectory()
        let source = try sender.png(width: 64, height: 48)
        let api = FakeMediaAPI()
        let upload = MediaUploadCoordinator(layout: sender.layout, api: api, transfer: FakeObjectStorageTransferClient())
        defer { upload.close() }
        let id = UUID()
        try upload.enqueue(ownerEntityType: .meal, ownerEntityId: id, role: .edible,
            localFileName: source.lastPathComponent)
        for _ in 0..<200 where upload.items.first?.state != .ready {
            try await Task.sleep(for: .milliseconds(10))
        }
        let asset = try #require(upload.items.first?.assetId)
        let sent = try #require(await api.uploadRequests.first)
        let bytes = try Data(contentsOf: source)
        #expect(sent.mimeType == .heic || sent.mimeType == .png)
        #expect(sent.sha256 == digest(bytes))
        let receiver = try MediaTestDirectory()
        let signed = FakeMediaAPI(download: { ids, _ in
            .init(items: ids.map {
                .ok(assetId: $0, url: URL(string: "https://objects.example.test/artwork")!,
                    expiresAt: .now.addingTimeInterval(600), mimeType: sent.mimeType, byteSize: bytes.count,
                    width: sent.width, height: sent.height, sha256: sent.sha256)
            })
        })
        let transfer = FakeObjectStorageTransferClient(download: { _, _ in bytes })
        let download = MediaDownloadCoordinator(layout: receiver.layout, api: signed, transfer: transfer)
        defer { download.close() }
        let descriptor = MediaDownloadDescriptor(assetId: asset, role: .edible, expectedSha256: sent.sha256,
            expectedByteSize: bytes.count, mimeType: sent.mimeType, preferredFileName: nil)
        let file = try await download.ensureLocalFile(for: descriptor, priority: .high)
        #expect(file.pathExtension == sent.mimeType.fileExtension)
        #expect(try hasAlpha(file))
        #expect(try MediaFileDigest.sha256(of: file) == sent.sha256)
        let cache = DerivedDisplayCache(directory: receiver.layout.derivedDisplayDirectory)
        let vessel = try #require(PlateTemplate.options.first)
        for angle in [0.0, 45] {
            let placement = PlatePlacement(foodScale: 1, offsetX: 0, offsetY: 0, plateAngle: angle)
            let request = try #require(PlatedArtworkRequest(id: id, vesselID: vessel.id, placement: placement,
                foodPath: nil, localURL: nil, descriptor: descriptor))
            _ = try await cache.load(request, download: download)
        }
        #expect(await transfer.downloads.count == 1)
    }

    @Test func quotaProtectsPendingSyncAndUploads() throws {
        let fixture = try MediaTestDirectory()
        let index = AccountMediaCacheIndex(layout: fixture.layout)
        let now = Date(timeIntervalSince1970: 100)
        let names = ["old.heic", "recent.heic", "pending.heic", "upload.heic", "unsynced.png"]
        let ids = names.map { _ in UUID() }
        let bytes = Data(repeating: 7, count: 20)
        for (position, name) in names.enumerated() {
            let file = try #require(fixture.layout.mediaFileURL(named: name))
            try bytes.write(to: file)
            guard name != "unsynced.png" else { continue }
            let asset = position == 0 ? ids[1] : ids[position]
            try index.record(assetId: asset, entry: .init(fileName: name, sha256: name,
                byteSize: bytes.count, mimeType: .heic))
        }
        let display = MediaDownloadDescriptor(assetId: ids[1], role: .display, expectedSha256: "recent.heic",
            expectedByteSize: bytes.count, mimeType: .heic, preferredFileName: nil)
        #expect(try index.lookup(display)?.lastPathComponent == "recent.heic")
        let pending = FileAccountPendingSyncStore(applicationSupport: fixture.support)
        let mutation = PendingSyncMutation(entityId: UUID(), operation: .upsert, baseRevision: 0,
            recipeMediaPaths: [.edible: "MealImages/pending.heic"])
        try pending.save([mutation], for: "media-test")
        try fixture.queue.save([.init(ownerEntityType: .meal, ownerEntityId: UUID(), role: .edible,
            localFileName: "upload.heic")])
        let directory = fixture.layout.derivedDisplayDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let derived = directory.appending(path: "old.png")
        try bytes.write(to: derived)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: derived.path)
        try index.evictColdFiles(userId: "media-test", protectedFileNames: [], byteLimit: 60)
        #expect(!FileManager.default.fileExists(atPath: derived.path))
        for name in names {
            let file = try #require(fixture.layout.mediaFileURL(named: name))
            #expect(FileManager.default.fileExists(atPath: file.path) == (name != "old.heic"))
        }
        #expect(try AccountMediaCacheIndex(layout: fixture.layout).lookup(display) != nil)
    }

    @Test(arguments: [MediaPurpose.original, .display, .edible])
    func mealSyncKeepsOnlyTheDisplaySource(role: MediaPurpose) throws {
        let fixture = try MediaTestDirectory()
        let store = try SwiftDataMealPhotoStore(inMemory: true, imageDirectory: fixture.layout.mealImages)
        let meal = MealRecord(mealDate: .now)
        meal.recognitionInputRole = role == .original ? "original" : "foreground"
        for imageRole in ["original", "display", "edible", "crop", "vision_sticker", "foreground"] {
            let image = MealImageRecord(role: imageRole, fileName: "\(imageRole).png")
            image.mediaAssetID = UUID()
            meal.images.append(image)
        }
        let recognition = ObjectRecognition(name: "食物", edible: true, language: nil, isPlatable: false)
        let state = MealPlatingRecord(recognition: recognition,
            vesselID: role == .edible ? PlateTemplate.options.first?.id : nil)
        let stored = MealRecognitionRecord(payload: try JSONEncoder().encode(state))
        stored.kind = "mealPhotoPlating"
        meal.recognitions.append(stored)
        store.context.insert(meal)
        try store.context.save()
        let payload = try #require(try store.mealSyncPayload(for: meal.id))
        #expect(payload.images.map(\.role) == [role.rawValue])
        #expect(payload.plating?.foregroundAssetId == nil)
        #expect(payload.plating?.foregroundRole == nil)
    }

    private func foreground() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 11, y: 5, width: 10, height: 7))
        }
    }
}
