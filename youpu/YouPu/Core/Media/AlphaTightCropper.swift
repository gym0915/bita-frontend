/**
 * [INPUT]: 依赖 CoreGraphics 的像素与 Alpha 通道。
 * [OUTPUT]: 返回保留安全边距的原像素裁切图。
 * [POS]: 只供持久透明图编码使用。识别前景保留完整画布。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics

enum AlphaTightCropper {
    static func crop(_ image: CGImage) -> CGImage {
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
            for x in 0..<width where pixels[y * alpha.bytesPerRow + x * 4 + 3] != 0 {
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard right >= left else { return image }
        let margin = 3
        let x = max(0, left - margin)
        let y = max(0, top - margin)
        let endX = min(width, right + margin + 1)
        let endY = min(height, bottom + margin + 1)
        return image.cropping(to: CGRect(x: x, y: y, width: endX - x, height: endY - y)) ?? image
    }
}
