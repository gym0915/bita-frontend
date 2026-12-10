/**
 * [INPUT]: 依赖 Foundation、CoreGraphics 与 UIKit。
 * [OUTPUT]: 提供器皿模板、选盘分类、选择状态与合成布局常量。
 * [POS]: 选盘数据模型，供选盘视图、状态中心与图片合成器共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import CoreGraphics
import UIKit

/// 内置器皿属性与素材引用；类别由 vesselType 决定，不写入稳定标识。
struct VesselTemplate: Codable, Hashable, Identifiable, Sendable {
    struct ThemeColor: Codable, Hashable, Sendable {
        let light: String
        let dark: String
    }

    struct SecondaryColor: Codable, Hashable, Sendable {
        let name: String
        let light: String
        let dark: String
    }

    let id: String
    let name: String
    let nameEn: String
    let imageUrl: String
    let width: Int
    let height: Int
    let hasAlpha: Bool
    let vesselType: String
    let shape: String
    let innerShape: String?
    let material: String
    let viewAngle: String
    let primaryColor: String
    let secondaryColors: [SecondaryColor]
    let innerColor: String?
    let themePrimaryColor: ThemeColor
    let style: [String]
    let pattern: String
    let visualComplexity: String
    let patternPlacement: String

    private struct Catalog: Decodable {
        let schemaVersion: Int
        let vessels: [VesselTemplate]
        let defaultArtwork: VesselTemplate
    }

    /// 打包目录损坏属于构建错误，禁止静默回退到不存在的旧盘子。
    private static let catalog: Catalog = {
        guard let data = NSDataAsset(name: "VesselCatalog")?.data,
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data),
              catalog.schemaVersion == 2, !catalog.vessels.isEmpty,
              Set(catalog.vessels.map(\.id)).count == catalog.vessels.count,
              catalog.vessels.allSatisfy({ $0.assetName != nil }) else {
            preconditionFailure("内置器皿目录无效")
        }
        return catalog
    }()

    static var options: [VesselTemplate] { catalog.vessels }

    /// 占位图仅提供展示主题，永不加入可选器皿。
    static var defaultArtwork: VesselTemplate { catalog.defaultArtwork }

    static func defaultOption(in options: [VesselTemplate] = options) -> VesselTemplate {
        options.first ?? Self.options[0]
    }

    var rawValue: String { id }
    var nameKey: String { "vessel." + id + ".name" }
    var assetName: String? {
        guard imageUrl.hasPrefix("asset://") else { return nil }
        let name = String(imageUrl.dropFirst("asset://".count))
        return name.isEmpty ? nil : name
    }
}

/// 现有选盘流程复用通用器皿目录，避免扩大本次页面改动。
typealias PlateTemplate = VesselTemplate

enum PlatePickerCategory: Hashable, Identifiable {
    case vessel(String)

    var id: String {
        switch self {
        case .vessel(let type): "vessel-\(type)"
        }
    }

    static var options: [Self] {
        let types = PlateTemplate.options.reduce(into: [String]()) { result, template in
            if !result.contains(template.vesselType) { result.append(template.vesselType) }
        }
        return types.map(Self.vessel)
    }

    var templates: [PlateTemplate] {
        switch self {
        case .vessel(let type): PlateTemplate.options.filter { $0.vesselType == type }
        }
    }

    static func forTemplate(_ template: PlateTemplate) -> Self {
        .vessel(template.vesselType)
    }
}

struct PlateSelection: Hashable, Sendable {
    var template: PlateTemplate = PlateTemplate.defaultOption()
    var angle: Double = 0
    var foodScale: CGFloat = 1
    /// 相对盘面边长的食物中心位移。
    var foodOffset: CGSize = .zero

    var placement: PlatePlacement {
        PlatePlacement(foodScale: Double(foodScale), offsetX: Double(foodOffset.width),
                       offsetY: Double(foodOffset.height), plateAngle: angle)
    }

    init(template: PlateTemplate = PlateTemplate.defaultOption(), angle: Double = 0,
         foodScale: CGFloat = 1, foodOffset: CGSize = .zero) {
        self.template = template
        self.angle = angle
        self.foodScale = foodScale
        self.foodOffset = foodOffset
    }

    init(template: PlateTemplate, placement: PlatePlacement) {
        self.init(template: template, angle: placement.plateAngle,
                  foodScale: min(max(CGFloat(placement.foodScale), PlateCompositionLayout.minimumFoodScale), PlateCompositionLayout.maximumFoodScale),
                  foodOffset: CGSize(width: placement.offsetX, height: placement.offsetY))
    }
}

/// 盘面保持原尺寸；旋转只扩展透明画布，不缩小盘子与食物。
enum PlateCompositionLayout {
    static let outputSize: CGFloat = 1200
    static let rotationCanvasScale: CGFloat = sqrt(2)
    /// 保留全幅比例并以盘面宽度适配，旋转不改变照片构图。
    static func photoSize(source: CGSize, plateSide: CGFloat) -> CGSize {
        CGSize(width: plateSide, height: plateSide * source.height / source.width)
    }

    static let stickerRatio: CGFloat = 0.78
    static let minimumFoodScale: CGFloat = 0.70
    static let maximumFoodScale: CGFloat = 1.20
    static let pinchSensitivity: CGFloat = 0.65

    static func foodScale(base: CGFloat, magnification: CGFloat) -> CGFloat {
        let adjusted = pow(max(magnification, 0.01), pinchSensitivity)
        return min(max(base * adjusted, minimumFoodScale), maximumFoodScale)
    }

    static func foodOffset(_ offset: CGSize, foodSize: CGSize, plateSide: CGFloat) -> CGSize {
        let xLimit = max(0, (plateSide - foodSize.width) / (2 * plateSide))
        let yLimit = max(0, (plateSide - foodSize.height) / (2 * plateSide))
        return CGSize(width: min(max(offset.width, -xLimit), xLimit),
                      height: min(max(offset.height, -yLimit), yLimit))
    }
    static let foodShadowBlurRatio: CGFloat = 0.012
    static let foodShadowOffsetRatio: CGFloat = 0.004
    static var foodContactShadow: CGColor { CGColor(gray: 0, alpha: 0.22) }

    /// 以主体可见范围而非透明画布适配盘心，预览和保存共用。
    static func subjectSize(source: CGSize, plateSide: CGFloat) -> CGSize {
        let scale = min(plateSide / source.width,
                        plateSide * stickerRatio / max(source.width, source.height))
        return CGSize(width: source.width * scale, height: source.height * scale)
    }

    static func canvasScale(angle: Double) -> CGFloat {
        let radians = angle.truncatingRemainder(dividingBy: 360) * .pi / 180
        let scale = abs(cos(radians)) + abs(sin(radians))
        return abs(scale - 1) < 0.000000001 ? 1 : CGFloat(scale)
    }
}
