/**
 * [INPUT]: 依赖根视图传入的导航状态、功能模型和刷新回调。
 * [OUTPUT]: 提供食谱库、灶单和食记的首页内容。
 * [POS]: 将同步日期索引、刷新、回填、洞洞墙位置更新和可见图片下载回调传给功能页。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct AppSectionView: View {
    @Environment(AppSession.self) private var session
    let section: AppSection
    let chromeState: RootChromeState
    @Binding var calendarSelection: Date
    let router: AppRouter
    let recipeLibrary: RecipeLibraryViewModel
    let cookingList: CookingListViewModel
    let cookingCountdownStore: CookingCountdownStore
    let timerNavigationRequest: CookingCountdownStore.NavigationRequest?
    let onTimerNavigationRequestHandled: (UUID) -> Void
    let recipeGeneration: RecipeGenerationCoordinator
    let mealArchive: MealArchiveViewModel
    let mealLanding: PhotoLanding?
    let mealLandingNamespace: Namespace.ID?
    let isMealCapturePresented: Bool
    let syncMealDates: Set<String>
    let isRestoringMeals: Bool
    let isBootstrapping: Bool
    let hasMoreRecipes: Bool
    let onRefresh: () async -> Void
    let onLoadMoreRecipes: () async -> Void
    let onLoadRecipeDisplay: (UUID, Bool) async -> Void
    let onDisplayLoadFailure: () -> Void
    let onLoadMoreMeals: (UUID?) -> Void
    let onEditFailedRecipe: (FailedRecipeGenerationItem) -> Void

    var body: some View {
        Group {
            if section == .home {
                RecipeLibraryView(
                    viewModel: recipeLibrary,
                    isSectionActive: router.selectedSection == .home && router.path(for: .home).isEmpty,
                    isLibraryTabSelected: router.selectedSection == .home,
                    generation: recipeGeneration,
                    headerCollapseDistance: chromeState.collapseDistanceBinding(for: .home),
                    onPinnedTabTopChange: { top in
                        if router.selectedSection == .home { chromeState.setPinnedTop(top, for: .home) }
                    },
                    onBottomNavigationVisibilityChange: { visible in
                        if router.selectedSection == .home { chromeState.setBottomNavigationVisible(visible) }
                    },
                    onRemoveCookingDish: { id in
                        Task { await cookingCountdownStore.cancelAlarms(forDishID: id) }
                    },
                    onEditFailedRecipe: onEditFailedRecipe,
                    onRefresh: onRefresh,
                    onLoadDisplay: onLoadRecipeDisplay,
                    onDisplayLoadFailure: onDisplayLoadFailure,
                    onLoadMore: onLoadMoreRecipes,
                    hasMoreRecipes: hasMoreRecipes,
                    isBootstrapping: isBootstrapping,
                    onAddRecipe: {
                        router.presentedSheet = .recipeEntry
                    }
                ) { id in
                    router.navigate(to: .detail(id: id), in: .home)
                } onSearchButtonVisibilityChanged: { _ in }
                .toolbar(.hidden, for: .navigationBar)
                .transition(.identity)
            } else if section == .cookingList {
                CookingListView(
                    viewModel: cookingList,
                    headerCollapseDistance: chromeState.collapseDistanceBinding(for: .cookingList),
                    countdownStore: cookingCountdownStore,
                    navigationRequest: timerNavigationRequest,
                    onNavigationRequestHandled: onTimerNavigationRequestHandled,
                    onPinnedTabTopChange: { top in
                        if router.selectedSection == .cookingList { chromeState.setPinnedTop(top, for: .cookingList) }
                    },
                    onBottomNavigationVisibilityChange: { visible in
                        if router.selectedSection == .cookingList { chromeState.setBottomNavigationVisible(visible) }
                    },
                    onNutritionActionVisibilityChange: { visible in
                        if router.selectedSection == .cookingList {
                            chromeState.setCookingListNutritionActionVisible(visible)
                        }
                    },
                    hasRecipes: recipeLibrary.phase == .idle
                        ? cookingList.hasAvailableRecipes
                        : recipeLibrary.totalRecipeCount > 0,
                    onBrowseRecipes: {
                        router.selectedSection = .home
                    },
                    onAddRecipe: {
                        router.presentedSheet = .recipeEntry
                    },
                    readingSize: chromeState.readingSize
                )
                .transition(.identity)
            } else if section == .calendar {
                MealArchiveCanvas(selection: $calendarSelection,
                                  headerCollapseDistance: chromeState.collapseDistanceBinding(for: .calendar),
                                  onPinnedCalendarTopChange: { top in
                                      if router.selectedSection == .calendar { chromeState.setPinnedTop(top, for: .calendar) }
                                  },
                                  photos: mealArchive.photos, recordedDates: mealArchive.recordedDates,
                                  syncMealDates: syncMealDates,
                                  isRestoringDate: isRestoringMeals,
                                  hasLoadError: mealArchive.hasLoadError,
                                  landing: mealLanding, landingNamespace: mealLandingNamespace,
                                  isCapturePresented: isMealCapturePresented, analyses: mealArchive.analyses,
                                  isLoading: mealArchive.isLoading,
                                  showsEmptyLoading: mealArchive.showsLoadingIndicator,
                                  dailyBalance: mealArchive.dailyBalance,
                                  onLoadWeeklyBalance: { mealArchive.weeklyBalance(containing: calendarSelection) },
                                  onBottomNavigationVisibilityChange: { visible in
                                      if router.selectedSection == .calendar { chromeState.setBottomNavigationVisible(visible) }
                                  },
                                  onRefresh: onRefresh,
                                  onCaptureMeal: {
                                      router.presentContextualAction()
                                  },
                                  onLoadMore: onLoadMoreMeals,
                                  onSelect: { id in
                                      mealArchive.logPreparationAndCooking(for: id)
                                      router.navigate(to: .mealDetail(id: id), in: .calendar)
                                  },
                                  onDelete: { id in
                                      try mealArchive.deleteAnalysis(id)
                                      session.emitFeedback(.success)
                                  },
                                  onRetry: { id in
                                      Task { await mealArchive.retryAnalysis(id: id) }
                                  },
                                  onUpdateWallPlacement: { id, placement in
                                      mealArchive.updateWallPlacement(placement, for: id)
                                  })
                    .toolbar(.hidden, for: .navigationBar)
                    .transition(.identity)
            } else {
                PlaceholderContent(
                    icon: section.icon,
                    title: LocalizedStringKey(section.titleKey),
                    message: LocalizedStringKey("section." + section.rawValue + ".message")
                )
            }
        }
        .background {
            if section == .calendar {
                QiShiPaperTextureBackground()
            } else if section != .cookingList {
                QiShiColor.surfaceCanvas
                    .ignoresSafeArea()
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("section-" + section.rawValue)
    }

    private var navigationTitle: LocalizedStringKey {
        if section == .cookingList || section == .calendar { return "" }
        guard section == .home else { return LocalizedStringKey(section.titleKey) }
        return ""
    }
}
