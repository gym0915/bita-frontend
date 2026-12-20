/**
 * [INPUT]: 依赖 CoreImage、CoreGraphics、ImageIO、Vision、MaskSmoothing 与 ForegroundInstanceScanner。
 * [OUTPUT]: 提供 CutoutSignpost、ImageDownsampler、CutoutOutput 与 StickerCutoutPipeline。
 * [POS]: 食记连拍专用的非 actor 并发抠图管线，执行方向校正降采样、Vision 分割、蒙版平滑与局部 ROI 裁切输出。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreImage
import CoreGraphics
import Foundation
import ImageIO
import Vision
import os

// MARK: - 打点

/// 性能打点：在 Instruments 的 "Points of Interest" / os_signpost 里观测各阶段耗时。
nonisolated enum CutoutSignpost {
    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "com.guqinghua.bita", category: "cutout")

    static func measure<T>(_ name: StaticString, _ body: () throws -> T) rethrows -> T {
        let id = OSSignpostID(log: log)
        os_signpost(.begin, log: log, name: name, signpostID: id)
        defer { os_signpost(.end, log: log, name: name, signpostID: id) }
        return try body()
    }
}

// MARK: - 降采样解码

nonisolated enum ImageDownsampler {
    /// 用 ImageIO 直接解出"方向已校正、最长边 ≤ maxPixelSize"的 CGImage，避免先解 12MP 大图再缩放。
    static func cgImage(from data: Data, maxPixelSize: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }
}

// MARK: - 任务与输出

/// 持有 Vision 请求，便于任务被取消时同步 cancel()。
nonisolated final class CutoutJob: @unchecked Sendable {
    fileprivate let request = VNGenerateForegroundInstanceMaskRequest()
    func cancel() { request.cancel() }
}

/// 连拍路径的输出：已经裁好的透明主体 + 归一化边界框。
nonisolated struct CutoutOutput: @unchecked Sendable {
    /// 已按主体边界（外加少量余量）裁好的透明图，sRGB、预乘 alpha
    let image: CGImage
    /// 主体在整张工作图中的归一化边界（左上角原点），用于面积比校验
    let bounds: CGRect
}

// MARK: - 管线

/// 连拍专用的快速抠图管线：
/// 1. 不依赖 actor，多张可通过 CutoutGate 并发推进；
/// 2. 直接接收已方向校正的 CGImage（或由 ImageIO 一步降采样），消除重复编码解码；
/// 3. 使用 MaskSmoothing 平滑边缘并内缩去晕；
/// 4. 只按主体包围盒 ROI 渲染局部 CGImage，不渲染整张画布也不在连拍阶段编码 PNG。
nonisolated enum StickerCutoutPipeline {
    static let ciContext = CIContext(options: [.cacheIntermediates: false])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// 入口 A：从原始 JPEG/HEIC 数据开始。
    static func cutout(
        data: Data,
        maxPixelSize: Int = 1280,
        smoothing: MaskSmoothing = .default,
        cropMargin: CGFloat = 0.015
    ) async throws -> CutoutOutput {
        let image: CGImage = try CutoutSignpost.measure("decode") {
            guard let decoded = ImageDownsampler.cgImage(from: data, maxPixelSize: maxPixelSize) else {
                throw PhotoSubjectError.invalidImage
            }
            return decoded
        }
        return try await cutout(image: image, smoothing: smoothing, cropMargin: cropMargin)
    }

    /// 入口 B：已有方向正确的 CGImage 时直接复用，省去第二次解码。
    static func cutout(
        image: CGImage,
        smoothing: MaskSmoothing = .default,
        cropMargin: CGFloat = 0.015
    ) async throws -> CutoutOutput {
        let job = CutoutJob()
        return try await withTaskCancellationHandler {
            try run(image: image, smoothing: smoothing, cropMargin: cropMargin, job: job)
        } onCancel: {
            job.cancel()
        }
    }

    private static func run(
        image: CGImage,
        smoothing: MaskSmoothing,
        cropMargin: CGFloat,
        job: CutoutJob
    ) throws -> CutoutOutput {
        try Task.checkCancellation()
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { throw PhotoSubjectError.invalidImage }
        let extent = CGRect(x: 0, y: 0, width: width, height: height)

        // 1) Vision 前景实例分割
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let observation: VNInstanceMaskObservation = try CutoutSignpost.measure("vision") {
            try handler.perform([job.request])
            guard let first = job.request.results?.first, !first.allInstances.isEmpty else {
                throw PhotoSubjectError.noSubject
            }
            return first
        }
        try Task.checkCancellation()

        // 2) 定长数组选主前景 + 计算边界框
        let pick: ForegroundInstanceScanner.Pick? = CutoutSignpost.measure("scan") {
            ForegroundInstanceScanner.selectInstance(
                in: observation.instanceMask,
                allowed: observation.allInstances
            )
        }
        guard let pick else { throw PhotoSubjectError.noSubject }

        // 3) 取选中实例的整图尺寸蒙版并平滑
        let maskBuffer = try CutoutSignpost.measure("scaledMask") {
            try observation.generateScaledMaskForImage(
                forInstances: IndexSet(integer: pick.label),
                from: handler
            )
        }
        let rawMask = CIImage(cvPixelBuffer: maskBuffer).cropped(to: extent)
        let mask = smoothing.apply(to: rawMask, extent: extent)
        try Task.checkCancellation()

        // 4) 惰性合成透明主体，只对主体包围盒 ROI 求值
        let subject = CIImage(cgImage: image)
            .applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: extent),
                kCIInputMaskImageKey: mask
            ])
            .cropped(to: extent)

        let w = CGFloat(width), h = CGFloat(height)
        let topLeftRect = CGRect(
            x: pick.bounds.minX * w,
            y: pick.bounds.minY * h,
            width: pick.bounds.width * w,
            height: pick.bounds.height * h
        )
        .insetBy(dx: -cropMargin * w, dy: -cropMargin * h)
        .intersection(extent)
        .integral

        guard topLeftRect.width >= 1, topLeftRect.height >= 1 else { throw PhotoSubjectError.noSubject }

        // CIImage 原点在左下角，bounds 是左上角原点，翻转 y 轴
        let ciRect = CGRect(
            x: topLeftRect.minX,
            y: h - topLeftRect.maxY,
            width: topLeftRect.width,
            height: topLeftRect.height
        )

        let cropped: CGImage = try CutoutSignpost.measure("render") {
            guard let cg = ciContext.createCGImage(subject, from: ciRect, format: .RGBA8, colorSpace: sRGB) else {
                throw PhotoSubjectError.invalidImage
            }
            return cg
        }
        return CutoutOutput(image: cropped, bounds: pick.bounds)
    }
}
