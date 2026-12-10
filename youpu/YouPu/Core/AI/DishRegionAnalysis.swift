import CoreGraphics
import Foundation

protocol DishRegionAnalyzing: Sendable {
    func analyzeDishRegion(in photo: PreparedPhoto) async throws -> DishRegionDecision
}

struct DishRegionResponseDTO: Decodable, Sendable, Equatable {
    let isPlatable: Bool
    let subjectPoints: [[Int]]?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case isPlatable = "is_platable"
        case subjectPoints = "subject_points"
    }
}

struct DishRegionRectangle: Sendable, Equatable {
    let minX: Int
    let minY: Int
    let maxX: Int
    let maxY: Int
    var negativePoints: [[Int]] = []

    var cgRect: CGRect {
        CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    var orderedPoints: [ImagePixelPoint] {
        [
            .init(x: minX, y: minY),
            .init(x: maxX, y: minY),
            .init(x: maxX, y: maxY),
            .init(x: minX, y: maxY),
        ]
    }
}

enum DishRegionDecision: Sendable, Equatable {
    case platable(DishRegionRectangle)
    case notPlatable
}

enum DishRegionValidationError: Error, Sendable, Equatable {
    case invalidImageSize
    case invalidJSON
    case unexpectedFields([String])
    case coordinatesPresentForNonPlatable
    case missingSubjectPoints
    case invalidPointCount
    case invalidRectangleOrder
    case degenerateRectangle
    case coordinateOutOfBounds
}

struct DishRegionResponseValidator: Sendable {
    private static let allowedKeys = Set(DishRegionResponseDTO.CodingKeys.allCases.map(\.rawValue))

    func decode(
        _ data: Data,
        imageWidth: Int,
        imageHeight: Int
    ) throws -> DishRegionDecision {
        guard imageWidth > 0, imageHeight > 0 else {
            throw DishRegionValidationError.invalidImageSize
        }

        let object: [String: Any]
        do {
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw DishRegionValidationError.invalidJSON
            }
            object = json
        } catch let error as DishRegionValidationError {
            throw error
        } catch {
            throw DishRegionValidationError.invalidJSON
        }

        let unexpected = Set(object.keys).subtracting(Self.allowedKeys).sorted()
        guard unexpected.isEmpty else {
            throw DishRegionValidationError.unexpectedFields(unexpected)
        }

        guard object["is_platable"] != nil, object["subject_points"] != nil else {
            throw DishRegionValidationError.invalidJSON
        }
        let response: DishRegionResponseDTO
        do {
            response = try JSONDecoder().decode(DishRegionResponseDTO.self, from: data)
        } catch {
            throw DishRegionValidationError.invalidJSON
        }

        if !response.isPlatable {
            guard object["subject_points"] is NSNull else {
                throw DishRegionValidationError.coordinatesPresentForNonPlatable
            }
            return .notPlatable
        }

        guard let points = response.subjectPoints else {
            throw DishRegionValidationError.missingSubjectPoints
        }
        guard points.count == 4, points.allSatisfy({ $0.count == 2 }) else {
            throw DishRegionValidationError.invalidPointCount
        }

        let topLeft = points[0]
        let bottomRight = points[2]
        guard points.allSatisfy({ point in
            (0...imageWidth).contains(point[0]) && (0...imageHeight).contains(point[1])
        }) else {
            throw DishRegionValidationError.coordinateOutOfBounds
        }

        return .platable(DishRegionRectangle(
            minX: topLeft[0], minY: topLeft[1],
            maxX: bottomRight[0], maxY: bottomRight[1]
        ))
    }
}
