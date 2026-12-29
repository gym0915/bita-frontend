/**
 * [INPUT]: 依赖 PhotoCaptureService、StickerCutoutPipeline、CutoutGate、StickerImageRenderer、PhotosUI、SwiftUI 与 UIKit。
 * [OUTPUT]: 提供 MealCaptureDisplayMode、CutoutSubject、MealCutoutState、CapturedMealDraft 与 MealMultiCaptureViewModel。
 * [POS]: 管理食记多图连拍会话、动态权益上限门控、相册多选与受闸门控制的后台端侧 Vision 静默预抠图管线。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation
import PhotosUI
import SwiftUI
import UIKit

enum MealCaptureDisplayMode: String, Codable, Sendable, Equatable {
    case cutout
    case original
}

/// 连拍路径产出的轻量主体数据（已裁好并经边缘平滑的透明主体 + 归一化边界）。
struct CutoutSubject: @unchecked Sendable, Equatable {
    let image: CGImage
    let bounds: CGRect

    static func == (lhs: CutoutSubject, rhs: CutoutSubject) -> Bool {
        lhs.image === rhs.image && lhs.bounds == rhs.bounds
    }
}

enum MealCutoutState: Equatable {
    case pending
    case ready(image: UIImage, subject: CutoutSubject)
    case failed

    static func == (lhs: MealCutoutState, rhs: MealCutoutState) -> Bool {
        switch (lhs, rhs) {
        case (.pending, .pending), (.failed, .failed):
            return true
        case let (.ready(lImg, lSub), .ready(rImg, rSub)):
            return lImg === rImg && lSub == rSub
        default:
            return false
        }
    }
}

struct CapturedMealDraft: Identifiable {
    let id: UUID
    let capturedAt: Date
    let originalData: Data
    let originalImage: UIImage
    var originalStickerImage: UIImage? = nil
    var cutoutState: MealCutoutState = .pending
    var displayMode: MealCaptureDisplayMode = .original
    var userOverriddenMode: Bool = false

    var cutoutImage: UIImage? {
        if case let .ready(image, _) = cutoutState { return image }
        return nil
    }

    var displayImage: UIImage {
        if displayMode == .cutout, let cutoutImage {
            return cutoutImage
        }
        return originalStickerImage ?? originalImage
    }

    var isCutoutReady: Bool {
        if case .ready = cutoutState { return true }
        return false
    }

    var isCutoutPending: Bool {
        if case .pending = cutoutState { return true }
        return false
    }

    /// 构造标准 PhotoCaptureResult：统一将原图转为 JPEG，并在落库阶段延迟编码透明主体 PNG（避免占用连拍阶段）。
    nonisolated func makePhotoCaptureResult() -> PhotoCaptureResult {
        let jpegData = originalImage.jpegData(compressionQuality: 0.86) ?? originalData
        if displayMode == .cutout,
           case let .ready(stickerImage, cutSubject) = cutoutState,
           let subjectPng = UIImage(cgImage: cutSubject.image).pngData() {
            // subject.image 已按主体紧致裁切；归一化 bounds 置为全幅兜底，防止下游误触发二次裁切。
            let subject = PhotoSubject(
                image: subjectPng,
                mask: Data(),
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1)
            )
            return PhotoCaptureResult(
                id: id,
                originalData: jpegData,
                workingImage: jpegData,
                useOriginalForRecognition: false,
                confirmedSubjectSticker: stickerImage.pngData(),
                subject: subject,
                photoTakenAt: capturedAt
            )
        }
        return PhotoCaptureResult(
            id: id,
            originalData: jpegData,
            workingImage: jpegData,
            useOriginalForRecognition: true,
            selectedOriginalSticker: originalStickerImage?.pngData(),
            subject: nil,
            photoTakenAt: capturedAt
        )
    }
}

@MainActor
@Observable
final class MealMultiCaptureViewModel {
    private(set) var maxDraftCount: Int
    let captureService: any PhotoCaptureService
    private let cutoutGate: CutoutGate
    private var cutoutTasks: [UUID: Task<Void, Never>] = [:]
    private var focusClearTask: Task<Void, Never>?
    private var limitBannerTask: Task<Void, Never>?

    var drafts: [CapturedMealDraft] = []
    var cameraReady = false
    var cameraError: PhotoCaptureError?
    var isPreviewing = false
    var isCapturing = false
    var zoom = PhotoCameraZoom()
    var focusIndicatorPoint: CGPoint?
    var recentThumbnail: UIImage?
    var limitBannerMessage: String?
    var shutterFlashToken = 0
    var hapticToken = 0

    /// Phase 1 调试开关：开启后在批量 Mock 分析中随机令 1 条失败，便于验证单条失败重试体验。
    var simulateSingleFailure = false

    var canCaptureMore: Bool { drafts.count < maxDraftCount }
    var remainingSlots: Int { max(0, maxDraftCount - drafts.count) }
    var hasDrafts: Bool { !drafts.isEmpty }

    /// 上限变化只影响新增照片。
    func updateMaxDraftCount(_ limit: Int) {
        maxDraftCount = max(1, limit)
    }

    init(
        maxDraftCount: Int,
        captureService: (any PhotoCaptureService)? = nil,
        cutoutLimit: Int = 2
    ) {
        self.maxDraftCount = max(1, maxDraftCount)
        if let captureService {
            self.captureService = captureService
        } else {
            #if targetEnvironment(simulator)
            self.captureService = MultiCaptureSimulatorService()
            #else
            self.captureService = LivePhotoCaptureService()
            #endif
        }
        self.cutoutGate = CutoutGate(limit: cutoutLimit)
    }

    // MARK: - 相机生命周期

    func startCamera() async {
        cameraError = nil
        do {
            try await captureService.start()
            zoom = await captureService.zoomConfiguration()
            cameraReady = true
            let recents = await captureService.recentPhotos()
            if let first = recents.first, let thumb = UIImage(data: first) {
                recentThumbnail = thumb
            }
        } catch let error as PhotoCaptureError {
            cameraError = error
        } catch {
            cameraError = .unavailable
        }
    }

    func stopCamera() async {
        await captureService.stop()
    }

    func cancelAllCutoutTasks() {
        for task in cutoutTasks.values { task.cancel() }
        cutoutTasks.removeAll()
        focusClearTask?.cancel()
        limitBannerTask?.cancel()
    }

    /// 若用户拍完最后一张秒点「确认」，短暂等待进行中的 Vision 预抠图完成（超时取消在途后台任务并回退原图，不阻塞落库）。
    func awaitPendingCutouts(maxWait: Duration = .milliseconds(1600)) async -> [CapturedMealDraft] {
        let pendingTasks = Array(cutoutTasks.values)
        guard !pendingTasks.isEmpty else { return drafts }
        let finishedInTime = await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask {
                for task in pendingTasks {
                    await task.value
                }
                return true
            }
            group.addTask {
                try? await Task.sleep(for: maxWait)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !finishedInTime {
            cancelAllCutoutTasks()
        }
        return drafts
    }

    func setZoom(_ factor: CGFloat) {
        Task {
            if let updated = try? await captureService.setZoom(factor) {
                zoom.factor = updated
            }
        }
    }

    func focus(at layerPoint: CGPoint, devicePoint: CGPoint) {
        focusIndicatorPoint = layerPoint
        focusClearTask?.cancel()
        focusClearTask = Task {
            _ = await captureService.focus(at: devicePoint)
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            focusIndicatorPoint = nil
        }
    }

    // MARK: - 连拍与相册多选

    func capturePhoto() async {
        guard !isCapturing else { return }
        guard canCaptureMore else {
            showLimitBanner("单次最多拍 \(maxDraftCount) 张")
            return
        }
        isCapturing = true
        shutterFlashToken += 1
        hapticToken += 1
        defer { isCapturing = false }

        do {
            let data = try await captureService.capture()
            await appendDraft(from: data)
        } catch {
            showLimitBanner("拍摄失败，请再试一次")
        }
    }

    func importPhotos(from items: [PhotosPickerItem]) async -> Bool {
        guard !items.isEmpty else { return false }
        var addedAny = false
        for item in items.prefix(remainingSlots) {
            if let data = try? await item.loadTransferable(type: Data.self) {
                if await appendDraft(from: data) {
                    addedAny = true
                }
            }
        }
        if items.count > remainingSlots && !canCaptureMore {
            showLimitBanner("已达单次 \(maxDraftCount) 张上限")
        }
        return addedAny
    }

    @discardableResult
    func appendDraft(from rawData: Data) async -> Bool {
        guard canCaptureMore else { return false }
        // 在后台线程解码原图，避免主线程同步解码 12MP 照片导致快门回弹动画卡顿
        guard let orientedImage = await Task.detached(priority: .utility, operation: {
            Self.decodedOrientedImage(from: rawData)
        }).value else { return false }
        guard canCaptureMore else { return false }

        let draftID = UUID()
        let draft = CapturedMealDraft(
            id: draftID,
            capturedAt: Date(),
            originalData: rawData,
            originalImage: orientedImage
        )
        drafts.append(draft)
        startBackgroundCutout(for: draftID, rawData: rawData, originalImage: orientedImage)
        return true
    }

    func removeDraft(id: UUID) {
        cutoutTasks[id]?.cancel()
        cutoutTasks[id] = nil
        drafts.removeAll { $0.id == id }
    }

    /// 确认单张精修（切换原图/抠图或裁剪重抠）后写回草稿，同时取消该草稿旧的后台抠图任务。
    func updateDraft(
        id: UUID,
        originalData: Data,
        originalImage: UIImage,
        originalStickerImage: UIImage?,
        cutoutState: MealCutoutState,
        displayMode: MealCaptureDisplayMode
    ) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        cutoutTasks[id]?.cancel()
        cutoutTasks[id] = nil
        drafts[index] = CapturedMealDraft(
            id: id,
            capturedAt: drafts[index].capturedAt,
            originalData: originalData,
            originalImage: originalImage,
            originalStickerImage: originalStickerImage,
            cutoutState: cutoutState,
            displayMode: displayMode,
            userOverriddenMode: true
        )
    }

    func setDisplayMode(_ mode: MealCaptureDisplayMode, for id: UUID) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        if mode == .cutout, case .failed = drafts[index].cutoutState {
            return
        }
        drafts[index].displayMode = mode
        drafts[index].userOverriddenMode = true
    }

    func toggleDisplayMode(for id: UUID) -> Bool {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return false }
        let current = drafts[index]
        if current.displayMode == .cutout {
            drafts[index].displayMode = .original
            drafts[index].userOverriddenMode = true
            return true
        }
        switch current.cutoutState {
        case .ready:
            drafts[index].displayMode = .cutout
            drafts[index].userOverriddenMode = true
            return true
        case .pending:
            drafts[index].displayMode = .cutout
            drafts[index].userOverriddenMode = true
            return true
        case .failed:
            return false
        }
    }

    // MARK: - 后台静默 Vision 预抠图

    private func startBackgroundCutout(for id: UUID, rawData: Data, originalImage: UIImage) {
        let gate = cutoutGate
        let reusableCGImage: CGImage? = originalImage.imageOrientation == .up ? originalImage.cgImage : nil
        cutoutTasks[id]?.cancel()
        cutoutTasks[id] = Task.detached(priority: .utility) { [weak self] in
            // 错开快门缩放回弹动效的 220ms 窗口（在闸门外等待，不占并发名额）
            try? await Task.sleep(for: .milliseconds(220))
            if Task.isCancelled { return }

            let outcome: MealCutoutState
            do {
                // Vision + 蒙版平滑 + ROI 裁切受闸门控制；非 actor 实现，可与下一张的 CPU 渲染重叠
                let output = try await gate.run {
                    if let cgImage = reusableCGImage {
                        try await StickerCutoutPipeline.cutout(image: cgImage)
                    } else {
                        try await StickerCutoutPipeline.cutout(data: rawData, maxPixelSize: 1280)
                    }
                }
                try Task.checkCancellation()

                // 贴纸轮廓与阴影渲染放在闸门外，仅消耗 CPU，可与下一张的 Vision 分割并行重叠
                let areaRatio = output.bounds.width * output.bounds.height
                if areaRatio >= 0.04, areaRatio <= 0.94,
                   let sticker = Self.renderTightSticker(from: output.image) {
                    outcome = .ready(
                        image: sticker,
                        subject: CutoutSubject(image: output.image, bounds: output.bounds)
                    )
                } else {
                    outcome = .failed
                }
            } catch is CancellationError {
                return
            } catch {
                outcome = .failed
            }

            // 仅在抠图失败回退原图时才渲染原图贴纸，减少 50% 后台图像开销
            let fallbackOriginalSticker: UIImage? = if case .failed = outcome {
                Self.renderOriginalSticker(from: originalImage)
            } else {
                nil
            }

            await MainActor.run { [weak self] in
                guard let self, let index = self.drafts.firstIndex(where: { $0.id == id }) else { return }
                self.cutoutTasks[id] = nil
                if let fallbackOriginalSticker {
                    self.drafts[index].originalStickerImage = fallbackOriginalSticker
                }
                self.drafts[index].cutoutState = outcome
                switch outcome {
                case .ready:
                    if !self.drafts[index].userOverriddenMode {
                        self.drafts[index].displayMode = .cutout
                    }
                case .failed:
                    self.drafts[index].displayMode = .original
                case .pending:
                    break
                }
            }
        }
    }

    private func showLimitBanner(_ message: String) {
        limitBannerMessage = message
        limitBannerTask?.cancel()
        limitBannerTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            limitBannerMessage = nil
        }
    }

    // MARK: - 图像辅助（非主线程安全）

    nonisolated private static func decodedOrientedImage(from data: Data) -> UIImage? {
        guard let cgImage = ImageDownsampler.cgImage(from: data, maxPixelSize: 1280) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }

    /// 为原图渲染与全 App 一致的暖白纸边与落纸阴影贴纸成品。
    nonisolated static func renderOriginalSticker(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage,
              let rendered = try? StickerImageRenderer.renderOriginalPhoto(cgImage) else {
            return nil
        }
        return UIImage(cgImage: rendered, scale: 1, orientation: .up)
    }

    /// 在已裁好的透明主体四周补透明留白，再渲染模切贴纸（直接接收 CGImage，避免二次 PNG 解码与二次裁切）。
    nonisolated static func renderTightSticker(from cropped: CGImage) -> UIImage? {
        guard cropped.width >= 32, cropped.height >= 32 else {
            return UIImage(cgImage: cropped, scale: 1, orientation: .up)
        }

        // 围绕主体补充透明留白，确保 4.8% 模切纸边完整落在画布内不被裁切，渲染后统一紧致裁切外围透明边
        let pad = Int(ceil(CGFloat(max(cropped.width, cropped.height)) * StickerStyle.paddingFraction))
        let canvasWidth = cropped.width + pad * 2
        let canvasHeight = cropped.height + pad * 2
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: canvasWidth,
                height: canvasHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return UIImage(cgImage: cropped, scale: 1, orientation: .up)
        }
        context.draw(cropped, in: CGRect(x: pad, y: pad, width: cropped.width, height: cropped.height))
        guard let padded = context.makeImage(),
              let sticker = try? StickerImageRenderer.render(padded, appearance: .foodDieCut) else {
            return UIImage(cgImage: cropped, scale: 1, orientation: .up)
        }
        return UIImage(cgImage: AlphaTightCropper.crop(sticker), scale: 1, orientation: .up)
    }
}

#if targetEnvironment(simulator)
/// 模拟器连拍服务：轮播生成多套高对比度、带明显食物主体的测试图，便于在无摄像头环境下真实跑通连拍与 Vision 抠图。
@MainActor
final class MultiCaptureSimulatorService: PhotoCaptureService {
    private var zoom = PhotoCameraZoom(factor: 1, range: 0.5...3, presets: [0.5, 1, 2])
    private var shotIndex = 0

    func start() async throws {}
    func stop() async {}
    func zoomConfiguration() async -> PhotoCameraZoom { zoom }

    func setZoom(_ factor: CGFloat) async throws -> CGFloat {
        zoom.factor = min(max(factor, zoom.range.lowerBound), zoom.range.upperBound)
        return zoom.factor
    }

    func capture() async throws -> Data {
        let palette: [(UIColor, UIColor, UIColor)] = [
            (UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1), UIColor(red: 0.88, green: 0.45, blue: 0.28, alpha: 1), UIColor(red: 0.36, green: 0.56, blue: 0.32, alpha: 1)),
            (UIColor(red: 0.93, green: 0.95, blue: 0.94, alpha: 1), UIColor(red: 0.44, green: 0.31, blue: 0.24, alpha: 1), UIColor(red: 0.92, green: 0.84, blue: 0.72, alpha: 1)),
            (UIColor(red: 0.95, green: 0.93, blue: 0.91, alpha: 1), UIColor(red: 0.93, green: 0.72, blue: 0.24, alpha: 1), UIColor(red: 0.82, green: 0.28, blue: 0.24, alpha: 1)),
            (UIColor(red: 0.94, green: 0.94, blue: 0.96, alpha: 1), UIColor(red: 0.58, green: 0.42, blue: 0.58, alpha: 1), UIColor(red: 0.96, green: 0.88, blue: 0.76, alpha: 1)),
            (UIColor(red: 0.95, green: 0.95, blue: 0.92, alpha: 1), UIColor(red: 0.32, green: 0.58, blue: 0.42, alpha: 1), UIColor(red: 0.94, green: 0.62, blue: 0.34, alpha: 1)),
            (UIColor(red: 0.96, green: 0.92, blue: 0.93, alpha: 1), UIColor(red: 0.86, green: 0.38, blue: 0.46, alpha: 1), UIColor(red: 0.97, green: 0.93, blue: 0.85, alpha: 1)),
        ]
        let (bg, mainColor, accentColor) = palette[shotIndex % palette.count]
        shotIndex += 1

        let size = CGSize(width: 900, height: 1200)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            bg.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            // 白色瓷盘阴影与主体，便于 Vision 检出清晰前景
            let plateRect = CGRect(x: 150, y: 290, width: 600, height: 600)
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 18), blur: 32, color: UIColor.black.withAlphaComponent(0.18).cgColor)
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: plateRect)

            ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            mainColor.setFill()
            ctx.cgContext.fillEllipse(in: plateRect.insetBy(dx: 92, dy: 92))

            accentColor.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 350, y: 470, width: 210, height: 180))
        }
        guard let data = image.jpegData(compressionQuality: 0.9) else {
            throw PhotoCaptureError.failed
        }
        return data
    }

    func recentPhotos() async -> [Data] {
        guard let data = try? await capture() else { return [] }
        return [data]
    }
}
#endif
