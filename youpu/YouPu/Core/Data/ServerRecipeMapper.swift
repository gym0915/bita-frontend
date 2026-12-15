/**
 * [INPUT]: 依赖服务端食谱、共用摆盘映射和本地食谱仓库。
 * [OUTPUT]: 提供食谱正文、媒体角色与摆盘状态的双向映射。
 * [POS]: 原图模式仅绑定 original。主体与盘图按展示形态选择资产。推送确认保留本机路径。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

struct RecipeSyncSnapshot: Codable, Equatable, Sendable {
    var content: RecipeDraft
    var plateSeedID: UUID?
    var images: [MealSyncImageBinding] = []
    var plating: MealSyncPlating? = nil
    var pendingStickerBounds: MealSyncRect? = nil
}

enum ServerRecipeMapper {
    enum MappingError: Error { case unsupportedVersion, missingRecipe }

    static func recipe(from record: BackendRecipeRecord, plateSeedID: UUID) throws -> Recipe {
        guard record.schemaVersion == "v1" else { throw MappingError.unsupportedVersion }
        var recipe = try Recipe(confirmedDraft: record.content, id: record.id, timestamp: record.createdAt)
        recipe.serverRevision = record.revision
        recipe.updatedAt = record.updatedAt
        recipe.plateSeedID = record.plateSeedId ?? plateSeedID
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
                existing.plateSeedID = existing.plateSeedID ?? mapped.plateSeedID
                existing.serverRevision = existing.serverRevision ?? record.revision
                try repository.save(existing)
            }
            return existing
        }
        try repository.save(mapped)
        return mapped
    }

    static func snapshot(from record: SyncServerRecipeRecord) throws -> RecipeSyncSnapshot {
        guard record.deletedAt == nil, let content = record.data else { throw MappingError.missingRecipe }
        return RecipeSyncSnapshot(content: try content.validated(forSync: true), plateSeedID: record.plateSeedId,
            images: record.images.map(\.binding), plating: record.plating,
            pendingStickerBounds: record.pendingStickerBounds)
    }

    static func recipe(
        entityId: UUID, from record: SyncServerRecipeRecord, existing: Recipe?,
        pathsByRole: [MediaPurpose: String] = [:]
    ) throws -> Recipe {
        let snapshot = try snapshot(from: record)
        var recipe = try map(snapshot, entityId: entityId, revision: record.revision,
                             updatedAt: record.updatedAt, existing: existing)
        recipe.syncedImages = record.images
        for image in record.images {
            guard let role = MediaPurpose(rawValue: image.role), let path = pathsByRole[role] else { continue }
            setImagePath(path, for: role, in: &recipe)
        }
        return recipe
    }

    static func applyAcknowledgedSnapshot(
        _ snapshot: RecipeSyncSnapshot, revision: Int, to existing: Recipe
    ) throws -> Recipe {
        // 推送确认只包含版本。下一次拉取补齐服务端时间和资产元数据。
        var recipe = try map(snapshot, entityId: existing.id, revision: revision,
                             updatedAt: existing.updatedAt, existing: existing)
        recipe.syncedImages = existing.syncedImages.filter { snapshot.images.contains($0.binding) }
        for (role, path) in imagePaths(existing) {
            setImagePath(path, for: role, in: &recipe)
        }
        return recipe
    }

    static func imagePaths(_ recipe: Recipe) -> [MediaPurpose: String] {
        var paths: [MediaPurpose: String] = [:]
        paths[.display] = recipe.imagePath
        paths[.original] = recipe.originalImagePath
        paths[.crop] = recipe.croppedImagePath
        paths[foregroundRole(in: recipe)] = recipe.foregroundImagePath
        paths[.visionSticker] = recipe.visionStickerImagePath
        paths[.edible] = recipe.foodImagePath
        return paths
    }

    static func displaySource(for recipe: Recipe) -> MediaPurpose? {
        let available = Set(imagePaths(recipe).keys).union(recipe.syncedImages.compactMap { MediaPurpose(rawValue: $0.role) })
        return MediaPurpose.displaySource(isPlated: recipe.vesselID != nil,
            prefersOriginal: recipe.originalImagePath != nil && recipe.imagePath == recipe.originalImagePath,
            available: available)
    }

    static func syncImagePaths(_ recipe: Recipe) -> [MediaPurpose: String] {
        imagePaths(recipe).filter { $0.key == displaySource(for: recipe) }
    }

    static func setImagePath(_ path: String?, for role: MediaPurpose, in recipe: inout Recipe) {
        switch role {
        case .display: recipe.imagePath = path
        case .original:
            recipe.originalImagePath = path
            if !recipe.syncedImages.contains(where: { $0.role == "display" || $0.role == "edible" }) {
                recipe.imagePath = recipe.imagePath ?? path
            }
        case .crop: recipe.croppedImagePath = path
        case .foreground, .platingForeground:
            if role == foregroundRole(in: recipe) { recipe.foregroundImagePath = path }
        case .visionSticker: recipe.visionStickerImagePath = path
        case .edible: recipe.foodImagePath = path
        }
    }

    private static func foregroundRole(in recipe: Recipe) -> MediaPurpose {
        if recipe.foregroundRole == .platingForeground { return .platingForeground }
        if recipe.foregroundRole == .foreground { return .foreground }
        let roles = recipe.syncedImages.map(\.role)
        return roles.contains(MediaPurpose.platingForeground.rawValue) && !roles.contains(MediaPurpose.foreground.rawValue)
            ? .platingForeground : .foreground
    }

    private static func map(
        _ snapshot: RecipeSyncSnapshot, entityId: UUID, revision: Int, updatedAt: Date, existing: Recipe?
    ) throws -> Recipe {
        let draft = try snapshot.content.validated(forSync: true)
        var recipe = try Recipe(confirmedDraft: draft, id: entityId, timestamp: existing?.createdAt ?? updatedAt)
        recipe.updatedAt = updatedAt
        recipe.serverRevision = revision
        recipe.plateSeedID = snapshot.plateSeedID
        recipe.vesselID = snapshot.plating?.vesselId.map(PlatingStateMapper.vesselID)
        recipe.foregroundRole = snapshot.plating?.foregroundRole.flatMap(MediaPurpose.init(rawValue:))
        recipe.platePlacement = snapshot.plating?.placement
        recipe.platingDisabled = snapshot.plating?.disabled ?? false
        recipe.platableAnalysis = snapshot.plating?.recognition.map(PlatingStateMapper.recipeAnalysis)
        recipe.pendingStickerBounds = snapshot.pendingStickerBounds.map(PlatingStateMapper.bounds)
        if let existing, let previous = try? toSnapshot(existing).content {
            if draft.ingredients == previous.ingredients { recipe.ingredients = existing.ingredients }
            if draft.equipment == previous.equipment { recipe.equipment = existing.equipment }
            if draft.tools == previous.tools { recipe.tools = existing.tools }
            if draft.preparation == previous.preparation { recipe.preparation = existing.preparation }
            if draft.steps == previous.steps { recipe.steps = existing.steps }
        }
        return recipe
    }

    static func toSnapshot(_ recipe: Recipe, images: [MealSyncImageBinding]? = nil) throws -> RecipeSyncSnapshot {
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
        let source = displaySource(for: recipe)
        let recognition = source == .original ? nil : recipe.platableAnalysis.map(PlatingStateMapper.recognition)
        let candidates = images ?? recipe.syncedImages.map(\.binding)
        let foreground = source != .edible && source != .original && recipe.foregroundRole != nil && recognition?.isPlatable != false
            ? candidates.first { $0.role == foregroundRole(in: recipe).rawValue } : nil
        let bindings = candidates.filter { $0.role == source?.rawValue || $0 == foreground }
        let hasPlating = source != .original && (recipe.vesselID != nil || recipe.platePlacement != nil
            || recognition != nil || recipe.platingDisabled)
        let plating = hasPlating ? PlatingStateMapper.state(disabled: recipe.platingDisabled,
            vesselID: recipe.vesselID, placement: recipe.platePlacement,
            foreground: foreground, recognition: recognition) : nil
        return .init(content: try draft.validated(forSync: true), plateSeedID: recipe.plateSeedID,
            images: bindings, plating: plating,
            pendingStickerBounds: recipe.pendingStickerBounds.map(PlatingStateMapper.bounds))
    }
}
