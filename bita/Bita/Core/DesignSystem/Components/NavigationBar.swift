/**
 * [INPUT]: 使用 BrandNavigationBadge、SwiftUI、AppColor、AppSpacing、AppMotion、AppButtonStyle、AppSurface 和 AppPaperTexture
 * [OUTPUT]: 提供共用导航栏、折叠滚动和原生下拉刷新。
 * [POS]: 折叠容器测量顶栏。原生刷新页滚回顶端时展开顶栏。根导航栏支持自定义品牌入口。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

final class AppCollapsingScrollTracking {
    static let threshold: CGFloat = 200
    private var directionalDistance: CGFloat = 0
    var isUserScrolling = false
    var offset: CGFloat = 0

    func record(previous: CGFloat, offset: CGFloat, collapseDistance: CGFloat) -> CGFloat {
        self.offset = offset
        guard isUserScrolling else { return collapseDistance }
        return applyMovement(offset - previous, collapseDistance: collapseDistance)
    }

    func resetForContentChange() {
        isUserScrolling = false
        directionalDistance = 0
    }

    func applyMovement(_ movement: CGFloat, collapseDistance: CGFloat) -> CGFloat {
        if directionalDistance * movement < 0 { directionalDistance = 0 }
        directionalDistance += movement
        if directionalDistance >= Self.threshold { return AppSectionHeaderLayout.height }
        if directionalDistance <= -Self.threshold { return 0 }
        return collapseDistance
    }
}

private struct AppCollapsingScrollObserver: ViewModifier {
    @Binding var collapseDistance: CGFloat
    let contentSelection: AnyHashable?
    let allowsPullFromRest: Bool
    var restoresHeaderAtTop = false
    @State private var tracking = AppCollapsingScrollTracking()
    @GestureState private var pullDistance: CGFloat?

    func body(content: Content) -> some View {
        content
            .onChange(of: contentSelection) {
                tracking.resetForContentChange()
            }
            .onScrollPhaseChange { _, phase in
                tracking.isUserScrolling = phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let maximum = max(0, geometry.contentSize.height - geometry.containerSize.height
                    + geometry.contentInsets.top + geometry.contentInsets.bottom)
                return min(max(0, geometry.contentOffset.y + geometry.contentInsets.top), maximum)
            } action: { previous, offset in
                let distance = tracking.record(previous: previous, offset: offset, collapseDistance: collapseDistance)
                if restoresHeaderAtTop && tracking.isUserScrolling && previous > 0 && offset == 0 {
                    snap(to: 0)
                } else {
                    snap(to: distance)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 1).updating($pullDistance) { value, distance, _ in
                    guard tracking.offset == 0 || allowsPullFromRest,
                          value.translation.height > abs(value.translation.width) else {
                        distance = nil
                        return
                    }
                    distance = value.translation.height
                }
            )
            .onChange(of: pullDistance) { previous, current in
                guard let previous, let current, current > previous else { return }
                let distance = tracking.applyMovement(previous - current, collapseDistance: collapseDistance)
                snap(to: distance)
            }
    }

    private func snap(to distance: CGFloat) {
        if distance != collapseDistance { collapseDistance = distance }
    }
}

extension View {
    func appCollapsingRefresh(
        topInset: CGFloat,
        collapseDistance: Binding<CGFloat>,
        contentSelection: AnyHashable?,
        allowsPullFromRest: Bool = false,
        action: @escaping () async -> Void
    ) -> some View {
        // 原生刷新控件按滚动区顶部边距定位。
        contentMargins(.top, topInset, for: .scrollContent)
            .scrollBounceBehavior(.always, axes: .vertical)
            .refreshable {
                guard collapseDistance.wrappedValue == 0 else { return }
                await action()
            }
            .modifier(AppCollapsingScrollObserver(collapseDistance: collapseDistance,
                                                  contentSelection: contentSelection,
                                                  allowsPullFromRest: allowsPullFromRest,
                                                  restoresHeaderAtTop: true))
    }

    func appCollapsingScrollContent() -> some View {
        background(AppScrollBounceDisabler(decelerationRate: .normal, enablesVerticalBounce: true))
    }

    func appCollapsingScroll(
        collapseDistance: Binding<CGFloat>,
        contentSelection: AnyHashable? = nil,
        allowsPullFromRest: Bool = false
    ) -> some View {
        modifier(AppCollapsingScrollObserver(collapseDistance: collapseDistance,
                                              contentSelection: contentSelection,
                                              allowsPullFromRest: allowsPullFromRest))
    }
}

struct AppCollapsingNavigation<Header: View, Tabs: View, Content: View>: View {
    let collapseDistance: CGFloat
    var showsTabs = true
    let onTopChange: (CGFloat?) -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let tabs: () -> Tabs
    @ViewBuilder let content: (CGFloat) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tabsHeight: CGFloat = 0
    @State private var navigationTop: CGFloat?

    var body: some View {
        let visibleTabsHeight = showsTabs ? tabsHeight : 0
        let navigationHeight = AppSectionHeaderLayout.height
        let visibleHeight = navigationHeight - collapseDistance
        ZStack(alignment: .top) {
            content(navigationHeight + visibleTabsHeight)
            VStack(spacing: 0) {
                header()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: visibleHeight, alignment: .bottom)
                    .clipped()
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                        navigationTop = top
                        onTopChange(top)
                    }
                if showsTabs {
                    tabs()
                        .padding(.top, AppSectionHeaderLayout.tabTopSpacing)
                        .frame(maxWidth: .infinity)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tabsHeight = $0 }
                }
            }
            // 收起过程中，导航占位区和标签栏共同遮住滚动内容。
            .background { AppColor.surfaceCanvas.overlay { AppPaperTexture() } }
            .animation(AppMotion.navigationEntrance(reduceMotion: reduceMotion), value: collapseDistance)
        }
        .onAppear { onTopChange(navigationTop) }
    }
}

enum AppSectionHeaderLayout {
    static let rowHeight: CGFloat = 44
    static let brandBadgeSize = rowHeight
    static let height = rowHeight + 2 * AppSpacing.xxSmall
    static let tabTopSpacing = AppSpacing.xSmall
}

enum AppSectionNavigationBackgroundStyle: Equatable {
    case clear
    case paper
}

struct AppSectionBrandBadge: View {
    var body: some View {
        Image("BrandNavigationBadge")
            .resizable()
            .scaledToFit()
            .frame(
                width: AppSectionHeaderLayout.brandBadgeSize,
                height: AppSectionHeaderLayout.brandBadgeSize
            )
            .accessibilityHidden(true)
    }
}

/// 根页面共用的顶部坐标。中央内容按屏幕中线对齐。
struct AppSectionNavigationBar<Brand: View, Center: View, Trailing: View>: View {
    @ViewBuilder let brand: Brand
    @ViewBuilder let center: Center
    let backgroundStyle: AppSectionNavigationBackgroundStyle
    @ViewBuilder let trailing: Trailing
    @State private var barWidth: CGFloat = 0
    @State private var centerWidth: CGFloat = 178

    init(
        backgroundStyle: AppSectionNavigationBackgroundStyle,
        @ViewBuilder brand: () -> Brand,
        @ViewBuilder center: () -> Center,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.brand = brand()
        self.center = center()
        self.backgroundStyle = backgroundStyle
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            brand
                .frame(
                    maxWidth: max(AppSectionHeaderLayout.brandBadgeSize, (barWidth - centerWidth) / 2),
                    alignment: .leading
                )
            Spacer(minLength: 0)
            trailing
        }
        .frame(height: AppSectionHeaderLayout.rowHeight)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .overlay {
            center
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { centerWidth = $0 }
        }
        .padding(.horizontal, AppSpacing.large)
        .padding(.vertical, AppSpacing.xxSmall)
        .background {
            if backgroundStyle == .paper {
                AppColor.surfaceCanvas
                    .overlay { AppPaperTexture() }
            }
        }
    }

}

extension AppSectionNavigationBar where Brand == AppSectionBrandBadge {
    init(
        backgroundStyle: AppSectionNavigationBackgroundStyle,
        @ViewBuilder center: () -> Center,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(backgroundStyle: backgroundStyle, brand: { AppSectionBrandBadge() },
                  center: center, trailing: trailing)
    }
}

/// 顶部右侧或底部悬浮的一到两个操作按钮，共用玻璃外形（支持可选品牌染色）和按压反馈。
struct AppSectionNavigationActions<First: View, Second: View>: View {
    @ViewBuilder let first: First
    @ViewBuilder let second: Second
    private let targetWidth: CGFloat
    private let buttonSize: AppButtonSize
    private let glassTint: Color?
    private let isInteractive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        tint: Color? = nil,
        interactive: Bool = true,
        @ViewBuilder first: () -> First,
        @ViewBuilder second: () -> Second
    ) {
        self.first = first()
        self.second = second()
        self.targetWidth = 88
        self.buttonSize = .icon
        self.glassTint = tint
        self.isInteractive = interactive
    }

    var body: some View {
        HStack(spacing: 0) {
            first
            second
        }
        .frame(width: targetWidth, alignment: .trailing)
        .clipped()
        .buttonStyle(AppButtonStyle(role: .secondary, background: .clear, size: buttonSize))
        .appGlassSurface(
            in: Capsule(),
            tint: glassTint,
            interactive: isInteractive,
            showsFallbackBorder: glassTint == nil
        )
        .contentShape(Capsule())
    }
}

extension AppSectionNavigationActions where Second == EmptyView {
    init(
        large: Bool = false,
        tint: Color? = nil,
        interactive: Bool = true,
        @ViewBuilder first: () -> First
    ) {
        self.first = first()
        self.second = EmptyView()
        self.targetWidth = large ? 56 : 44
        self.buttonSize = large ? .iconLarge : .icon
        self.glassTint = tint
        self.isInteractive = interactive
    }
}

struct AppNavigationBar<Leading: View, Trailing: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    init(
        title: LocalizedStringKey,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        AppSurface(role: .floating) {
            HStack(spacing: AppSpacing.small) {
                leading
                    .frame(minWidth: 44, alignment: .leading)
                Spacer(minLength: AppSpacing.small)
                trailing
                    .frame(minWidth: 44, alignment: .trailing)
            }
            .overlay {
                Text(title)
                    .appTypography(.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 52)
            }
            .frame(minHeight: 56)
            .padding(.horizontal, AppSpacing.xSmall)
        }
    }
}

extension AppNavigationBar where Leading == EmptyView, Trailing == EmptyView {
    init(title: LocalizedStringKey) {
        self.init(title: title, leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

#if DEBUG
#Preview("AppNavigationBar · Slots") {
    VStack(spacing: AppSpacing.large) {
        AppNavigationBar(title: "gallery.components.navigation.title")
        AppNavigationBar(title: "gallery.components.navigation.title") {
            AppIconButton(icon: .back, action: {})
        } trailing: {
            AppIconButton(icon: .more, action: {})
        }
    }
    .padding()
    .background(AppColor.surfaceCanvas)
}
#endif
