/**
 * [INPUT]: 依赖通用布局 Token； depends on SwiftUI, UIKit, AppColor, AppBorder, AppReliefShadow, AppSpacing, AppLibraryControls, AppMotion, AppIconView
 * [OUTPUT]: exports AppFilterTab, AppFilterTabsStyle, AppFilterTabs, ReliefTabButtonStyle, and GlassReliefButtonStyle
 * [POS]: shared filter tab strip and tactile relief button styles in Core/DesignSystem/Components
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct AppFilterTab<Value: Hashable>: Identifiable {
    let value: Value
    let label: LocalizedStringKey
    var icon: AppIcon? = nil
    var count: Int? = nil
    var accessibilityIdentifier: String = ""

    var id: Value { value }
}

enum AppFilterTabsStyle {
    case softRelief
    case underline
    case iconUnderline
    case stackedIconUnderline
}

struct AppFilterTabs<Value: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var underlineNamespace
    @Binding private var selection: Value
    let tabs: [AppFilterTab<Value>]
    let alignContentToTop: Bool
    let animatesSelectionUnderline: Bool
    let style: AppFilterTabsStyle
    let showsIcons: Bool
    let showsCounts: Bool
    let horizontalContentInset: CGFloat
    let minimumContentWidth: CGFloat
    let minimumIconTabHeight: CGFloat

    init(
        selection: Binding<Value>,
        tabs: [AppFilterTab<Value>],
        alignContentToTop: Bool = false,
        animatesSelectionUnderline: Bool = false,
        style: AppFilterTabsStyle = .underline,
        showsIcons: Bool = true,
        showsCounts: Bool = true,
        horizontalContentInset: CGFloat = AppSpacing.xxSmall,
        minimumContentWidth: CGFloat = 0,
        minimumIconTabHeight: CGFloat = AppTouchTarget.minimum
    ) {
        _selection = selection
        self.tabs = tabs
        self.showsIcons = showsIcons
        self.showsCounts = showsCounts
        self.alignContentToTop = alignContentToTop
        self.animatesSelectionUnderline = animatesSelectionUnderline
        self.style = style
        self.horizontalContentInset = horizontalContentInset
        self.minimumContentWidth = minimumContentWidth
        self.minimumIconTabHeight = minimumIconTabHeight
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: style == .iconUnderline || style == .stackedIconUnderline ? AppSpacing.regular : AppSpacing.small) {
                    ForEach(tabs) { tab in
                        tabButton(tab)
                            .id(tab.id)
                    }
                }
                .frame(minWidth: minimumContentWidth)
                .padding(.horizontal, horizontalContentInset)
                .padding(.vertical, style == .softRelief ? AppSpacing.small : 0)
                .background(AppScrollBounceDisabler())
            }
            .scrollIndicators(.hidden)
            .animation(style == .iconUnderline || style == .stackedIconUnderline ? AppMotion.transition(reduceMotion: reduceMotion) : nil, value: selection)
            .onChange(of: selection) { _, newValue in
                withAnimation(AppMotion.transition(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    private func tabButton(_ tab: AppFilterTab<Value>) -> some View {
        let isSelected = tab.value == selection
        let hasIcon = showsIcons && tab.icon != nil

        return Button {
            selection = tab.value
        } label: {
            if style == .softRelief {
                HStack(spacing: hasIcon ? AppSpacing.xSmall : AppSpacing.xxSmall) {
                    if showsIcons, let icon = tab.icon {
                        AppIconView(icon: icon, size: AppLibraryControls.categoryIconSize, isDecorative: true, tint: AppColor.textPrimary)
                    }
                    Text(tab.label)
                    if showsCounts, let count = tab.count {
                        Text(count, format: .number)
                            .appTypography(.metadata)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                .appTypography(hasIcon ? .controlLabel : .caption)
                .foregroundStyle(AppColor.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, hasIcon ? AppSpacing.regular : AppSpacing.small)
                .padding(.vertical, hasIcon ? AppSpacing.xSmall : AppSpacing.xxSmall)
                .frame(minHeight: hasIcon ? AppTouchTarget.minimum : AppLibraryControls.categoryVisualHeight)
                .contentShape(Capsule())
            } else if style == .stackedIconUnderline {
                VStack(spacing: 0) {
                    VStack(spacing: AppSpacing.xxSmall) {
                        if showsIcons, let icon = tab.icon {
                            AppIconView(icon: icon, size: AppLibraryControls.categoryIconSize,
                                          isDecorative: true,
                                          tint: isSelected ? AppColor.textPrimary : AppColor.textSecondary)
                        }
                        Text(tab.label)
                            .appTypography(.controlLabel)
                            .fontWeight(isSelected ? .semibold : .regular)
                    }
                    .foregroundStyle(isSelected ? AppColor.textPrimary : AppColor.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, AppSpacing.xSmall)
                    .padding(.vertical, AppSpacing.xSmall)
                    .frame(minWidth: AppTouchTarget.minimum, minHeight: AppTouchTarget.minimum)

                    if isSelected {
                        Capsule()
                            .fill(AppColor.textPrimary)
                            .frame(width: 36, height: AppBorder.emphasized)
                            .matchedGeometryEffect(id: "stacked-tab-underline", in: underlineNamespace)
                    } else {
                        Color.clear.frame(width: 36, height: AppBorder.emphasized)
                    }
                }
                .contentShape(Rectangle())
            } else if style == .iconUnderline {
                VStack(spacing: AppSpacing.xSmall) {
                    HStack(spacing: AppSpacing.xSmall) {
                        if showsIcons, let icon = tab.icon {
                            AppIconView(icon: icon, size: AppLibraryControls.categoryIconSize,
                                          isDecorative: true,
                                          tint: isSelected ? AppColor.brandPrimary : AppColor.textSecondary)
                                .opacity(isSelected ? 1 : 0.62)
                        }
                        Text(tab.label)
                    }
                    .appTypography(.controlLabel)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? AppColor.brandPrimary : AppColor.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, AppSpacing.xSmall)

                    if isSelected {
                        Capsule()
                            .fill(AppColor.brandPrimary)
                            .frame(width: 44, height: AppBorder.emphasized)
                            .matchedGeometryEffect(id: "cooking-list-tab-underline", in: underlineNamespace)
                    } else {
                        Color.clear.frame(width: 44, height: AppBorder.emphasized)
                    }
                }
                .frame(minHeight: minimumIconTabHeight, alignment: .bottom)
                .contentShape(Rectangle())
            } else {
                VStack(spacing: 0) {
                    Text(tab.label)
                        .appTypography(.controlLabel)
                        .foregroundStyle(isSelected ? AppColor.textPrimary : AppColor.textSecondary)
                        .padding(.horizontal, AppSpacing.small)
                        .frame(minHeight: alignContentToTop ? 32 : 42, alignment: alignContentToTop ? .top : .center)

                    selectionUnderline(isSelected: isSelected)
                }
                .frame(minHeight: 44, alignment: alignContentToTop ? .top : .center)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(ReliefTabButtonStyle(enabled: style == .softRelief, isSelected: isSelected))
        .accessibilityLabel(tab.label)
        .accessibilityIdentifier(tab.accessibilityIdentifier)
        .accessibilityValue(showsCounts && style != .stackedIconUnderline ? (tab.count.map { Text($0, format: .number) } ?? Text(verbatim: "")) : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func selectionUnderline(isSelected: Bool) -> some View {
        if animatesSelectionUnderline {
            underline(isSelected: isSelected)
                .animation(AppMotion.transition(reduceMotion: reduceMotion), value: isSelected)
        } else {
            underline(isSelected: isSelected)
        }
    }

    @ViewBuilder
    private func underline(isSelected: Bool) -> some View {
        if animatesSelectionUnderline && isSelected {
            Capsule()
                .fill(AppColor.textPrimary)
                .frame(width: 28, height: 2)
                .matchedGeometryEffect(id: "selected-underline", in: underlineNamespace)
        } else {
            Capsule()
                .fill(isSelected ? AppColor.textPrimary : .clear)
                .frame(width: 28, height: 2)
        }
    }
}

/// 用原生内阴影保持顶部光源；选中与手指按下共用同一凹陷状态。
struct ReliefTabButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let enabled: Bool
    let isSelected: Bool
    var backgroundColor: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isSelected || configuration.isPressed
        let face = backgroundColor ?? AppColor.reliefFace
        let pressedFace = backgroundColor ?? AppColor.reliefFace
        let innerTop = pressed ? AppReliefShadow.pressedInnerDeep : AppReliefShadow.restingInnerHighlight
        let innerBottom = pressed ? AppReliefShadow.pressedInnerSoft : AppReliefShadow.restingInnerShade
        let outerEdge = pressed ? AppReliefShadow.pressedOuterHighlight : AppReliefShadow.restingOuterEdge
        let outerDrop = AppReliefShadow.restingOuterDrop
        if enabled {
            configuration.label
                .background {
                    Capsule()
                        .fill(LinearGradient(
                            colors: pressed
                                ? [pressedFace, pressedFace]
                                : [face, backgroundColor ?? face.mix(with: .black, by: AppReliefShadow.restingFaceGradientMix)],
                            startPoint: .top, endPoint: .bottom
                        )
                        .shadow(.inner(
                            color: pressed ? AppColor.reliefDeepShade : AppColor.reliefLight,
                            radius: innerTop.radius, x: innerTop.x, y: innerTop.y
                        ))
                        .shadow(.inner(
                            color: pressed ? AppColor.reliefShade : AppColor.shadowPrimary.opacity(innerBottom.opacity),
                            radius: innerBottom.radius, x: innerBottom.x, y: innerBottom.y
                        )))
                        .overlay {
                            Capsule()
                                .strokeBorder(AppColor.borderSubtle, lineWidth: AppBorder.hairline)
                        }
                        .shadow(
                            color: pressed ? AppColor.reliefLight : AppColor.shadowPrimary.opacity(outerEdge.opacity),
                            radius: outerEdge.radius, x: outerEdge.x, y: outerEdge.y
                        )
                        .shadow(
                            color: pressed ? .clear : AppColor.reliefShade,
                            radius: outerDrop.radius, x: outerDrop.x, y: outerDrop.y
                        )
                }
                .offset(y: pressed ? 1 : 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: AppMotion.reliefDuration), value: pressed)
                .frame(minHeight: AppTouchTarget.minimum)
                .contentShape(Rectangle())
        } else {
            configuration.label
        }
    }
}

/// 轻薄 Liquid Glass 基底叠加按压/选中态的玻璃微凹陷光学层，兼顾玻璃通透感与实体按压触感。
struct GlassReliefButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = isSelected || configuration.isPressed
        ZStack {
            Color.clear
                .appCircularNavigationSurface(interactive: true)

            // 使用独立于底色透明度的描边模糊+裁切构造真实内阴影，避免 SwiftUI .shadow(.inner) 被低 alpha 填充衰减。
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                AppColor.shadowPrimary.opacity(0.09),
                                AppColor.brandPrimary.opacity(isSelected ? 0.06 : 0.03),
                                Color.white.opacity(0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                // 顶部柔光主内阴影（模拟顶光落入凹槽）
                Circle()
                    .stroke(AppColor.shadowPrimary.opacity(0.32), lineWidth: 5)
                    .blur(radius: 2.8)
                    .offset(y: 2.5)
                // 顶部近缘接触内影（勾勒凹槽上沿深度）
                Circle()
                    .stroke(AppColor.shadowPrimary.opacity(0.22), lineWidth: 1.5)
                    .blur(radius: 0.7)
                    .offset(y: 0.9)
                // 底部受光内缘高光（形成上暗下亮的凹面纵深）
                Circle()
                    .stroke(Color.white.opacity(0.95), lineWidth: 2.5)
                    .blur(radius: 1.0)
                    .offset(y: -1.6)
            }
            .clipShape(Circle())
            .opacity(pressed ? 1 : 0)
            .allowsHitTesting(false)

            configuration.label
                .offset(y: pressed ? 0.5 : 0)
        }
        .frame(width: AppTouchTarget.minimum, height: AppTouchTarget.minimum)
        .scaleEffect(pressed ? 0.96 : 1)
        .offset(y: pressed ? 1 : 0)
        .animation(reduceMotion ? nil : .easeInOut(duration: AppMotion.reliefDuration), value: pressed)
        .contentShape(Circle())
    }
}

struct AppScrollBounceDisabler: UIViewRepresentable {
    var decelerationRate: UIScrollView.DecelerationRate? = nil
    var enablesVerticalBounce = false

    func makeUIView(context: Context) -> UIView {
        let view = ScrollBounceDisablingView()
        view.isUserInteractionEnabled = false
        view.decelerationRate = decelerationRate
        view.enablesVerticalBounce = enablesVerticalBounce
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard let view = uiView as? ScrollBounceDisablingView else { return }
        view.decelerationRate = decelerationRate
        view.enablesVerticalBounce = enablesVerticalBounce
        view.disableEnclosingScrollViewBounce()
    }
}

private final class ScrollBounceDisablingView: UIView {
    var decelerationRate: UIScrollView.DecelerationRate?
    var enablesVerticalBounce = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        disableEnclosingScrollViewBounce()
    }

    func disableEnclosingScrollViewBounce() {
        // 从内容层查找所属滚动容器。
        DispatchQueue.main.async { [weak self] in
            var ancestor = self?.superview
            while let view = ancestor {
                if let scrollView = view as? UIScrollView {
                    scrollView.bounces = self?.enablesVerticalBounce ?? false
                    if self?.enablesVerticalBounce == true { scrollView.alwaysBounceVertical = true }
                    if let rate = self?.decelerationRate { scrollView.decelerationRate = rate }
                    return
                }
                ancestor = view.superview
            }
        }
    }
}

#if DEBUG
private enum PreviewFilter: Hashable {
    case all
    case favorites
    case quick
}

private struct AppFilterTabsPreview: View {
    @State private var selection = PreviewFilter.all
    var style: AppFilterTabsStyle = .underline
    var showsIcons = true

    var body: some View {
        AppFilterTabs(
            selection: $selection,
            tabs: [
                .init(value: .all, label: "gallery.components.filter.all", icon: .categoryAll, count: 6),
                .init(value: .favorites, label: "gallery.components.filter.favorites", icon: .categoryDish, count: 2),
                .init(value: .quick, label: "gallery.components.filter.quick", icon: .categorySoup, count: 1),
            ],
            style: style,
            showsIcons: showsIcons
        )
        .padding()
        .background(AppColor.surfaceCanvas)
    }
}

#Preview("AppFilterTabs · Selected") {
    AppFilterTabsPreview()
}
#Preview("AppFilterTabs · Soft Relief") {
    VStack {
        AppFilterTabsPreview(style: .softRelief)
        AppFilterTabsPreview(style: .softRelief, showsIcons: false)
    }
}
#Preview("AppFilterTabs · Stacked Icon Underline") {
    AppFilterTabsPreview(style: .stackedIconUnderline)
}
#endif
