/**
 * [INPUT]: 依赖 Foundation、CoreGraphics、UIKit 与 PlatingCatalog 动态目录存储。
 * [OUTPUT]: 提供含可选 Pro 标记的器皿模板、选盘分类、选择状态与合成布局常量。
 * [POS]: 选盘数据模型，供选盘视图、状态中心与图片合成器共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import CoreGraphics
import UIKit

/// 内置与云端器皿属性与素材引用；类别由 vesselType 决定，不写入稳定标识。
struct VesselTemplate: Codable, Hashable, Identifiable, Sendable {
    struct ThemeColor: Codable, Hashable, Sendable {
        let light: String
        let dark: String

        static let defaultNeutral = ThemeColor(light: "#FFF1E8", dark: "#30221B")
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
    let thumbUrl: String?
    let plainImageUrl: String?
    let textureImageUrl: String?
    let sha256: String?
    let plainSha256: String?
    let textureSha256: String?
    let sortOrder: Int?
    let isPro: Bool?
    let isRetired: Bool

    init(
        id: String,
        name: String,
        nameEn: String? = nil,
        imageUrl: String,
        width: Int = 1254,
        height: Int = 1254,
        hasAlpha: Bool = true,
        vesselType: String = "plate",
        shape: String = "circle",
        innerShape: String? = nil,
        material: String = "ceramic",
        viewAngle: String = "top",
        primaryColor: String = "beige",
        secondaryColors: [SecondaryColor] = [],
        innerColor: String? = nil,
        themePrimaryColor: ThemeColor = .defaultNeutral,
        style: [String] = [],
        pattern: String = "other",
        visualComplexity: String = "medium",
        patternPlacement: String = "full",
        thumbUrl: String? = nil,
        plainImageUrl: String? = nil,
        textureImageUrl: String? = nil,
        sha256: String? = nil,
        plainSha256: String? = nil,
        textureSha256: String? = nil,
        sortOrder: Int? = nil,
        isPro: Bool? = nil,
        isRetired: Bool = false
    ) {
        self.id = id
        self.name = name
        self.nameEn = nameEn ?? name
        self.imageUrl = imageUrl
        self.width = width
        self.height = height
        self.hasAlpha = hasAlpha
        self.vesselType = vesselType
        self.shape = shape
        self.innerShape = innerShape
        self.material = material
        self.viewAngle = viewAngle
        self.primaryColor = primaryColor
        self.secondaryColors = secondaryColors
        self.innerColor = innerColor
        self.themePrimaryColor = themePrimaryColor
        self.style = style
        self.pattern = pattern
        self.visualComplexity = visualComplexity
        self.patternPlacement = patternPlacement
        self.thumbUrl = thumbUrl
        self.plainImageUrl = plainImageUrl
        self.textureImageUrl = textureImageUrl
        self.sha256 = sha256
        self.plainSha256 = plainSha256
        self.textureSha256 = textureSha256
        self.sortOrder = sortOrder
        self.isPro = isPro
        self.isRetired = isRetired
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, nameEn, imageUrl, width, height, hasAlpha
        case vesselType, shape, innerShape, material, viewAngle
        case primaryColor, secondaryColors, innerColor, themePrimaryColor
        case style, pattern, visualComplexity, patternPlacement
        case thumbUrl, plainImageUrl, textureImageUrl
        case sha256, plainSha256, textureSha256, sortOrder, isPro, isRetired
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        let decodedName = try container.decodeIfPresent(String.self, forKey: .name)
        name = (decodedName?.isEmpty == false ? decodedName : nil) ?? id
        let decodedNameEn = try container.decodeIfPresent(String.self, forKey: .nameEn)
        nameEn = (decodedNameEn?.isEmpty == false ? decodedNameEn : nil) ?? name
        imageUrl = try container.decode(String.self, forKey: .imageUrl)
        width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 1254
        height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 1254
        hasAlpha = try container.decodeIfPresent(Bool.self, forKey: .hasAlpha) ?? true
        let decodedType = try container.decodeIfPresent(String.self, forKey: .vesselType)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        vesselType = decodedType?.isEmpty == false ? decodedType! : "plate"
        shape = try container.decodeIfPresent(String.self, forKey: .shape) ?? "circle"
        innerShape = try container.decodeIfPresent(String.self, forKey: .innerShape)
        material = try container.decodeIfPresent(String.self, forKey: .material) ?? "ceramic"
        viewAngle = try container.decodeIfPresent(String.self, forKey: .viewAngle) ?? "top"
        primaryColor = try container.decodeIfPresent(String.self, forKey: .primaryColor) ?? "beige"
        secondaryColors = try container.decodeIfPresent([SecondaryColor].self, forKey: .secondaryColors) ?? []
        innerColor = try container.decodeIfPresent(String.self, forKey: .innerColor)
        themePrimaryColor = try container.decodeIfPresent(ThemeColor.self, forKey: .themePrimaryColor) ?? .defaultNeutral
        style = try container.decodeIfPresent([String].self, forKey: .style) ?? []
        pattern = try container.decodeIfPresent(String.self, forKey: .pattern) ?? "other"
        visualComplexity = try container.decodeIfPresent(String.self, forKey: .visualComplexity) ?? "medium"
        patternPlacement = try container.decodeIfPresent(String.self, forKey: .patternPlacement) ?? "full"
        thumbUrl = Self.trimmedOptional(try container.decodeIfPresent(String.self, forKey: .thumbUrl))
        plainImageUrl = Self.trimmedOptional(try container.decodeIfPresent(String.self, forKey: .plainImageUrl))
        textureImageUrl = Self.trimmedOptional(try container.decodeIfPresent(String.self, forKey: .textureImageUrl))
        sha256 = Self.trimmedOptional(try container.decodeIfPresent(String.self, forKey: .sha256))
        plainSha256 = Self.trimmedOptional(try container.decodeIfPresent(String.self, forKey: .plainSha256))
        textureSha256 = Self.trimmedOptional(try container.decodeIfPresent(String.self, forKey: .textureSha256))
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder)
        isPro = try container.decodeIfPresent(Bool.self, forKey: .isPro)
        isRetired = try container.decodeIfPresent(Bool.self, forKey: .isRetired) ?? false
    }

    private static func trimmedOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    func resolvingRelativeURLs(relativeTo baseURL: URL?) -> VesselTemplate {
        let resolvedImage = PlatingAssetSource.normalizedURLString(imageUrl, baseURL: baseURL)
        let resolvedThumb = thumbUrl.map { PlatingAssetSource.normalizedURLString($0, baseURL: baseURL) }
        let resolvedPlain = plainImageUrl.map { PlatingAssetSource.normalizedURLString($0, baseURL: baseURL) }
        let resolvedTexture = textureImageUrl.map { PlatingAssetSource.normalizedURLString($0, baseURL: baseURL) }
        guard resolvedImage != imageUrl
                || resolvedThumb != thumbUrl
                || resolvedPlain != plainImageUrl
                || resolvedTexture != textureImageUrl else {
            return self
        }
        return VesselTemplate(
            id: id,
            name: name,
            nameEn: nameEn,
            imageUrl: resolvedImage,
            width: width,
            height: height,
            hasAlpha: hasAlpha,
            vesselType: vesselType,
            shape: shape,
            innerShape: innerShape,
            material: material,
            viewAngle: viewAngle,
            primaryColor: primaryColor,
            secondaryColors: secondaryColors,
            innerColor: innerColor,
            themePrimaryColor: themePrimaryColor,
            style: style,
            pattern: pattern,
            visualComplexity: visualComplexity,
            patternPlacement: patternPlacement,
            thumbUrl: resolvedThumb,
            plainImageUrl: resolvedPlain,
            textureImageUrl: resolvedTexture,
            sha256: sha256,
            plainSha256: plainSha256,
            textureSha256: textureSha256,
            sortOrder: sortOrder,
            isPro: isPro,
            isRetired: isRetired
        )
    }

    struct BuiltinCatalog: Decodable, Sendable {
        let schemaVersion: Int
        let vessels: [VesselTemplate]
        let defaultArtwork: VesselTemplate
    }

    /// 打包目录损坏属于构建错误，禁止静默回退到不存在的旧盘子。
    static let builtinCatalog: BuiltinCatalog = {
        guard let data = NSDataAsset(name: "VesselCatalog")?.data,
              let catalog = try? JSONDecoder().decode(BuiltinCatalog.self, from: data),
              catalog.schemaVersion == 2, !catalog.vessels.isEmpty,
              Set(catalog.vessels.map(\.id)).count == catalog.vessels.count,
              catalog.vessels.allSatisfy({ $0.assetName != nil }) else {
            preconditionFailure("内置器皿目录无效")
        }
        return catalog
    }()

    static var options: [VesselTemplate] {
        PlatingCatalogStore.shared.vessels
    }

    /// 占位图仅提供展示主题，永不加入可选器皿。
    static var defaultArtwork: VesselTemplate {
        PlatingCatalogStore.shared.defaultArtwork
    }

    static func resolve(id: String) -> VesselTemplate? {
        PlatingCatalogStore.shared.resolveVessel(id: id)
    }

    static func retired(id: String, imageUrl: String) -> VesselTemplate {
        VesselTemplate(
            id: id,
            name: id,
            nameEn: id,
            imageUrl: imageUrl,
            isRetired: true
        )
    }

    static func defaultOption(in options: [VesselTemplate] = options) -> VesselTemplate {
        options.first ?? Self.options.first ?? builtinCatalog.vessels[0]
    }

    var rawValue: String { id }
    var nameKey: String { "vessel." + id + ".name" }

    var assetName: String? {
        PlatingAssetSource.bundleAssetName(from: imageUrl)
    }

    var isRemote: Bool {
        let trimmed = imageUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        return assetName == nil && (PlatingAssetSource.remoteURL(from: trimmed) != nil || trimmed.hasPrefix("/"))
    }

    var effectiveThumbUrl: String {
        if let thumbUrl, !thumbUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return thumbUrl
        }
        return imageUrl
    }

    var fullImageCacheKey: String {
        "\(id)|\(sha256 ?? "")|\(imageUrl)"
    }

    /// 内置器皿优先走 Localizable.xcstrings；云端器皿按当前语言回退 name / nameEn，避免展示原始 key。
    func localizedDisplayName(locale: Locale = .current) -> String {
        let sentinel = "__BITA_MISSING_VESSEL_KEY__"
        let localized = Bundle.main.localizedString(forKey: nameKey, value: sentinel, table: nil)
        if localized != sentinel {
            return localized
        }
        if locale.language.languageCode?.identifier == "en" {
            return nameEn.isEmpty ? name : nameEn
        }
        return name.isEmpty ? nameEn : name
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
