import CoreGraphics
import Foundation
import SAMKit

struct MobileSAMBox: Sendable, Equatable {
    let x0: Int
    let y0: Int
    let x1: Int
    let y1: Int

    var samBox: SamBox {
        SamBox(x0: Float(x0), y0: Float(y0), x1: Float(x1), y1: Float(y1))
    }

    var orderedPoints: [ImagePixelPoint] {
        [
            .init(x: x0, y: y0),
            .init(x: x1, y: y0),
            .init(x: x1, y: y1),
            .init(x: x0, y: y1),
        ]
    }
}

enum MobileSAMCoordinateMappingError: Error, Sendable, Equatable {
    case invalidSourceSize
    case invalidTargetSize
    case invalidRectangle
    case emptyMappedRectangle
}

struct MobileSAMCoordinateMapper: Sendable {
    /// 同时为食谱和食记换算 V2 输出；原始归一化数据由调用方保留。
    func foregroundCoordinates(for recognition: ObjectRecognition, size: PixelSize) throws -> ObjectRecognition.ForegroundCoordinates? {
        guard let isPlatable = recognition.isPlatable else { return nil }
        guard size.isValid else { throw MobileSAMCoordinateMappingError.invalidTargetSize }
        guard isPlatable else {
            guard recognition.subjectPoints == nil else { throw MobileSAMCoordinateMappingError.invalidRectangle }
            return .init(imageWidth: size.width, imageHeight: size.height, subjectPoints: nil)
        }
        guard let points = recognition.subjectPoints, points.count == 4,
              points.allSatisfy({ $0.count == 2 && $0.allSatisfy { (0...999).contains($0) } }) else {
            throw MobileSAMCoordinateMappingError.invalidRectangle
        }
        guard points[0][0] == points[3][0], points[1][0] == points[2][0],
              points[0][1] == points[1][1], points[2][1] == points[3][1],
              points[0][0] < points[2][0], points[0][1] < points[2][1] else {
            throw MobileSAMCoordinateMappingError.invalidRectangle
        }
        // 按各点原有位置取整，避免有效边界因换算向内收缩。
        let pixelPoints = points.enumerated().map { index, point in
            let x = Double(point[0]) * Double(size.width) / 999
            let y = Double(point[1]) * Double(size.height) / 999
            return [Int(index == 0 || index == 3 ? floor(x) : ceil(x)),
                    Int(index < 2 ? floor(y) : ceil(y))]
        }
        QiShiLogger.info(.llm, "前景像素坐标：\(pixelPoints)，前景尺寸=\(size.width)x\(size.height)")
        return .init(imageWidth: size.width, imageHeight: size.height, subjectPoints: pixelPoints)
    }

    func map(
        _ rectangle: CGRect,
        from sourceSize: PixelSize,
        to targetSize: PixelSize
    ) throws -> MobileSAMBox {
        guard sourceSize.isValid else {
            throw MobileSAMCoordinateMappingError.invalidSourceSize
        }
        guard targetSize.isValid else {
            throw MobileSAMCoordinateMappingError.invalidTargetSize
        }
        guard rectangle.origin.x.isFinite,
              rectangle.origin.y.isFinite,
              rectangle.width.isFinite,
              rectangle.height.isFinite,
              rectangle.width > 0,
              rectangle.height > 0 else {
            throw MobileSAMCoordinateMappingError.invalidRectangle
        }

        let scaleX = Double(targetSize.width) / Double(sourceSize.width)
        let scaleY = Double(targetSize.height) / Double(sourceSize.height)
        let mappedMinX = Int(floor(Double(rectangle.minX) * scaleX))
        let mappedMinY = Int(floor(Double(rectangle.minY) * scaleY))
        let mappedMaxX = Int(ceil(Double(rectangle.maxX) * scaleX))
        let mappedMaxY = Int(ceil(Double(rectangle.maxY) * scaleY))

        let x0 = min(max(mappedMinX, 0), targetSize.width)
        let y0 = min(max(mappedMinY, 0), targetSize.height)
        let x1 = min(max(mappedMaxX, 0), targetSize.width)
        let y1 = min(max(mappedMaxY, 0), targetSize.height)
        guard x0 < x1, y0 < y1 else {
            throw MobileSAMCoordinateMappingError.emptyMappedRectangle
        }
        return MobileSAMBox(x0: x0, y0: y0, x1: x1, y1: y1)
    }
}
