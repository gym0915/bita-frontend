/**
 * [INPUT]: 依赖 SwiftUI、UIKit、AppColor 和 AppSpacing。
 * [OUTPUT]: 提供导航背景材质及顶部和底部操作栏背景。
 * [POS]: 设计系统负责材质和羽化。页面决定背景尺寸和显隐。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

/// 导航区域共用的毛玻璃背景；页面负责尺寸与安全区位置，组件负责材质和边缘羽化。
struct AppNavigationBackdrop: View {
    enum FeatherEdge {
        case top
        case bottom
    }

    var featherEdge: FeatherEdge? = nil
    var featherLength: CGFloat = AppSpacing.xLarge

    var body: some View {
        NavigationBackdropMaterial()
            .blur(radius: AppSpacing.xxSmall)
            .mask {
                VStack(spacing: 0) {
                    if featherEdge == .top {
                        feather(from: .clear, to: .black)
                    }
                    Rectangle()
                    if featherEdge == .bottom {
                        feather(from: .black, to: .clear)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func feather(from start: Color, to end: Color) -> some View {
        LinearGradient(colors: [start, end], startPoint: .top, endPoint: .bottom)
            .frame(height: featherLength)
    }
}

struct AppTopNavigationBackdrop: View {
    let topInset: CGFloat
    let opacity: CGFloat

    var body: some View {
        ZStack {
            AppNavigationBackdrop(featherEdge: .bottom, featherLength: AppSpacing.large)
            LinearGradient(
                colors: [
                    AppColor.surfaceCanvas.opacity(0.84),
                    AppColor.surfaceCanvas.opacity(0.62),
                    AppColor.surfaceCanvas.opacity(0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(height: max(0, topInset) + AppSpacing.regular)
        .ignoresSafeArea(.container, edges: .top)
        .opacity(opacity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// UIKit 材质细节保持私有，避免页面依赖底层实现。
private struct NavigationBackdropMaterial: UIViewRepresentable {
    func makeUIView(context: Context) -> NavigationBackdropEffectView {
        let view = NavigationBackdropEffectView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: NavigationBackdropEffectView, context: Context) {}
}

private final class NavigationBackdropEffectView: UIVisualEffectView {
    init() {
        super.init(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        removeFilters()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            DispatchQueue.main.async {
                self.removeFilters()
            }
        }
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func removeFilters() {
        // 保留原 BlurView 的材质行为，统一由此处维护。
        layer.sublayers?.first?.filters = []
    }
}

extension View {
    /// 底部操作栏共用的羽化毛玻璃背板，从操作区中线延伸至底部安全区。
    func appBottomBarBackdrop() -> some View {
        background {
            GeometryReader { geometry in
                AppNavigationBackdrop(featherEdge: .top)
                    .padding(.bottom, -AppSpacing.large)
                    .padding(.top, geometry.size.height / 2)
                    .ignoresSafeArea(.container, edges: .bottom)
            }
        }
    }
}

#if DEBUG
#Preview {
    ZStack {
        AppColor.surfaceCanvas.ignoresSafeArea()
        VStack(spacing: AppSpacing.large) {
            AppNavigationBackdrop(featherEdge: .bottom)
            AppNavigationBackdrop(featherEdge: .top)
        }
        .frame(height: 240)
    }
}
#endif
