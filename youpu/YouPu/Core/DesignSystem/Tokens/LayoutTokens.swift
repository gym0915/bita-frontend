/**
 * [INPUT]: 依赖 CoreGraphics 的 CGFloat。
 * [OUTPUT]: 提供 QiShiSpacing、QiShiRadius、QiShiBorder、QiShiIconSize 和 QiShiTouchTarget。
 * [POS]: 定义设计系统通用布局尺度，供组件和页面共用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import CoreGraphics

enum QiShiSpacing {
    static let xxSmall: CGFloat = 4
    static let xSmall: CGFloat = 8
    static let small: CGFloat = 12
    static let regular: CGFloat = 16
    static let medium: CGFloat = 20
    static let large: CGFloat = 24
    static let xLarge: CGFloat = 32
    static let xxLarge: CGFloat = 40
    static let section: CGFloat = 48
    static let screen: CGFloat = 64
}

enum QiShiRadius {
    static let controlSmall: CGFloat = 8
    static let controlRegular: CGFloat = 12
    static let controlLarge: CGFloat = 16
    static let card: CGFloat = 20
    static let sheet: CGFloat = 28
    static let pill: CGFloat = 1_000
}

enum QiShiBorder {
    static let hairline: CGFloat = 0.5
    static let standard: CGFloat = 1
    static let emphasized: CGFloat = 2
}

enum QiShiIconSize {
    static let small: CGFloat = 16
    static let regular: CGFloat = 20
    static let medium: CGFloat = 22
    static let expressive: CGFloat = 24
    static let large: CGFloat = 28
    static let display: CGFloat = 40
}

enum QiShiTouchTarget {
    static let minimum: CGFloat = 44
}
