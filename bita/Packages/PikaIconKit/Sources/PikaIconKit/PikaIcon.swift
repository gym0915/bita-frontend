//
//  PikaIcon.swift
//  PikaIconKit
//
//  提取自 ChunUI（MIT）的图标层，解除对 ChunUI 主题系统的依赖，可独立接入任意 iOS 项目。
//  资产：PikaIcons.xcassets/pika —— 1230 枚 24×24 描边风模板矢量（源自 Laper pika-icons）。
//
//  与原版的两处差异：
//  1. 默认不再依赖 `Color.cc`，颜色走 SwiftUI 标准 `.foregroundStyle(_:)`；
//  2. `Name` 由 String 常量枚举改为 RawRepresentable 结构体，使 `PikaIcon(.search)` 真正可编译。
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// bundle 定位：源码 SPM 用 SwiftPM 生成的 `.module`；
// 编译成 XCFramework 后没有 `.module`，改从 framework 自身 bundle 读取内嵌的 Assets.car。
// 用 class 作 token —— SwiftUI View 是 struct，不能直接喂给 Bundle(for:)。
private final class _PikaIconKitBundleToken {}
private extension Bundle {
    static var pikaIconKit: Bundle {
        #if SWIFT_PACKAGE
        return .module
        #else
        return Bundle(for: _PikaIconKitBundleToken.self)
        #endif
    }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MARK: - PikaIcon
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

/// Pika 图标：24×24 描边风模板矢量，可任意染色与缩放。
///
/// ```swift
/// PikaIcon(.search)
/// PikaIcon("arrow-right", size: 24)
/// PikaIcon(.trash).foregroundStyle(.red)      // 染色交给 SwiftUI 修饰符
/// PikaIcon(.settings, color: .secondary)      // 或直接传 color
/// ```
public struct PikaIcon: View {
    public let name: String
    public var size: CGFloat
    public var color: Color?

    /// - Parameters:
    ///   - name: 图标名，见 `PikaIcon.Name` 常量或 `PikaIcon.allNames`
    ///   - size: 边长（正方形），默认 18
    ///   - color: 传 nil 则不设前景色，交由外层 `.foregroundStyle(_:)` 控制
    public init(_ name: String, size: CGFloat = 18, color: Color? = nil) {
        self.name = name
        self.size = size
        self.color = color
    }

    public init(_ name: Name, size: CGFloat = 18, color: Color? = nil) {
        self.name = name.rawValue
        self.size = size
        self.color = color
    }

    public var body: some View {
        Image("pika/\(name)", bundle: .pikaIconKit)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .modifier(ConditionalForeground(color: color))
    }

    private struct ConditionalForeground: ViewModifier {
        let color: Color?
        func body(content: Content) -> some View {
            if let color {
                content.foregroundStyle(color)
            } else {
                content
            }
        }
    }
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MARK: - UIKit 侧取图
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

public extension PikaIcon {
    #if canImport(UIKit)
    /// UIKit 侧取 UIImage（已置为 template，可用 tintColor 染色）
    static func image(_ name: String) -> UIImage? {
        UIImage(named: "pika/\(name)", in: .pikaIconKit, compatibleWith: nil)?
            .withRenderingMode(.alwaysTemplate)
    }

    static func image(_ name: Name) -> UIImage? {
        image(name.rawValue)
    }
    #endif
}

// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
// MARK: - 常用图标名常量（防拼写错误；全量名见 PikaIcon.allNames）
// ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

public extension PikaIcon {
    struct Name: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let search = Name(rawValue: "search-default")
        public static let settings = Name(rawValue: "settings-01")
        public static let arrowRight = Name(rawValue: "arrow-right")
        public static let arrowLeft = Name(rawValue: "arrow-left")
        public static let plus = Name(rawValue: "plus-default")
        public static let chevronRight = Name(rawValue: "chevron-right")
        public static let chevronDown = Name(rawValue: "chevron-down")
        public static let more = Name(rawValue: "three-dots-menu-horizontal")
        public static let edit = Name(rawValue: "pencil-edit")
        public static let trash = Name(rawValue: "delete-dustbin01")
        public static let file = Name(rawValue: "file-default")
        public static let fileText = Name(rawValue: "file-text")
        public static let filePlus = Name(rawValue: "file-plus")
        public static let folder = Name(rawValue: "folder-default")
        public static let folderPlus = Name(rawValue: "folder-plus")
        public static let close = Name(rawValue: "multiple-cross-cancel-default")
        public static let copy = Name(rawValue: "copy-default")
        public static let save = Name(rawValue: "hardrive")
        public static let broom = Name(rawValue: "clean-broom")
        public static let note = Name(rawValue: "note-outline")
        public static let thumbsUp = Name(rawValue: "thumb-reaction-like")
        public static let thumbsDown = Name(rawValue: "thumb-reaction-dislike")
        public static let refresh = Name(rawValue: "refresh")
        public static let bold = Name(rawValue: "bold")
        public static let italic = Name(rawValue: "italic")
        public static let underline = Name(rawValue: "underline")
        public static let headingH1 = Name(rawValue: "heading-h1")
        public static let headingH2 = Name(rawValue: "heading-h2")
        public static let headingH3 = Name(rawValue: "heading-h3")
        public static let listBullet = Name(rawValue: "list-check")
        public static let listChecklist = Name(rawValue: "list-check-box")
        public static let code = Name(rawValue: "code")
        public static let text = Name(rawValue: "text")
        public static let keyboardDown = Name(rawValue: "keyboard-chevron-down")
        public static let minimizeTwoArrow = Name(rawValue: "minimize-two-arrow")
    }
}
