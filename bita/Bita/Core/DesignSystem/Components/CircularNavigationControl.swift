/**
 * [INPUT]: 依赖 SwiftUI 和设计系统表面样式。
 * [OUTPUT]: 提供 AppCircularNavigationControl 和相机转场扩展。
 * [POS]: 共享圆形导航控件和转场样式。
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

extension View {
    /// 底部圆形拍照按钮共用的缩放转场源，统一裁剪半径避免魔法数字散落。
    func appCameraTransitionSource<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        matchedTransitionSource(id: id, in: namespace) { source in
            source
                .clipShape(RoundedRectangle(cornerRadius: AppRadius.sheet))
                .background(Color.clear)
        }
    }
}
