/**
 * [INPUT]: 依赖同步页 API、账号业务仓库和恢复状态。
 * [OUTPUT]: 应用引导、增量、历史分页与日历直达结果。
 * [POS]: 串行同步循环完成整页写入后推进状态，再通知界面和清理图片。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

extension SyncCoordinator {
    func bootstrap() async throws {
        let calendar = Calendar.autoupdatingCurrent
        let now = Date()
        let localDate = MealLocalDateFormatter.localDateString(from: now, in: calendar)
        let firstDay = calendar.date(byAdding: .day, value: -6, to: now) ?? now
        let firstDate = MealLocalDateFormatter.localDateString(from: firstDay, in: calendar)
        try checkCanRequest()
        let response = try await api.bootstrap(localDate: localDate, deadline: .now + .seconds(20))
        try checkActive()
        guard response.snapshotSyncSeq >= 0,
              !response.mealsBackfill.hasMore || response.mealsBackfill.nextCursor != nil,
              !response.recipesBackfill.hasMore || response.recipesBackfill.nextCursor != nil else {
            throw BackendAPIError.invalidResponse
        }
        var state = SyncState(deltaCursor: response.snapshotSyncSeq, snapshotSyncSeq: response.snapshotSyncSeq,
            mealsBackfillCursor: response.mealsBackfill.nextCursor, mealsBackfillDone: !response.mealsBackfill.hasMore,
            recipesBackfillCursor: response.recipesBackfill.nextCursor, recipesBackfillDone: !response.recipesBackfill.hasMore,
            mealDates: Set(response.mealDates), hydratedDateRanges: [.init(fromDate: firstDate, toDate: localDate)])
        try applyPage(changes(meals: response.meals, recipes: response.recipes), updating: &state)
        try commitState(state)
    }

    func pullChanges() async throws {
        var hasMore: Bool
        repeat {
            try checkCanRequest()
            let page = try await api.pull(cursor: currentCursor, limit: stateStore == nil ? 100 : 200,
                                          deadline: .now + .seconds(20))
            try checkActive()
            guard page.nextCursor >= currentCursor, !page.hasMore || page.nextCursor > currentCursor else {
                throw BackendAPIError.invalidResponse
            }
            var state = syncState
            try applyPage(page.changes, updating: &state)
            state.deltaCursor = page.nextCursor
            try commitState(state)
            hasMore = page.hasMore
        } while hasMore
    }

    func mealRangeToHydrate(_ date: Date, calendar: Calendar) -> SyncDateRange? {
        let dateKey = MealLocalDateFormatter.localDateString(from: date, in: calendar)
        guard mealDates.contains(dateKey), syncState.snapshotSyncSeq != nil,
              !isMealDateHydrated(dateKey, state: syncState) else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        guard let month = gregorian.dateInterval(of: .month, for: date),
              let end = gregorian.date(byAdding: .day, value: -1, to: month.end) else { return nil }
        return .init(fromDate: MealLocalDateFormatter.localDateString(from: month.start, in: gregorian),
                     toDate: MealLocalDateFormatter.localDateString(from: end, in: gregorian))
    }

    func backfillDateRange(_ range: SyncDateRange) async throws {
        guard let snapshot = syncState.snapshotSyncSeq, !syncState.mealsBackfillDone,
              !syncState.hydratedDateRanges.contains(range) else { return }
        try checkCanRequest()
        let response = try await api.backfillMeals(snapshotSyncSeq: snapshot,
            query: .range(fromDate: range.fromDate, toDate: range.toDate), deadline: .now + .seconds(20))
        try checkActive()
        guard !response.hasMore, response.nextCursor == nil else { throw BackendAPIError.invalidResponse }
        var state = syncState
        state.hydratedDateRanges.append(range)
        try applyPage(changes(meals: response.meals), updating: &state)
        try reconcileMealDates(in: range, state: &state)
        try commitState(state)
    }

    func backfillMeals() async throws {
        guard let snapshot = syncState.snapshotSyncSeq, !syncState.mealsBackfillDone else { return }
        guard let cursor = syncState.mealsBackfillCursor else { throw BackendAPIError.invalidResponse }
        try checkCanRequest()
        let response = try await api.backfillMeals(snapshotSyncSeq: snapshot,
            query: .page(cursor: cursor, limit: 50), deadline: .now + .seconds(20))
        try checkActive()
        if response.hasMore {
            guard let next = response.nextCursor, next != cursor else { throw BackendAPIError.invalidResponse }
        }
        var state = syncState
        state.mealsBackfillCursor = response.nextCursor
        state.mealsBackfillDone = !response.hasMore
        try applyPage(changes(meals: response.meals), updating: &state)
        if state.mealsBackfillDone {
            state.mealTombstones.removeAll()
            try reconcileMealDates(in: nil, state: &state)
        }
        try commitState(state)
    }

    func backfillRecipes() async throws {
        guard let snapshot = syncState.snapshotSyncSeq, !syncState.recipesBackfillDone else { return }
        try checkCanRequest()
        let response = try await api.backfillRecipes(snapshotSyncSeq: snapshot,
            cursor: syncState.recipesBackfillCursor, limit: 50, deadline: .now + .seconds(20))
        try checkActive()
        if response.hasMore {
            guard let next = response.nextCursor, next != syncState.recipesBackfillCursor else {
                throw BackendAPIError.invalidResponse
            }
        }
        var state = syncState
        state.recipesBackfillCursor = response.nextCursor
        state.recipesBackfillDone = !response.hasMore
        try applyPage(changes(recipes: response.recipes), updating: &state)
        if state.recipesBackfillDone { state.recipeTombstones.removeAll() }
        try commitState(state)
    }

    private func changes(meals: [SyncMealEntry] = [], recipes: [SyncRecipeEntry] = []) -> [SyncPullChange] {
        meals.map { .init(entityId: $0.entityId, mealRecord: $0.record) }
        + recipes.map { .init(entityType: .recipe, entityId: $0.entityId, record: $0.record) }
    }

    func applyPage(_ changes: [SyncPullChange], updating state: inout SyncState) throws {
        guard !changes.isEmpty else { return }
        pageQueue = queue
        pageEffects = []
        defer { pageQueue = nil; pageEffects = nil }

        let protected = Set(queue.map(\.entityKey)).union(
            mealStagingIDs.union(mealUpload?.items.filter { $0.ownerEntityType == .meal }.map(\.ownerEntityId) ?? [])
                .map { SyncEntityKey(entityType: .meal, entityId: $0) })
        var changedDates: Set<String> = []
        try repository.withSyncPage {
            @MainActor func write() throws {
                for change in changes {
                    let key = SyncEntityKey(entityType: change.entityType, entityId: change.entityId)
                    let deleted = change.entityType == .meal
                        ? change.mealRecord?.deletedAt != nil : change.record.deletedAt != nil
                    if !deleted && protected.contains(key) { continue }
                    if change.entityType == .meal {
                        try self.applySyncedMeal(change, state: &state, changedDates: &changedDates)
                    } else {
                        try self.applyRecipeChange(change, state: &state)
                    }
                }
            }
            try cookingList.withSyncPage {
                if let mealStore { try mealStore.withSyncPage(write, afterCommit: afterPage) }
                else { try write() }
            }
        }
        let containsMealDeletion = changes.contains { $0.mealRecord?.deletedAt != nil }
        if (!changedDates.isEmpty || containsMealDeletion), let mealStore {
            let localDates = try mealStore.syncMealDates()
            let candidates = containsMealDeletion ? state.mealDates : changedDates
            for date in candidates where !localDates.contains(date) {
                if isMealDateHydrated(date, state: state) {
                    state.mealDates.remove(date)
                }
            }
        }
        try stateQueueFlush()
        pageEffects?.forEach { $0() }
    }

    private func stateQueueFlush() throws {
        guard let next = pageQueue else { return }
        pageQueue = nil
        try saveQueue(next)
    }

    private func applySyncedMeal(_ change: SyncPullChange, state: inout SyncState,
                                 changedDates: inout Set<String>) throws {
        guard let mealStore, let record = change.mealRecord else { throw BackendAPIError.invalidResponse }
        let id = change.entityId
        let current = try mealStore.syncMealRevision(for: id)
        if let current, current > record.revision { return }
        let oldDate = try mealStore.syncMealDate(for: id)
        if record.deletedAt != nil {
            if state.snapshotSyncSeq != nil && !state.mealsBackfillDone { state.mealTombstones[id] = record.revision }
            try mealStore.applySyncedMealDeletion(entityId: id)
            try removePending(change)
            afterPage { self.mealUpload?.cancelAndPurge(for: id, ownerEntityType: .meal) }
        } else {
            guard let data = record.data else { throw BackendAPIError.invalidResponse }
            guard record.revision > (state.mealTombstones[id] ?? -1) else { return }
            state.mealDates.insert(data.mealLocalDate)
            if let current, current == record.revision { return }
            try mealStore.applySyncedMeal(entityId: id, revision: record.revision, data: data)
        }
        if let oldDate, oldDate != record.data?.mealLocalDate { changedDates.insert(oldDate) }
        afterPage {
            self.onMealConflictResolved?(id)
            self.mealLibraryDidChange()
        }
    }

    private func applyRecipeChange(_ change: SyncPullChange, state: inout SyncState) throws {
        let id = change.entityId
        let record = change.record
        let existing = try repository.recipe(id: id)
        let revision = existing?.serverRevision ?? -1
        guard record.revision >= revision else { return }
        if record.deletedAt != nil {
            if state.snapshotSyncSeq != nil && !state.recipesBackfillDone { state.recipeTombstones[id] = record.revision }
            if let existing { try repository.delete(id: id); afterPage { self.cleanupRecipeImages(existing.imagePaths) } }
            if try cookingList.load().contains(recipeID: id) {
                // 灶单投影与食谱位于同一账号库，应用删除时一并更新。
                _ = try cookingList.removeRecipe(id: id)
            }
            try removePending(change)
            afterPage {
                self.onRemoteRecipeChange?(id, nil)
                self.recipeBridge?.discardUploads(for: id)
                self.recipeImagesDidChange()
            }
            return
        }
        guard record.revision > (state.recipeTombstones[id] ?? -1) else { return }
        if record.revision == revision {
            guard let existing, try ServerRecipeMapper.toSnapshot(existing).content == record.data else { return }
            // 推送响应只有版本号。相同版本只补服务端时间与缺少的资产元数据。
            var acknowledged = existing
            acknowledged.updatedAt = record.updatedAt
            for image in record.images where !acknowledged.syncedImages.contains(where: { $0.role == image.role }) {
                if let path = recipeBridge?.uploadedDisplayPath(for: existing, assetId: image.assetId),
                   image.role == MediaPurpose.display.rawValue { acknowledged.imagePath = path }
                acknowledged.syncedImages.append(image)
            }
            if acknowledged.updatedAt != existing.updatedAt || acknowledged.syncedImages != existing.syncedImages {
                try repository.save(acknowledged)
                afterPage { self.recipeImagesDidChange() }
            }
            return
        }
        try applySyncedRecipe(id: id, record: record, existing: existing)
    }

    func applySyncedRecipe(id: UUID, record: SyncServerRecipeRecord, existing: Recipe?) throws {
        var paths: [MediaPurpose: String] = [:]
        if let existing {
            let existingPaths = ServerRecipeMapper.imagePaths(existing)
            for image in record.images where existing.syncedImages.contains(where: { $0.binding == image.binding }) {
                guard let role = MediaPurpose(rawValue: image.role) else { continue }
                paths[role] = existingPaths[role]
            }
        }
        let recipe = try ServerRecipeMapper.recipe(entityId: id, from: record, existing: existing, pathsByRole: paths)
        if let recipeMedia { try recipeMedia.save(recipe, replacing: existing, cleanup: afterPage) }
        else { try repository.save(recipe) }
        afterPage {
            self.onRemoteRecipeChange?(id, try? self.repository.recipe(id: id))
            self.recipeBridge?.discardUploads(for: id)
            self.recipeImagesDidChange()
        }
    }

    private func removePending(_ change: SyncPullChange) throws {
        let key = SyncEntityKey(entityType: change.entityType, entityId: change.entityId)
        try saveQueue((pageQueue ?? queue).filter { $0.entityKey != key })
    }

    private func afterPage(_ effect: @escaping () -> Void) {
        if pageEffects != nil { pageEffects?.append(effect) }
        else { effect() }
    }

    private func isMealDateHydrated(_ date: String, state: SyncState) -> Bool {
        if state.mealsBackfillDone || state.hydratedDateRanges.contains(where: { $0.contains(date) }) { return true }
        if let cursor = state.mealsBackfillCursor { return date > cursor.beforeLocalDate }
        return false
    }

    private func reconcileMealDates(in range: SyncDateRange?, state: inout SyncState) throws {
        guard let mealStore else { return }
        let dates = try mealStore.syncMealDates()
        if let range {
            state.mealDates = state.mealDates.filter { !range.contains($0) || dates.contains($0) }
        } else {
            state.mealDates.formIntersection(dates)
        }
    }
}
