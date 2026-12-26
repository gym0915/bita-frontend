/**
 * [INPUT]: 依赖 SwiftUI、AppSession、CookingListViewModel、CookingCountdownStore 与采购/准备/制作子视图。
 * [OUTPUT]: 提供 CookingListView（灶单页容器与页签协调壳层）。
 * [POS]: Features/CookingList 的顶层页面，负责加载状态、折叠导航、页签切换、滚动隐藏底栏与倒计时定位。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

private enum CookingListTab: String, CaseIterable {
    case ingredients
    case preparation
    case cooking

    var title: LocalizedStringKey {
        LocalizedStringKey("cookingList.tab." + rawValue)
    }

    var icon: QiShiIcon {
        switch self {
        case .ingredients: .cookingListShop
        case .preparation: .cookingListPrep
        case .cooking: .cookingListMake
        }
    }
}

struct CookingListView: View {
    @Bindable var viewModel: CookingListViewModel
    @Binding var headerCollapseDistance: CGFloat
    let countdownStore: CookingCountdownStore
    let navigationRequest: CookingCountdownStore.NavigationRequest?
    let onNavigationRequestHandled: (UUID) -> Void
    let onPinnedTabTopChange: (CGFloat?) -> Void
    let onBottomNavigationVisibilityChange: (Bool) -> Void
    var onNutritionActionVisibilityChange: (Bool) -> Void = { _ in }
    var hasRecipes: Bool = true
    var onBrowseRecipes: (() -> Void)? = nil
    var onAddRecipe: (() -> Void)? = nil

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedTab: CookingListTab = .ingredients
    @State private var handledNavigationRequestID: UUID?
    var readingSize: QiShiReadingSize = .standard
    @State private var tabBarWidth: CGFloat = 0
    @State private var isBottomNavigationVisible = true
    @State private var isScrollingToSelectedTab = false
    @State private var accumulatedScrollDirection: CGFloat = 0

    private static let bottomNavigationDirectionThreshold: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.phase == .content {
                scrollingPage
            } else {
                VStack(spacing: 0) {
                    navigationHeader
                    pageContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task { viewModel.load() }
        .toolbar(.hidden, for: .navigationBar)
        .onDisappear {
            onPinnedTabTopChange(nil)
            setBottomNavigationVisible(true)
            onNutritionActionVisibilityChange(false)
        }
        .onChange(of: viewModel.phase, initial: true) { _, phase in
            onNutritionActionVisibilityChange(phase == .content && selectedTab == .cooking)
            if phase != .content {
                headerCollapseDistance = 0
                onPinnedTabTopChange(nil)
                accumulatedScrollDirection = 0
                setBottomNavigationVisible(true)
            }
            guard phase == .empty || phase == .failure,
                  let navigationRequest,
                  navigationRequest.id != handledNavigationRequestID else { return }
            finishNavigationRequest(navigationRequest.id)
        }
        .alert(
            "cookingList.timer.alarm.title",
            isPresented: Binding(
                get: { countdownStore.alarmIssueKey != nil },
                set: { if !$0 { countdownStore.dismissAlarmIssue() } }
            )
        ) {
            Button("common.done", role: .cancel) { countdownStore.dismissAlarmIssue() }
        } message: {
            Text(LocalizedStringKey(countdownStore.alarmIssueKey ?? "cookingList.timer.alarm.failure"))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cooking-list-screen")
    }

    // =========================================================================
    // 折叠滚动容器与底栏联动
    // =========================================================================

    private var scrollingPage: some View {
        QiShiCollapsingNavigation(collapseDistance: headerCollapseDistance, onTopChange: onPinnedTabTopChange) {
            navigationHeader
        } tabs: {
            tabBar
        } content: { headerInset in
            GeometryReader { viewport in
                ScrollViewReader { proxy in
                    ScrollView {
                        pageContent
                            .environment(\.qiShiReadingSize, readingSize)
                            .frame(maxWidth: .infinity, minHeight: max(0, viewport.size.height - headerInset), alignment: .top)
                            .overlay(alignment: .top) {
                                Color.clear.frame(height: 1).id("cooking-list-content-top")
                            }
                            .padding(.top, headerInset)
                            .id("cooking-list-top")
                            .qiShiCollapsingScrollContent()
                    }
                    .qiShiCollapsingScroll(collapseDistance: $headerCollapseDistance)
                    .scrollIndicators(.hidden)
                    .accessibilityIdentifier("cooking-list-scroll")
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 1).onChanged { _ in
                            if isScrollingToSelectedTab {
                                isScrollingToSelectedTab = false
                                accumulatedScrollDirection = 0
                            }
                        }
                    )
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        let maximum = max(0, geometry.contentSize.height - geometry.containerSize.height
                            + geometry.contentInsets.top + geometry.contentInsets.bottom)
                        return min(max(0, geometry.contentOffset.y + geometry.contentInsets.top), maximum)
                    } action: { previousOffset, offset in
                        updateBottomNavigationVisibility(from: previousOffset, to: offset)
                    }
                    .onChange(of: navigationRequest, initial: true) { _, _ in
                        navigateToTimer(using: proxy, overlayHeight: headerInset - headerCollapseDistance,
                                        viewportHeight: viewport.size.height)
                    }
                    .onChange(of: viewModel.phase) { _, _ in
                        navigateToTimer(using: proxy, overlayHeight: headerInset - headerCollapseDistance,
                                        viewportHeight: viewport.size.height)
                    }
                    .onChange(of: selectedTab) { _, tab in
                        onNutritionActionVisibilityChange(viewModel.phase == .content && tab == .cooking)
                        if navigationRequest == nil || navigationRequest?.id == handledNavigationRequestID {
                            let collapseDistance = headerCollapseDistance
                            isScrollingToSelectedTab = true
                            Task { @MainActor in
                                await Task.yield()
                                guard selectedTab == tab,
                                      navigationRequest == nil || navigationRequest?.id == handledNavigationRequestID else { return }
                                if collapseDistance > 0 {
                                    let anchor = UnitPoint(x: 0, y: min(1, (headerInset - collapseDistance) / max(1, viewport.size.height)))
                                    proxy.scrollTo("cooking-list-content-top", anchor: anchor)
                                } else {
                                    proxy.scrollTo("cooking-list-top", anchor: .top)
                                }
                            }
                            if collapseDistance == 0 { setBottomNavigationVisible(true) }
                        }
                        accumulatedScrollDirection = 0
                        navigateToTimer(using: proxy, overlayHeight: headerInset - headerCollapseDistance,
                                        viewportHeight: viewport.size.height)
                    }
                }
            }
        }
    }

    private func updateBottomNavigationVisibility(from previousOffset: CGFloat, to offset: CGFloat) {
        guard !isScrollingToSelectedTab else { return }
        let movement = offset - previousOffset
        guard abs(movement) > 0.5 else { return }

        if offset <= 0 {
            accumulatedScrollDirection = 0
            setBottomNavigationVisible(true)
            return
        }

        accumulatedScrollDirection += movement
        if accumulatedScrollDirection >= Self.bottomNavigationDirectionThreshold {
            accumulatedScrollDirection = 0
            setBottomNavigationVisible(false)
        } else if accumulatedScrollDirection <= -Self.bottomNavigationDirectionThreshold {
            accumulatedScrollDirection = 0
            setBottomNavigationVisible(true)
        }
    }

    private func setBottomNavigationVisible(_ visible: Bool) {
        guard isBottomNavigationVisible != visible else { return }
        isBottomNavigationVisible = visible
        onBottomNavigationVisibilityChange(visible)
    }

    private var navigationHeader: some View {
        Color.clear
            .frame(height: QiShiSectionHeaderLayout.height)
    }

    // =========================================================================
    // 计时跳转与页签分发
    // =========================================================================

    private func navigateToTimer(using proxy: ScrollViewProxy, overlayHeight: CGFloat, viewportHeight: CGFloat) {
        guard let navigationRequest,
              navigationRequest.id != handledNavigationRequestID,
              viewModel.phase == .content else { return }
        let destination = navigationRequest.destination
        guard let dish = viewModel.cookingList.dishes.first(where: { $0.id == destination.dishID }) else {
            finishNavigationRequest(navigationRequest.id)
            return
        }
        let tab: CookingListTab
        switch destination.phase {
        case .preparation:
            guard dish.preparation.contains(where: { $0.id == destination.stepID }) else {
                finishNavigationRequest(navigationRequest.id)
                return
            }
            tab = .preparation
        case .cooking:
            guard dish.cookingSteps.contains(where: { $0.id == destination.stepID }) else {
                finishNavigationRequest(navigationRequest.id)
                return
            }
            tab = .cooking
        }
        guard selectedTab == tab else {
            selectedTab = tab
            return
        }
        handledNavigationRequestID = navigationRequest.id
        Task { @MainActor in
            await Task.yield()
            withAnimation(QiShiMotion.transition(reduceMotion: reduceMotion)) {
                let anchor = UnitPoint(x: 0, y: min(1, overlayHeight / max(1, viewportHeight)))
                proxy.scrollTo(destination.scrollID, anchor: anchor)
            }
            finishNavigationRequest(navigationRequest.id)
        }
    }

    private func finishNavigationRequest(_ id: UUID) {
        handledNavigationRequestID = id
        onNavigationRequestHandled(id)
    }

    private var tabBar: some View {
        QiShiFilterTabs(
            selection: Binding(
                get: { selectedTab },
                set: { tab in
                    guard selectedTab != tab else {
                        if headerCollapseDistance == 0 {
                            setBottomNavigationVisible(true)
                        }
                        return
                    }
                    selectedTab = tab
                    session.emitFeedback(.selection)
                }
            ),
            tabs: CookingListTab.allCases.map { tab in
                QiShiFilterTab(
                    value: tab,
                    label: tab.title,
                    icon: tab.icon,
                    accessibilityIdentifier: "cooking-list-tab-" + tab.rawValue
                )
            },
            style: .iconUnderline,
            showsCounts: false,
            horizontalContentInset: QiShiSpacing.large,
            minimumContentWidth: max(0, tabBarWidth - QiShiSpacing.large * 2),
            minimumIconTabHeight: QiShiLibraryControls.touchMinimumHeight
        )
        .contentMargins(.bottom, 0, for: .scrollContent)
        .padding(.bottom, QiShiSpacing.xSmall)
        .accessibilityIdentifier(dynamicTypeSize.isAccessibilitySize ? "cooking-list-tabs-scroll" : "cooking-list-tabs")
        .accessibilityElement(children: .contain)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tabBarWidth = $0 }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch viewModel.phase {
        case .idle, .loading:
            ProgressView("common.loading")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("cooking-list-loading")
        case .empty:
            let action = hasRecipes ? onBrowseRecipes : onAddRecipe
            QiShiStateView(
                kind: .empty,
                illustration: .emptyCookingList,
                title: "cookingList.empty.title",
                message: hasRecipes ? "cookingList.empty.message" : "cookingList.empty.noRecipesMessage",
                actionTitle: action == nil
                    ? nil
                    : (hasRecipes ? "cookingList.empty.browseAction" : "cookingList.empty.addRecipeAction"),
                actionAccessibilityIdentifier: "cooking-list-empty-action",
                action: action.map { perform in
                    {
                        session.emitFeedback(.selection)
                        perform()
                    }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("cooking-list-empty")
        case .failure:
            QiShiStateView(
                kind: .error,
                title: "cookingList.error.title",
                message: "cookingList.error.message",
                actionTitle: "cookingList.error.retry",
                action: viewModel.load
            )
            .accessibilityIdentifier("cooking-list-error")
        case .content:
            Group {
                switch selectedTab {
                case .ingredients:
                    CookingShoppingView(viewModel: viewModel) {
                        selectedTab = .preparation
                        session.emitFeedback(.selection)
                    }
                case .preparation:
                    CookingPreparationView(viewModel: viewModel, countdownStore: countdownStore) {
                        selectedTab = .cooking
                        session.emitFeedback(.selection)
                    }
                case .cooking:
                    CookingStepsView(viewModel: viewModel, countdownStore: countdownStore)
                }
            }
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.bottom, QiShiSpacing.screen)
            .id(selectedTab)
            .accessibilityIdentifier("cooking-list-content-" + selectedTab.rawValue)
        }
    }
}
