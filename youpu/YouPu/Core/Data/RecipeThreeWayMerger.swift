/**
 * [INPUT]: 依赖基准、本机和服务端食谱快照。
 * [OUTPUT]: 合并食谱正文与盘面种子，并传递本机媒体组。
 * [POS]: 同步协调器在版本冲突和后续排队项衔接时调用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum RecipeThreeWayMerger {
    static func merge(
        base: RecipeSyncSnapshot?, local: RecipeSyncSnapshot, server: RecipeSyncSnapshot,
        entityId: UUID? = nil
    ) -> RecipeSyncSnapshot {
        let tag = entityId?.uuidString.lowercased() ?? "unknown"
        guard let base else {
            QiShiLogger.info(.recipeSync, "merge.fallback entityId=\(tag) reason=missing_base_snapshot winner=local")
            return local
        }

        func field<T: Equatable>(_ key: KeyPath<RecipeDraft, T>) -> T {
            resolve(base: base.content[keyPath: key], local: local.content[keyPath: key], server: server.content[keyPath: key])
        }

        var ingredientDecisions: [String] = []
        let mergedIngredients = mergeList(
            base: base.content.ingredients,
            local: local.content.ingredients,
            server: server.content.ingredients,
            mergeElement: { b, l, s in
                mergeIngredient(base: b, local: l, server: s, decisions: &ingredientDecisions)
            },
            onItemResolved: { b, l, s, chosen, source in
                if source != "unchanged" {
                    ingredientDecisions.append("\(chosen.name):\(source)")
                }
            }
        )

        let merged = RecipeDraft(
            id: field(\.id),
            name: field(\.name),
            cuisineTags: field(\.cuisineTags),
            category: field(\.category),
            season: field(\.season),
            cookingMethods: field(\.cookingMethods),
            difficulty: field(\.difficulty),
            time: field(\.time),
            servings: field(\.servings),
            equipment: mergeList(base: base.content.equipment, local: local.content.equipment, server: server.content.equipment),
            ingredients: mergedIngredients,
            flavor: field(\.flavor),
            emoji: field(\.emoji),
            tools: mergeList(base: base.content.tools, local: local.content.tools, server: server.content.tools),
            preparation: mergeList(base: base.content.preparation, local: local.content.preparation, server: server.content.preparation),
            steps: mergeList(base: base.content.steps, local: local.content.steps, server: server.content.steps),
            tips: mergeList(base: base.content.tips, local: local.content.tips, server: server.content.tips),
            review: field(\.review)
        )

        guard let validated = try? merged.validated(forSync: true) else {
            QiShiLogger.warning(.recipeSync, "merge.fallback entityId=\(tag) reason=validation_failed winner=local")
            return local
        }

        let plateSeedID = resolve(base: base.plateSeedID, local: local.plateSeedID, server: server.plateSeedID)
        let summary = ingredientDecisions.isEmpty ? "no_ingredient_diff" : ingredientDecisions.joined(separator: ",")
        QiShiLogger.info(
            .recipeSync,
            "merge.done entityId=\(tag) nameChanged=\(merged.name != base.content.name) ingredients=[\(summary)]"
        )
        return .init(content: validated, plateSeedID: plateSeedID, images: local.images,
                     plating: local.plating, pendingStickerBounds: local.pendingStickerBounds)
    }

    private static func resolve<T: Equatable>(base: T, local: T, server: T) -> T {
        if local == base { return server }
        if server == base { return local }
        return local
    }

    private static func mergeList<T: Equatable>(
        base: [T], local: [T], server: [T],
        mergeElement: (T, T, T) -> T = { _, local, _ in local },
        onItemResolved: (T, T, T, T, String) -> Void = { _, _, _, _, _ in }
    ) -> [T] {
        if local == base { return server }
        if server == base { return local }
        guard base.count == local.count, base.count == server.count else { return local }
        return zip(base, zip(local, server)).map { b, pair in
            let (l, s) = pair
            if l == b && s == b {
                onItemResolved(b, l, s, b, "unchanged")
                return b
            }
            if l == b {
                onItemResolved(b, l, s, s, "server")
                return s
            }
            if s == b {
                onItemResolved(b, l, s, l, "local")
                return l
            }
            if l == s {
                onItemResolved(b, l, s, l, "both_equal")
                return l
            }
            let merged = mergeElement(b, l, s)
            onItemResolved(b, l, s, merged, "merged_element")
            return merged
        }
    }

    private static func mergeIngredient(
        base: RecipeDraft.Ingredient,
        local: RecipeDraft.Ingredient,
        server: RecipeDraft.Ingredient,
        decisions: inout [String]
    ) -> RecipeDraft.Ingredient {
        let mergedUses = mergeList(
            base: base.uses, local: local.uses, server: server.uses,
            mergeElement: mergeUse,
            onItemResolved: { _, l, s, chosen, source in
                if source != "unchanged" {
                    let detail = source == "merged_element"
                        ? "conflict_local(\(l.quantityValue) vs server \(s.quantityValue))"
                        : "\(source)(\(chosen.quantityValue))"
                    decisions.append("\(local.name)@\(chosen.at):\(detail)")
                }
            }
        )
        return RecipeDraft.Ingredient(
            name: resolve(base: base.name, local: local.name, server: server.name),
            category: resolve(base: base.category, local: local.category, server: server.category),
            emoji: resolve(base: base.emoji, local: local.emoji, server: server.emoji),
            isEstimated: resolve(base: base.isEstimated, local: local.isEstimated, server: server.isEstimated),
            substitutes: resolve(base: base.substitutes, local: local.substitutes, server: server.substitutes),
            uses: mergedUses,
            role: resolve(base: base.role, local: local.role, server: server.role)
        )
    }

    private static func mergeUse(
        base: RecipeDraft.Use,
        local: RecipeDraft.Use,
        server: RecipeDraft.Use
    ) -> RecipeDraft.Use {
        RecipeDraft.Use(
            at: resolve(base: base.at, local: local.at, server: server.at),
            quantityValue: resolve(base: base.quantityValue, local: local.quantityValue, server: server.quantityValue),
            unit: resolve(base: base.unit, local: local.unit, server: server.unit),
            anchor: resolve(base: base.anchor, local: local.anchor, server: server.anchor),
            quantityModifier: resolve(base: base.quantityModifier, local: local.quantityModifier, server: server.quantityModifier)
        )
    }
}
