import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 唯一接入点；关闭开关时原样返回分割输出，不修改 SAMKit 或贴纸生成。
enum FoodMaskCleanup {
    static let isEnabled = true
    // .adaptive 恢复第一版；.legacy 恢复最初算法；false 关闭全部清理。
    static let strategy: FoodMaskCleaner.Strategy = .adaptiveWithShape

    static func apply(to segmentation: MobileSAMSegmentation,
                      enabled: Bool = isEnabled) throws -> MobileSAMSegmentation {
        guard enabled else { return segmentation }
        let size = segmentation.pixelSize
        let raw: MobileSAMRawMask
        if let native = segmentation.nativeMask {
            raw = native
        } else {
            guard size.isValid,
                  let source = CGImageSourceCreateWithData(segmentation.mask as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width == size.width, image.height == size.height else { return segmentation }
            var bytes = Data(count: size.width * size.height)
            let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: size.width, height: size.height,
                    bitsPerComponent: 8, bytesPerRow: size.width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                return true
            }
            guard rendered else { return segmentation }
            raw = MobileSAMRawMask(width: size.width, height: size.height, alpha: bytes, score: segmentation.selectedScore)
        }
        var configuration = FoodMaskCleaner.Configuration()
        configuration.strategy = strategy
        let cleaned = try FoodMaskCleaner.clean(alpha: raw.alpha, width: raw.width, height: raw.height,
                                                configuration: configuration)
        guard cleaned.removedComponents > 0, size.isValid else { return segmentation }
        var resized = Data(count: size.width * size.height)
        let status = cleaned.alpha.withUnsafeBytes { source in
            resized.withUnsafeMutableBytes { target in
                var input = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: source.baseAddress!),
                    height: vImagePixelCount(raw.height), width: vImagePixelCount(raw.width), rowBytes: raw.width)
                var output = vImage_Buffer(data: target.baseAddress!, height: vImagePixelCount(size.height),
                    width: vImagePixelCount(size.width), rowBytes: size.width)
                return vImageScale_Planar8(&input, &output, nil, vImage_Flags(kvImageNoFlags))
            }
        }
        // 清理属于可撤销增强；编码失败继续使用原结果，不能阻断正常提取。
        guard status == kvImageNoError, let provider = CGDataProvider(data: resized as CFData),
              let image = CGImage(width: size.width, height: size.height, bitsPerComponent: 8,
                  bitsPerPixel: 8, bytesPerRow: size.width, space: CGColorSpaceCreateDeviceGray(),
                  bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                  shouldInterpolate: true, intent: .defaultIntent) else { return segmentation }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return segmentation }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return segmentation }
        try Task.checkCancellation()
        return MobileSAMSegmentation(mask: data as Data, pixelSize: size,
            selectedScore: segmentation.selectedScore, candidateScores: segmentation.candidateScores,
            nativeMask: MobileSAMRawMask(width: raw.width, height: raw.height, alpha: cleaned.alpha, score: raw.score))
    }
}
