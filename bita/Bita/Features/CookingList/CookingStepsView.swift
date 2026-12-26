/**
 * [INPUT]: 依赖 SwiftUI、AppSession、CookingListViewModel、CookingCountdownStore 与 CookingDishSectionViews。
 * [OUTPUT]: 提供 CookingStepsView（灶单制作页签）。
 * [POS]: Features/CookingList 的烹饪制作视图，按菜品渲染排序步骤、菜品移除与倒计时锚点。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct CookingStepsView: View {
    @Bindable var viewModel: CookingListViewModel
    let countdownStore: CookingCountdownStore

    @Environment(AppSession.self) private var session

    var body: some View {
        LazyVStack(alignment: .leading, spacing: QiShiSpacing.small) {
            let dishes = viewModel.cookingList.dishes
            ForEach(Array(dishes.enumerated()), id: \.element.id) { dishIndex, dish in
                VStack(spacing: 0) {
                    CookingDishGroupView(
                        dish: dish,
                        index: dishIndex,
                        hidesContentGuide: true,
                        durationMinutes: dish.cookingMinutes,
                        durationIdentifier: "cooking-steps-duration-\(dishIndex)",
                        isSourceMissing: viewModel.missingSourceRecipeIDs.contains(dish.sourceRecipeID),
                        onRemove: { removeDish(dish) }
                    ) {
                        if dish.orderedCookingSteps.isEmpty {
                            Text("cookingList.cooking.empty")
                                .qiShiTypography(.body)
                                .foregroundStyle(QiShiColor.textSecondary)
                        } else {
                            let steps = dish.orderedCookingSteps
                            VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                                ForEach(Array(steps.enumerated()), id: \.element.id) { stepIndex, step in
                                    let currentUtensils = dish.utensils(forStep: step.step)
                                    let previousUtensils = stepIndex > 0 ? dish.utensils(forStep: steps[stepIndex - 1].step) : []
                                    let visibleUtensils = currentUtensils == previousUtensils ? [] : currentUtensils

                                    VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                                        cookingRow(step, dish: dish, index: dishIndex, stepIndex: stepIndex, utensils: visibleUtensils)
                                        if stepIndex < steps.count - 1 {
                                            CookingStepSeparator()
                                        }
                                    }
                                    .id("timer-step-\(dish.id)-\(step.id)")
                                }
                            }
                        }
                    }

                    if dishIndex < dishes.count - 1 {
                        CookingDishSeparator()
                    }
                }
            }
        }
    }

    private func cookingRow(
        _ step: Recipe.CookingStep,
        dish: CookingList.DishSnapshot,
        index: Int,
        stepIndex: Int,
        utensils: [String]
    ) -> some View {
        HStack(alignment: .top, spacing: QiShiSpacing.small) {
            CookingStepNumberBadge(number: step.order)
            CookingStepDetailView(
                title: step.step,
                details: step.details,
                usages: dish.ingredientUsages(forStep: step.step),
                utensils: utensils,
                timers: step.timers,
                tips: step.tips,
                highlights: step.highlights,
                timerKey: "\(dish.id)-\(step.id)",
                destination: .init(dishID: dish.id, stepID: step.id, phase: .cooking),
                countdownStore: countdownStore
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cooking-step-\(index)-\(stepIndex)")
        }
        .accessibilityElement(children: .contain)
    }

    private func removeDish(_ dish: CookingList.DishSnapshot) {
        let result = viewModel.removeDish(id: dish.id)
        if result == .changed {
            Task { await countdownStore.cancelAlarms(forDishID: dish.id) }
            session.emitFeedback(.success)
        } else if result == .failed {
            session.emitFeedback(.warning)
        }
    }
}
