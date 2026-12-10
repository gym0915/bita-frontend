/**
 * [INPUT]: 依赖菜谱库模型、任务状态和设计系统。
 * [OUTPUT]: 提供菜谱库列表和瀑布流布局。
 * [POS]: 连接任务卡、墨晕收尾和正式卡。按截止时间刷新长耗时提示。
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
    let onOpenRecipe: (UUID) -> Void
    let onSearchButtonVisibilityChanged: (Bool) -> Void

    @Environment(AppSession.self) private var session
    @Environment(CookingListViewModel.self) private var cookingList
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var searchIsFocused: Bool
    @State private var entranceInterrupted = false
    @State private var entranceReplay = 0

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

    private var displayedRecipes: [Recipe] {
        viewModel.visibleRecipes.filter { $0.id != viewModel.finishingGeneration?.recipeID }
    }

    var body: some View {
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
                            generationCard
                            libraryContent(width: geometry.size.width, viewportHeight: geometry.size.height)
                        }
                        .frame(maxWidth: .infinity,
                               minHeight: showsLibraryControls ? max(0, geometry.size.height - headerInset) : 0,
                               alignment: .top)
                        .overlay(alignment: .top) {
                            Color.clear.frame(height: 1).id("recipe-library-content-top")
                        }
                        .padding(.top, headerInset)
                        .padding(.bottom, headerCollapseDistance)
                        .id("recipe-library-top")
                        .qiShiCollapsingScrollContent()
                    }
                    .qiShiStaggerContainer(active: isLibraryTabSelected, interrupted: entranceInterrupted, replay: entranceReplay)
                    .onScrollPhaseChange { _, phase in
                        if phase == .interacting { entranceInterrupted = true }
                    }
                    .scrollDisabled(!showsLibraryControls)
                    .qiShiCollapsingScroll(collapseDistance: $headerCollapseDistance,
                                         contentSelection: viewModel.selectedCategory.map { AnyHashable($0) })
                    .modifier(BottomNavigationScrollObserver(onChange: onBottomNavigationVisibilityChange))
                    .scrollIndicators(.hidden)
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
                        proxy.scrollTo("recipe-library-top", anchor: .top)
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
                                let anchor = UnitPoint(x: 0, y: min(1, (headerInset - collapseDistance) / max(1, geometry.size.height)))
                                proxy.scrollTo("recipe-library-content-top", anchor: anchor)
                            } else {
                                proxy.scrollTo("recipe-library-top", anchor: .top)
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
        .background(QiShiPaperTextureBackground())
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
        if let deadline = presentation.longProcessingDeadline {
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
            QiShiStateView(
                kind: .empty,
                illustration: .emptyRecipes,
                title: "recipeLibrary.empty.title",
                message: "recipeLibrary.empty.message"
            )
            .frame(minHeight: viewportHeight, alignment: .center)
            .accessibilityIdentifier("recipe-library-empty")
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

    private var singleColumnContent: some View {
        LazyVStack(spacing: QiShiSpacing.large) {
            ForEach(Array(displayedRecipes.enumerated()), id: \.element.id) { index, recipe in
                let isInCookingList = cookingList.cookingList.contains(recipeID: recipe.id)
                RecipeLibraryRowCard(recipe: recipe, index: index, isInCookingList: isInCookingList) {
                    onOpenRecipe(recipe.id)
                } onToggleCookingList: {
                    updateCookingList(for: recipe.id)
                }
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
                RoundedRectangle(cornerRadius: QiShiRadius.card)
                    .fill(QiShiColor.surfaceSubtle)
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

private struct RecipeLibraryRowCard: View {
    let recipe: Recipe
    let index: Int
    let isInCookingList: Bool
    let action: () -> Void
    let onToggleCookingList: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var metadataTags: [String] {
        [
            RecipeDisplayFormat.totalTime(recipe.time, locale: locale),
            recipe.difficulty
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: action) {
                HStack(alignment: .top, spacing: QiShiSpacing.small) {
                    RecipeArtworkView(recipe: recipe, variant: .card)
                        .frame(width: 136, height: 136)
                        .padding(.leading, -8)
                        .padding(.top, -44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                        Text(recipe.name)
                            .qiShiTypography(.recipeCardTitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .accessibilityIdentifier("home-recipe-title-\(index)")
                        if !metadataTags.isEmpty {
                            QiShiFlowLayout(spacing: QiShiSpacing.xxSmall + 2) {
                                ForEach(Array(metadataTags.enumerated()), id: \.offset) { _, value in
                                    Text(verbatim: value)
                                        .qiShiTypography(.caption, lineSpacing: 0)
                                        .foregroundStyle(QiShiColor.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.horizontal, QiShiSpacing.xSmall + 2)
                                        .padding(.vertical, QiShiSpacing.xxSmall)
                                        .background(QiShiColor.surfaceSubtle, in: Capsule())
                                }
                            }
                        }
                        Spacer(minLength: 36)
                    }
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(recipe.name)
            .accessibilityValue(Text(verbatim: metadataTags.joined(separator: ", ")))
            .accessibilityHint("recipeLibrary.card.hint")
            .accessibilityIdentifier("recipe-library-card-\(recipe.id.uuidString)")

            Button(action: onToggleCookingList) {
                HStack(spacing: QiShiSpacing.xxSmall) {
                    QiShiIconView(
                        icon: isInCookingList ? .minus : .plus,
                        size: 12,
                        isDecorative: true,
                        tint: isInCookingList ? QiShiColor.textInverse : QiShiColor.iconPrimary
                    )
                    Text(LocalizedStringKey(isInCookingList
                        ? "recipeLibrary.cookingList.added"
                        : "recipeLibrary.cookingList.add"))
                        .qiShiTypography(.caption, lineSpacing: 0)
                        .fontWeight(.medium)
                        .foregroundStyle(isInCookingList ? QiShiColor.textInverse : QiShiColor.textPrimary)
                }
                .padding(.horizontal, QiShiSpacing.small)
                .frame(height: 30)
                .background(
                    isInCookingList
                        ? QiShiColor.brandPrimary
                        : QiShiColor.surfaceSubtle.opacity(0.75),
                    in: Capsule()
                )
                .overlay {
                    if !isInCookingList {
                        Capsule().strokeBorder(
                            QiShiColor.borderSubtle,
                            lineWidth: QiShiBorder.hairline
                        )
                    }
                }
                .animation(QiShiMotion.feedback(reduceMotion: reduceMotion), value: isInCookingList)
                .frame(minHeight: 44, alignment: .bottom)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(LocalizedStringKey(isInCookingList
                ? "cookingList.remove"
                : "icon.addToCookingList.label")))
            .accessibilityIdentifier("recipe-library-cooking-list-\(recipe.id.uuidString)")
        }
        .padding(.horizontal, QiShiSpacing.medium)
        .padding(.top, QiShiSpacing.medium)
        .padding(.bottom, QiShiSpacing.small + 2)
        .background {
            let cardShape = RoundedRectangle(cornerRadius: QiShiRadius.card, style: .continuous)
            cardShape
                .fill(QiShiColor.surfaceRaised)
                .overlay {
                    cardShape.strokeBorder(QiShiColor.borderSubtle.opacity(0.55), lineWidth: QiShiBorder.hairline)
                }
                .qiShiShadow(.surfaceFloating)
        }
        .padding(.top, 24)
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
