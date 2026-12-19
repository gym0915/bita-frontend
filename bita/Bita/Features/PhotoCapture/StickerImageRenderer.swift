/**
 * [INPUT]: 依赖 CoreGraphics、主体裁切几何和 QiShiRadius。
 * [OUTPUT]: 提供贴纸样式、模切渲染器和离屏成品渲染入口。
 * [POS]: 原图与盘图共用暖纸、模切和落纸阴影。实时预览可单独渲染底纸。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics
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

    nonisolated static func renderOriginalPhoto(_ source: CGImage) throws -> CGImage {
        let size = CGSize(width: source.width, height: source.height)
        guard let context = makeContext(width: source.width, height: source.height) else {
            throw RecipeImageError.invalidSubject
        }

        let reference = min(size.width, size.height * StickerStyle.maxAspectRatioForRing)
        let padding = reference * StickerStyle.paddingFraction
        let canvas = CGRect(origin: .zero, size: size)
        let fitScale = min((size.width - 2 * padding) / size.width, (size.height - 2 * padding) / size.height)
        let photo = CGRect(
            x: canvas.midX - size.width * fitScale / 2,
            y: canvas.midY - size.height * fitScale / 2,
            width: size.width * fitScale,
            height: size.height * fitScale
        )
        let radius = min(QiShiRadius.card * max(size.width, size.height) / 240,
                         min(photo.width, photo.height) / 2)
        context.interpolationQuality = .high
        context.addPath(CGPath(roundedRect: photo, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.clip()
        context.draw(source, in: photo)
        guard let staged = context.makeImage() else { throw RecipeImageError.invalidSubject }
        return try render(staged, appearance: .foodDieCut)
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

        // 大图在 <= 512px 单通道网格上计算距离场并合成阴影，再单次放大到目标尺寸，主体彩图仍按原分辨率叠放。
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

        // 1) 在工作网格尺寸上叠阴影 + 纸片，避免全分辨率下两次高斯阴影绘制
        guard let small = makeContext(width: workWidth, height: workHeight) else {
            throw RecipeImageError.invalidSubject
        }
        let smallRect = CGRect(x: 0, y: 0, width: workWidth, height: workHeight)
        small.interpolationQuality = .high

        let shadow = appearance.shadow
        let intensity = max(0, shadow.intensity)
        if intensity > 0, workBorder > 0 {
            let layers: [(opacity: Double, offsetRatio: CGFloat, radiusRatio: CGFloat)] = [
                (shadow.ambientOpacity * intensity, shadow.ambientOffsetYRatio, shadow.ambientRadiusRatio),
                (shadow.contactOpacity * intensity, shadow.contactOffsetYRatio, shadow.contactRadiusRatio)
            ]
            for layer in layers where layer.opacity > 0 {
                // CGContext 原点在左下角，负 height 表示阴影向图片正下方偏移。
                small.saveGState()
                small.setShadow(
                    offset: CGSize(width: 0, height: -workBorder * layer.offsetRatio),
                    blur: workBorder * layer.radiusRatio * 2,
                    color: cgColor(shadow.color, alphaMultiplier: layer.opacity)
                )
                small.draw(paperImage, in: smallRect)
                small.restoreGState()
            }
        }

        // 无阴影再覆盖一遍纸片本体，保证暖白纸面与极细切口边纯净无二次混暗。
        small.draw(paperImage, in: smallRect)
        guard let smallBacking = small.makeImage() else { throw RecipeImageError.invalidSubject }

        // 2) 仅放大一次到目标画布尺寸
        if workWidth == targetWidth, workHeight == targetHeight {
            return smallBacking
        }
        guard let context = makeContext(width: targetWidth, height: targetHeight) else {
            throw RecipeImageError.invalidSubject
        }
        context.interpolationQuality = .high
        context.draw(smallBacking, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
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

/// 离线贴纸渲染入口。PNG 编码由调用方执行。
enum StickerImageRenderer {
    nonisolated static func render(_ image: CGImage, appearance: StickerAppearance = .foodDieCut) throws -> CGImage {
        try DieCutStickerRenderer.render(image, appearance: appearance)
    }

    nonisolated static func renderOriginalPhoto(_ photo: CGImage) throws -> CGImage {
        try DieCutStickerRenderer.renderOriginalPhoto(photo)
    }
}
