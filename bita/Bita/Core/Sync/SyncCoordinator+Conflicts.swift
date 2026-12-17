/**
 * [INPUT]: 依赖待推变更、冲突响应、合并块与媒体绑定。
 * [OUTPUT]: 以服务端版本重排冲突变更，或应用服务端墓碑。
 * [POS]: 同步协调器处理推送结果时调用。媒体就绪由同步桥保证。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

extension SyncCoordinator {
    func resolveMealConflict(_ mutation: PendingSyncMutation, record: SyncServerMealRecord) throws {
        guard let mealStore else { throw BackendAPIError.invalidResponse }
        if record.deletedAt != nil {
            try applyConflictTombstone(.init(entityId: mutation.entityId, mealRecord: record))
            return
        }
        var retry = conflictRetry(mutation, revision: record.revision)
        var blocks: [String] = []
        if mutation.operation == .upsert {
            guard let local = mutation.mealPayload, let server = record.data else {
                throw BackendAPIError.invalidResponse
            }
            let merged = SyncMergeBlocks.mergeMeal(base: mutation.baseMealSnapshot, local: local, server: server)
            let images = try (mutation.mealImages ?? []) + mealStore.syncedMealImageMetadata(for: mutation.entityId)
            let data = try merged.serverData(localImages: images, server: server)
            retry.mealPayload = merged.payload
            retry.mealImages = data.images
            retry.baseMealSnapshot = MealMergeSnapshot(server)
            blocks = merged.localConflictBlocks
            if queue.last(where: { $0.entityKey == mutation.entityKey })?.id == mutation.id {
                try mealStore.applyMergedMeal(entityId: mutation.entityId, revision: record.revision, data: data)
                onMealConflictResolved?(mutation.entityId)
                mealLibraryDidChange()
            }
        }
        try persistConflictRetry(retry, blocks: blocks)
    }

    func resolveRecipeConflict(_ mutation: PendingSyncMutation, record: SyncServerRecipeRecord) throws {
        if record.deletedAt != nil {
            try applyConflictTombstone(.init(entityType: .recipe, entityId: mutation.entityId, record: record))
            return
        }
        var retry = conflictRetry(mutation, revision: record.revision)
        var blocks: [String] = []
        if mutation.operation == .upsert {
            guard let local = mutation.latestSnapshot else { throw BackendAPIError.invalidResponse }
            let server = try ServerRecipeMapper.snapshot(from: record)
            let merged = SyncMergeBlocks.mergeRecipe(base: mutation.baseSnapshot,
                baseMedia: mutation.baseMediaPlating, local: local, server: server, entityId: mutation.entityId)
            retry.latestSnapshot = merged.snapshot
            retry.baseSnapshot = server
            retry.baseMediaPlating = RecipeMediaPlatingBlock(server)
            blocks = merged.localConflictBlocks
            if merged.usesServerMedia,
               queue.last(where: { $0.entityKey == mutation.entityKey })?.id == mutation.id,
               let existing = try repository.recipe(id: mutation.entityId) {
                let media = SyncServerRecipeRecord(revision: existing.serverRevision ?? record.revision,
                    syncSeq: record.syncSeq, updatedAt: existing.updatedAt, deletedAt: nil,
                    plateSeedId: merged.snapshot.plateSeedID, data: local.content, images: record.images,
                    plating: record.plating, pendingStickerBounds: record.pendingStickerBounds)
                try applySyncedRecipe(id: mutation.entityId, record: media, existing: existing)
            }
        }
        try persistConflictRetry(retry, blocks: blocks)
    }

    private func conflictRetry(_ mutation: PendingSyncMutation, revision: Int) -> PendingSyncMutation {
        var retry = mutation
        retry.baseRevision = revision
        retry.clientMutationId = UUID()
        retry.conflictRetryCount += 1
        retry.awaitingAcknowledgment = false
        return retry
    }

    private func persistConflictRetry(_ retry: PendingSyncMutation, blocks: [String]) throws {
        let exceeded = retry.conflictRetryCount > 3
#if DEBUG
        let outcome: String
        if exceeded { outcome = "retryLimit" }
        else if retry.operation == .delete { outcome = "deleteRetry" }
        else { outcome = blocks.isEmpty ? "merged" : "local" }
        conflictLog.record(entityType: retry.entityType, entityId: retry.entityId, blocks: blocks, outcome: outcome)
#endif
        if exceeded, stateStore == nil {
            try markFailed(retry, code: "CONFLICT_RETRY_LIMIT")
            return
        }
        try replace(retry)
        if exceeded { throw PushError.conflictRetryLimit }
    }

    private func applyConflictTombstone(_ change: SyncPullChange) throws {
#if DEBUG
        conflictLog.record(entityType: change.entityType, entityId: change.entityId, outcome: "deleted")
#endif
        var state = syncState
        try applyPage([change], updating: &state)
        try commitState(state)
    }
    func restageRejectedMedia(_ mutation: PendingSyncMutation) throws -> Bool {
        if mutation.entityType == .meal {
            guard queue.last(where: { $0.entityKey == mutation.entityKey })?.id == mutation.id else { return false }
            return try restageRejectedMealMedia?(mutation) == true
        }
        return try restageRejectedRecipe(mutation)
    }

    private func restageRejectedRecipe(_ mutation: PendingSyncMutation) throws -> Bool {
        guard mutation.entityType == .recipe, mutation.operation == .upsert,
              mutation.didResetRejectedRecipeMedia != true, let recipeBridge,
              let recipe = try repository.recipe(id: mutation.entityId),
              let snapshot = mutation.latestSnapshot,
              queue.last(where: { $0.entityType == .recipe && $0.entityId == mutation.entityId })?.id == mutation.id
        else { return false }
        let paths = ServerRecipeMapper.syncImagePaths(recipe)
        guard !snapshot.images.isEmpty,
              snapshot.images.allSatisfy({ image in
                  MediaPurpose(rawValue: image.role).flatMap { paths[$0] } != nil
              }) else { return false }
        try recipeBridge.resetRejectedUploads(for: mutation.entityId, assets: snapshot.images)
        var retry = mutation
        retry.clientMutationId = UUID()
        retry.awaitingAcknowledgment = false
        retry.didResetRejectedRecipeMedia = true
        retry.latestSnapshot?.images = []
        retry.recipeMediaPaths = paths
        try replace(retry)
        return true
    }

}
