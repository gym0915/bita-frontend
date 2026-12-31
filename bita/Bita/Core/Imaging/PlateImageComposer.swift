/**
 * [INPUT]: 依赖 StickerImageGeometry、PhotoSubjectBuilder、CoreImage/ImageIO/UIKit、PlateSelection 几何常量、PlatingAssetImageLoader 双源加载器与 DieCutStickerRenderer 模切渲染引擎。
 * [OUTPUT]: 校验食物图可见范围。提供 PlateImageComposing 协议、PlateCompositionError 与 PlateImageComposer 离线合成器。
 * [POS]: 选盘合成出口，支持内置与云端/已下架器皿图合成并完成四边紧致裁切与 .dieCut 模切贴纸烘焙，供食谱与食记共享同一视觉资产。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers

protocol PlateImageComposing: Sendable {
    func compose(_ photo: PhotoCaptureResult, selection: PlateSelection) async throws -> Data
}

enum PlateCompositionError: Error, Equatable { case invalidImage, missingTemplate }

/// 合成、四边紧致透明裁切、模切贴纸烘焙与 PNG 编码均离开主 actor，盘沿旋转不会带动照片旋转。
actor PlateImageComposer: PlateImageComposing {
    private let maximumPlateSide: CGFloat?
    private let imageLoader: PlatingAssetImageLoader

    init(maximumPlateSide: CGFloat? = nil, imageLoader: PlatingAssetImageLoader = .shared) {
        self.maximumPlateSide = maximumPlateSide
        self.imageLoader = imageLoader
    }

    nonisolated static func visibleFood(_ data: Data) -> UIImage? {
        guard let image = UIImage(data: data), let source = image.cgImage,
              StickerImageGeometry.contentBounds(in: source) != nil else { return nil }
        return image
    }

    /// 分割框可能只覆盖透明背景。此时复用已抠出的前景。
    nonisolated static func editableFood(foreground: PreparedPhoto, segmentation: MobileSAMSegmentation) throws -> Data {
        let subject = try PhotoSubjectBuilder.build(photo: foreground, segmentation: segmentation)
        if let food = croppedFood(subject), let pixels = food.cgImage,
           StickerImageGeometry.contentBounds(in: pixels) != nil, let data = food.pngData() {
            return data
        }
        guard let source = UIImage(data: foreground.data)?.cgImage,
              let bounds = StickerImageGeometry.contentBounds(in: source),
              ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(source.alphaInfo),
              let crop = source.cropping(to: bounds),
              let data = UIImage(cgImage: crop).pngData() else {
            throw PlateCompositionError.invalidImage
        }
        return data
    }

    /// 先裁出食物，再按原像素居中补为正方形；预览与保存共用同一透明画布。
    nonisolated static func croppedFood(_ subject: PhotoSubject) -> UIImage? {
        guard let source = UIImage(data: subject.image)?.cgImage else { return nil }
        let crop = CGRect(x: subject.bounds.minX * CGFloat(source.width), y: subject.bounds.minY * CGFloat(source.height),
                          width: subject.bounds.width * CGFloat(source.width), height: subject.bounds.height * CGFloat(source.height))
            .integral.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard !crop.isEmpty, let cropped = source.cropping(to: crop) else { return nil }
        let side = max(cropped.width, cropped.height)
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // 整像素平移避免重采样；奇数差值两侧留白最多相差一个像素。
        context.draw(cropped, in: CGRect(
            x: (side - cropped.width) / 2, y: (side - cropped.height) / 2,
            width: cropped.width, height: cropped.height
        ))
        guard let square = context.makeImage() else { return nil }
        return UIImage(cgImage: square)
    }

    func compose(_ photo: PhotoCaptureResult, selection: PlateSelection) async throws -> Data {
        try Task.checkCancellation()
        guard photo.isPlatable else {
            throw PlateCompositionError.invalidImage
        }
        guard let plate = await imageLoader.loadFullImage(for: selection.template) else {
            throw PlateCompositionError.missingTemplate
        }
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let food = photo.editableFoodImage.flatMap(UIImage.init(data:))
                    ?? photo.subject.flatMap(Self.croppedFood) else {
                throw PlateCompositionError.invalidImage
            }

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            // 默认以素材像素尺寸合成，旋转只扩展透明画布，随后由模切管线统一四边紧致裁切与留白。
            let nativeSide = plate.size.width * plate.scale
            let side = min(nativeSide, maximumPlateSide ?? nativeSide)
            let canvas = ceil(side * PlateCompositionLayout.canvasScale(angle: selection.angle))
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: canvas, height: canvas), format: format)
            let rect = CGRect(x: (canvas - side) / 2, y: (canvas - side) / 2, width: side, height: side)
            let composed = renderer.image { context in
                let cg = context.cgContext
                // 食物完整覆盖在实心盘面上，不被盘形遮罩或盘沿二次裁切。
                draw(plate, in: rect, angle: selection.angle, blendMode: .normal, context: cg)
                let baseFoodSize = PlateCompositionLayout.subjectSize(source: food.size, plateSide: side)
                let foodSize = CGSize(width: baseFoodSize.width * selection.foodScale,
                                      height: baseFoodSize.height * selection.foodScale)
                cg.saveGState()
                // 阴影跟随食物 alpha 轮廓，不生成矩形底色；按盘面尺寸缩放接触感。
                cg.setShadow(offset: CGSize(width: 0, height: side * PlateCompositionLayout.foodShadowOffsetRatio),
                             blur: side * PlateCompositionLayout.foodShadowBlurRatio,
                             color: PlateCompositionLayout.foodContactShadow)
                food.draw(in: CGRect(x: (canvas - foodSize.width) / 2 + selection.foodOffset.width * side,
                                     y: (canvas - foodSize.height) / 2 + selection.foodOffset.height * side,
                                     width: foodSize.width, height: foodSize.height))
                cg.restoreGState()
            }
            try Task.checkCancellation()
            guard let cgImage = composed.cgImage else { throw PlateCompositionError.invalidImage }
            let stickerImage = try DieCutStickerRenderer.renderTightlyTrimmedSticker(cgImage, appearance: .foodDieCut)
            try Task.checkCancellation()
            let data = try encodePNG(stickerImage)
            try Task.checkCancellation()
            return data
        }
    }

    private func encodePNG(_ image: CGImage) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw PlateCompositionError.invalidImage
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw PlateCompositionError.invalidImage
        }
        return output as Data
    }

    private func draw(_ image: UIImage, in rect: CGRect, angle: Double, blendMode: CGBlendMode, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: CGFloat(angle.truncatingRemainder(dividingBy: 360) * .pi / 180))
        image.draw(in: CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height),
                   blendMode: blendMode, alpha: 1)
        context.restoreGState()
    }
}
