/**
 * [INPUT]: 依赖 CoreGraphics 的像素与 Alpha 通道。
 * [OUTPUT]: 返回保留统一安全边距的原像素紧致裁切图。
 * [POS]: 供持久透明图编码与离线模切贴纸成品出口共用，保证盘图、Vision 贴纸与原图贴纸几何基准一致。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics

enum AlphaTightCropper {
    /// 与 StickerImageGeometry.contentBounds 对齐，过滤抗锯齿与有损压缩残留的极弱透明噪点。
    static let defaultAlphaThreshold: UInt8 = 2
    static let defaultMargin = 3

    static func crop(
        _ image: CGImage,
        alphaThreshold: UInt8 = defaultAlphaThreshold,
        margin: Int = defaultMargin
    ) -> CGImage {
        guard image.alphaInfo != .none, image.alphaInfo != .noneSkipFirst,
              image.alphaInfo != .noneSkipLast else { return image }
        let width = image.width
        let height = image.height
        guard let alpha = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = alpha.data else { return image }
        alpha.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var left = width, right = -1, top = height, bottom = -1
        for y in 0..<height {
            for x in 0..<width where pixels[y * alpha.bytesPerRow + x * 4 + 3] > alphaThreshold {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard right >= left else { return image }
        let safeMargin = max(0, margin)
        let x = max(0, left - safeMargin)
        let y = max(0, top - safeMargin)
        let endX = min(width, right + safeMargin + 1)
        let endY = min(height, bottom + safeMargin + 1)
        return image.cropping(to: CGRect(x: x, y: y, width: endX - x, height: endY - y)) ?? image
    }
}
