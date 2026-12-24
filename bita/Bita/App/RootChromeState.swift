/**
 * [INPUT]: 依赖 SwiftUI、共用导航图标和账号同步状态。
 * [OUTPUT]: 提供 RootChromeState 和根导航视图。
 * [POS]: 根导航视图读取外壳状态。首页设置按钮汇总记录与图片的未同步状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Observation
import PikaIconKit
import SwiftUI
import UIKit

/// 隔离高频变化的导航壳视觉状态（滚动折叠、吸顶遮罩、底栏显隐、阅读字号），
/// 让局部子视图通过 @Observable 细粒度订阅，避免每次滚动都触发 RootView 与导航容器整树重绘。
@MainActor
@Observable
final class RootChromeState {
    var headerCollapseDistances: [AppSection: CGFloat] = [:]
    var pinnedTops: [AppSection: CGFloat] = [:]
    var isBottomNavigationVisible = true
    var showsCookingListNutritionAction = false
    var readingSize: QiShiReadingSize = .standard
    var readingSizeIncreases = true

    func collapseDistance(for section: AppSection) -> CGFloat {
        headerCollapseDistances[section, default: 0]
    }

    func collapseDistanceBinding(for section: AppSection) -> Binding<CGFloat> {
        Binding(
            get: { self.headerCollapseDistances[section, default: 0] },
            set: { newValue in
                if self.headerCollapseDistances[section] != newValue {
                    self.headerCollapseDistances[section] = newValue
                }
            }
        )
    }

    func setPinnedTop(_ value: CGFloat?, for section: AppSection) {
        if pinnedTops[section] != value {
            pinnedTops[section] = value
        }
    }

    func pinnedTop(for section: AppSection) -> CGFloat? {
        switch section {
        case .home, .cookingList, .calendar:
            pinnedTops[section]
        default:
            nil
        }
    }

    func setBottomNavigationVisible(_ visible: Bool) {
        if isBottomNavigationVisible != visible {
            isBottomNavigationVisible = visible
        }
    }

    func setCookingListNutritionActionVisible(_ visible: Bool) {
        if showsCookingListNutritionAction != visible {
            showsCookingListNutritionAction = visible
        }
    }

    func cycleReadingSize() -> Bool {
        let direction = readingSizeIncreases ? 1 : -1
        guard let next = QiShiReadingSize(rawValue: readingSize.rawValue + direction) else { return false }
        readingSize = next
        if next == .largest { readingSizeIncreases = false }
        if next == .standard { readingSizeIncreases = true }
        return true
    }

    var readingSizeLabelKey: String {
        switch readingSize {
        case .standard: "cookingList.textSize.standard"
        case .larger: "cookingList.textSize.larger"
        case .largest: "cookingList.textSize.largest"
        }
    }
}

/// 独立订阅当前栏目吸顶坐标的顶部纸纹遮罩，滚动吸顶变化时仅局部重绘自身。
struct RootTopPaperMask: View {
    let router: AppRouter
    let chromeState: RootChromeState
    let containerMinY: CGFloat
    let topSafeAreaInset: CGFloat

    var body: some View {
        if router.path(for: router.selectedSection).isEmpty,
           let navigationTop = chromeState.pinnedTop(for: router.selectedSection) {
            QiShiColor.surfaceCanvas
                .overlay { QiShiPaperTexture() }
                .frame(height: max(0, navigationTop - containerMinY + topSafeAreaInset))
                .offset(y: -topSafeAreaInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// 独立订阅折叠距离、灶单数量角标与阅读字号的顶部一级导航栏。
struct RootSectionNavigationBar: View {
    let section: AppSection
    let router: AppRouter
    let chromeState: RootChromeState
    let cookingList: CookingListViewModel
    var recipeSync: SyncCoordinator? = nil
    var mediaUpload: MediaUploadCoordinator? = nil

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if section != .mealArchive {
            let collapseDistance = chromeState.collapseDistance(for: section)
            let visibleHeight = QiShiSectionHeaderLayout.height - collapseDistance
            // 纸纹由下方导航占位区和分类栏的共同底板提供。
            QiShiSectionNavigationBar(backgroundStyle: .clear) {
                AppSectionNavigation(selectedSection: section,
                                     cookingListCount: cookingList.cookingList.dishes.count,
                                     cookingListAdditionCount: cookingList.additionCount) { destination in
                    session.emitFeedback(.selection)
                    guard let from = AppSectionNavigation.sections.firstIndex(of: section),
                          let to = AppSectionNavigation.sections.firstIndex(of: destination),
                          from != to else { return }
                    router.selectedSection = destination
                }
            } trailing: {
                if section == .home {
                    QiShiSectionNavigationActions {
                        Button { router.navigate(to: .settings, in: .home) } label: {
                            PikaIcon("settings03-stroke-1-5", size: 20, color: QiShiColor.iconPrimary)
                                .accessibilityHidden(true)
                        }
                        .accessibilityLabel("home.more.settings")
                        .accessibilityIdentifier("home-settings")
                    }
                    .overlay(alignment: .topTrailing) {
                        if recipeSync?.hasAnyUnsyncedChanges == true || mediaUpload?.hasPendingOrFailedUploads == true {
                            Circle()
                                .fill(QiShiColor.statusWarning)
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(QiShiColor.surfaceCanvas, lineWidth: 2))
                                .offset(x: 1, y: -1)
                                .allowsHitTesting(false)
                                .accessibilityElement()
                                .accessibilityLabel(Text("settings.sync.pending"))
                                .accessibilityIdentifier("library-settings-unsynced-badge")
                        }
                    }
                } else if section == .cookingList && cookingList.phase == .content {
                    QiShiSectionNavigationActions { readingSizeButton }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: visibleHeight, alignment: .bottom)
            .mask {
                Rectangle()
                    .padding(collapseDistance == 0 ? -16 : 0)
            }
            .contentShape(Rectangle())
            .accessibilityHidden(visibleHeight == 0)
            .allowsHitTesting(visibleHeight > 0)
            .animation(QiShiMotion.navigationEntrance(reduceMotion: reduceMotion), value: collapseDistance)
        }
    }

    private var readingSizeButton: some View {
        Button {
            guard chromeState.cycleReadingSize() else { return }
            session.emitFeedback(.selection)
        } label: {
            QiShiIconView(
                icon: chromeState.readingSizeIncreases ? .magnifyingGlassPlus : .magnifyingGlassMinus,
                size: QiShiIconSize.regular,
                isDecorative: true,
                tint: QiShiColor.textPrimary
            )
        }
        .accessibilityLabel(Text(LocalizedStringKey(
            chromeState.readingSizeIncreases ? "cookingList.textSize.increase" : "cookingList.textSize.decrease"
        )))
        .accessibilityValue(Text(LocalizedStringKey(chromeState.readingSizeLabelKey)))
        .accessibilityIdentifier("cooking-list-text-size-toggle")
    }
}

struct AppSectionNavigation: View {
    private static let badgeBounceSpring = Spring.bouncy(duration: QiShiMotion.transitionDuration, extraBounce: 0.08)
    private static let selectionSpring = Animation.spring(response: 0.38, dampingFraction: 0.82)
    private static let coordinateSpaceName = "AppSectionNavigationTrack"

    let selectedSection: AppSection
    let cookingListCount: Int
    let cookingListAdditionCount: Int
    let onSelect: (AppSection) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visualSection: AppSection
    @State private var buttonFrames: [AppSection: CGRect] = [:]
    @State private var badgeBounceStart: Date?

    init(
        selectedSection: AppSection,
        cookingListCount: Int,
        cookingListAdditionCount: Int,
        onSelect: @escaping (AppSection) -> Void
    ) {
        self.selectedSection = selectedSection
        self.cookingListCount = cookingListCount
        self.cookingListAdditionCount = cookingListAdditionCount
        self.onSelect = onSelect
        _visualSection = State(initialValue: selectedSection)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Self.sections) { section in
                sectionButton(section)
            }
        }
        .background(alignment: .topLeading) {
            if let frame = buttonFrames[visualSection], frame.width > 0 {
                Color.clear
                    .qiShiGlassSurface(in: Capsule(), interactive: true, showsFallbackBorder: true)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: Self.coordinateSpaceName)
        .padding(4)
        .background { recessedCapsuleTrack }
        .fixedSize(horizontal: true, vertical: false)
        .onChange(of: selectedSection) { _, newValue in
            if reduceMotion {
                visualSection = newValue
            } else {
                withAnimation(Self.selectionSpring) {
                    visualSection = newValue
                }
            }
        }
        .onChange(of: cookingListAdditionCount) { _, _ in
            if !reduceMotion { badgeBounceStart = .now }
        }
        .task(id: badgeBounceStart) {
            guard badgeBounceStart != nil else { return }
            try? await Task.sleep(for: .seconds(QiShiMotion.emphasisDuration))
            guard !Task.isCancelled else { return }
            badgeBounceStart = nil
        }
    }

    /// 凹陷大胶囊底槽：复用 GlassReliefButtonStyle 的内阴影光学层次，呈现嵌于页面的轨道质感。
    private var recessedCapsuleTrack: some View {
        ZStack {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            QiShiColor.shadowPrimary.opacity(0.08),
                            QiShiColor.brandPrimary.opacity(0.03),
                            Color.white.opacity(0.14)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            // 顶部柔光主内阴影
            Capsule()
                .stroke(QiShiColor.shadowPrimary.opacity(0.24), lineWidth: 4.5)
                .blur(radius: 2.5)
                .offset(y: 2.2)
            // 顶部近缘接触内影
            Capsule()
                .stroke(QiShiColor.shadowPrimary.opacity(0.16), lineWidth: 1.2)
                .blur(radius: 0.6)
                .offset(y: 0.8)
            // 底部受光内缘高光
            Capsule()
                .stroke(Color.white.opacity(0.92), lineWidth: 2.0)
                .blur(radius: 1.0)
                .offset(y: -1.4)
        }
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .strokeBorder(QiShiColor.shadowPrimary.opacity(0.08), lineWidth: 0.75)
        }
        .allowsHitTesting(false)
    }

    private var cookingListBadge: some View {
        TimelineView(.animation(paused: badgeBounceStart == nil || reduceMotion)) { context in
            let lift = badgeLift(at: context.date)
            QiShiCountBadge(count: cookingListCount, isSelected: false, showsBorder: true)
                .scaleEffect(x: 1 - 0.08 * lift, y: 1 + 0.12 * lift, anchor: .top)
                .offset(y: -4 * lift)
        }
    }

    private func badgeLift(at date: Date) -> Double {
        guard !reduceMotion, let badgeBounceStart else { return 0 }
        let elapsed = max(0, date.timeIntervalSince(badgeBounceStart))
        guard elapsed < QiShiMotion.emphasisDuration else { return 0 }
        return Self.badgeBounceSpring.value(target: 0.0, initialVelocity: 60, time: elapsed)
    }

    static let sections: [AppSection] = [.calendar, .home, .cookingList]

    private func iconName(for section: AppSection) -> String {
        switch section {
        case .calendar: "calendar-filled-stroke-1-5"
        case .home: "note-default-stroke-1-5"
        case .cookingList: "cookie-stroke-1-5"
        case .mealArchive: "calendar-filled-stroke-1-5"
        }
    }

    private func sectionButton(_ section: AppSection) -> some View {
        let isSelected = visualSection == section
        return Button {
            if reduceMotion {
                visualSection = section
            } else {
                withAnimation(Self.selectionSpring) {
                    visualSection = section
                }
            }
            onSelect(section)
        } label: {
            HStack(spacing: isSelected ? 6 : 0) {
                PikaIcon(
                    iconName(for: section),
                    size: 20,
                    color: isSelected ? QiShiColor.textPrimary : QiShiColor.iconSecondary
                )
                .accessibilityHidden(true)

                if isSelected {
                    Text(LocalizedStringKey(section.tabTitleKey))
                        .qiShiTypography(.controlLabel)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.85, anchor: .leading)),
                            removal: .opacity
                        ))
                }
            }
            .padding(.horizontal, isSelected ? 14 : 12)
            .frame(minWidth: 40, minHeight: 38)
            .clipped()
            .contentShape(Capsule())
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(Self.coordinateSpaceName))
            } action: { newFrame in
                if buttonFrames[section] != newFrame {
                    buttonFrames[section] = newFrame
                }
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if section == .cookingList {
                cookingListBadge
                    .offset(x: 4, y: -4)
            }
        }
        .accessibilityLabel(LocalizedStringKey(section.tabTitleKey))
        .accessibilityValue(section == .cookingList && cookingListCount > 0
            ? Text(cookingListCount, format: .number) : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("app-section-" + section.rawValue)
    }
}

/// 懒挂载 + 保活的一级页面水平切换器：
/// 启动时仅实例化当前可见栏目，避免一次性构建全部 3 套页面视图树；切过的栏目保持挂载以保留滚动位置与状态。
struct AppSectionPageSwitcher<Content: View>: View {
    let section: AppSection
    @ViewBuilder let content: (AppSection) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedSection: AppSection
    @State private var mountedSections: Set<AppSection>

    init(section: AppSection, @ViewBuilder content: @escaping (AppSection) -> Content) {
        self.section = section
        self.content = content
        _displayedSection = State(initialValue: section)
        _mountedSections = State(initialValue: [section])
    }

    var body: some View {
        GeometryReader { geometry in
            let sections = AppSectionNavigation.sections
            let index = sections.firstIndex(of: displayedSection) ?? 0
            HStack(spacing: 0) {
                ForEach(sections) { page in
                    Group {
                        if mountedSections.contains(page) || page == section {
                            content(page)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipped()
                    .allowsHitTesting(page == section)
                    .accessibilityHidden(page != section)
                }
            }
            .offset(x: -CGFloat(index) * geometry.size.width)
        }
        .clipped()
        .onChange(of: section) { _, next in
            let sections = AppSectionNavigation.sections
            if let fromIndex = sections.firstIndex(of: displayedSection),
               let toIndex = sections.firstIndex(of: next) {
                for idx in min(fromIndex, toIndex)...max(fromIndex, toIndex) {
                    mountedSections.insert(sections[idx])
                }
            } else {
                mountedSections.insert(next)
            }
            withAnimation(QiShiMotion.sectionPageSwitch(reduceMotion: reduceMotion)) {
                displayedSection = next
            }
        }
    }
}

/// 容器持续持有首页和固定顶栏，详情页覆盖首页。
/// 仅在路由路径真实变化时才增删目标页 Controller，避免外层无关刷新覆写栈内已挂载的详情页。
struct AppPageNavigationContainer<Root: View, Destination: View>: UIViewControllerRepresentable {
    @Binding var path: [AppRoute]
    let transparentRootBackground: Bool
    let root: Root
    let destination: (AppRoute) -> Destination

    init(
        path: Binding<[AppRoute]>,
        transparentRootBackground: Bool = false,
        @ViewBuilder root: () -> Root,
        @ViewBuilder destination: @escaping (AppRoute) -> Destination
    ) {
        _path = path
        self.transparentRootBackground = transparentRootBackground
        self.root = root()
        self.destination = destination
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(path: $path, root: root)
    }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = UINavigationController(rootViewController: context.coordinator.rootController)
        controller.setNavigationBarHidden(true, animated: false)
        if transparentRootBackground {
            controller.view.backgroundColor = .clear
            context.coordinator.rootController.view.backgroundColor = .clear
        }
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {
        controller.setNavigationBarHidden(true, animated: false)
        let coordinator = context.coordinator
        coordinator.path = $path
        coordinator.rootController.rootView = root
        if transparentRootBackground {
            coordinator.rootController.view.backgroundColor = .clear
        }

        // 路由栈未变化时不再重复覆写已入栈的详情页 rootView，避免打断页面内交互与动画。
        guard coordinator.routes != path else { return }

        var controllers: [UIViewController] = [coordinator.rootController]
        for (index, route) in path.enumerated() {
            if index < coordinator.routes.count,
               coordinator.routes[index] == route,
               let existing = controller.viewControllers.dropFirst().dropFirst(index).first
                    as? UIHostingController<Destination> {
                controllers.append(existing)
            } else {
                controllers.append(UIHostingController(rootView: destination(route)))
            }
        }

        coordinator.routes = path
        controller.setViewControllers(controllers, animated: controller.view.window != nil)
    }

    final class Coordinator: NSObject, UINavigationControllerDelegate {
        var path: Binding<[AppRoute]>
        var routes: [AppRoute] = []
        let rootController: UIHostingController<Root>

        init(path: Binding<[AppRoute]>, root: Root) {
            self.path = path
            rootController = UIHostingController(rootView: root)
        }

        func navigationController(
            _ navigationController: UINavigationController,
            didShow viewController: UIViewController,
            animated: Bool
        ) {
            navigationController.setNavigationBarHidden(true, animated: false)
            // 只有右滑完成才回写路由；取消手势时保留页面及其导航状态。
            let routeCount = navigationController.viewControllers.count - 1
            guard routeCount < routes.count else { return }
            routes = Array(routes.prefix(routeCount))
            path.wrappedValue = routes
        }
    }
}

/// 让纸纹页面的系统导航容器透出页面背景。
struct PaperNavigationBackground: ViewModifier {
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content.containerBackground(.clear, for: .navigation)
        } else {
            content
        }
    }
}
