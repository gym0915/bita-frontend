/**
 * [INPUT]: 依赖食记摆盘记录与服务端食记同步值。
 * [OUTPUT]: 提供图片角色和摆盘识别坐标的双向转换。
 * [POS]: 连接本机前景记录与服务端角色及资产 ID。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum ServerMealMapper {
    static func serverRole(_ role: String) -> String {
        role == "platingForeground" ? "plating_foreground" : role
    }

    static func localRole(_ role: String) -> String {
        role == "plating_foreground" ? "platingForeground" : role
    }

    static func clampUnit(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    static func recognition(_ value: ObjectRecognition) -> MealSyncRecognition {
        func normalized(_ points: [[Int]]?) -> [MealSyncPoint] {
            (points ?? []).compactMap { $0.count == 2
                ? MealSyncPoint(x: clampUnit(Double($0[0]) / 999), y: clampUnit(Double($0[1]) / 999)) : nil }
        }
        let coordinates = value.foregroundCoordinates.map { source in
            MealSyncCoordinates(imageWidth: source.imageWidth, imageHeight: source.imageHeight,
                subjectPoints: (source.subjectPoints ?? []).compactMap { $0.count == 2
                    ? MealSyncPoint(x: Double($0[0]), y: Double($0[1])) : nil })
        }
        return MealSyncRecognition(name: value.name.isEmpty ? nil : value.name,
            edible: value.edible ?? false, language: value.language,
            isPlatable: value.isPlatable ?? false, subjectPoints: normalized(value.subjectPoints),
            negativePoints: normalized(value.negativePoints), foregroundCoordinates: coordinates)
    }

    static func recognition(_ value: MealSyncRecognition) -> ObjectRecognition {
        func normalized(_ points: [MealSyncPoint]) -> [[Int]] {
            points.map { [Int(($0.x * 999).rounded()), Int(($0.y * 999).rounded())] }
        }
        var result = ObjectRecognition(name: value.name ?? "", edible: value.edible,
            language: value.language, isPlatable: value.isPlatable,
            subjectPoints: value.subjectPoints.isEmpty ? nil : normalized(value.subjectPoints),
            negativePoints: normalized(value.negativePoints))
        if let coordinates = value.foregroundCoordinates {
            result.foregroundCoordinates = .init(imageWidth: coordinates.imageWidth,
                imageHeight: coordinates.imageHeight,
                subjectPoints: coordinates.subjectPoints.isEmpty ? nil : coordinates.subjectPoints.map {
                    [Int($0.x.rounded()), Int($0.y.rounded())]
                })
        }
        return result
    }
}
