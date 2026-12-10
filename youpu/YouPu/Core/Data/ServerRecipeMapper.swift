/**
 * [INPUT]: 依赖服务端食谱、同步记录和本地食谱仓库。
 * [OUTPUT]: 提供双向食谱内容映射和 AI 入谱落库。
 * [POS]: 同步拉取保留本机照片、摆盘和缺省盘面。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct RecipeSyncSnapshot: Codable, Equatable, Sendable {
    var content: RecipeDraft
    var plateSeedID: UUID?
}

enum ServerRecipeMapper {
    enum MappingError: Error { case unsupportedVersion, missingRecipe }

    static func recipe(from record: BackendRecipeRecord, plateSeedID: UUID) throws -> Recipe {
        guard record.schemaVersion == "v1" else { throw MappingError.unsupportedVersion }
        var recipe = try Recipe(confirmedDraft: record.content, id: record.id, timestamp: record.createdAt)
        recipe.serverRevision = record.revision
        recipe.updatedAt = record.updatedAt
        recipe.plateSeedID = plateSeedID
        return recipe
    }

    @MainActor
    static func save(
        _ record: BackendRecipeRecord, plateSeedID: UUID, in repository: any RecipeRepository
    ) throws -> Recipe {
        let mapped = try recipe(from: record, plateSeedID: plateSeedID)
        // 已入库的服务端 ID 表示结果已应用，保留用户此后做的本地编辑。
        if var existing = try repository.recipe(id: mapped.id) {
            if existing.plateSeedID == nil || existing.serverRevision == nil {
                existing.plateSeedID = existing.plateSeedID ?? plateSeedID
                existing.serverRevision = existing.serverRevision ?? record.revision
                try repository.save(existing)
            }
            return existing
        }
        try repository.save(mapped)
        return mapped
    }

    static func recipe(entityId: UUID, from record: SyncServerRecipeRecord, existing: Recipe?) throws -> Recipe {
        guard record.deletedAt == nil, let content = record.data else { throw MappingError.missingRecipe }
        let snapshot = RecipeSyncSnapshot(content: content, plateSeedID: record.plateSeedId)
        return try map(snapshot, entityId: entityId, revision: record.revision,
                       updatedAt: record.updatedAt, existing: existing)
    }

    static func applyAcknowledgedSnapshot(
        _ snapshot: RecipeSyncSnapshot, revision: Int, to existing: Recipe
    ) throws -> Recipe {
        if (try? toSnapshot(existing)) == snapshot {
            var recipe = existing
            recipe.serverRevision = revision
            return recipe
        }
        // 推送确认只包含版本。下一次拉取补齐服务端时间。
        return try map(snapshot, entityId: existing.id, revision: revision,
                       updatedAt: existing.updatedAt, existing: existing)
    }

    private static func map(
        _ snapshot: RecipeSyncSnapshot, entityId: UUID, revision: Int, updatedAt: Date, existing: Recipe?
    ) throws -> Recipe {
        let draft = try snapshot.content.validated(forSync: true)
        var recipe = try Recipe(confirmedDraft: draft, id: entityId, timestamp: existing?.createdAt ?? updatedAt)
        recipe.updatedAt = updatedAt
        recipe.serverRevision = revision
        recipe.plateSeedID = snapshot.plateSeedID ?? existing?.plateSeedID
        if let existing {
            recipe.vesselID = existing.vesselID
            recipe.imagePath = existing.imagePath
            recipe.originalImagePath = existing.originalImagePath
            recipe.croppedImagePath = existing.croppedImagePath
            recipe.foregroundImagePath = existing.foregroundImagePath
            recipe.visionStickerImagePath = existing.visionStickerImagePath
            recipe.pendingStickerBounds = existing.pendingStickerBounds
            recipe.foodImagePath = existing.foodImagePath
            recipe.platePlacement = existing.platePlacement
            recipe.platableAnalysis = existing.platableAnalysis
            if let previous = try? toSnapshot(existing).content {
                if draft.ingredients == previous.ingredients { recipe.ingredients = existing.ingredients }
                if draft.equipment == previous.equipment { recipe.equipment = existing.equipment }
                if draft.tools == previous.tools { recipe.tools = existing.tools }
                if draft.preparation == previous.preparation { recipe.preparation = existing.preparation }
                if draft.steps == previous.steps { recipe.steps = existing.steps }
            }
        }
        return recipe
    }

    static func toSnapshot(_ recipe: Recipe) throws -> RecipeSyncSnapshot {
        func timer(_ timer: Recipe.Timer) -> RecipeDraft.Timer {
            .init(label: timer.label, seconds: timer.seconds, text: timer.text)
        }

        func utensilUse(_ use: Recipe.UtensilUse) -> RecipeDraft.UtensilUse {
            .init(at: use.at, anchor: use.anchor)
        }

        let draft = RecipeDraft(
            id: recipe.sourceContentID ?? "",
            name: recipe.name,
            cuisineTags: recipe.cuisineTags,
            category: recipe.category,
            season: recipe.season,
            cookingMethods: recipe.cookingMethods,
            difficulty: recipe.difficulty,
            time: .init(stated: recipe.time.stated.map { .init(minutes: $0.minutes, text: $0.text) },
                        prepActiveMinutes: recipe.time.prepActiveMinutes, prepWaitMinutes: recipe.time.prepWaitMinutes,
                        stepsActiveMinutes: recipe.time.stepsActiveMinutes, stepsWaitMinutes: recipe.time.stepsWaitMinutes,
                        basis: recipe.time.basis),
            servings: .init(stated: recipe.servings.stated, estimatedPeople: recipe.servings.estimatedPeople),
            equipment: recipe.equipment.map {
                .init(name: $0.name, required: $0.required, substitute: $0.substitute, uses: $0.uses.map(utensilUse))
            },
            ingredients: recipe.ingredients.map { item in
                .init(name: item.name, category: item.category, emoji: item.emoji, isEstimated: item.isEstimated,
                      substitutes: item.substitutes, uses: item.uses.map {
                          .init(at: $0.at, quantityValue: $0.quantityValue, unit: $0.unit,
                                anchor: $0.anchor, quantityModifier: $0.quantityModifier)
                      }, role: item.role)
            },
            flavor: .init(taste: recipe.flavor.taste, mouthfeel: recipe.flavor.mouthfeel),
            emoji: recipe.emoji,
            tools: recipe.tools.map { .init(name: $0.name, uses: $0.uses.map(utensilUse)) },
            preparation: recipe.preparation.map {
                .init(step: $0.step, details: $0.details, timers: $0.timers.map(timer),
                      highlights: $0.highlights, tips: $0.tips)
            },
            steps: recipe.steps.map {
                .init(order: $0.order, step: $0.step, details: $0.details, timers: $0.timers.map(timer),
                      highlights: $0.highlights, tips: $0.tips)
            },
            tips: recipe.tips,
            review: recipe.review
        )
        return .init(content: try draft.validated(forSync: true), plateSeedID: recipe.plateSeedID)
    }
}
