/**
 * [INPUT]: 依赖 SwiftUI、UIKit 和字体资源。
 * [OUTPUT]: 提供 排版样式和视图扩展。
 * [POS]: 定义设计系统字体与排版。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

enum QiShiTypographyStyle: String, CaseIterable, Identifiable {
    case homeNavigationTitle
    case homeCategoryLabel
    case homeSearchLabel
    case displayLargeEditorial
    case displayMedium
    case title
    case titleEditorial
    case body
    case bodyEmphasized
    case callout
    case caption
    case recipeCardTitle
    case controlLabel
    case buttonLabel
    case metadata
    case sectionLabel
    case quantity
    case settingsTitle
    case detailMetricNumber
    case detailStepNumber

    var id: Self { self }
}

/// 内容阅读字号的三档调整。默认档不改变现有字号；各角色保留原有大小关系。
enum QiShiReadingSize: Int, CaseIterable {
    case standard
    case larger
    case largest

    var canDecrease: Bool { self != .standard }
    var canIncrease: Bool { self != .largest }

    func multiplier(for style: QiShiTypographyStyle) -> CGFloat {
        switch (self, style) {
        case (.standard, _): 1
        case (.larger, .recipeCardTitle): 22 / 20
        case (.largest, .recipeCardTitle): 24 / 20
        case (.larger, .body), (.larger, .bodyEmphasized): 19 / 17
        case (.largest, .body), (.largest, .bodyEmphasized): 22 / 17
        case (.larger, .callout), (.larger, .quantity): 17 / 15
        case (.largest, .callout), (.largest, .quantity): 19 / 15
        case (.larger, .sectionLabel): 15 / 13
        case (.largest, .sectionLabel): 16 / 13
        case (.larger, .caption), (.larger, .metadata): 14 / 13
        case (.largest, .caption), (.largest, .metadata): 16 / 13
        default: 1
        }
    }
}

private struct QiShiReadingSizeKey: EnvironmentKey {
    static let defaultValue: QiShiReadingSize = .standard
}

extension EnvironmentValues {
    var qiShiReadingSize: QiShiReadingSize {
        get { self[QiShiReadingSizeKey.self] }
        set { self[QiShiReadingSizeKey.self] = newValue }
    }
}

enum QiShiTypography {
    /// 多行文字沿用详情料理步骤的额外行间距；入谱纸张编辑器保留独立行高。
    static let multilineLineSpacing = QiShiSpacing.xxSmall

    /// 首页卡片用单行度量预留文字高度，布局与 Dynamic Type 使用相同缩放基准。
    static let recipeCardTitleLineHeight: CGFloat = 28
    static let metadataLineHeight: CGFloat = 18

    static let registeredFontNames = [
        "jf-openhuninn-2.1",
        "Inter-Regular",
        "JetBrainsMono-Regular",
    ]

    static func font(_ style: QiShiTypographyStyle, locale: Locale, scaledSize: CGFloat? = nil) -> Font {
        let specification = specification(for: style)
        let isMonospaced = [.metadata, .sectionLabel, .quantity].contains(style)
        let isChinese = locale.language.languageCode == .chinese
        let fontName: String
        if isMonospaced {
            fontName = "JetBrainsMono-Regular"
        } else if specification.isDisplay {
            // 中英文展示标题统一使用品牌字体；缺失的简体字形交由 iOS 系统字体补齐。
            fontName = "jf-openhuninn-2.1"
        } else if isChinese {
            // 中文正文保持系统字体，字号由语义 Token 随 Dynamic Type 缩放。
            return Font.system(size: scaledSize ?? specification.size, weight: specification.weight)
        } else {
            fontName = "Inter-Regular"
        }

        guard UIFont(name: fontName, size: specification.size) != nil else {
            return Font.system(
                size: scaledSize ?? specification.size,
                weight: specification.weight,
                design: specification.isDisplay ? .rounded : (isMonospaced ? .monospaced : .default)
            )
        }
        if let scaledSize {
            return Font.custom(fontName, fixedSize: scaledSize).weight(specification.weight)
        }
        return Font.custom(fontName, size: specification.size, relativeTo: specification.relativeTo)
            .weight(specification.weight)
    }

    /// 原生文本编辑器与 SwiftUI 正文使用相同字体选择；缩放尺寸由调用方的语义度量提供。
    static func bodyUIFont(locale: Locale, size: CGFloat) -> UIFont {
        if locale.language.languageCode == .chinese {
            return .systemFont(ofSize: size)
        }
        return UIFont(name: "Inter-Regular", size: size) ?? .systemFont(ofSize: size)
    }

    // =========================================================================
    // 语义化专用字体（收口 SF Symbol 尺寸、微标签、数值键盘与会员衬线标题）
    // =========================================================================

    /// SF Symbol 图标字号统一入口，避免业务视图散落 `.font(.system(size:))`。
    static func symbolFont(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    /// 极紧凑胶囊/下拉提示微标签字体（10~11pt）。
    static func microLabel(size: CGFloat = 11, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight)
    }

    /// 多图连拍计数圆角数字徽标字体。
    static let badgeCounterFont = Font.system(size: 14, weight: .semibold, design: .rounded)
    /// 食材用量弹窗大号数字输入字体。
    static let numericInputHero = Font.system(size: 40, weight: .semibold)
    /// 食材用量弹窗标题字体。
    static let numericSheetTitle = Font.system(size: 20, weight: .semibold)
    /// 会员卡片衬线编辑体标题字体。
    static let membershipEditorialTitle = Font.system(.title3, design: .serif, weight: .semibold)

    fileprivate static func specification(for style: QiShiTypographyStyle) -> TypographySpecification {
        switch style {
        case .homeNavigationTitle:
            .init(size: TypographyScale.compactTitle, relativeTo: .headline, weight: .regular, isDisplay: true)
        case .homeCategoryLabel:
            .init(size: TypographyScale.label, relativeTo: .subheadline, weight: .regular, isDisplay: false)
        case .homeSearchLabel:
            .init(size: TypographyScale.label, relativeTo: .body, weight: .regular, isDisplay: false)
        case .displayLargeEditorial:
            .init(size: TypographyScale.hero, relativeTo: .largeTitle, weight: .regular, isDisplay: true)
        case .displayMedium:
            .init(size: TypographyScale.display, relativeTo: .title, weight: .regular, isDisplay: true)
        case .title:
            .init(size: TypographyScale.title, relativeTo: .title2, weight: .regular, isDisplay: true)
        case .titleEditorial:
            .init(size: TypographyScale.featured, relativeTo: .title2, weight: .regular, isDisplay: true)
        case .body:
            .init(size: TypographyScale.body, relativeTo: .body, weight: .regular, isDisplay: false)
        case .bodyEmphasized:
            .init(size: TypographyScale.body, relativeTo: .body, weight: .semibold, isDisplay: false)
        case .callout:
            .init(size: TypographyScale.label, relativeTo: .callout, weight: .regular, isDisplay: false)
        case .caption:
            .init(size: TypographyScale.caption, relativeTo: .caption, weight: .regular, isDisplay: false)
        case .recipeCardTitle:
            .init(size: TypographyScale.compactTitle, relativeTo: .headline, weight: .regular, isDisplay: true)
        case .controlLabel:
            .init(size: TypographyScale.label, relativeTo: .callout, weight: .regular, isDisplay: false)
        case .buttonLabel:
            .init(size: TypographyScale.label, relativeTo: .callout, weight: .medium, isDisplay: false)
        case .metadata, .sectionLabel:
            .init(size: TypographyScale.caption, relativeTo: .caption, weight: .regular, isDisplay: false)
        case .quantity:
            .init(size: TypographyScale.label, relativeTo: .subheadline, weight: .regular, isDisplay: false)
        case .settingsTitle:
            .init(size: TypographyScale.hero, relativeTo: .largeTitle, weight: .regular, isDisplay: false)
        case .detailMetricNumber:
            .init(size: TypographyScale.featured, relativeTo: .title2, weight: .regular, isDisplay: true)
        case .detailStepNumber:
            .init(size: TypographyScale.label, relativeTo: .callout, weight: .regular, isDisplay: true)
        }
    }
}

extension View {
    func qiShiTypography(
        _ style: QiShiTypographyStyle,
        lineSpacing: CGFloat = QiShiTypography.multilineLineSpacing
    ) -> some View {
        modifier(QiShiTypographyModifier(style: style, lineSpacing: lineSpacing))
    }
}

private struct QiShiTypographyModifier: ViewModifier {
    @Environment(\.locale) private var locale
    @Environment(\.qiShiReadingSize) private var readingSize
    @ScaledMetric private var scaledSize: CGFloat
    let style: QiShiTypographyStyle
    let lineSpacing: CGFloat

    init(style: QiShiTypographyStyle, lineSpacing: CGFloat) {
        self.style = style
        self.lineSpacing = lineSpacing
        let specification = QiShiTypography.specification(for: style)
        _scaledSize = ScaledMetric(wrappedValue: specification.size, relativeTo: specification.relativeTo)
    }

    func body(content: Content) -> some View {
        let adjustedSize = scaledSize * readingSize.multiplier(for: style)
        content
            .font(QiShiTypography.font(style, locale: locale, scaledSize: adjustedSize))
            .lineSpacing(lineSpacing)
            .tracking(style == .sectionLabel ? adjustedSize * 0.12 : 0)
    }
}

/// 语义样式共用的八级字号标尺，避免页面角色各自引入近似字号。
private enum TypographyScale {
    static let caption: CGFloat = 13
    static let label: CGFloat = 15
    static let body: CGFloat = 17
    static let compactTitle: CGFloat = 20
    static let title: CGFloat = 22
    static let featured: CGFloat = 24
    static let display: CGFloat = 34
    static let hero: CGFloat = 40
}

fileprivate struct TypographySpecification {
    let size: CGFloat
    let relativeTo: Font.TextStyle
    let weight: Font.Weight
    let isDisplay: Bool
}
