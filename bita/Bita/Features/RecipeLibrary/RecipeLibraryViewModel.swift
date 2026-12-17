/**
 * [INPUT]: 依赖菜谱仓库、贴纸协调器和整理任务快照。
 * [OUTPUT]: 提供菜谱库查询结果、分类统计和落库收尾状态。
 * [POS]: 菜谱库与根底部浮层共用的状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation
import Observation

enum RecipeLibraryPhase: Equatable {
    case idle
    case loading
    case content
    case empty
    case failure
}

@MainActor
@Observable
final class RecipeLibraryViewModel {
    private let repository: any RecipeRepository
    let stickerCoordinator: RecipeStickerCoordinator

    private(set) var phase: RecipeLibraryPhase = .idle
    private(set) var recipes: [Recipe] = []
    var categories: [String] {
        RecipeCategory.options.filter { categoryCounts[$0, default: 0] > 0 }
    }
    private(set) var categoryCounts: [String: Int] = [:]
    private(set) var totalRecipeCount = 0
    var searchText = ""
    var visibleRecipes: [Recipe] { searchResults(matching: searchText) }

    var selectedCategory: String?
    var finishingGeneration: ActiveRecipeGenerationItem?

    private var loadTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0

    init(repository: any RecipeRepository, stickerCoordinator: RecipeStickerCoordinator? = nil) {
        self.repository = repository
        self.stickerCoordinator = stickerCoordinator ?? RecipeStickerCoordinator(repository: repository)
    }

    func load() {
        if repository.prefersAsyncQueries {
            loadTask?.cancel()
            loadGeneration &+= 1
            let generation = loadGeneration
            let category = selectedCategory
            if phase == .idle {
                phase = .loading
            }
            loadTask = Task { [weak self] in
                guard let self else { return }
                await self.performAsyncLoad(category: category, generation: generation)
            }
            return
        }

        phase = .loading
        do {
            // 单次读取完成全量统计与当前分类筛选，避免重复扫描数据库。
            let allRecipes = try repository.recipes(matching: RecipeQuery(category: nil, sort: .newestFirst))
            let counts = allRecipes.reduce(into: [String: Int]()) { partial, recipe in
                partial[recipe.category, default: 0] += 1
            }
            let filtered = selectedCategory.map { selected in allRecipes.filter { $0.category == selected } } ?? allRecipes
            let pending = allRecipes.filter { $0.pendingStickerBounds != nil }
            apply(snapshot: RecipeLibrarySnapshot(
                totalRecipeCount: allRecipes.count,
                categoryCounts: counts,
                recipes: filtered,
                pendingStickerRecipes: pending
            ))
        } catch {
            handleLoadFailure()
        }
    }

    /// 显式异步后台加载入口：通过 @ModelActor 在后台完成 SQLite 索引过滤、排序与解码。
    func loadAsync() async {
        loadTask?.cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        let category = selectedCategory
        if phase == .idle {
            phase = .loading
        }
        await performAsyncLoad(category: category, generation: generation)
    }

    private func performAsyncLoad(category: String?, generation: UInt64) async {
        do {
            let snapshot = try await repository.fetchLibrarySnapshotAsync(category: category, sort: .newestFirst)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            apply(snapshot: snapshot)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            await handleLoadFailureAsync()
        }
    }

    private func apply(snapshot: RecipeLibrarySnapshot) {
        for recipe in snapshot.pendingStickerRecipes {
            stickerCoordinator.start(recipe)
        }
        totalRecipeCount = snapshot.totalRecipeCount
        categoryCounts = snapshot.categoryCounts
        recipes = snapshot.recipes
        phase = recipes.isEmpty ? .empty : .content
    }

    private func handleLoadFailure() {
        recipes = []
        if totalRecipeCount == 0 || (try? repository.storageSummary().recipeCount) == 0 {
            totalRecipeCount = 0
            categoryCounts = [:]
            selectedCategory = nil
            phase = .empty
        } else {
            phase = .failure
        }
    }

    private func handleLoadFailureAsync() async {
        recipes = []
        let count = (try? await repository.storageSummaryAsync().recipeCount) ?? totalRecipeCount
        if totalRecipeCount == 0 || count == 0 {
            totalRecipeCount = 0
            categoryCounts = [:]
            selectedCategory = nil
            phase = .empty
        } else {
            phase = .failure
        }
    }

    func searchResults(matching text: String) -> [Recipe] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return recipes }
        return recipes.filter {
            $0.name.localizedStandardContains(query)
                || $0.searchTags.contains { $0.localizedStandardContains(query) }
        }
    }

    func selectCategory(_ category: String?) {
        guard selectedCategory != category else { return }
        selectedCategory = category
        load()
    }
}
