/**
 * [INPUT]: 依赖食谱库模型、任务状态、订阅状态、共用折叠导航和原生刷新。
 * [OUTPUT]: 提供食谱库、分诊提示、权益受控候选选择、叠牌任务卡和媒体下载入口。
 * [POS]: 展示分诊结果和叠牌任务卡，按订阅方案校验多食谱勾选上限，保留原有折叠与完成过渡动画。仅在食谱页可见时自动打开候选。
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
    @Environment(SubscriptionManager.self) private var subscriptions: SubscriptionManager?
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
                AppCollapsingNavigation(collapseDistance: headerCollapseDistance, showsTabs: showsLibraryControls,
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
                                .appCollapsingScrollContent()
                            }
                            .appStaggerContainer(active: isLibraryTabSelected, interrupted: entranceInterrupted, replay: entranceReplay)
                            .onScrollPhaseChange { _, phase in
                                if phase == .interacting { entranceInterrupted = true }
                            }
                            .appCollapsingRefresh(topInset: headerInset,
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
                                geometry.contentOffset.y + geometry.contentInsets.top >= AppSpacing.xSmall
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
        .background(AppPaperTextureBackground())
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
                .foregroundStyle(AppColor.textPrimary)
                .padding(AppSpacing.regular)
                .background(AppColor.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal, AppSpacing.large)
            .padding(.top, AppSpacing.medium)
        }
        if let record = generation.rejectedEntry {
            HStack {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(AppColor.statusWarning)
                Text(record.triageResult?.rejectReason.flatMap { $0.isEmpty ? nil : $0 } ?? "你刚才提交的内容，看起来不是食谱，请检查后再试")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("修改") {
                    onEditFailedRecipe(.init(id: record.localID, plateSeedID: record.plateSeedID,
                        sourceText: record.sourceText, failureKind: nil, errorCode: nil, errorMessage: nil))
                }
                Button { generation.dismissTriage(id: record.localID) } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("关闭")
            }
            .foregroundStyle(AppColor.textPrimary)
            .padding(AppSpacing.regular)
            .background(AppColor.statusWarning.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, AppSpacing.large)
            .padding(.top, AppSpacing.medium)
        }
    }

    private func effectiveSelectionLimit(remainingSlots: Int) -> Int {
        guard let subscriptions else { return remainingSlots }
        let planLimit = subscriptions.entitlements?.limits.maxRecipeSelectionCount ?? 1
        return min(remainingSlots, planLimit)
    }

    private func openTriageSelection() {
        guard let result = generation.pendingSelection?.triageResult else { return }
        if let confirmation = generation.pendingSelection?.confirmation {
            selectedCandidates = Set(confirmation.selections.map(\.candidateId))
        } else {
            let limit = effectiveSelectionLimit(remainingSlots: result.remainingSlots)
            selectedCandidates = result.candidates.count <= limit
                ? Set(result.candidates.map(\.candidateId)) : []
        }
        showsTriageSelection = true
    }

    private func triageSheet(record: ActiveRecipeJobRecord, result: RecipeTriageResult) -> some View {
        let effectiveLimit = effectiveSelectionLimit(remainingSlots: result.remainingSlots)
        return NavigationStack {
            VStack(alignment: .leading, spacing: AppSpacing.regular) {
                VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                    Text("发现 \(result.candidates.count) 道食谱")
                        .appTypography(.title)
                        .foregroundStyle(AppColor.textPrimary)
                    if result.remainingSlots == 0 {
                        let message = subscriptions?.entitlements.map {
                            "当前已有 \($0.limits.maxActiveRecipeJobs) 道菜正在整理中，请稍后再试"
                        } ?? "当前整理队列已满，请稍后再试"
                        Text(message)
                            .appTypography(.callout)
                            .foregroundStyle(AppColor.statusWarning)
                    } else if effectiveLimit > 0 {
                        Text("本次最多可同时选择 \(effectiveLimit) 道食谱开始整理")
                            .appTypography(.callout)
                            .foregroundStyle(AppColor.textSecondary)
                    }
                }
                ScrollView {
                    LazyVStack(spacing: AppSpacing.small) {
                        ForEach(result.candidates) { candidate in
                            let selected = selectedCandidates.contains(candidate.candidateId)
                            let canUpgradeForMoreSelection = subscriptions.map { !$0.isPro } ?? false
                            let disabled = !selected && (
                                result.remainingSlots == 0
                                    || (!canUpgradeForMoreSelection && selectedCandidates.count >= result.remainingSlots)
                            )
                            Button {
                                if selected {
                                    selectedCandidates.remove(candidate.candidateId)
                                } else {
                                    let nextCount = selectedCandidates.count + 1
                                    if let subscriptions, !subscriptions.allowRecipeSelection(count: nextCount) {
                                        return
                                    }
                                    guard nextCount <= result.remainingSlots else { return }
                                    selectedCandidates.insert(candidate.candidateId)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: AppSpacing.regular) {
                                    ZStack {
                                        Circle()
                                            .strokeBorder(
                                                selected ? AppColor.brandPrimary : AppColor.borderSubtle,
                                                lineWidth: selected ? AppBorder.emphasized : AppBorder.standard
                                            )
                                            .frame(width: 22, height: 22)
                                        if selected {
                                            Circle()
                                                .fill(AppColor.brandPrimary)
                                                .frame(width: 22, height: 22)
                                            AppIconView(icon: .check, size: 12, isDecorative: true, tint: AppColor.textInverse)
                                        }
                                    }
                                    .padding(.top, 2)
                                    .accessibilityHidden(true)

                                    VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                                        Text(candidate.title)
                                            .appTypography(.bodyEmphasized)
                                            .foregroundStyle(AppColor.textPrimary)
                                        Text(candidate.summary)
                                            .appTypography(.callout)
                                            .foregroundStyle(AppColor.textSecondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(AppSpacing.regular)
                                .background(
                                    selected ? AppColor.brandPrimary.opacity(0.06) : AppColor.surfaceRaised,
                                    in: RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: AppRadius.controlLarge, style: .continuous)
                                        .strokeBorder(
                                            selected ? AppColor.brandPrimary : AppColor.borderSubtle,
                                            lineWidth: selected ? AppBorder.emphasized : AppBorder.hairline
                                        )
                                }
                                .opacity(disabled ? 0.45 : 1)
                            }
                            .buttonStyle(.plain)
                            .disabled(disabled || generation.isConfirming || record.confirmation != nil)
                        }
                    }
                }
                .scrollIndicators(.hidden)

                if let error = generation.confirmationError {
                    Text(error)
                        .appTypography(.callout)
                        .foregroundStyle(AppColor.statusWarning)
                }

                VStack(spacing: AppSpacing.xSmall) {
                    AppButton(
                        role: .primary,
                        background: .brand,
                        isLoading: generation.isConfirming
                    ) {
                        Task {
                            if let subscriptions, !subscriptions.allowRecipeSelection(count: selectedCandidates.count) {
                                return
                            }
                            if await generation.confirmSelection(id: record.localID, candidateIDs: selectedCandidates) {
                                showsTriageSelection = false
                            }
                        }
                    } label: {
                        Text("开始整理（已选 \(selectedCandidates.count) 道）")
                    }
                    .disabled(selectedCandidates.isEmpty || (record.confirmation == nil && selectedCandidates.count > result.remainingSlots) || generation.isConfirming)

                    AppButton(role: .secondary, background: .clear) {
                        if generation.cancelSelection(id: record.localID) {
                            selectedCandidates.removeAll()
                            showsTriageSelection = false
                        }
                    } label: {
                        Text("取消整理")
                            .foregroundStyle(AppColor.textSecondary)
                    }
                    .disabled(generation.isConfirming)
                    .accessibilityIdentifier("recipe-triage-cancel")
                }
            }
            .padding(AppSpacing.large)
            .background(AppPaperTextureBackground())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showsTriageSelection = false }
                }
            }
        }
        .membershipPromptHost()
        .presentationDetents([.large])
        .presentationCornerRadius(AppRadius.sheet)
        .task { await generation.refreshSelection(id: record.localID) }
        .onChange(of: subscriptions?.isPro) { _, _ in
            Task { await generation.refreshSelection(id: record.localID) }
        }
        .onChange(of: result.remainingSlots) { _, slots in
            guard record.confirmation == nil else { return }
            let limit = effectiveSelectionLimit(remainingSlots: slots)
            if selectedCandidates.isEmpty {
                selectedCandidates = result.candidates.count <= limit ? Set(result.candidates.map(\.candidateId)) : []
            } else if selectedCandidates.count > limit {
                selectedCandidates = []
            }
        }
    }

    private struct PaginationRequest: Equatable {
        let isActive: Bool
        let recipeCount: Int
    }

    private var navigationHeader: some View {
        Color.clear
            .frame(height: AppSectionHeaderLayout.height)
    }

    private var searchField: some View {
        HStack(spacing: AppSpacing.xSmall) {
            AppIconView(icon: .search, size: AppIconSize.regular, isDecorative: true)
                .foregroundStyle(AppColor.textMuted)
                .opacity(searchIsFocused || !viewModel.searchText.isEmpty ? 1 : 0)
            TextField("", text: $viewModel.searchText)
                .appTypography(.homeSearchLabel)
                .foregroundStyle(AppColor.textPrimary)
                .focused($searchIsFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityLabel("home.search")
                .accessibilityIdentifier("home-search-field")
            if !viewModel.searchText.isEmpty {
                AppIconButton(icon: .close) { viewModel.searchText = "" }
                    .accessibilityLabel("home.search.clear")
                    .accessibilityIdentifier("home-search-clear")
            }
        }
        .padding(.horizontal, AppSpacing.medium)
        .frame(minHeight: AppLibraryControls.searchMinimumHeight)
        .background(AppColor.surfaceRaised, in: Capsule())
        .overlay {
            if viewModel.searchText.isEmpty && !searchIsFocused {
                HStack(spacing: AppSpacing.xSmall) {
                    AppIconView(icon: .search, size: AppIconSize.regular, isDecorative: true)
                    Text("home.search.prompt")
                        .appTypography(.homeSearchLabel)
                }
                .foregroundStyle(AppColor.textMuted)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .appShadow(.searchFloating)
        .contentShape(Capsule())
        .onTapGesture { searchIsFocused = true }
        .padding(.horizontal, AppSpacing.regular)
        .padding(.top, AppSpacing.regular)
        .padding(.bottom, AppSpacing.xxSmall)
    }

    private var categoryTabs: some View {
        AppFilterTabs(
            selection: Binding(
                get: { viewModel.selectedCategory },
                set: {
                    viewModel.selectCategory($0)
                    session.emitFeedback(.selection)
                }
            ),
            tabs: [.init(value: nil, label: "recipeLibrary.category.all", icon: .categoryAll, count: viewModel.totalRecipeCount)]
                + viewModel.categories.map {
                    AppFilterTab(
                        value: Optional($0),
                        label: LocalizedStringKey(RecipeCategory.label($0)),
                        icon: categoryIcon($0),
                        count: viewModel.categoryCounts[$0, default: 0]
                    )
                },
            style: .iconUnderline,
            showsIcons: true,
            showsCounts: false,
            horizontalContentInset: AppSpacing.large,
            minimumIconTabHeight: AppLibraryControls.touchMinimumHeight
        )
        .contentMargins(.bottom, 0, for: .scrollContent)
        .padding(.bottom, AppSpacing.xSmall)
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
            .padding(.horizontal, AppSpacing.large)
            .padding(.top, AppSpacing.medium)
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

    private func categoryIcon(_ category: String) -> AppIcon {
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
                AppStateView(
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
            AppStateView(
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
        AppStateView(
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
        LazyVStack(spacing: AppSpacing.large) {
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
                .appStagger(id: recipe.id, order: index)
                .transition(
                    recipe.id == landingRecipeID && !reduceMotion && !generation.activeTasks.isEmpty
                        ? .move(edge: .top).combined(with: .opacity)
                        : recipe.id == landingRecipeID ? .opacity : .identity
                )
            }
        }
        .padding(.horizontal, AppSpacing.large)
        .padding(.top, AppSpacing.medium)
        .padding(.bottom, AppSpacing.screen)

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
            width: max(0, width - AppSpacing.large * 2),
            viewportHeight: viewportHeight,
            usesSingleColumn: dynamicTypeSize.isAccessibilitySize,
            onOpenRecipe: onOpenRecipe
        )
        .padding(.horizontal, AppSpacing.large)
        .padding(.bottom, AppSpacing.screen)
        // 搜索入口的导航动效不应动画化卡片增删或布局尺寸。
        .transaction { $0.animation = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-library-masonry")
    }

    private var loadingContent: some View {
        LazyVStack(spacing: AppSpacing.large) {
            ForEach(0..<3, id: \.self) { _ in
                AppImageLoadingSkeleton()
                    .frame(height: 140)
            }
        }
        .padding(.horizontal, AppSpacing.large)
        .padding(.bottom, AppSpacing.screen)
        .redacted(reason: .placeholder)
        .accessibilityLabel("common.loading")
        .accessibilityIdentifier("recipe-library-loading")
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
