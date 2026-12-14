/**
 * [INPUT]: 依赖食记快照、图片角色与食谱冻结输入契约。
 * [OUTPUT]: 转换图片角色和食谱冻结输入。
 * [POS]: 连接食记本地角色与同步角色，导出分析任务的食谱输入。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import Foundation

enum ServerMealMapper {
    static func serverRole(_ role: String) -> String {
        role == "platingForeground" ? "plating_foreground" : role
    }

    static func localRole(_ role: String) -> String {
        role == "plating_foreground" ? "platingForeground" : role
    }

    static func initialInput(_ snapshot: MealSnapshot) throws -> MealInitialInputDTO {
        guard snapshot.source == .recipe else { throw CocoaError(.coderInvalidValue) }
        let ingredients = snapshot.ingredients.map { ingredient in
            MealInitialInputDTO.Ingredient(id: ingredient.id.uuidString.lowercased(), name: ingredient.name,
                category: ingredient.category, isEstimated: ingredient.isEstimated,
                amounts: ingredient.amounts.map { amount in
                    .init(id: amount.id?.uuidString.lowercased(), value: amount.value, unit: amount.unit,
                          modifier: amount.modifier, sourceStepCode: amount.sourceStepCode,
                          sourceAnchor: amount.sourceAnchor, stepID: amount.stepID?.uuidString.lowercased())
                })
        }
        let steps = snapshot.steps.map { step in
            MealInitialInputDTO.Step(id: step.id.uuidString.lowercased(), phase: step.phase,
                sortOrder: step.sortOrder, sourceStepCode: step.sourceStepCode, details: step.details)
        }
        return MealInitialInputDTO(foods: [.init(name: snapshot.name, category: snapshot.category,
            cookingMethods: snapshot.cookingMethods, ingredients: ingredients, steps: steps)])
    }
}
