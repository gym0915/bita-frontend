/**
 * [INPUT]: 依赖 SwiftUI 和设计系统圆角。
 * [OUTPUT]: 提供 zoomTransitionSource 和 zoomFullScreenCover。
 * [POS]: 每对入口和全屏页面共享一个独立的 @Namespace。系统处理反向转场和减弱动态效果。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

private enum ZoomTransition {
    case source
}

extension View {
    func zoomTransitionSource(in namespace: Namespace.ID, cornerRadius: CGFloat = AppRadius.sheet) -> some View {
        matchedTransitionSource(id: ZoomTransition.source, in: namespace) { source in
            source
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .background(Color.clear)
        }
    }

    func zoomFullScreenCover<Destination: View>(
        in namespace: Namespace.ID,
        isPresented: Binding<Bool>,
        interactiveDismissDisabled: Bool = false,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Destination
    ) -> some View {
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
            content()
                .navigationTransition(.zoom(sourceID: ZoomTransition.source, in: namespace))
                .interactiveDismissDisabled(interactiveDismissDisabled)
        }
    }
}
