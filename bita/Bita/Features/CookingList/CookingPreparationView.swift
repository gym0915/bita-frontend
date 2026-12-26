/**
 * [INPUT]: 依赖 SwiftUI、CookingListViewModel、CookingCountdownStore 与 CookingDishSectionViews。
 * [OUTPUT]: 提供 CookingPreparationView（灶单准备页签）。
 * [POS]: Features/CookingList 的备菜视图，按菜品渲染准备步骤、去重器具与倒计时锚点。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct CookingPreparationView: View {
    @Bindable var viewModel: CookingListViewModel
    let countdownStore: CookingCountdownStore
    var onOpenCooking: (() -> Void)? = nil

    var body: some View {
        LazyVStack(alignment: .leading, spacing: QiShiSpacing.small) {
            let dishes = viewModel.cookingList.dishes
            ForEach(Array(dishes.enumerated()), id: \.element.id) { dishIndex, dish in
                VStack(spacing: 0) {
                    CookingDishGroupView(
                        dish: dish,
                        index: dishIndex,
                        hidesContentGuide: true,
                        durationMinutes: dish.preparationMinutes,
                        durationIdentifier: "cooking-preparation-duration-\(dishIndex)",
                        isSourceMissing: viewModel.missingSourceRecipeIDs.contains(dish.sourceRecipeID)
                    ) {
                        VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                            if dish.preparation.isEmpty {
                                VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
                                    Text("cookingList.preparation.empty")
                                        .qiShiTypography(.body)
                                        .foregroundStyle(QiShiColor.textSecondary)
                                    if let onOpenCooking {
                                        Button(action: onOpenCooking) {
                                            HStack(spacing: QiShiSpacing.xxSmall) {
                                                Text("cookingList.preparation.emptyAction")
                                                Image(systemName: "chevron.right")
                                                    .font(QiShiTypography.symbolFont(11, weight: .semibold))
                                                    .accessibilityHidden(true)
                                            }
                                            .qiShiTypography(.caption)
                                            .fontWeight(.medium)
                                            .foregroundStyle(QiShiColor.brandPrimary)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityIdentifier("cooking-preparation-empty-action")
                                    }
                                }
                            }

                            ForEach(Array(dish.preparation.enumerated()), id: \.element.id) { taskIndex, item in
                                let currentUtensils = dish.utensils(forStep: item.step)
                                let previousUtensils = taskIndex > 0 ? dish.utensils(forStep: dish.preparation[taskIndex - 1].step) : []
                                let visibleUtensils = currentUtensils == previousUtensils ? [] : currentUtensils

                                VStack(alignment: .leading, spacing: QiShiSpacing.medium) {
                                    HStack(alignment: .top, spacing: QiShiSpacing.small) {
                                        CookingStepNumberBadge(number: taskIndex + 1)
                                        CookingStepDetailView(
                                            title: item.step,
                                            details: item.details,
                                            usages: dish.ingredientUsages(forStep: item.step),
                                            utensils: visibleUtensils,
                                            timers: item.timers,
                                            tips: item.tips,
                                            highlights: item.highlights,
                                            timerKey: "\(dish.id)-\(item.id)",
                                            destination: .init(dishID: dish.id, stepID: item.id, phase: .preparation),
                                            countdownStore: countdownStore
                                        )
                                        .accessibilityElement(children: .contain)
                                        .accessibilityIdentifier("cooking-preparation-\(dishIndex)-\(taskIndex)")
                                    }

                                    if taskIndex < dish.preparation.count - 1 {
                                        CookingStepSeparator()
                                    }
                                }
                                .id("timer-step-\(dish.id)-\(item.id)")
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
}
