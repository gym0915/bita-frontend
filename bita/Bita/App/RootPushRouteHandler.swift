/**
 * [INPUT]: 依赖 AppDependencies、AppRouter、SyncCoordinator、RecipeLibraryViewModel 与 MealArchiveViewModel。
 * [OUTPUT]: 提供远程推送深链跳转与前台推送防抖刷新处理器 RootPushRouteHandler。
 * [POS]: 从 RootView 抽离推送跳转与目标校验编排逻辑，保持根视图专注容器装配。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

@MainActor
enum RootPushRouteHandler {
    /// 处理点击远程通知带来的待跳路由：先同步最新数据，再校验目标是否存在并落盘导航路径。
    static func handlePendingRoute(
        dependencies: AppDependencies,
        router: AppRouter,
        recipeSync: SyncCoordinator?,
        recipeLibrary: RecipeLibraryViewModel,
        mealArchive: MealArchiveViewModel,
        calendarTimezone: TimeZone,
        currentCalendarDate: Date,
        updateCalendarDate: (Date) -> Void,
        onMissingContent: () -> Void
    ) async {
        guard let route = dependencies.pushNotifications.consumePendingRoute() else { return }
        router.presentedSheet = nil
        try? await recipeSync?.syncNow()

        switch route.entityType {
        case .recipe:
            recipeLibrary.load()
            router.selectedSection = .home
            let recipe = try? await dependencies.recipeRepository.recipeAsync(id: route.entityId)
            if recipe != nil {
                router.setPath([.detail(id: route.entityId)], for: .home)
            } else {
                router.setPath([], for: .home)
                onMissingContent()
            }
        case .meal:
            var calendar = Calendar.current
            calendar.timeZone = calendarTimezone
            let targetDate: Date
            if let localDate = route.mealLocalDate,
               let parsed = MealLocalDateFormatter.date(fromLocalDate: localDate, in: calendar) {
                targetDate = parsed
                updateCalendarDate(parsed)
            } else {
                targetDate = currentCalendarDate
            }
            router.selectedSection = .calendar
            await mealArchive.load(date: targetDate, calendar: calendar)
            let photos = (try? await dependencies.mealPhotoStore.photos(on: targetDate, calendar: calendar)) ?? []
            if mealArchive.photos.contains(where: { $0.id == route.entityId })
                || photos.contains(where: { $0.id == route.entityId }) {
                router.setPath([.mealDetail(id: route.entityId)], for: .calendar)
            } else {
                router.setPath([], for: .calendar)
                onMissingContent()
            }
        }
    }

    /// 前台收到远程推送时 400ms 防抖同步并刷新食谱库。
    static func makeForegroundRefreshTask(
        recipeSync: SyncCoordinator?,
        recipeLibrary: RecipeLibraryViewModel
    ) -> Task<Void, Never> {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            try? await recipeSync?.syncNow()
            recipeLibrary.load()
        }
    }
}
