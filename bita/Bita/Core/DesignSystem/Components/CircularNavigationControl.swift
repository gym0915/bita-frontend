/**
 * [INPUT]: 依赖 SwiftUI 和设计系统表面样式。
 * [OUTPUT]: 提供 AppCircularNavigationControl 。
 * [POS]: 共享圆形导航控件。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct AppCircularNavigationControl<Content: View>: View {
    @ViewBuilder let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: 56, height: 56)
            .contentShape(Circle())
            .appCircularNavigationSurface(interactive: true)
    }
}
