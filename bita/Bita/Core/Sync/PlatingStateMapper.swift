/**
 * [INPUT]: 依赖摆盘同步值、贴纸框和识别结果。
 * [OUTPUT]: 提供食谱和食记共用的摆盘、贴纸框及识别坐标映射。
 * [POS]: 归一化图片坐标，将服务端矩形对角点展开为本地四角。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum PlatingStateMapper {
    static func state(
        disabled: Bool, vesselID: String?, placement: PlatePlacement?,
        foreground: MealSyncImageBinding?, recognition: ObjectRecognition?
    ) -> MealSyncPlating {
        MealSyncPlating(disabled: disabled, vesselId: vesselID.map(Self.vesselID),
            placement: placement, foregroundRole: foreground?.role, foregroundAssetId: foreground?.assetId,
            recognition: recognition.map(Self.recognition))
    }

    static func vesselID(_ value: String) -> String {
        UUID(uuidString: value)?.uuidString.lowercased() ?? value
    }

    static func bounds(_ value: CGRect) -> MealSyncRect {
        MealSyncRect(x: clampUnit(value.origin.x), y: clampUnit(value.origin.y),
            width: clampUnit(value.size.width), height: clampUnit(value.size.height))
    }

    static func bounds(_ value: MealSyncRect) -> CGRect {
        CGRect(x: clampUnit(value.x), y: clampUnit(value.y),
            width: clampUnit(value.width), height: clampUnit(value.height))
    }

    private static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    static func recognition(_ value: Recipe.PlatableAnalysis) -> ObjectRecognition {
        var result = ObjectRecognition(name: value.name ?? "", edible: value.edible, language: value.language,
            isPlatable: value.isPlatable, subjectPoints: value.normalizedSubjectPoints, negativePoints: value.negativePoints)
        if value.coordinateSpace == "foreground_pixels_v1", value.imageWidth > 0, value.imageHeight > 0 {
            result.foregroundCoordinates = .init(imageWidth: value.imageWidth, imageHeight: value.imageHeight,
                subjectPoints: value.subjectPoints)
        }
        return result
    }

    static func recipeAnalysis(_ value: MealSyncRecognition) -> Recipe.PlatableAnalysis {
        let result = recognition(value)
        let coordinates = result.foregroundCoordinates
        return .init(isPlatable: value.isPlatable, subjectPoints: coordinates?.subjectPoints,
            imageWidth: coordinates?.imageWidth ?? 0, imageHeight: coordinates?.imageHeight ?? 0,
            promptVersion: "server-plating-recognition", name: value.name, language: value.language,
            coordinateSpace: coordinates == nil ? nil : "foreground_pixels_v1", normalizedSubjectPoints: result.subjectPoints,
            edible: value.edible, negativePoints: result.negativePoints)
    }

    private static func rectangleCorners(_ diagonal: [[Int]]) -> [[Int]] {
        guard diagonal.count == 2 else { return diagonal }
        let topLeft = diagonal[0], bottomRight = diagonal[1]
        return [topLeft, [bottomRight[0], topLeft[1]], bottomRight, [topLeft[0], bottomRight[1]]]
    }

    private static func rectangleDiagonal(_ points: [MealSyncPoint]) -> [MealSyncPoint] {
        guard points.count == 4,
              points[1] == MealSyncPoint(x: points[2].x, y: points[0].y),
              points[3] == MealSyncPoint(x: points[0].x, y: points[2].y) else { return points }
        return [points[0], points[2]]
    }

    static func recognition(_ value: ObjectRecognition) -> MealSyncRecognition {
        func normalized(_ points: [[Int]]?) -> [MealSyncPoint] {
            (points ?? []).compactMap { $0.count == 2
                ? MealSyncPoint(x: clampUnit(Double($0[0]) / 999), y: clampUnit(Double($0[1]) / 999)) : nil }
        }
        let coordinates = value.foregroundCoordinates.map { source in
            MealSyncCoordinates(imageWidth: source.imageWidth, imageHeight: source.imageHeight,
                subjectPoints: rectangleDiagonal((source.subjectPoints ?? []).compactMap { $0.count == 2
                    ? MealSyncPoint(x: Double($0[0]), y: Double($0[1])) : nil }))
        }
        return MealSyncRecognition(name: value.name.isEmpty ? nil : value.name,
            edible: value.edible ?? false, language: value.language,
            isPlatable: value.isPlatable ?? false, subjectPoints: rectangleDiagonal(normalized(value.subjectPoints)),
            negativePoints: normalized(value.negativePoints), foregroundCoordinates: coordinates)
    }

    static func recognition(_ value: MealSyncRecognition) -> ObjectRecognition {
        func normalized(_ points: [MealSyncPoint]) -> [[Int]] {
            points.map { [Int((clampUnit($0.x) * 999).rounded()), Int((clampUnit($0.y) * 999).rounded())] }
        }
        var result = ObjectRecognition(name: value.name ?? "", edible: value.edible,
            language: value.language, isPlatable: value.isPlatable,
            subjectPoints: value.subjectPoints.isEmpty ? nil : rectangleCorners(normalized(value.subjectPoints)),
            negativePoints: normalized(value.negativePoints))
        if let coordinates = value.foregroundCoordinates, coordinates.imageWidth > 0, coordinates.imageHeight > 0 {
            let points = coordinates.subjectPoints.compactMap { point -> [Int]? in
                guard let x = Int(exactly: point.x.rounded()), let y = Int(exactly: point.y.rounded()),
                      (0...coordinates.imageWidth).contains(x), (0...coordinates.imageHeight).contains(y) else { return nil }
                return [x, y]
            }
            result.foregroundCoordinates = .init(imageWidth: coordinates.imageWidth,
                imageHeight: coordinates.imageHeight,
                subjectPoints: points.isEmpty || points.count != coordinates.subjectPoints.count
                    ? nil : rectangleCorners(points))
        }
        return result
    }
}
