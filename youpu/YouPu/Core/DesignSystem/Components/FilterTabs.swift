/**
 * [INPUT]: 依赖通用布局 Token； depends on SwiftUI, UIKit, QiShiColor, QiShiBorder, QiShiReliefShadow, QiShiSpacing, QiShiLibraryControls, QiShiMotion, QiShiIconView
 * [OUTPUT]: exports QiShiFilterTab, QiShiFilterTabsStyle, QiShiFilterTabs, ReliefTabButtonStyle, and GlassReliefButtonStyle
 * [POS]: shared filter tab strip and tactile relief button styles in Core/DesignSystem/Components
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

struct QiShiFilterTab<Value: Hashable>: Identifiable {
    let value: Value
    let label: LocalizedStringKey
    var icon: QiShiIcon? = nil
    var count: Int? = nil
    var accessibilityIdentifier: String = ""

    var id: Value { value }
}

enum QiShiFilterTabsStyle {
    case softRelief
    case underline
    case iconUnderline
    case stackedIconUnderline
}

struct QiShiFilterTabs<Value: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var underlineNamespace
    @Binding private var selection: Value
    let tabs: [QiShiFilterTab<Value>]
    let alignContentToTop: Bool
    let animatesSelectionUnderline: Bool
    let style: QiShiFilterTabsStyle
    let showsIcons: Bool
    let showsCounts: Bool
    let horizontalContentInset: CGFloat
    let minimumContentWidth: CGFloat
    let minimumIconTabHeight: CGFloat

    init(
        selection: Binding<Value>,
        tabs: [QiShiFilterTab<Value>],
        alignContentToTop: Bool = false,
        animatesSelectionUnderline: Bool = false,
        style: QiShiFilterTabsStyle = .underline,
        showsIcons: Bool = true,
        showsCounts: Bool = true,
        horizontalContentInset: CGFloat = QiShiSpacing.xxSmall,
        minimumContentWidth: CGFloat = 0,
        minimumIconTabHeight: CGFloat = QiShiTouchTarget.minimum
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
                HStack(spacing: style == .iconUnderline || style == .stackedIconUnderline ? QiShiSpacing.regular : QiShiSpacing.small) {
                    ForEach(tabs) { tab in
                        tabButton(tab)
                            .id(tab.id)
                    }
                }
                .frame(minWidth: minimumContentWidth)
                .padding(.horizontal, horizontalContentInset)
                .padding(.vertical, style == .softRelief ? QiShiSpacing.small : 0)
                .background(QiShiScrollBounceDisabler())
            }
            .scrollIndicators(.hidden)
            .animation(style == .iconUnderline || style == .stackedIconUnderline ? QiShiMotion.transition(reduceMotion: reduceMotion) : nil, value: selection)
            .onChange(of: selection) { _, newValue in
                withAnimation(QiShiMotion.transition(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
    }

    private func tabButton(_ tab: QiShiFilterTab<Value>) -> some View {
        let isSelected = tab.value == selection
        let hasIcon = showsIcons && tab.icon != nil

        return Button {
            selection = tab.value
        } label: {
            if style == .softRelief {
                HStack(spacing: hasIcon ? QiShiSpacing.xSmall : QiShiSpacing.xxSmall) {
                    if showsIcons, let icon = tab.icon {
                        QiShiIconView(icon: icon, size: QiShiLibraryControls.categoryIconSize, isDecorative: true, tint: QiShiColor.textPrimary)
                    }
                    Text(tab.label)
                    if showsCounts, let count = tab.count {
                        Text(count, format: .number)
                            .qiShiTypography(.metadata)
                            .foregroundStyle(QiShiColor.textSecondary)
                    }
                }
                .qiShiTypography(hasIcon ? .controlLabel : .caption)
                .foregroundStyle(QiShiColor.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, hasIcon ? QiShiSpacing.regular : QiShiSpacing.small)
                .padding(.vertical, hasIcon ? QiShiSpacing.xSmall : QiShiSpacing.xxSmall)
                .frame(minHeight: hasIcon ? QiShiTouchTarget.minimum : QiShiLibraryControls.categoryVisualHeight)
                .contentShape(Capsule())
            } else if style == .stackedIconUnderline {
                VStack(spacing: 0) {
                    VStack(spacing: QiShiSpacing.xxSmall) {
                        if showsIcons, let icon = tab.icon {
                            QiShiIconView(icon: icon, size: QiShiLibraryControls.categoryIconSize,
                                          isDecorative: true,
                                          tint: isSelected ? QiShiColor.textPrimary : QiShiColor.textSecondary)
                        }
                        Text(tab.label)
                            .qiShiTypography(.controlLabel)
                            .fontWeight(isSelected ? .semibold : .regular)
                    }
                    .foregroundStyle(isSelected ? QiShiColor.textPrimary : QiShiColor.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, QiShiSpacing.xSmall)
                    .padding(.vertical, QiShiSpacing.xSmall)
                    .frame(minWidth: QiShiTouchTarget.minimum, minHeight: QiShiTouchTarget.minimum)

                    if isSelected {
                        Capsule()
                            .fill(QiShiColor.textPrimary)
                            .frame(width: 36, height: QiShiBorder.emphasized)
                            .matchedGeometryEffect(id: "stacked-tab-underline", in: underlineNamespace)
                    } else {
                        Color.clear.frame(width: 36, height: QiShiBorder.emphasized)
                    }
                }
                .contentShape(Rectangle())
            } else if style == .iconUnderline {
                VStack(spacing: QiShiSpacing.xSmall) {
                    HStack(spacing: QiShiSpacing.xSmall) {
                        if showsIcons, let icon = tab.icon {
                            QiShiIconView(icon: icon, size: QiShiLibraryControls.categoryIconSize,
                                          isDecorative: true,
                                          tint: isSelected ? QiShiColor.brandPrimary : QiShiColor.textSecondary)
                                .opacity(isSelected ? 1 : 0.62)
                        }
                        Text(tab.label)
                    }
                    .qiShiTypography(.controlLabel)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? QiShiColor.brandPrimary : QiShiColor.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, QiShiSpacing.xSmall)

                    if isSelected {
                        Capsule()
                            .fill(QiShiColor.brandPrimary)
                            .frame(width: 44, height: QiShiBorder.emphasized)
                            .matchedGeometryEffect(id: "cooking-list-tab-underline", in: underlineNamespace)
                    } else {
                        Color.clear.frame(width: 44, height: QiShiBorder.emphasized)
                    }
                }
                .frame(minHeight: minimumIconTabHeight, alignment: .bottom)
                .contentShape(Rectangle())
            } else {
                VStack(spacing: 0) {
                    Text(tab.label)
                        .qiShiTypography(.controlLabel)
                        .foregroundStyle(isSelected ? QiShiColor.textPrimary : QiShiColor.textSecondary)
                        .padding(.horizontal, QiShiSpacing.small)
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
                .animation(QiShiMotion.transition(reduceMotion: reduceMotion), value: isSelected)
        } else {
            underline(isSelected: isSelected)
        }
    }

    @ViewBuilder
    private func underline(isSelected: Bool) -> some View {
        if animatesSelectionUnderline && isSelected {
            Capsule()
                .fill(QiShiColor.textPrimary)
                .frame(width: 28, height: 2)
                .matchedGeometryEffect(id: "selected-underline", in: underlineNamespace)
        } else {
            Capsule()
                .fill(isSelected ? QiShiColor.textPrimary : .clear)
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
        let face = backgroundColor ?? QiShiColor.reliefFace
        let pressedFace = backgroundColor ?? QiShiColor.reliefFace
        let innerTop = pressed ? QiShiReliefShadow.pressedInnerDeep : QiShiReliefShadow.restingInnerHighlight
        let innerBottom = pressed ? QiShiReliefShadow.pressedInnerSoft : QiShiReliefShadow.restingInnerShade
        let outerEdge = pressed ? QiShiReliefShadow.pressedOuterHighlight : QiShiReliefShadow.restingOuterEdge
        let outerDrop = QiShiReliefShadow.restingOuterDrop
        if enabled {
            configuration.label
                .background {
                    Capsule()
                        .fill(LinearGradient(
                            colors: pressed
                                ? [pressedFace, pressedFace]
                                : [face, backgroundColor ?? face.mix(with: .black, by: QiShiReliefShadow.restingFaceGradientMix)],
                            startPoint: .top, endPoint: .bottom
                        )
                        .shadow(.inner(
                            color: pressed ? QiShiColor.reliefDeepShade : QiShiColor.reliefLight,
                            radius: innerTop.radius, x: innerTop.x, y: innerTop.y
                        ))
                        .shadow(.inner(
                            color: pressed ? QiShiColor.reliefShade : QiShiColor.shadowPrimary.opacity(innerBottom.opacity),
                            radius: innerBottom.radius, x: innerBottom.x, y: innerBottom.y
                        )))
                        .overlay {
                            Capsule()
                                .strokeBorder(QiShiColor.borderSubtle, lineWidth: QiShiBorder.hairline)
                        }
                        .shadow(
                            color: pressed ? QiShiColor.reliefLight : QiShiColor.shadowPrimary.opacity(outerEdge.opacity),
                            radius: outerEdge.radius, x: outerEdge.x, y: outerEdge.y
                        )
                        .shadow(
                            color: pressed ? .clear : QiShiColor.reliefShade,
                            radius: outerDrop.radius, x: outerDrop.x, y: outerDrop.y
                        )
                }
                .offset(y: pressed ? 1 : 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: QiShiMotion.reliefDuration), value: pressed)
                .frame(minHeight: QiShiTouchTarget.minimum)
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
                .qiShiCircularNavigationSurface(interactive: true)

            // 使用独立于底色透明度的描边模糊+裁切构造真实内阴影，避免 SwiftUI .shadow(.inner) 被低 alpha 填充衰减。
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                QiShiColor.shadowPrimary.opacity(0.09),
                                QiShiColor.brandPrimary.opacity(isSelected ? 0.06 : 0.03),
                                Color.white.opacity(0.10)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                // 顶部柔光主内阴影（模拟顶光落入凹槽）
                Circle()
                    .stroke(QiShiColor.shadowPrimary.opacity(0.32), lineWidth: 5)
                    .blur(radius: 2.8)
                    .offset(y: 2.5)
                // 顶部近缘接触内影（勾勒凹槽上沿深度）
                Circle()
                    .stroke(QiShiColor.shadowPrimary.opacity(0.22), lineWidth: 1.5)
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
        .frame(width: QiShiTouchTarget.minimum, height: QiShiTouchTarget.minimum)
        .scaleEffect(pressed ? 0.96 : 1)
        .offset(y: pressed ? 1 : 0)
        .animation(reduceMotion ? nil : .easeInOut(duration: QiShiMotion.reliefDuration), value: pressed)
        .contentShape(Circle())
    }
}

struct QiShiScrollBounceDisabler: UIViewRepresentable {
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

private struct QiShiFilterTabsPreview: View {
    @State private var selection = PreviewFilter.all
    var style: QiShiFilterTabsStyle = .underline
    var showsIcons = true

    var body: some View {
        QiShiFilterTabs(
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
        .background(QiShiColor.surfaceCanvas)
    }
}

#Preview("QiShiFilterTabs · Selected") {
    QiShiFilterTabsPreview()
}
#Preview("QiShiFilterTabs · Soft Relief") {
    VStack {
        QiShiFilterTabsPreview(style: .softRelief)
        QiShiFilterTabsPreview(style: .softRelief, showsIcons: false)
    }
}
#Preview("QiShiFilterTabs · Stacked Icon Underline") {
    QiShiFilterTabsPreview(style: .stackedIconUnderline)
}
#endif
