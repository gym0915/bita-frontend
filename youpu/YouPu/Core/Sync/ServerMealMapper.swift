/**
 * [INPUT]: 依赖食记快照、摆盘识别与食记同步契约。
 * [OUTPUT]: 转换图片角色、矩形坐标和食谱冻结输入。
 * [POS]: 将服务端对角点展开为 MobileSAM 使用的四角。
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

    static func initialInput(_ snapshot: MealSnapshot) throws -> MealInitialInputDTO {
        guard snapshot.source == .recipe else { throw CocoaError(.coderInvalidValue) }
        let ingredients = snapshot.ingredients.map { ingredient in
            MealInitialInputDTO.Ingredient(id: ingredient.id.uuidString.lowercased(), name: ingredient.name,
                category: ingredient.category, isEstimated: ingredient.isEstimated,
                amounts: ingredient.amounts.map { amount in
                    .init(id: amount.id?.uuidString.lowercased(), value: amount.value, unit: amount.unit,
                          modifier: amount.modifier, sourceStepCode: amount.sourceStepCode,
                          sourceAnchor: amount.sourceAnchor, stepID: amount.stepID?.uuidString.lowercased())
                })
        }
        let steps = snapshot.steps.map { step in
            MealInitialInputDTO.Step(id: step.id.uuidString.lowercased(), phase: step.phase,
                sortOrder: step.sortOrder, sourceStepCode: step.sourceStepCode, details: step.details)
        }
        return MealInitialInputDTO(foods: [.init(name: snapshot.name, category: snapshot.category,
            cookingMethods: snapshot.cookingMethods, ingredients: ingredients, steps: steps)])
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
