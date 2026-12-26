import Foundation

/// 方向已烘平的像素画布；SAM 使用源图分辨率，LLM 使用单独的上传画布。
struct PreparedPhoto: Sendable, Equatable {
    let data: Data
    let pixelSize: PixelSize

    init(data: Data, pixelWidth: Int, pixelHeight: Int) {
        self.data = data
        pixelSize = PixelSize(width: pixelWidth, height: pixelHeight)
    }

    var pixelWidth: Int { pixelSize.width }
    var pixelHeight: Int { pixelSize.height }
}

/// 显式的像素尺寸避免把 SwiftUI 布局点与图像像素混用。
struct PixelSize: Sendable, Equatable {
    let width: Int
    let height: Int

    var isValid: Bool { width > 0 && height > 0 }
}

/// 图像像素坐标，原点位于左上角。
struct ImagePixelPoint: Sendable, Equatable {
    let x: Int
    let y: Int
}

import CoreGraphics

enum PhotoCaptureImageLayout {
    /// SAM 图为居中补边的正方形；先还原原图坐标，再定位可食主体。
    static func subjectFrame(
        bounds: CGRect, sourceSize: CGSize, containerSize: CGSize, containerCenter: CGPoint,
        fillsContainer: Bool = false
    ) -> CGRect {
        let photo = fillsContainer
            ? aspectFillRect(imageSize: sourceSize, in: containerSize)
            : aspectFitRect(imageSize: sourceSize, in: containerSize)
        guard sourceSize.width > 0, sourceSize.height > 0 else { return .zero }
        let canvasSide = max(sourceSize.width, sourceSize.height)
        let scale = photo.width / sourceSize.width
        let side = max(bounds.width, bounds.height) * canvasSide * scale
        let x = bounds.midX * canvasSide - (canvasSide - sourceSize.width) / 2
        let y = bounds.midY * canvasSide - (canvasSide - sourceSize.height) / 2
        return CGRect(
            x: containerCenter.x - photo.width / 2 + x * scale - side / 2,
            y: containerCenter.y - photo.height / 2 + y * scale - side / 2,
            width: side, height: side
        )
    }

    /// 与镜头、冻结帧和 GPU 消散共用居中裁切，主体始终沿用同一缩放比例。
    static func aspectFillRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else { return .zero }
        let scale = max(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (containerSize.width - size.width) / 2,
                      y: (containerSize.height - size.height) / 2, width: size.width, height: size.height)
    }

    static func aspectFitRect(imageSize: CGSize, in containerSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else { return .zero }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let fittedSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: (containerSize.width - fittedSize.width) / 2,
            y: (containerSize.height - fittedSize.height) / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    static func displayPoints(
        _ points: [FoodSubjectCoordinateDiagnostics.Point],
        canvasSize: PixelSize,
        imageRect: CGRect
    ) -> [CGPoint] {
        guard canvasSize.isValid, imageRect.width > 0, imageRect.height > 0 else { return [] }
        return points.map { point in
            CGPoint(
                x: imageRect.minX + CGFloat(point.x) / CGFloat(canvasSize.width) * imageRect.width,
                y: imageRect.minY + CGFloat(point.y) / CGFloat(canvasSize.height) * imageRect.height
            )
        }
    }
}
