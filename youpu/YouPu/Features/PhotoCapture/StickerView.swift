/**
 * [INPUT]: 依赖 SwiftUI/CoreGraphics 与设计系统 QiShiColor；读取透明主体图、前景边界或 SwiftUI 视图。
 * [OUTPUT]: 提供 StickerAppearance 三层贴纸样式、StickerBackingCache、StickerView、StickerImageRenderer、StickerSubjectLayout、StickerSubjectPreview 与 StickerImageGeometry。
 * [POS]: 贴纸渲染核心模块，使用精确二维欧氏距离场（EDT）生成等宽圆润的 .dieCut 模切纸边与短促厚纸底影；SwiftUI 贴纸底图通过 StickerBackingCache 异步后台渲染与去重，主线程仅执行缓存快路径与前景光栅化。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
import SwiftUI
import UIKit

/// 贴纸轮廓造型（面向未来邮票、拍立得等异形扩展的统一入口）。
enum StickerContourStyle: Equatable, Hashable, Sendable {
    /// 沿主体轮廓等距模切（对标实体刀模贴纸）。
    case dieCut(DieCutOptions = .default)
}

/// 轮廓模切参数：控制纸边厚度、形态学闭运算平滑度与去噪阈值。
struct DieCutOptions: Equatable, Hashable, Sendable {
    /// 纸边宽度相对参考宽度的比例（默认 0.032，双列 170 pt 宽约 5.4 pt，详情 300 pt 宽约 9.6 pt）。
    var borderFraction: CGFloat = 0.032
    /// 对超宽扁画布按高度比例限幅，避免扁平主体纸边过厚。
    var maxAspectRatio: CGFloat = 1.5
    /// 形态学闭运算平滑半径（相对纸边宽度的比例），用于熨平锯齿与文字窄缝。
    var smoothingRatio: CGFloat = 0.35
    /// 主体前景有效 alpha 阈值，过滤 Vision 边缘极弱半透明噪点。
    var alphaThreshold: Float = 0.08
    /// 指定固定纸边宽度（单位与渲染输入一致，如文字贴纸按 pt 指定）。
    var fixedBorderWidth: CGFloat? = nil

    static let `default` = DieCutOptions()

    func borderWidth(for size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 0 }
        if let fixedBorderWidth {
            return max(0, fixedBorderWidth)
        }
        let reference = min(size.width, size.height * maxAspectRatio)
        return reference * borderFraction
    }
}

/// 贴纸纸面材质：极净暖白纸面与最外沿极细刀切纸边。
struct StickerPaperStyle: Equatable, Hashable, Sendable {
    struct RGBA: Equatable, Hashable, Sendable {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let a: CGFloat
    }

    /// 纸面底色（极净暖白，与暖纸背景同色温且清亮干净）。
    var surface = RGBA(r: 1.000, g: 0.999, b: 0.996, a: 1.0)
    /// 外沿极淡纸片切口色（对齐 QiShiColor.borderSubtle，压至极轻，避免顶部出现灰线）。
    var rim = RGBA(r: 0.847, g: 0.835, b: 0.808, a: 1.0)
    /// 切口混色强度，保持顶面干净融纸、把立体反差让给下缘底影。
    var rimOpacity: CGFloat = 0.08
    /// 切口宽度占纸边宽度的比例（双列 170 pt 下约 0.5 pt）。
    var rimWidthRatio: CGFloat = 0.06

    static let warmMatte = StickerPaperStyle()
}

/// 落纸阴影样式：强单向顶光（offsetY ≈ 2×radius），顶边零阴影、下边缘厚实微翘。
struct StickerShadowStyle: Equatable, Hashable, Sendable {
    /// 整体阴影强度倍率（文字贴纸叠加在食物图上时适度收轻）。
    var intensity: Double = 1.0
    /// 暖深褐阴影基础色（对齐 QiShiColor.shadowPrimary）。
    var color = StickerPaperStyle.RGBA(r: 0.16, g: 0.12, b: 0.09, a: 1.0)
    /// 近底辅助影（关闭以避免双色台阶，保持整块厚阴影色彩均匀一致）。
    var contactOpacity: Double = 0.0
    var contactRadiusRatio: CGFloat = 0.0
    var contactOffsetYRatio: CGFloat = 0.0
    /// 主厚底影：大下偏移（1.25×纸边）配合紧收外缘羽化（0.26×纸边），阴影主体呈单一均匀色调，仅最外沿柔和渐变。
    var ambientOpacity: Double = 0.30
    var ambientRadiusRatio: CGFloat = 0.26
    var ambientOffsetYRatio: CGFloat = 1.25

    static let cardstock = StickerShadowStyle()
    static let subtleLabel = StickerShadowStyle(intensity: 0.85)
}

/// 贴纸三层外观配置：轮廓造型 + 纸张材质 + 落纸阴影。
struct StickerAppearance: Equatable, Hashable, Sendable {
    var contour: StickerContourStyle = .dieCut()
    var paper: StickerPaperStyle = .warmMatte
    var shadow: StickerShadowStyle = .cardstock

    static let foodDieCut = StickerAppearance()
    static let labelDieCut = StickerAppearance(
        contour: .dieCut(DieCutOptions(smoothingRatio: 0.55, fixedBorderWidth: 5.5)),
        paper: .warmMatte,
        shadow: .subtleLabel
    )
}

/// 兼容既有命名与单测引用的贴纸几何常量入口。
enum StickerStyle {
    static let ringFraction: CGFloat = DieCutOptions.default.borderFraction
    static let maxAspectRatioForRing: CGFloat = DieCutOptions.default.maxAspectRatio
    static let alphaThreshold: Double = Double(DieCutOptions.default.alphaThreshold)
    /// 画布留白系数（相对裁切主体长边），确保 3.2% 纸边与 1.25× 厚底影完整落在画布内不被裁切。
    static let paddingFraction: CGFloat = 0.13

    static func defaultRingWidth(for size: CGSize) -> CGFloat {
        DieCutOptions.default.borderWidth(for: size)
    }
}

// MARK: - 精确二维欧氏距离场（EDT）轮廓与合成引擎

enum DieCutStickerRenderer {
    /// 距离场工作网格上限（512px 双线性合成后边缘肉眼无损，计算量降为 1024px 的 1/4）。
    private static let maxWorkingDimension: Int = 512
    private static let edtInfinity: Float = 1e20
    private static let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// 离线完整渲染：生成模切纸边、底影并叠加原始高清主体图，返回同尺寸 CGImage。
    nonisolated static func render(
        _ source: CGImage,
        appearance: StickerAppearance = .foodDieCut
    ) throws -> CGImage {
        let width = source.width
        let height = source.height
        guard width > 0, height > 0 else { throw RecipeImageError.invalidSubject }
        let backing = try renderBacking(source, pixelScale: 1, appearance: appearance)
        guard let context = makeContext(width: width, height: height) else {
            throw RecipeImageError.invalidSubject
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.interpolationQuality = .high
        context.draw(backing, in: rect)
        context.draw(source, in: rect)
        guard let result = context.makeImage() else { throw RecipeImageError.invalidSubject }
        return result
    }

    /// 离线盘子/合成图转贴纸入口：先四边紧致裁切透明留白，再按统一安全留白扩布并渲染 .dieCut 模切贴纸。
    nonisolated static func renderTightlyTrimmedSticker(
        _ source: CGImage,
        appearance: StickerAppearance = .foodDieCut
    ) throws -> CGImage {
        let sourceRect = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        guard source.width > 0, source.height > 0 else { throw RecipeImageError.invalidSubject }
        let crop = StickerImageGeometry.contentBounds(in: source) ?? sourceRect
        guard let cropped = source.cropping(to: crop) else { throw RecipeImageError.invalidSubject }
        let padding = Int(ceil(max(CGFloat(cropped.width), CGFloat(cropped.height)) * StickerStyle.paddingFraction))
        let canvasWidth = cropped.width + padding * 2
        let canvasHeight = cropped.height + padding * 2
        guard let context = makeContext(width: canvasWidth, height: canvasHeight) else {
            throw RecipeImageError.invalidSubject
        }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: padding, y: padding, width: cropped.width, height: cropped.height))
        guard let staged = context.makeImage() else { throw RecipeImageError.invalidSubject }
        return try render(staged, appearance: appearance)
    }

    /// 后台线程专用：按 StickerSubjectLayout 裁切主体并生成模切贴纸（不依赖主线程 SwiftUI ImageRenderer）。
    nonisolated static func renderCroppedSubject(
        from source: CGImage,
        bounds: CGRect,
        targetSize: CGSize,
        pixelScale: CGFloat = 2,
        appearance: StickerAppearance = .foodDieCut
    ) throws -> CGImage {
        guard let layout = StickerSubjectLayout(
            imageSize: CGSize(width: source.width, height: source.height),
            bounds: bounds
        ), let cropped = source.cropping(to: layout.crop) else {
            throw RecipeImageError.invalidSubject
        }
        let safeScale = max(1, pixelScale)
        let outW = max(1, Int((targetSize.width * safeScale).rounded()))
        let outH = max(1, Int((targetSize.height * safeScale).rounded()))
        guard let context = makeContext(width: outW, height: outH) else {
            throw RecipeImageError.invalidSubject
        }
        let drawScale = min(CGFloat(outW) / layout.canvas.width, CGFloat(outH) / layout.canvas.height)
        let drawW = layout.crop.width * drawScale
        let drawH = layout.crop.height * drawScale
        let drawRect = CGRect(
            x: (CGFloat(outW) - drawW) / 2,
            y: (CGFloat(outH) - drawH) / 2,
            width: drawW,
            height: drawH
        )
        context.interpolationQuality = .high
        context.draw(cropped, in: drawRect)
        guard let staged = context.makeImage() else { throw RecipeImageError.invalidSubject }
        return try render(staged, appearance: appearance)
    }

    /// 后台线程专用：矩形原图贴纸直接绘制等距圆角矩形纸边与同款下翘阴影（无需像素级 EDT，耗时 < 1ms）。
    nonisolated static func renderRectangularPhoto(
        _ source: CGImage,
        size: CGSize,
        pixelScale: CGFloat = 2,
        appearance: StickerAppearance = .foodDieCut
    ) throws -> CGImage {
        guard size.width > 0, size.height > 0, source.width > 0, source.height > 0 else {
            throw RecipeImageError.invalidSubject
        }
        guard case .dieCut(let options) = appearance.contour else {
            throw RecipeImageError.invalidSubject
        }
        let safeScale = max(1, pixelScale)
        let outW = max(1, Int((size.width * safeScale).rounded()))
        let outH = max(1, Int((size.height * safeScale).rounded()))
        guard let context = makeContext(width: outW, height: outH) else {
            throw RecipeImageError.invalidSubject
        }
        context.interpolationQuality = .high

        let photoW = CGFloat(outW) * 0.84
        let photoH = CGFloat(outH) * 0.84
        let photoRect = CGRect(
            x: (CGFloat(outW) - photoW) / 2,
            y: (CGFloat(outH) - photoH) / 2,
            width: photoW,
            height: photoH
        )
        let borderPixels = options.borderWidth(for: size) * safeScale
        let paperRect = photoRect.insetBy(dx: -borderPixels, dy: -borderPixels)
        let cornerRadius = max(0, min(borderPixels, min(paperRect.width, paperRect.height) / 2))
        let paperPath = CGPath(roundedRect: paperRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        let fillColor = cgColor(appearance.paper.surface, alphaMultiplier: 1)

        let shadow = appearance.shadow
        let intensity = max(0, shadow.intensity)
        if intensity > 0, borderPixels > 0 {
            let ambientOpacity = shadow.ambientOpacity * intensity
            if ambientOpacity > 0 {
                context.saveGState()
                context.setShadow(
                    offset: CGSize(width: 0, height: -borderPixels * shadow.ambientOffsetYRatio),
                    blur: borderPixels * shadow.ambientRadiusRatio * 2,
                    color: cgColor(shadow.color, alphaMultiplier: ambientOpacity)
                )
                context.setFillColor(fillColor)
                context.addPath(paperPath)
                context.fillPath()
                context.restoreGState()
            }
            let contactOpacity = shadow.contactOpacity * intensity
            if contactOpacity > 0 {
                context.saveGState()
                context.setShadow(
                    offset: CGSize(width: 0, height: -borderPixels * shadow.contactOffsetYRatio),
                    blur: borderPixels * shadow.contactRadiusRatio * 2,
                    color: cgColor(shadow.color, alphaMultiplier: contactOpacity)
                )
                context.setFillColor(fillColor)
                context.addPath(paperPath)
                context.fillPath()
                context.restoreGState()
            }
        }

        // 纸片本体与极淡微切口边。
        context.setFillColor(fillColor)
        context.addPath(paperPath)
        context.fillPath()
        if appearance.paper.rimOpacity > 0, borderPixels > 0 {
            let rimWidth = max(0.8, borderPixels * appearance.paper.rimWidthRatio)
            context.setStrokeColor(cgColor(appearance.paper.rim, alphaMultiplier: Double(appearance.paper.rimOpacity)))
            context.setLineWidth(rimWidth)
            context.addPath(paperPath)
            context.strokePath()
        }

        // 等比填充绘制原图。
        context.saveGState()
        context.clip(to: photoRect)
        let fillScale = max(photoRect.width / CGFloat(source.width), photoRect.height / CGFloat(source.height))
        let drawW = CGFloat(source.width) * fillScale
        let drawH = CGFloat(source.height) * fillScale
        let drawRect = CGRect(
            x: photoRect.midX - drawW / 2,
            y: photoRect.midY - drawH / 2,
            width: drawW,
            height: drawH
        )
        context.draw(source, in: drawRect)
        context.restoreGState()

        guard let result = context.makeImage() else { throw RecipeImageError.invalidSubject }
        return result
    }

    /// 仅渲染纯模切纸片轮廓与微切口（不含落纸阴影），供选盘页随盘子同步旋转后由外层施加固定朝下阴影。
    nonisolated static func renderPaperOnly(
        _ source: CGImage,
        pixelScale: CGFloat = 1,
        appearance: StickerAppearance = .foodDieCut
    ) throws -> CGImage {
        let targetWidth = source.width
        let targetHeight = source.height
        guard targetWidth > 0, targetHeight > 0 else { throw RecipeImageError.invalidSubject }
        guard case .dieCut(let options) = appearance.contour else {
            throw RecipeImageError.invalidSubject
        }
        let safeScale = max(1, pixelScale)
        let logicalSize = CGSize(width: CGFloat(targetWidth) / safeScale, height: CGFloat(targetHeight) / safeScale)
        let borderPixels = options.borderWidth(for: logicalSize) * safeScale
        let maxSide = max(targetWidth, targetHeight)
        let workScale: CGFloat = maxSide > maxWorkingDimension
            ? CGFloat(maxWorkingDimension) / CGFloat(maxSide)
            : 1
        let workWidth = max(1, Int((CGFloat(targetWidth) * workScale).rounded()))
        let workHeight = max(1, Int((CGFloat(targetHeight) * workScale).rounded()))
        let workBorder = borderPixels * workScale
        return try makeDieCutPaperImage(
            from: source,
            workWidth: workWidth,
            workHeight: workHeight,
            borderWidth: workBorder,
            options: options,
            paper: appearance.paper
        )
    }

    /// 仅渲染贴纸底纸（模切轮廓 + 微切口 + 短促厚纸底影），供 SwiftUI 视图保持原生前景清晰度与无障碍语义。
    nonisolated static func renderBacking(
        _ source: CGImage,
        pixelScale: CGFloat = 1,
        appearance: StickerAppearance = .foodDieCut
    ) throws -> CGImage {
        let targetWidth = source.width
        let targetHeight = source.height
        guard targetWidth > 0, targetHeight > 0 else { throw RecipeImageError.invalidSubject }
        guard case .dieCut(let options) = appearance.contour else {
            throw RecipeImageError.invalidSubject
        }

        let safeScale = max(1, pixelScale)
        let logicalSize = CGSize(width: CGFloat(targetWidth) / safeScale, height: CGFloat(targetHeight) / safeScale)
        let borderPixels = options.borderWidth(for: logicalSize) * safeScale

        // 大图在 <= 1024px 单通道网格上计算距离场，控制耗时在 ~10-18ms，主体彩图仍按原分辨率叠放。
        let maxSide = max(targetWidth, targetHeight)
        let workScale: CGFloat = maxSide > maxWorkingDimension
            ? CGFloat(maxWorkingDimension) / CGFloat(maxSide)
            : 1
        let workWidth = max(1, Int((CGFloat(targetWidth) * workScale).rounded()))
        let workHeight = max(1, Int((CGFloat(targetHeight) * workScale).rounded()))
        let workBorder = borderPixels * workScale

        let paperImage = try makeDieCutPaperImage(
            from: source,
            workWidth: workWidth,
            workHeight: workHeight,
            borderWidth: workBorder,
            options: options,
            paper: appearance.paper
        )

        guard let context = makeContext(width: targetWidth, height: targetHeight) else {
            throw RecipeImageError.invalidSubject
        }
        let rect = CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
        context.interpolationQuality = .high

        let shadow = appearance.shadow
        let intensity = max(0, shadow.intensity)
        if intensity > 0, borderPixels > 0 {
            let ambientOpacity = shadow.ambientOpacity * intensity
            if ambientOpacity > 0 {
                let offsetY = borderPixels * shadow.ambientOffsetYRatio
                let blur = borderPixels * shadow.ambientRadiusRatio * 2
                // CGContext 原点在左下角，负 height 表示阴影向图片正下方偏移。
                context.saveGState()
                context.setShadow(
                    offset: CGSize(width: 0, height: -offsetY),
                    blur: blur,
                    color: cgColor(shadow.color, alphaMultiplier: ambientOpacity)
                )
                context.draw(paperImage, in: rect)
                context.restoreGState()
            }

            let contactOpacity = shadow.contactOpacity * intensity
            if contactOpacity > 0 {
                let offsetY = borderPixels * shadow.contactOffsetYRatio
                let blur = borderPixels * shadow.contactRadiusRatio * 2
                context.saveGState()
                context.setShadow(
                    offset: CGSize(width: 0, height: -offsetY),
                    blur: blur,
                    color: cgColor(shadow.color, alphaMultiplier: contactOpacity)
                )
                context.draw(paperImage, in: rect)
                context.restoreGState()
            }
        }

        // 无阴影再覆盖一遍纸片本体，保证暖白纸面与极细切口边纯净无二次混暗。
        context.draw(paperImage, in: rect)
        guard let result = context.makeImage() else { throw RecipeImageError.invalidSubject }
        return result
    }

    private nonisolated static func makeDieCutPaperImage(
        from source: CGImage,
        workWidth: Int,
        workHeight: Int,
        borderWidth: CGFloat,
        options: DieCutOptions,
        paper: StickerPaperStyle
    ) throws -> CGImage {
        let count = workWidth * workHeight
        var sourcePixels = [UInt8](repeating: 0, count: count * 4)
        let drawn = sourcePixels.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let context = CGContext(
                data: rawBuffer.baseAddress,
                width: workWidth,
                height: workHeight,
                bitsPerComponent: 8,
                bytesPerRow: workWidth * 4,
                space: sRGBSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: workWidth, height: workHeight))
            return true
        }
        guard drawn else { throw RecipeImageError.invalidSubject }

        let thresholdByte = UInt8(clamping: Int((max(0, min(1, options.alphaThreshold)) * 255).rounded()))
        var originalMask = [Bool](repeating: false, count: count)
        var hasForeground = false
        for i in 0..<count {
            if sourcePixels[i * 4 + 3] >= thresholdByte {
                originalMask[i] = true
                hasForeground = true
            }
        }

        var outputPixels = [UInt8](repeating: 0, count: count * 4)
        guard hasForeground else {
            return try makeImage(from: &outputPixels, width: workWidth, height: workHeight)
        }

        // 步骤 1：形态学闭运算（先膨胀再腐蚀），熨平锯齿边缘并桥接窄缝。
        let smoothingRadius = Float(max(0, borderWidth * max(0, options.smoothingRatio)))
        var mask = originalMask
        if smoothingRadius >= 1 {
            let extDistSq = squaredEDT2D(mask: mask, width: workWidth, height: workHeight, seedValue: true)
            let rSq = smoothingRadius * smoothingRadius
            var dilated = [Bool](repeating: false, count: count)
            for i in 0..<count {
                dilated[i] = extDistSq[i] <= rSq
            }
            let intDistSq = squaredEDT2D(mask: dilated, width: workWidth, height: workHeight, seedValue: false)
            for i in 0..<count {
                // 保持闭运算的扩张性：原始前景像素绝不因画布边界被腐蚀丢失。
                mask[i] = originalMask[i] || intDistSq[i] > rSq
            }
        }

        // 步骤 2：精确欧氏距离外扩 + 亚像素 smoothstep 抗锯齿 + 外沿极细纸片切口边。
        let distSq = squaredEDT2D(mask: mask, width: workWidth, height: workHeight, seedValue: true)
        let border = Float(max(0, borderWidth))
        let aaWidth = max(1.2, border * 0.03)
        let rimWidth = max(0.8, border * Float(max(0, paper.rimWidthRatio)))
        let rimStart = max(0, border - rimWidth)
        let rimOpacity = Float(max(0, min(1, paper.rimOpacity)))

        let sr = Float(paper.surface.r)
        let sg = Float(paper.surface.g)
        let sb = Float(paper.surface.b)
        let rr = Float(paper.rim.r)
        let rg = Float(paper.rim.g)
        let rb = Float(paper.rim.b)

        for i in 0..<count {
            let d = distSq[i].squareRoot()
            if d >= border + aaWidth { continue }

            let alpha: Float
            if d <= border {
                alpha = 1
            } else {
                let t = (d - border) / aaWidth
                alpha = 1 - t * t * (3 - 2 * t)
            }
            if alpha <= 0.001 { continue }

            let rimFactor: Float
            if rimOpacity > 0, border > 0, d > rimStart {
                let rt = min(1, (d - rimStart) / max(0.001, rimWidth))
                rimFactor = (rt * rt * (3 - 2 * rt)) * rimOpacity
            } else {
                rimFactor = 0
            }

            let r = sr * (1 - rimFactor) + rr * rimFactor
            let g = sg * (1 - rimFactor) + rg * rimFactor
            let b = sb * (1 - rimFactor) + rb * rimFactor

            // premultipliedLast RGBA 输出。
            let base = i * 4
            outputPixels[base] = UInt8(clamping: Int((r * alpha * 255).rounded()))
            outputPixels[base + 1] = UInt8(clamping: Int((g * alpha * 255).rounded()))
            outputPixels[base + 2] = UInt8(clamping: Int((b * alpha * 255).rounded()))
            outputPixels[base + 3] = UInt8(clamping: Int((alpha * 255).rounded()))
        }

        return try makeImage(from: &outputPixels, width: workWidth, height: workHeight)
    }

    /// 精确二维平方欧氏距离变换：对 mask[i] == seedValue 的点置 0，返回每像素到最近种子点的平方距离。
    private nonisolated static func squaredEDT2D(
        mask: [Bool],
        width: Int,
        height: Int,
        seedValue: Bool
    ) -> [Float] {
        let count = width * height
        var grid = [Float](repeating: edtInfinity, count: count)
        for i in 0..<count where mask[i] == seedValue {
            grid[i] = 0
        }

        let maxDim = max(width, height)
        var lineIn = [Float](repeating: 0, count: maxDim)
        var lineOut = [Float](repeating: 0, count: maxDim)
        var v = [Int](repeating: 0, count: maxDim)
        var z = [Float](repeating: 0, count: maxDim + 1)

        // 第一遍：按行变换。
        grid.withUnsafeMutableBufferPointer { gBuf in
            lineOut.withUnsafeMutableBufferPointer { outBuf in
                v.withUnsafeMutableBufferPointer { vBuf in
                    z.withUnsafeMutableBufferPointer { zBuf in
                        guard let gBase = gBuf.baseAddress,
                              let outBase = outBuf.baseAddress,
                              let vBase = vBuf.baseAddress,
                              let zBase = zBuf.baseAddress else { return }
                        for y in 0..<height {
                            let rowPtr = gBase.advanced(by: y * width)
                            edt1D(input: rowPtr, output: outBase, count: width, v: vBase, z: zBase)
                            rowPtr.update(from: outBase, count: width)
                        }
                    }
                }
            }
        }

        // 第二遍：按列变换。
        grid.withUnsafeMutableBufferPointer { gBuf in
            lineIn.withUnsafeMutableBufferPointer { inBuf in
                lineOut.withUnsafeMutableBufferPointer { outBuf in
                    v.withUnsafeMutableBufferPointer { vBuf in
                        z.withUnsafeMutableBufferPointer { zBuf in
                            guard let gBase = gBuf.baseAddress,
                                  let inBase = inBuf.baseAddress,
                                  let outBase = outBuf.baseAddress,
                                  let vBase = vBuf.baseAddress,
                                  let zBase = zBuf.baseAddress else { return }
                            for x in 0..<width {
                                for y in 0..<height {
                                    inBase[y] = gBase[y * width + x]
                                }
                                edt1D(input: inBase, output: outBase, count: height, v: vBase, z: zBase)
                                for y in 0..<height {
                                    gBase[y * width + x] = outBase[y]
                                }
                            }
                        }
                    }
                }
            }
        }

        return grid
    }

    /// 1D 平方欧氏距离变换（Felzenszwalb & Huttenlocher 线性时间抛物线包络）。
    private nonisolated static func edt1D(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        count: Int,
        v: UnsafeMutablePointer<Int>,
        z: UnsafeMutablePointer<Float>
    ) {
        guard count > 0 else { return }
        var k = 0
        v[0] = 0
        z[0] = -.infinity
        z[1] = .infinity
        let infThreshold = edtInfinity * 0.5

        for q in 1..<count {
            let fq = input[q]
            if fq >= infThreshold { continue }
            while true {
                let vk = v[k]
                let fvk = input[vk]
                if fvk >= infThreshold {
                    k = 0
                    v[0] = q
                    z[0] = -.infinity
                    z[1] = .infinity
                    break
                }
                let num = (fq + Float(q * q)) - (fvk + Float(vk * vk))
                let den = Float(2 * (q - vk))
                let s = num / den
                if s <= z[k] {
                    k -= 1
                } else {
                    k += 1
                    v[k] = q
                    z[k] = s
                    z[k + 1] = .infinity
                    break
                }
            }
        }

        if input[v[0]] >= infThreshold {
            for p in 0..<count { output[p] = edtInfinity }
            return
        }

        k = 0
        for p in 0..<count {
            let fp = Float(p)
            while z[k + 1] < fp { k += 1 }
            let dx = fp - Float(v[k])
            output[p] = dx * dx + input[v[k]]
        }
    }

    private nonisolated static func makeContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: sRGBSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
    }

    private nonisolated static func makeImage(from pixels: inout [UInt8], width: Int, height: Int) throws -> CGImage {
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: sRGBSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            throw RecipeImageError.invalidSubject
        }
        return image
    }

    private nonisolated static func cgColor(_ rgba: StickerPaperStyle.RGBA, alphaMultiplier: Double) -> CGColor {
        let components: [CGFloat] = [rgba.r, rgba.g, rgba.b, rgba.a * CGFloat(alphaMultiplier)]
        return CGColor(colorSpace: sRGBSpace, components: components) ?? UIColor.black.cgColor
    }
}

// MARK: - SwiftUI 贴纸底纸缓存与视图

/// SwiftUI 贴纸底图缓存：同步快路径命中缓存，未命中时将 EDT 模切计算卸载到后台线程并合并同键并发请求。
@MainActor
final class StickerBackingCache {
    static let shared = StickerBackingCache()

    private let cache: NSCache<NSString, UIImage>
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    nonisolated(unsafe) private var memoryWarningObserver: NSObjectProtocol?

    init(totalCostLimit: Int = 16 * 1024 * 1024, countLimit: Int = 128) {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimit
        self.cache = cache

        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.removeAll()
            }
        }
    }

    deinit {
        if let observer = memoryWarningObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// 同步读取内存缓存；命中时视图首帧直接出图，避免闪烁。
    func cachedBacking(forKey key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    /// 写入内存缓存并计入精确位图字节开销。
    func store(_ image: UIImage, forKey key: String) {
        let cost: Int
        if let cgImage = image.cgImage {
            cost = max(1, cgImage.bytesPerRow * cgImage.height)
        } else {
            let width = Int(ceil(image.size.width * image.scale))
            let height = Int(ceil(image.size.height * image.scale))
            cost = max(1, width * height * 4)
        }
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }

    /// 异步生成并缓存底图：主线程仅执行轻量源图光栅化，EDT 与阴影合成在后台线程运行。
    func backing(
        forKey key: String?,
        scale: CGFloat,
        appearance: StickerAppearance,
        makeSource: @MainActor () -> CGImage?,
        render: @escaping @Sendable (CGImage, CGFloat, StickerAppearance) throws -> CGImage = DieCutStickerRenderer.renderBacking
    ) async -> UIImage? {
        if let key, let cached = cache.object(forKey: key as NSString) {
            return cached
        }
        if let key, let existing = inFlight[key] {
            return await existing.value
        }
        guard !Task.isCancelled, let source = makeSource() else {
            return nil
        }
        guard !Task.isCancelled else { return nil }

        let task = Task<UIImage?, Never> {
            let rendered: CGImage? = await Task.detached(priority: .userInitiated) {
                try? render(source, scale, appearance)
            }.value
            guard let backing = rendered else { return nil }
            let image = UIImage(cgImage: backing, scale: scale, orientation: .up)
            if let key {
                let cost = max(1, backing.bytesPerRow * backing.height)
                self.cache.setObject(image, forKey: key as NSString, cost: cost)
            }
            return image
        }

        if let key {
            inFlight[key] = task
            let image = await task.value
            if inFlight[key] == task {
                inFlight.removeValue(forKey: key)
            }
            return image
        }

        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// 清空底图缓存（内存告警或测试隔离使用）。
    func removeAll() {
        cache.removeAllObjects()
    }
}

/// 将透明主体或文字视图绘制为等距模切贴纸；前景保持原生清晰度与无障碍语义。
struct StickerView<Content: View>: View {
    let size: CGSize
    let content: Content
    let appearance: StickerAppearance
    let cacheKey: String?

    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @State private var asyncBacking: UIImage?
    @State private var asyncBackingKey: String?

    init(
        size: CGSize,
        ringWidth: CGFloat? = nil,
        appearance: StickerAppearance = .foodDieCut,
        cacheKey: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.size = size
        if let ringWidth, case .dieCut(var options) = appearance.contour {
            options.fixedBorderWidth = ringWidth
            var updated = appearance
            updated.contour = .dieCut(options)
            self.appearance = updated
        } else {
            self.appearance = appearance
        }
        self.cacheKey = cacheKey
        self.content = content()
    }

    private var resolvedScale: CGFloat {
        max(1, min(3, displayScale))
    }

    private var backingCacheKey: String? {
        guard size.width > 0, size.height > 0, let cacheKey else { return nil }
        let scale = resolvedScale
        return "\(cacheKey)|\(Int((size.width * scale).rounded()))x\(Int((size.height * scale).rounded()))|\(dynamicTypeSize)|\(locale.identifier)|\(appearance.hashValue)"
    }

    private var renderTaskID: String {
        if let backingCacheKey { return backingCacheKey }
        let scale = resolvedScale
        return "uncached|\(Int((size.width * scale).rounded()))x\(Int((size.height * scale).rounded()))|\(dynamicTypeSize)|\(locale.identifier)|\(appearance.hashValue)"
    }

    var body: some View {
        let cached = backingCacheKey.flatMap { StickerBackingCache.shared.cachedBacking(forKey: $0) }
        let displayedBacking = cached ?? (asyncBackingKey == renderTaskID ? asyncBacking : nil)

        content
            .frame(width: size.width, height: size.height)
            .background {
                if let backing = displayedBacking {
                    Image(uiImage: backing)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: renderTaskID) {
                guard size.width > 0, size.height > 0 else { return }
                let taskID = renderTaskID
                let key = backingCacheKey
                if let key, let hit = StickerBackingCache.shared.cachedBacking(forKey: key) {
                    if asyncBackingKey != taskID || asyncBacking !== hit {
                        asyncBacking = hit
                        asyncBackingKey = taskID
                    }
                    return
                }
                let scale = resolvedScale
                let width = size.width
                let height = size.height
                let snapshotContent = content
                let typeSize = dynamicTypeSize
                let currentLocale = locale
                let currentAppearance = appearance
                let image = await StickerBackingCache.shared.backing(
                    forKey: key,
                    scale: scale,
                    appearance: currentAppearance,
                    makeSource: {
                        let renderer = ImageRenderer(
                            content: snapshotContent
                                .frame(width: width, height: height)
                                .environment(\.dynamicTypeSize, typeSize)
                                .environment(\.locale, currentLocale)
                        )
                        renderer.scale = scale
                        return renderer.cgImage
                    }
                )
                guard !Task.isCancelled else { return }
                if let image {
                    asyncBacking = image
                    asyncBackingKey = taskID
                }
            }
    }
}

/// 离线贴纸渲染入口；PNG 编码由调用方处理。
@MainActor
enum StickerImageRenderer {
    static func render(_ image: CGImage, appearance: StickerAppearance = .foodDieCut) throws -> CGImage {
        try DieCutStickerRenderer.render(image, appearance: appearance)
    }
}

/// 预览和成品使用相同的主体裁切范围。
struct StickerSubjectLayout {
    let crop: CGRect
    let canvas: CGSize

    init?(imageSize: CGSize, bounds: CGRect) {
        guard imageSize.width > 0, imageSize.height > 0 else { return nil }
        let imageRect = CGRect(origin: .zero, size: imageSize)
        let crop = CGRect(x: bounds.minX * imageSize.width, y: bounds.minY * imageSize.height,
                          width: bounds.width * imageSize.width, height: bounds.height * imageSize.height)
            .insetBy(dx: -2, dy: -2).integral.intersection(imageRect)
        guard !crop.isEmpty, !crop.isNull else { return nil }
        let padding = ceil(max(crop.width, crop.height) * StickerStyle.paddingFraction)
        self.crop = crop
        canvas = CGSize(width: crop.width + padding * 2, height: crop.height + padding * 2)
    }
}

/// 屏幕预览按成品的画布几何绘制；模切底纸在后台线程异步生成，不阻塞首帧与粒子消散动画。
struct StickerSubjectPreview: View {
    let image: UIImage
    let bounds: CGRect
    var appearance: StickerAppearance = .foodDieCut
    var cacheKey: String? = nil

    @Environment(\.displayScale) private var displayScale
    @State private var asyncRendered: UIImage?

    var body: some View {
        GeometryReader { geometry in
            if let cgImage = image.cgImage,
               let layout = StickerSubjectLayout(imageSize: CGSize(width: cgImage.width, height: cgImage.height), bounds: bounds) {
                let scale = min(geometry.size.width / layout.canvas.width, geometry.size.height / layout.canvas.height)
                let size = CGSize(width: layout.canvas.width * scale, height: layout.canvas.height * scale)
                let offsetX = (layout.canvas.width - layout.crop.width) / 2 - layout.crop.minX
                let offsetY = (layout.canvas.height - layout.crop.height) / 2 - layout.crop.minY
                let pixelScale = max(1, min(3, displayScale))
                let stableKey = cacheKey ?? "subject-\(ObjectIdentifier(image).hashValue)"
                let fullKey = "\(stableKey)|\(Int((size.width * pixelScale).rounded()))x\(Int((size.height * pixelScale).rounded()))|\(appearance.hashValue)"
                let ready = StickerBackingCache.shared.cachedBacking(forKey: fullKey) ?? asyncRendered

                ZStack {
                    if let ready {
                        Image(uiImage: ready)
                            .resizable()
                            .frame(width: size.width, height: size.height)
                    } else {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: CGFloat(cgImage.width) * scale, height: CGFloat(cgImage.height) * scale)
                            .position(x: (offsetX + CGFloat(cgImage.width) / 2) * scale,
                                      y: (offsetY + CGFloat(cgImage.height) / 2) * scale)
                            .frame(width: size.width, height: size.height)
                            .clipped()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: fullKey) {
                    if let cached = StickerBackingCache.shared.cachedBacking(forKey: fullKey) {
                        asyncRendered = cached
                        return
                    }
                    guard size.width > 0, size.height > 0 else { return }
                    let rendered = await Task.detached(priority: .userInitiated) {
                        try? DieCutStickerRenderer.renderCroppedSubject(
                            from: cgImage,
                            bounds: bounds,
                            targetSize: size,
                            pixelScale: pixelScale,
                            appearance: appearance
                        )
                    }.value
                    guard !Task.isCancelled, let rendered else { return }
                    let uiImage = UIImage(cgImage: rendered, scale: pixelScale, orientation: .up)
                    StickerBackingCache.shared.store(uiImage, forKey: fullKey)
                    asyncRendered = uiImage
                }
            }
        }
    }
}

enum StickerImageGeometry {
    /// 扫描四边 Alpha 通道返回非透明内容最小外接像素矩形（含 2px 保守外扩），消除旋转画布多余透明留白。
    nonisolated static func contentBounds(in source: CGImage, alphaThreshold: UInt8 = 2) -> CGRect? {
        guard source.width > 0, source.height > 0 else { return nil }
        switch source.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return CGRect(x: 0, y: 0, width: source.width, height: source.height)
        default: break
        }

        let scale = min(1, 512 / CGFloat(max(source.width, source.height)))
        let width = max(1, Int(ceil(CGFloat(source.width) * scale)))
        let height = max(1, Int(ceil(CGFloat(source.height) * scale)))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        var minX = width
        var maxX = -1
        var minY = height
        var maxY = -1
        for y in 0..<height {
            let rowBase = y * width
            for x in 0..<width where pixels[(rowBase + x) * 4 + 3] > alphaThreshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        let scaleX = CGFloat(source.width) / CGFloat(width)
        let scaleY = CGFloat(source.height) / CGFloat(height)
        let rawRect = CGRect(
            x: floor(CGFloat(minX) * scaleX),
            y: floor(CGFloat(minY) * scaleY),
            width: ceil(CGFloat(maxX + 1) * scaleX) - floor(CGFloat(minX) * scaleX),
            height: ceil(CGFloat(maxY + 1) * scaleY) - floor(CGFloat(minY) * scaleY)
        )
        let sourceRect = CGRect(x: 0, y: 0, width: source.width, height: source.height)
        let expanded = rawRect.insetBy(dx: -2, dy: -2).integral.intersection(sourceRect)
        return expanded.isEmpty ? nil : expanded
    }

    nonisolated static func trimmingVerticalTransparency(_ source: CGImage) -> CGImage {
        guard source.width > 0, source.height > 0 else { return source }
        switch source.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return source
        default: break
        }

        let scale = min(1, 512 / CGFloat(max(source.width, source.height)))
        let width = max(1, Int(ceil(CGFloat(source.width) * scale)))
        let height = max(1, Int(ceil(CGFloat(source.height) * scale)))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return source }
        var first = height
        var last = -1
        for y in 0..<height {
            for x in 0..<width where pixels[(y * width + x) * 4 + 3] > 1 {
                first = min(first, y)
                last = max(last, y)
                break
            }
        }
        guard last >= first else { return source }
        let padding = max(2, Int(ceil(CGFloat(width) * 0.02)))
        let top = max(0, Int(floor(CGFloat(max(0, first - padding)) / CGFloat(height) * CGFloat(source.height))))
        let bottom = min(source.height, Int(ceil(CGFloat(min(height, last + 1 + padding)) / CGFloat(height) * CGFloat(source.height))))
        guard bottom > top, top > 0 || bottom < source.height,
              let cropped = source.cropping(to: CGRect(x: 0, y: top, width: source.width, height: bottom - top)) else { return source }
        return cropped
    }
}
