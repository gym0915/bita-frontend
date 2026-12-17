/**
 * [INPUT]: 依赖 SwiftUI、灶单模型与 RecipeDisplayFormat。
 * [OUTPUT]: 提供 CookingListView。
 * [POS]: 灶单页面展示食材、准备和烹饪内容。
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

private struct CookingShoppingGroup: Identifiable {
    let category: String
    let items: [CookingList.ShoppingItem]

    var id: String { category }

    var title: LocalizedStringKey {
        let key: String
        switch category {
        case "肉类": key = "cookingList.shoppingCategory.meat"
        case "水产类": key = "cookingList.shoppingCategory.seafood"
        case "蔬菜": key = "cookingList.shoppingCategory.vegetables"
        case "谷薯类": key = "cookingList.shoppingCategory.grainsPotatoes"
        case "豆类": key = "cookingList.shoppingCategory.beans"
        case "菌菇藻类": key = "cookingList.shoppingCategory.mushroomsSeaweed"
        case "蛋类": key = "cookingList.shoppingCategory.eggs"
        case "乳制品": key = "cookingList.shoppingCategory.dairy"
        case "油脂类": key = "cookingList.shoppingCategory.oils"
        case "调味品": key = "cookingList.shoppingCategory.seasonings"
        case "坚果类": key = "cookingList.shoppingCategory.nuts"
        case "水果": key = "cookingList.shoppingCategory.fruit"
        case "饮品类": key = "cookingList.shoppingCategory.beverages"
        default: key = "cookingList.shoppingCategory.other"
        }
        return LocalizedStringKey(key)
    }
}

private struct ShoppingCheckmark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.width * 0.25, y: rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.width * 0.43, y: rect.height * 0.70))
        path.addLine(to: CGPoint(x: rect.width * 0.76, y: rect.height * 0.32))
        return path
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

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedTab: CookingListTab = .ingredients
    @State private var handledNavigationRequestID: UUID?
    @State private var expandedSourceItems: Set<CookingList.ShoppingItemID> = []
    @State private var shoppingSortOverrides: [CookingList.ShoppingItemID: Bool] = [:]
    @State private var shoppingSortTasks: [CookingList.ShoppingItemID: Task<Void, Never>] = [:]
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
            shoppingSortTasks.values.forEach { $0.cancel() }
            shoppingSortTasks.removeAll()
            shoppingSortOverrides.removeAll()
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
            QiShiStateView(
                kind: .empty,
                illustration: .emptyCookingList,
                title: "cookingList.empty.title",
                message: "cookingList.empty.message"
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
            LazyVStack(alignment: .leading, spacing: QiShiSpacing.small) {
                switch selectedTab {
                case .ingredients:
                    shoppingContent
                case .preparation:
                    preparationContent
                case .cooking:
                    cookingContent
                }
            }
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.bottom, QiShiSpacing.screen)
            .id(selectedTab)
            .accessibilityIdentifier("cooking-list-content-" + selectedTab.rawValue)
        }
    }

    @ViewBuilder
    private var shoppingContent: some View {
        let groups = shoppingGroups
        if groups.isEmpty {
            Text("cookingList.ingredients.empty")
                .qiShiTypography(.body)
                .foregroundStyle(QiShiColor.textSecondary)
        } else {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                    Text(group.title)
                        .qiShiTypography(.sectionLabel)
                        .foregroundStyle(QiShiColor.textMuted)
                        .padding(.bottom, QiShiSpacing.xxSmall)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("cooking-shopping-category-" + group.category)

                    ForEach(group.items) { item in
                        shoppingRow(item)
                    }
                }
                .padding(.top, group.id == groups.first?.id ? 0 : QiShiSpacing.regular)
            }
        }
    }

    private var shoppingGroups: [CookingShoppingGroup] {
        let items = viewModel.cookingList.shoppingItems
        return Recipe.Ingredient.categoryOrder.compactMap { category in
            let categoryItems = items.enumerated()
                .filter { $0.element.category == category }
                .sorted { lhs, rhs in
                    let lhsChecked = shoppingSortOverrides[lhs.element.id] ?? viewModel.cookingList.isShoppingItemCompleted(lhs.element)
                    let rhsChecked = shoppingSortOverrides[rhs.element.id] ?? viewModel.cookingList.isShoppingItemCompleted(rhs.element)
                    return lhsChecked == rhsChecked ? lhs.offset < rhs.offset : !lhsChecked
                }
                .map(\.element)
            return categoryItems.isEmpty ? nil : CookingShoppingGroup(category: category, items: categoryItems)
        }
    }

    private func shoppingRow(_ item: CookingList.ShoppingItem) -> some View {
        let isChecked = viewModel.cookingList.isShoppingItemCompleted(item)
        let isExpanded = expandedSourceItems.contains(item.id)

        return VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            HStack(alignment: .center, spacing: QiShiSpacing.xSmall) {
                Button {
                    toggleShoppingItem(item, isChecked: isChecked)
                } label: {
                    HStack(alignment: .center, spacing: QiShiSpacing.xSmall) {
                        shoppingCheckbox(isChecked)
                            .frame(width: 44, height: 44)

                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.small) {
                                shoppingItemNameText(item.name, isChecked: isChecked)
                                    .fixedSize()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let amount = shoppingAmount(item.sources) {
                                    Text(amount)
                                        .monospacedDigit()
                                        .qiShiTypography(.callout)
                                        .foregroundStyle(QiShiColor.textSecondary)
                                        .fixedSize()
                                }
                            }

                            VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                                shoppingItemNameText(item.name, isChecked: isChecked)
                                if let amount = shoppingAmount(item.sources) {
                                    Text(amount)
                                        .monospacedDigit()
                                        .qiShiTypography(.caption)
                                        .foregroundStyle(QiShiColor.textSecondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text([item.name, shoppingAmount(item.sources)].compactMap { $0 }.joined(separator: " ")))
                .accessibilityValue(Text(isChecked ? "cookingList.item.checked" : "cookingList.item.unchecked"))
                .accessibilityAddTraits(isChecked ? .isSelected : [])
                .accessibilityIdentifier(shoppingItemIdentifier(item))

                sourceDisclosure(item, isExpanded: isExpanded)
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                    ForEach(item.sourceRecipeIDs, id: \.self) { recipeID in
                        let recipeSources = item.sources.filter { $0.recipeID == recipeID }
                        if let source = recipeSources.first {
                            sourceLine(
                                recipeName: source.recipeName,
                                amount: shoppingAmount(recipeSources)
                            )
                        }
                    }
                }
                .padding(.leading, QiShiSpacing.xLarge)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(QiShiColor.borderSubtle)
                        .frame(width: QiShiBorder.hairline)
                }
                .padding(.leading, QiShiSpacing.xSmall)
                .accessibilityIdentifier("cooking-shopping-source-list-" + shoppingItemSuffix(item))
            }
        }
        .padding(.vertical, QiShiSpacing.xxSmall)
        .accessibilityElement(children: .contain)
    }

    private func shoppingItemNameText(_ name: String, isChecked: Bool) -> some View {
        Text(name)
            .qiShiTypography(.body)
            .foregroundStyle(isChecked ? QiShiColor.textSecondary : QiShiColor.textPrimary)
            .overlay {
                Rectangle()
                    .fill(QiShiColor.textSecondary)
                    .frame(height: 1)
                    .scaleEffect(x: isChecked ? 1 : 0, y: 1, anchor: .leading)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.28).delay(isChecked ? 0.12 : 0), value: isChecked)
            }
    }

    private func shoppingCheckbox(_ isChecked: Bool) -> some View {
        RoundedRectangle(cornerRadius: QiShiRadius.controlSmall)
            .fill(QiShiColor.brandPrimary)
            .scaleEffect(isChecked ? 1 : 0.01)
            .frame(width: 22, height: 22)
            .overlay {
                RoundedRectangle(cornerRadius: QiShiRadius.controlSmall)
                    .strokeBorder(
                        isChecked ? QiShiColor.brandPrimary : QiShiColor.textMuted.opacity(0.45),
                        lineWidth: 1.5
                    )
            }
            .overlay {
                ShoppingCheckmark()
                    .trim(from: 0, to: isChecked ? 1 : 0)
                    .stroke(QiShiColor.textInverse, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.2), value: isChecked)
            .accessibilityHidden(true)
    }

    private func toggleShoppingItem(_ item: CookingList.ShoppingItem, isChecked: Bool) {
        shoppingSortTasks[item.id]?.cancel()
        if shoppingSortOverrides[item.id] == nil {
            shoppingSortOverrides[item.id] = isChecked
        }

        let result = completeAction { viewModel.toggleShoppingItem(item.id) }
        guard result == .changed, !reduceMotion else {
            shoppingSortOverrides[item.id] = nil
            shoppingSortTasks[item.id] = nil
            return
        }

        shoppingSortTasks[item.id] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            withAnimation(QiShiMotion.feedback(reduceMotion: reduceMotion)) {
                shoppingSortOverrides[item.id] = nil
            }
            shoppingSortTasks[item.id] = nil
        }
    }

    private func shoppingItemIdentifier(_ item: CookingList.ShoppingItem) -> String {
        "cooking-shopping-item-" + shoppingItemSuffix(item)
    }

    private func shoppingItemSuffix(_ item: CookingList.ShoppingItem) -> String {
        let suffix: String
        switch item.id {
        case .name(let name):
            suffix = name
        case .ingredient(let recipeID, let ingredientID):
            suffix = recipeID.uuidString + "-" + ingredientID.uuidString
        }
        return suffix
    }

    private func sourceDisclosure(
        _ item: CookingList.ShoppingItem,
        isExpanded: Bool
    ) -> some View {
        Button {
            if isExpanded {
                expandedSourceItems.remove(item.id)
            } else {
                expandedSourceItems.insert(item.id)
            }
        } label: {
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.caption2)
                .foregroundStyle(QiShiColor.textSecondary)
                .frame(width: QiShiLibraryControls.touchMinimumHeight,
                       height: QiShiLibraryControls.touchMinimumHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.name))
        .accessibilityHint(isExpanded ? Text("cookingList.source.hide") : Text("cookingList.source.show"))
        .accessibilityIdentifier("cooking-shopping-sources-" + shoppingItemSuffix(item))
    }

    private func sourceLine(recipeName: String, amount: String?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.small) {
                Text(recipeName)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let amount {
                    Text(amount)
                        .fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                Text(recipeName)
                if let amount { Text(amount) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .qiShiTypography(.caption)
        .foregroundStyle(QiShiColor.textSecondary)
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var preparationContent: some View {
        let dishes = viewModel.cookingList.dishes
        ForEach(Array(dishes.enumerated()), id: \.element.id) { dishIndex, dish in
            VStack(spacing: 0) {
                dishGroup(dish, index: dishIndex, hidesContentGuide: true, durationMinutes: dish.preparationMinutes,
                          durationIdentifier: "cooking-preparation-duration-\(dishIndex)") {
                    VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                        if dish.preparation.isEmpty {
                            Text("cookingList.preparation.empty")
                                .qiShiTypography(.body)
                                .foregroundStyle(QiShiColor.textSecondary)
                        }

                        ForEach(Array(dish.preparation.enumerated()), id: \.element.id) { taskIndex, item in
                            let currentUtensils = dish.utensils(forStep: item.step)
                            let previousUtensils = taskIndex > 0 ? dish.utensils(forStep: dish.preparation[taskIndex - 1].step) : []
                            let visibleUtensils = currentUtensils == previousUtensils ? [] : currentUtensils

                            VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                                    stepNumberBadge(taskIndex + 1)
                                    cookingListStepContent(title: item.step, details: item.details,
                                                           usages: dish.ingredientUsages(forStep: item.step),
                                                           utensils: visibleUtensils,
                                                           timers: item.timers, tips: item.tips,
                                                           highlights: item.highlights,
                                                           timerKey: "\(dish.id)-\(item.id)",
                                                           destination: .init(dishID: dish.id, stepID: item.id,
                                                                              phase: .preparation))
                                        .accessibilityElement(children: .contain)
                                        .accessibilityIdentifier("cooking-preparation-\(dishIndex)-\(taskIndex)")
                                }

                                if taskIndex < dish.preparation.count - 1 {
                                    stepSeparator
                                }
                            }
                            .id("timer-step-\(dish.id)-\(item.id)")
                        }
                    }
                }
                if dishIndex < dishes.count - 1 {
                    dishSeparator
                }
            }
        }
    }

    @ViewBuilder
    private var cookingContent: some View {
        let dishes = viewModel.cookingList.dishes
        ForEach(Array(dishes.enumerated()), id: \.element.id) { dishIndex, dish in
            VStack(spacing: 0) {
                dishGroup(dish, index: dishIndex, allowsRemoval: true,
                          hidesContentGuide: true,
                          durationMinutes: dish.cookingMinutes,
                          durationIdentifier: "cooking-steps-duration-\(dishIndex)") {
                    if dish.orderedCookingSteps.isEmpty {
                        Text("cookingList.cooking.empty")
                            .qiShiTypography(.body)
                            .foregroundStyle(QiShiColor.textSecondary)
                    } else {
                        let steps = dish.orderedCookingSteps
                        VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                            ForEach(Array(steps.enumerated()), id: \.element.id) { stepIndex, step in
                                let currentUtensils = dish.utensils(forStep: step.step)
                                let previousUtensils = stepIndex > 0 ? dish.utensils(forStep: steps[stepIndex - 1].step) : []
                                let visibleUtensils = currentUtensils == previousUtensils ? [] : currentUtensils

                                VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                                    cookingRow(step, dish: dish, index: dishIndex, stepIndex: stepIndex, utensils: visibleUtensils)
                                    if stepIndex < steps.count - 1 {
                                        stepSeparator
                                    }
                                }
                                .id("timer-step-\(dish.id)-\(step.id)")
                            }
                        }
                    }
                }
                if dishIndex < dishes.count - 1 {
                    dishSeparator
                }
            }
        }
    }

    private var dishSeparator: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: CGPoint(x: 0, y: QiShiBorder.standard / 2))
                path.addLine(to: CGPoint(x: geometry.size.width, y: QiShiBorder.standard / 2))
            }
            .stroke(
                QiShiColor.borderSubtle.opacity(0.85),
                style: StrokeStyle(
                    lineWidth: QiShiBorder.standard,
                    dash: [QiShiSpacing.xSmall, QiShiSpacing.xSmall]
                )
            )
        }
        .frame(height: QiShiBorder.standard)
        .padding(.vertical, QiShiSpacing.xSmall)
        .accessibilityHidden(true)
    }

    private func cookingRow(
        _ step: Recipe.CookingStep,
        dish: CookingList.DishSnapshot,
        index: Int,
        stepIndex: Int,
        utensils: [String]
    ) -> some View {
        return HStack(alignment: .top, spacing: QiShiSpacing.small) {
            stepNumberBadge(step.order)
            cookingListStepContent(title: step.step, details: step.details,
                                   usages: dish.ingredientUsages(forStep: step.step),
                                   utensils: utensils,
                                   timers: step.timers, tips: step.tips,
                                   highlights: step.highlights,
                                   timerKey: "\(dish.id)-\(step.id)",
                                   destination: .init(dishID: dish.id, stepID: step.id, phase: .cooking))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("cooking-step-\(index)-\(stepIndex)")
        }
        .accessibilityElement(children: .contain)
    }

    private func stepNumberBadge(_ number: Int) -> some View {
        Text(number, format: .number.locale(locale))
            .qiShiTypography(.metadata)
            .fontWeight(.medium)
            .foregroundStyle(QiShiColor.textSecondary)
            .frame(width: 22, height: 22)
            .background(
                QiShiColor.surfaceSubtle,
                in: RoundedRectangle(cornerRadius: QiShiRadius.controlSmall, style: .continuous)
            )
            .accessibilityHidden(true)
    }

    private var stepSeparator: some View {
        Rectangle()
            .fill(QiShiColor.borderSubtle)
            .frame(height: QiShiBorder.hairline)
            .padding(.leading, 22 + QiShiSpacing.small)
            .accessibilityHidden(true)
    }

    private func dishGroup<Content: View>(
        _ dish: CookingList.DishSnapshot,
        index: Int,
        allowsRemoval: Bool = false,
        hidesContentGuide: Bool = false,
        durationMinutes: Int? = nil,
        durationIdentifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            HStack(alignment: .top, spacing: QiShiSpacing.regular) {
                RecipeArtworkView(
                    recipeID: dish.sourceRecipeID,
                    variant: .thumbnail,
                    imagePath: dish.imagePath
                )
                .frame(width: QiShiSpacing.xxLarge, height: QiShiSpacing.xxLarge)

                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                        HStack(alignment: .top, spacing: QiShiSpacing.small) {
                            Text(dish.name)
                                .qiShiTypography(.recipeCardTitle)
                                .foregroundStyle(QiShiColor.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("cooking-dish-title-\(index)")

                            if let durationMinutes {
                                Text(QiShiFormat.duration(minutes: Double(durationMinutes), locale: locale))
                                    .qiShiTypography(.metadata)
                                    .foregroundStyle(QiShiColor.textMuted)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .accessibilityIdentifier(durationIdentifier)
                            }
                        }

                        if !RecipeCategory.label(dish.effectiveCategory).isEmpty {
                            let category = RecipeCategory.label(dish.effectiveCategory)
                            Text(LocalizedStringKey(category))
                                .qiShiTypography(.metadata)
                                .foregroundStyle(QiShiColor.textMuted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if allowsRemoval {
                        Button(role: .destructive) {
                            let result = viewModel.removeDish(id: dish.id)
                            if result == .changed {
                                Task { await countdownStore.cancelAlarms(forDishID: dish.id) }
                                session.emitFeedback(.success)
                            } else if result == .failed {
                                session.emitFeedback(.warning)
                            }
                        } label: {
                            QiShiIconView(
                                icon: .deleteMenu,
                                size: QiShiIconSize.small,
                                isDecorative: true,
                                tint: QiShiColor.textMuted
                            )
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .offset(y: -QiShiSpacing.small)
                        .accessibilityLabel(Text("cookingList.remove"))
                        .accessibilityIdentifier("cooking-remove-\(index)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if viewModel.missingSourceRecipeIDs.contains(dish.sourceRecipeID) {
                Text("cookingList.source.missing")
                    .qiShiTypography(.caption)
                    .foregroundStyle(QiShiColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(QiShiSpacing.small)
                    .background(QiShiColor.surfaceRaised, in: RoundedRectangle(cornerRadius: QiShiRadius.controlSmall))
                    .accessibilityIdentifier("cooking-source-missing-\(index)")
            }

            if hidesContentGuide {
                content()
            } else {
                content()
                    .padding(.leading, QiShiSpacing.regular)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(QiShiColor.borderSubtle)
                            .frame(width: QiShiBorder.hairline)
                    }
            }
        }

        .padding(.bottom, QiShiSpacing.large)
    }

    private func cookingListStepContent(
        title: String,
        details: String,
        usages: [Recipe.IngredientUsage],
        utensils: [String],
        timers: [Recipe.Timer],
        tips: [String],
        highlights: [String],
        timerKey: String,
        destination: CookingCountdownStore.Destination
    ) -> some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            Text(title)
                .qiShiTypography(.body)
                .fontWeight(.regular)
                .accessibilityAddTraits(.isHeader)

            if !usages.isEmpty {
                cookingStepMetadataLine(systemImage: "leaf", text: cookingIngredientUsageText(usages))
            }

            if !utensils.isEmpty {
                cookingStepMetadataLine(
                    systemImage: "frying.pan",
                    text: AttributedString(
                        utensils.joined(separator: locale.language.languageCode == .chinese ? "，" : ", ")
                    )
                )
            }

            if timers.contains(where: { $0.seconds > 0 }) {
                CookingStepTimerContent(details: details, timers: timers, highlights: highlights,
                                        keyPrefix: timerKey, destination: destination, store: countdownStore)
                RecipeTipList(tips: tips)
            } else {
                RecipeStepContent(title: "", details: details, usages: [], timers: timers,
                                  tips: tips, highlights: highlights)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cookingIngredientUsageText(_ usages: [Recipe.IngredientUsage]) -> AttributedString {
        let separator = locale.language.languageCode == .chinese ? "，" : ", "
        var result = AttributedString()

        for (index, usage) in usages.enumerated() {
            if index > 0 {
                var separatorText = AttributedString(separator)
                separatorText.foregroundColor = QiShiColor.textSecondary
                result += separatorText
            }

            var name = AttributedString(usage.name + " ")
            name.foregroundColor = QiShiColor.textSecondary
            result += name

            var amount = AttributedString(
                RecipeDisplayFormat.amount(usage.quantityValue, unit: usage.quantityUnit, modifier: usage.quantityModifier, locale: locale)
            )
            amount.foregroundColor = QiShiColor.textPrimary
            result += amount
        }

        return result
    }

    private func cookingStepMetadataLine(systemImage: String, text: AttributedString) -> some View {
        HStack(alignment: .top, spacing: QiShiSpacing.xSmall) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(QiShiColor.textMuted)
                .frame(width: 16, alignment: .center)
                .padding(.top, 3)
                .accessibilityHidden(true)
            Text(text)
                .qiShiTypography(.callout)
                .foregroundStyle(QiShiColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func shoppingAmount(_ sources: [CookingList.ShoppingSource]) -> String? {
        let amounts = CookingList.ShoppingItem.quantities(from: sources).map {
            RecipeDisplayFormat.amount($0.value, unit: $0.unit, modifier: $0.modifier, locale: locale)
        }
        return amounts.isEmpty ? nil : amounts.joined(separator: " + ")
    }

    @discardableResult
    private func completeAction(_ action: () -> CookingListChangeResult) -> CookingListChangeResult {
        let result = withAnimation(QiShiMotion.feedback(reduceMotion: reduceMotion), action)
        switch result {
        case .changed:
            session.emitFeedback(.success)
        case .unchanged:
            break
        case .failed:
            session.emitFeedback(.warning)
        }
        return result
    }
}
