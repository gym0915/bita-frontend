/**
 * [INPUT]: 依赖食谱库模型、任务状态、共用折叠导航和原生刷新。
 * [OUTPUT]: 提供食谱库、分诊提示、候选选择、叠牌任务卡和媒体下载入口。
 * [POS]: 展示分诊结果和叠牌任务卡，保留原有折叠与完成过渡动画。仅在食谱页可见时自动打开候选。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct RecipeLibraryView: View {
    @Bindable var viewModel: RecipeLibraryViewModel
    var isSectionActive = true
    var isLibraryTabSelected = true
    @Bindable var generation: RecipeGenerationCoordinator
    @Binding var headerCollapseDistance: CGFloat
    var searchFocusRequest = 0
    var onPinnedTabTopChange: (CGFloat?) -> Void = { _ in }
    var onSearch: () -> Void = {}
    var onBottomNavigationVisibilityChange: (Bool) -> Void = { _ in }
    var onRemoveCookingDish: (UUID) -> Void = { _ in }
    var onEditFailedRecipe: (FailedRecipeGenerationItem) -> Void = { _ in }
    var onRefresh: () async -> Void = {}
    var onLoadDisplay: (UUID, Bool) async -> Void = { _, _ in }
    var onDisplayLoadFailure: () -> Void = {}
    var onLoadMore: () async -> Void = {}
    var hasMoreRecipes = false
    var isBootstrapping = false
    var onAddRecipe: (() -> Void)? = nil
    let onOpenRecipe: (UUID) -> Void
    let onSearchButtonVisibilityChanged: (Bool) -> Void

    @Environment(AppSession.self) private var session
    @Environment(CookingListViewModel.self) private var cookingList
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var searchIsFocused: Bool
    @State private var entranceInterrupted = false
    @State private var entranceReplay = 0
    @State private var scrollPosition = ScrollPosition()
    @State private var mediaRefresh = 0
    @State private var isTailVisible = false
    @State private var showsTriageSelection = false
    @State private var selectedCandidates: Set<String> = []

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var completedAt = Date.distantPast
    @State private var landingRecipeID: UUID?

    private var showsLibraryControls: Bool {
        viewModel.phase != .empty || viewModel.totalRecipeCount > 0 || showsGenerationCard
    }

    private var showsGenerationCard: Bool {
        generation.isActive || !generation.failedTasks.isEmpty || viewModel.finishingGeneration != nil
    }

    private var isFixedEmptyState: Bool {
        viewModel.phase == .empty
            && !isBootstrapping
            && !showsGenerationCard
            && generation.pendingSelection == nil
            && generation.rejectedEntry == nil
    }

    private var displayedRecipes: [Recipe] {
        viewModel.visibleRecipes.filter { $0.id != viewModel.finishingGeneration?.recipeID }
    }

    var body: some View {
        Group {
            if isFixedEmptyState {
                VStack(spacing: 0) {
                    navigationHeader
                    emptyLibraryStateView
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .onAppear {
                    headerCollapseDistance = 0
                    onPinnedTabTopChange(nil)
                    onBottomNavigationVisibilityChange(true)
                }
            } else {
                QiShiCollapsingNavigation(collapseDistance: headerCollapseDistance, showsTabs: showsLibraryControls,
                                          onTopChange: onPinnedTabTopChange) {
                    navigationHeader
                } tabs: {
                    categoryTabs
                } content: { headerInset in
                    GeometryReader { geometry in
                        ScrollViewReader { proxy in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 0) {
                                    triageBanners
                                    generationCard
                                    libraryContent(width: geometry.size.width, viewportHeight: geometry.size.height)
                                    if hasMoreRecipes && !displayedRecipes.isEmpty {
                                        Color.clear
                                            .frame(height: 1)
                                            .accessibilityHidden(true)
                                            .onScrollVisibilityChange(threshold: 0.01) { isTailVisible = $0 }
                                            .onDisappear { isTailVisible = false }
                                            .task(id: PaginationRequest(
                                                isActive: isSectionActive && scenePhase == .active && isTailVisible,
                                                recipeCount: displayedRecipes.count
                                            )) {
                                                guard isSectionActive, scenePhase == .active, isTailVisible else { return }
                                                await onLoadMore()
                                            }
                                    }
                                }
                                .frame(maxWidth: .infinity,
                                       minHeight: showsLibraryControls ? max(0, geometry.size.height - headerInset) : 0,
                                       alignment: .top)
                                .padding(.bottom, headerCollapseDistance)
                                .qiShiCollapsingScrollContent()
                            }
                            .qiShiStaggerContainer(active: isLibraryTabSelected, interrupted: entranceInterrupted, replay: entranceReplay)
                            .onScrollPhaseChange { _, phase in
                                if phase == .interacting { entranceInterrupted = true }
                            }
                            .qiShiCollapsingRefresh(topInset: headerInset,
                                                   collapseDistance: $headerCollapseDistance,
                                                   contentSelection: viewModel.selectedCategory.map { AnyHashable($0) },
                                                   action: {
                                                       await onRefresh()
                                                       if !Task.isCancelled { mediaRefresh += 1 }
                                                   })
                            .modifier(BottomNavigationScrollObserver(onChange: onBottomNavigationVisibilityChange))
                            .scrollIndicators(.hidden)
                            .scrollPosition($scrollPosition)
                            .scrollDismissesKeyboard(.interactively)
                            .onScrollGeometryChange(for: Bool.self) { geometry in
                                geometry.contentOffset.y + geometry.contentInsets.top >= QiShiSpacing.xSmall
                            } action: { _, isNearNavigation in
                                onSearchButtonVisibilityChanged(showsLibraryControls && isNearNavigation)
                            }
                            .accessibilityIdentifier("recipe-library-scroll")
                            .onChange(of: viewModel.phase) { _, phase in
                                guard phase == .empty else { return }
                                searchIsFocused = false
                                onSearchButtonVisibilityChanged(false)
                            }
                            .onChange(of: showsLibraryControls) { _, visible in
                                guard !visible else { return }
                                headerCollapseDistance = 0
                                scrollPosition.scrollTo(edge: .top)
                                onBottomNavigationVisibilityChange(true)
                            }
                            .onChange(of: searchFocusRequest) { _, _ in
                                headerCollapseDistance = 0
                                proxy.scrollTo("library-search", anchor: .top)
                                searchIsFocused = true
                            }
                            .onChange(of: viewModel.selectedCategory) { _, category in
                                let collapseDistance = headerCollapseDistance
                                Task { @MainActor in
                                    await Task.yield()
                                    guard viewModel.selectedCategory == category else { return }
                                    if collapseDistance > 0 {
                                        scrollPosition.scrollTo(y: collapseDistance)
                                    } else {
                                        scrollPosition.scrollTo(edge: .top)
                                    }
                                    await Task.yield()
                                    guard viewModel.selectedCategory == category, isSectionActive else { return }
                                    entranceInterrupted = false
                                    entranceReplay += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        .background(QiShiPaperTextureBackground())
        .onChange(of: generation.pendingSelection?.localID) { _, id in
            if id == nil { showsTriageSelection = false }
            else if isSectionActive { openTriageSelection() }
        }
        .sheet(isPresented: $showsTriageSelection) {
            if let record = generation.pendingSelection, let result = record.triageResult {
                triageSheet(record: record, result: result)
            }
        }
        .onChange(of: isLibraryTabSelected) { _, _ in entranceInterrupted = false }
        .onChange(of: generation.completedInSessionCount) { _, _ in
            finishGeneration()
        }
        .task(id: viewModel.finishingGeneration?.recipeID) {
            if let recipeID = viewModel.finishingGeneration?.recipeID {
                await settleGeneration(recipeID)
            }
        }
        .onDisappear {
            guard viewModel.finishingGeneration != nil else { return }
            viewModel.finishingGeneration = nil
            viewModel.load()
        }
        .onChange(of: viewModel.searchText) { _, _ in entranceInterrupted = true }
        .task {
            if viewModel.phase == .idle { viewModel.load() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-library")
    }

    @ViewBuilder
    private var triageBanners: some View {
        if let record = generation.pendingSelection, let result = record.triageResult {
            Button { openTriageSelection() } label: {
                HStack {
                    Text("发现 \(result.candidates.count) 道食谱")
                    Spacer()
                    Text("去选择 ›")
                }
                .foregroundStyle(QiShiColor.textPrimary)
                .padding(QiShiSpacing.regular)
                .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.top, QiShiSpacing.medium)
        }
        if let record = generation.rejectedEntry {
            HStack {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(QiShiColor.statusWarning)
                Text(record.triageResult?.rejectReason.flatMap { $0.isEmpty ? nil : $0 } ?? "你刚才提交的内容，看起来不是食谱，请检查后再试")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("修改") {
                    onEditFailedRecipe(.init(id: record.localID, plateSeedID: record.plateSeedID,
                        sourceText: record.sourceText, failureKind: nil, errorCode: nil, errorMessage: nil))
                }
                Button { generation.dismissTriage(id: record.localID) } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("关闭")
            }
            .foregroundStyle(QiShiColor.textPrimary)
            .padding(QiShiSpacing.regular)
            .background(QiShiColor.statusWarning.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.top, QiShiSpacing.medium)
        }
    }

    private func openTriageSelection() {
        guard let result = generation.pendingSelection?.triageResult else { return }
        if let confirmation = generation.pendingSelection?.confirmation {
            selectedCandidates = Set(confirmation.selections.map(\.candidateId))
        } else {
            selectedCandidates = result.candidates.count <= result.remainingSlots
                ? Set(result.candidates.map(\.candidateId)) : []
        }
        showsTriageSelection = true
    }

    private func triageSheet(record: ActiveRecipeJobRecord, result: RecipeTriageResult) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: QiShiSpacing.regular) {
                Text("发现 \(result.candidates.count) 道食谱").font(.title2.bold())
                if result.remainingSlots == 0 {
                    Text("当前已有 5 道菜正在整理中，请稍后再试")
                        .foregroundStyle(QiShiColor.textSecondary)
                }
                ScrollView {
                    LazyVStack(spacing: QiShiSpacing.small) {
                        ForEach(result.candidates) { candidate in
                            let selected = selectedCandidates.contains(candidate.candidateId)
                            let disabled = !selected && selectedCandidates.count >= result.remainingSlots
                            Button {
                                if selected { selectedCandidates.remove(candidate.candidateId) }
                                else { selectedCandidates.insert(candidate.candidateId) }
                            } label: {
                                HStack(alignment: .top, spacing: QiShiSpacing.regular) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(candidate.title).font(.headline)
                                        Text(candidate.summary).font(.subheadline).foregroundStyle(QiShiColor.textSecondary)
                                    }
                                    Spacer()
                                }
                                .foregroundStyle(QiShiColor.textPrimary)
                                .padding(QiShiSpacing.regular)
                                .background(QiShiColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
                                .opacity(disabled ? 0.45 : 1)
                            }.disabled(disabled || generation.isConfirming || record.confirmation != nil)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                if let error = generation.confirmationError { Text(error).foregroundStyle(QiShiColor.statusWarning) }
                Button("开始整理（已选 \(selectedCandidates.count) 道）") {
                    Task {
                        if await generation.confirmSelection(id: record.localID, candidateIDs: selectedCandidates) {
                            showsTriageSelection = false
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(QiShiSpacing.regular)
                .foregroundStyle(QiShiColor.textInverse)
                .background(QiShiColor.brandPrimary, in: RoundedRectangle(cornerRadius: 12))
                .disabled(selectedCandidates.isEmpty || (record.confirmation == nil && selectedCandidates.count > result.remainingSlots) || generation.isConfirming)
                Button("取消整理") {
                    if generation.cancelSelection(id: record.localID) {
                        selectedCandidates.removeAll()
                        showsTriageSelection = false
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(QiShiColor.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(generation.isConfirming)
                .accessibilityIdentifier("recipe-triage-cancel")
            }
            .padding(QiShiSpacing.large)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showsTriageSelection = false } } }
        }
        .presentationDetents([.large])
        .task { await generation.refreshSelection(id: record.localID) }
        .onChange(of: result.remainingSlots) { _, slots in
            guard record.confirmation == nil else { return }
            selectedCandidates = result.candidates.count <= slots ? Set(result.candidates.map(\.candidateId)) : []
        }
    }

    private struct PaginationRequest: Equatable {
        let isActive: Bool
        let recipeCount: Int
    }

    private var navigationHeader: some View {
        Color.clear
            .frame(height: QiShiSectionHeaderLayout.height)
    }

    private var searchField: some View {
        HStack(spacing: QiShiSpacing.xSmall) {
            QiShiIconView(icon: .search, size: QiShiIconSize.regular, isDecorative: true)
                .foregroundStyle(QiShiColor.textMuted)
                .opacity(searchIsFocused || !viewModel.searchText.isEmpty ? 1 : 0)
            TextField("", text: $viewModel.searchText)
                .qiShiTypography(.homeSearchLabel)
                .foregroundStyle(QiShiColor.textPrimary)
                .focused($searchIsFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityLabel("home.search")
                .accessibilityIdentifier("home-search-field")
            if !viewModel.searchText.isEmpty {
                QiShiIconButton(icon: .close) { viewModel.searchText = "" }
                    .accessibilityLabel("home.search.clear")
                    .accessibilityIdentifier("home-search-clear")
            }
        }
        .padding(.horizontal, QiShiSpacing.medium)
        .frame(minHeight: QiShiLibraryControls.searchMinimumHeight)
        .background(QiShiColor.surfaceRaised, in: Capsule())
        .overlay {
            if viewModel.searchText.isEmpty && !searchIsFocused {
                HStack(spacing: QiShiSpacing.xSmall) {
                    QiShiIconView(icon: .search, size: QiShiIconSize.regular, isDecorative: true)
                    Text("home.search.prompt")
                        .qiShiTypography(.homeSearchLabel)
                }
                .foregroundStyle(QiShiColor.textMuted)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .qiShiShadow(.searchFloating)
        .contentShape(Capsule())
        .onTapGesture { searchIsFocused = true }
        .padding(.horizontal, QiShiSpacing.regular)
        .padding(.top, QiShiSpacing.regular)
        .padding(.bottom, QiShiSpacing.xxSmall)
    }

    private var categoryTabs: some View {
        QiShiFilterTabs(
            selection: Binding(
                get: { viewModel.selectedCategory },
                set: {
                    viewModel.selectCategory($0)
                    session.emitFeedback(.selection)
                }
            ),
            tabs: [.init(value: nil, label: "recipeLibrary.category.all", icon: .categoryAll, count: viewModel.totalRecipeCount)]
                + viewModel.categories.map {
                    QiShiFilterTab(
                        value: Optional($0),
                        label: LocalizedStringKey(RecipeCategory.label($0)),
                        icon: categoryIcon($0),
                        count: viewModel.categoryCounts[$0, default: 0]
                    )
                },
            style: .iconUnderline,
            showsIcons: true,
            showsCounts: false,
            horizontalContentInset: QiShiSpacing.large,
            minimumIconTabHeight: QiShiLibraryControls.touchMinimumHeight
        )
        .contentMargins(.bottom, 0, for: .scrollContent)
        .padding(.bottom, QiShiSpacing.xSmall)
        .accessibilityIdentifier("recipe-library-categories")
    }

    @ViewBuilder
    private var generationCard: some View {
        let presentation = RecipeLibraryGenerationCardPresentation(
            generation: generation,
            finishing: viewModel.finishingGeneration,
            completedAt: completedAt,
            locale: locale,
            onEdit: onEditFailedRecipe
        )
        if let start = presentation.thinkingStartedAt {
            TimelineView(.periodic(from: start, by: 7)) { context in
                generationCard(mode: presentation.mode(now: max(context.date, .now)))
            }
        } else if let deadline = presentation.longProcessingDeadline {
            TimelineView(.explicit([deadline])) { context in
                generationCard(mode: presentation.mode(now: max(context.date, .now)))
            }
        } else {
            generationCard(mode: presentation.mode())
        }
    }

    @ViewBuilder
    private func generationCard(mode: RecipeOrganizingDeckCardView.Mode?) -> some View {
        if let mode {
            RecipeOrganizingDeckCardView(
                mode: mode,
                isSectionActive: isSectionActive
            )
            .padding(.horizontal, QiShiSpacing.large)
            .padding(.top, QiShiSpacing.medium)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("recipe-organizing-card")
            .transition(.opacity)
        }
    }

    private func finishGeneration() {
        guard isSectionActive, scenePhase == .active,
              let completed = generation.lastCompletedItem else {
            viewModel.finishingGeneration = nil
            return
        }
        entranceInterrupted = true
        completedAt = .now
        viewModel.finishingGeneration = completed
    }

    private func settleGeneration(_ recipeID: UUID) async {
        let delay = reduceMotion ? 0 : OrganizingPlateBloomPhase.completionDuration
        let deadline = completedAt.addingTimeInterval(delay)
        await viewModel.loadAsync()
        do {
            try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
        } catch { return }
        guard !Task.isCancelled, viewModel.finishingGeneration?.recipeID == recipeID else { return }
        let animation: Animation? = reduceMotion ? nil : .smooth(duration: 0.32)
        withAnimation(animation) {
            landingRecipeID = recipeID
            viewModel.finishingGeneration = nil
        }
    }

    private func categoryIcon(_ category: String) -> QiShiIcon {
        switch category {
        case "meat": .categoryMeat
        case "seafood": .categorySeafood
        case "vegetables": .categoryVegetables
        case "eggs_legumes": .categoryEggsLegumes
        case "salads_cold_dishes": .categorySaladsColdDishes
        case "staples": .categoryStaple
        case "soups": .categorySoup
        case "snacks": .categorySnack
        case "desserts": .categoryDessert
        case "beverages": .categoryDrink
        case "basics": .categoryPreparation
        default: .categoryOther
        }
    }

    @ViewBuilder
    private func libraryContent(width: CGFloat, viewportHeight: CGFloat) -> some View {
        switch viewModel.phase {
        case .idle, .loading:
            loadingContent
        case .empty where isBootstrapping && !showsGenerationCard:
            loadingContent
        case .content:
            if displayedRecipes.isEmpty && !showsGenerationCard {
                QiShiStateView(
                    kind: .empty,
                    illustration: .emptySearch,
                    title: "home.search.empty.title",
                    message: "home.search.empty.message"
                )
                    .accessibilityIdentifier("home-search-empty")
            } else {
                singleColumnContent
            }
        case .empty where showsGenerationCard:
            EmptyView()
        case .empty:
            emptyLibraryStateView
                .frame(minHeight: viewportHeight, alignment: .center)
        case .failure:
            QiShiStateView(
                kind: .error,
                title: "recipeLibrary.error.title",
                message: "recipeLibrary.error.message",
                actionTitle: "recipeLibrary.error.retry",
                action: viewModel.load
            )
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("recipe-library-error")
        }
    }

    private var emptyLibraryStateView: some View {
        QiShiStateView(
            kind: .empty,
            illustration: .emptyRecipes,
            title: "recipeLibrary.empty.title",
            message: "recipeLibrary.empty.message",
            actionTitle: onAddRecipe == nil ? nil : "recipeLibrary.empty.action",
            actionAccessibilityIdentifier: "recipe-library-empty-action",
            action: onAddRecipe.map { add in
                {
                    session.emitFeedback(.selection)
                    add()
                }
            }
        )
        .accessibilityIdentifier("recipe-library-empty")
    }

    private var singleColumnContent: some View {
        LazyVStack(spacing: QiShiSpacing.large) {
            ForEach(Array(displayedRecipes.enumerated()), id: \.element.id) { index, recipe in
                let isInCookingList = cookingList.cookingList.contains(recipeID: recipe.id)
                RecipeLibraryRowCard(
                    recipe: recipe, index: index, isInCookingList: isInCookingList,
                    isSectionActive: isSectionActive && scenePhase == .active,
                    mediaRefresh: mediaRefresh,
                    loadDisplay: { await onLoadDisplay(recipe.id, $0) },
                    onDisplayLoadFailure: onDisplayLoadFailure,
                    action: { onOpenRecipe(recipe.id) },
                    onToggleCookingList: { updateCookingList(for: recipe.id) }
                )
                .qiShiStagger(id: recipe.id, order: index)
                .transition(
                    recipe.id == landingRecipeID && !reduceMotion && !generation.activeTasks.isEmpty
                        ? .move(edge: .top).combined(with: .opacity)
                        : recipe.id == landingRecipeID ? .opacity : .identity
                )
            }
        }
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.top, QiShiSpacing.medium)
        .padding(.bottom, QiShiSpacing.screen)

        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-library-masonry")
    }

    private func updateCookingList(for id: UUID) {
        if cookingList.cookingList.contains(recipeID: id) {
            switch cookingList.removeDish(id: id) {
            case .changed:
                onRemoveCookingDish(id)
                session.emitFeedback(.selection)
            case .unchanged:
                break
            case .failed:
                session.emitFeedback(.warning)
            }
            return
        }
        switch cookingList.addDish(id: id) {
        case .added:
            session.emitFeedback(.success)
        case .alreadyAdded:
            session.emitFeedback(.selection)
        case .sourceMissing, .failed:
            session.emitFeedback(.warning)
        }
    }

    private func masonryContent(width: CGFloat, viewportHeight: CGFloat) -> some View {
        RecipeLibraryMasonry(
            recipes: viewModel.visibleRecipes,
            allRecipes: viewModel.recipes,
            width: max(0, width - QiShiSpacing.large * 2),
            viewportHeight: viewportHeight,
            usesSingleColumn: dynamicTypeSize.isAccessibilitySize,
            onOpenRecipe: onOpenRecipe
        )
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.bottom, QiShiSpacing.screen)
        // 搜索入口的导航动效不应动画化卡片增删或布局尺寸。
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-library-masonry")
    }

    private var loadingContent: some View {
        LazyVStack(spacing: QiShiSpacing.large) {
            ForEach(0..<3, id: \.self) { _ in
                QiShiImageLoadingSkeleton()
                    .frame(height: 140)
            }
        }
        .padding(.horizontal, QiShiSpacing.large)
        .padding(.bottom, QiShiSpacing.screen)
        .redacted(reason: .placeholder)
        .accessibilityLabel("common.loading")
        .accessibilityIdentifier("recipe-library-loading")
    }

}

/// 固定全量布局尺寸，只创建视口与前后一屏内的卡片，避免懒列估算高度改变滚动位置。
private struct RecipeLibraryMasonry: View {
    let recipes: [Recipe]
    let allRecipes: [Recipe]
    let width: CGFloat
    let viewportHeight: CGFloat
    let usesSingleColumn: Bool
    let onOpenRecipe: (UUID) -> Void

    @ScaledMetric(relativeTo: .headline) private var titleLineHeight = QiShiTypography.recipeCardTitleLineHeight
    @ScaledMetric(relativeTo: .caption) private var metadataLineHeight = QiShiTypography.metadataLineHeight
    @State private var aspectRatios: [String: CGFloat] = [:]
    @State private var viewportTop: CGFloat = 0

    private var paths: [String] {
        Array(Set(recipes.compactMap(\.imagePath).filter { !$0.isEmpty })).sorted()
    }

    var body: some View {
        Group {
            if paths.allSatisfy({ aspectRatios[$0] != nil }) {
                let layout = RecipeMasonryLayout(
                    recipes: recipes, width: width, columns: usesSingleColumn ? 1 : 2,
                    aspectRatios: aspectRatios, titleHeight: titleLineHeight, metadataHeight: metadataLineHeight
                )
                let visible = layout.visibleItems(top: viewportTop, height: viewportHeight)
                ZStack(alignment: .topLeading) {
                    ForEach(visible) { item in
                        let recipe = recipes[item.index]
                        RecipeLibraryCard(
                            recipe: recipe,
                            index: allRecipes.firstIndex(where: { $0.id == recipe.id }) ?? item.index,
                            action: { onOpenRecipe(recipe.id) },
                            layoutAspectRatio: item.aspectRatio, imageWidth: item.frame.width
                        )
                        .frame(width: item.frame.width, height: item.frame.height, alignment: .top)
                        .offset(x: item.frame.minX, y: item.frame.minY)
                    }
                }
                .frame(width: width, height: layout.height, alignment: .topLeading)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    // 每半屏更新一次预加载窗口，避免每个滚动像素都重建卡片树。
                    let step = max(1, viewportHeight / 2)
                    return floor(-geometry.frame(in: .scrollView(axis: .vertical)).minY / step) * step
                } action: { viewportTop = $0 }
            } else {
                ProgressView()
                    .frame(width: width, height: viewportHeight)
            }
        }
        .task(id: paths) {
            let requestedPaths = paths.filter { aspectRatios[$0] == nil }
            guard !requestedPaths.isEmpty else { return }
            let directory = RecipeImageReference.defaultDirectory
            let result = await Task.detached(priority: .userInitiated) {
                RecipeImageMetadata.aspectRatios(paths: requestedPaths, directory: directory)
            }.value
            guard !Task.isCancelled else { return }
            for path in requestedPaths {
                aspectRatios[path] = result[path] ?? 1
            }
        }
    }
}

/// 图片尺寸与文字行高决定绝对位置，滚动和图片读取都不参与布局计算。
struct RecipeMasonryLayout {
    struct Item: Identifiable {
        let id: UUID
        let index: Int
        let aspectRatio: CGFloat
        let frame: CGRect
    }

    let items: [Item]
    let height: CGFloat

    init(recipes: [Recipe], width: CGFloat, columns: Int, aspectRatios: [String: CGFloat],
         titleHeight: CGFloat, metadataHeight: CGFloat) {
        let count = max(1, columns)
        let gap = QiShiSpacing.medium
        let columnWidth = max(0, (width - CGFloat(count - 1) * gap) / CGFloat(count))
        let verticalGap = count == 1 ? QiShiSpacing.large : QiShiSpacing.xLarge
        var bottoms = Array(repeating: CGFloat.zero, count: count)
        var result: [Item] = []
        for (index, recipe) in recipes.enumerated() {
            // 延续首页左右交替顺序；列高不同仍保留瀑布流的视觉语义。
            let column = index % count
            let value = recipe.imagePath.flatMap { aspectRatios[$0] } ?? 1
            let ratio = value.isFinite && value > 0 ? value : 1
            let cardHeight = columnWidth / ratio + QiShiSpacing.large + QiShiSpacing.small
                + max(titleHeight, metadataHeight)
            let frame = CGRect(x: CGFloat(column) * (columnWidth + gap), y: bottoms[column],
                               width: columnWidth, height: cardHeight)
            result.append(Item(id: recipe.id, index: index, aspectRatio: ratio, frame: frame))
            bottoms[column] = frame.maxY + verticalGap
        }
        items = result
        height = result.isEmpty ? 0 : max(0, (bottoms.max() ?? 0) - verticalGap)
    }

    func visibleItems(top: CGFloat, height: CGFloat) -> [Item] {
        let viewportHeight = max(1, height)
        let lower = top - viewportHeight
        let upper = top + viewportHeight * 2
        return items.filter { $0.frame.maxY >= lower && $0.frame.minY <= upper }
    }


}

private struct RecipeLibraryCard: View {
    let recipe: Recipe
    let index: Int
    let action: () -> Void
    var layoutAspectRatio: CGFloat? = nil
    let imageWidth: CGFloat

    @ScaledMetric(relativeTo: .headline) private var titleLineHeight = QiShiTypography.recipeCardTitleLineHeight
    @ScaledMetric(relativeTo: .caption) private var metadataLineHeight = QiShiTypography.metadataLineHeight
    private let masonryArtworkScale: CGFloat = 0.95

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: QiShiSpacing.small) {
                FoodImageView(size: .small, available: CGSize(width: imageWidth, height: 0),
                              aspectRatio: layoutAspectRatio ?? 1) {
                    RecipeArtworkView(recipe: recipe, variant: .card, layoutAspectRatio: layoutAspectRatio)
                }
                    .scaleEffect(masonryArtworkScale)
                    .qiShiHomeCardGroundShadow()
                    .padding(.bottom, QiShiSpacing.large)
                    .accessibilityHidden(true)

                HStack(alignment: .firstTextBaseline, spacing: QiShiSpacing.xSmall) {
                    Text(verbatim: String(format: "%02d", index + 1))
                        .qiShiTypography(.metadata)
                        .foregroundStyle(QiShiColor.textSecondary)
                        // 补偿等宽数字与菜名衬线字体的字形顶部差异。
                        .offset(y: -QiShiSpacing.xxSmall)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                        Text(cardTitle)
                            .qiShiTypography(.recipeCardTitle)
                            .lineLimit(1)
                            .frame(height: titleLineHeight, alignment: .top)
                            .accessibilityIdentifier("home-recipe-title-\(index)")

                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("recipeLibrary.card.hint")
        .accessibilityIdentifier("recipe-library-card-\(recipe.id.uuidString)")
    }

    private var accessibilityLabel: String { recipe.name }

    private var cardTitle: String {
        String(recipe.name.prefix(6))
    }
}

private struct RecipeLibraryLoadingCard: View {
    let isTall: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.small) {
            RoundedRectangle(cornerRadius: QiShiRadius.card)
                .fill(QiShiColor.surfaceSubtle)
                .aspectRatio(isTall ? 0.82 : 1.05, contentMode: .fit)
            Text(verbatim: "Recipe title")
                .qiShiTypography(.title)
        }
    }
}

#if DEBUG
#Preview("Recipe Library · Content") {
    @Previewable @State var headerCollapseDistance: CGFloat = 0
    let dependencies = AppDependencies.preview
    RecipeLibraryView(
        viewModel: RecipeLibraryViewModel(repository: dependencies.recipeRepository),
        generation: RecipeGenerationCoordinator(
            api: dependencies.recipeJobAPI, store: dependencies.activeRecipeJobStore,
            recipeRepository: dependencies.recipeRepository
        ),
        headerCollapseDistance: $headerCollapseDistance,
        onOpenRecipe: { _ in },
        onSearchButtonVisibilityChanged: { _ in }
    )
    .environment(AppSession(preferencesStore: dependencies.preferencesStore))
    .environment(CookingListViewModel(recipeRepository: dependencies.recipeRepository,
                                      cookingListRepository: dependencies.cookingListRepository))
}

#Preview("Recipe Library · Empty") {
    @Previewable @State var headerCollapseDistance: CGFloat = 0
    let dependencies = AppDependencies.preview
    RecipeLibraryView(
        viewModel: RecipeLibraryViewModel(repository: InMemoryRecipeRepository()),
        generation: RecipeGenerationCoordinator(
            api: dependencies.recipeJobAPI, store: dependencies.activeRecipeJobStore,
            recipeRepository: dependencies.recipeRepository
        ),
        headerCollapseDistance: $headerCollapseDistance,
        onOpenRecipe: { _ in },
        onSearchButtonVisibilityChanged: { _ in }
    )
    .environment(AppSession(preferencesStore: dependencies.preferencesStore))
    .environment(CookingListViewModel(recipeRepository: dependencies.recipeRepository,
                                      cookingListRepository: dependencies.cookingListRepository))
}
#endif
