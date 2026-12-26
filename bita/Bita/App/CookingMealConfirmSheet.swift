/**
 * [INPUT]: 依赖灶单菜品快照、选菜控件和设计系统。
 * [OUTPUT]: 提供重复食记的菜品选择和确认抽屉。
 * [POS]: 根视图发现已记录菜品时调用，返回本次选中的菜品。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct CookingMealDuplicates: Identifiable {
    let id = UUID()
    let all: [CookingList.DishSnapshot]
    let unrecordedIDs: Set<UUID>

    var hasUnrecorded: Bool { !unrecordedIDs.isEmpty }
}

struct CookingMealConfirmSheet: View {
    let state: CookingMealDuplicates
    let onConfirm: ([CookingList.DishSnapshot]) -> Void

    @State private var selectedIDs: Set<UUID>

    init(state: CookingMealDuplicates, onConfirm: @escaping ([CookingList.DishSnapshot]) -> Void) {
        self.state = state
        self.onConfirm = onConfirm
        let initial = state.hasUnrecorded ? state.unrecordedIDs : Set(state.all.map(\.sourceRecipeID))
        _selectedIDs = State(initialValue: initial)
    }

    private var selectedDishes: [CookingList.DishSnapshot] {
        state.all.filter { selectedIDs.contains($0.sourceRecipeID) }
    }

    private var primaryTitle: LocalizedStringKey {
        selectedDishes.isEmpty
            ? "cookingList.mealConfirm.emptyAction"
            : "cookingList.mealConfirm.action \(selectedDishes.count)"
    }

    var body: some View {
        AppConfirmSheet(
            title: "cookingList.mealConfirm.title",
            message: state.hasUnrecorded ? "cookingList.mealConfirm.partialMessage" : "cookingList.mealConfirm.allMessage",
            icon: .nutritionAnalysis,
            primaryTitle: primaryTitle,
            primaryEnabled: !selectedDishes.isEmpty,
            primaryAction: { onConfirm(selectedDishes) }
        ) {
            AppSurface(role: .raised) {
                VStack(spacing: 0) {
                    ForEach(Array(state.all.enumerated()), id: \.element.sourceRecipeID) { index, dish in
                        dishRow(dish)
                        if index < state.all.count - 1 {
                            Rectangle()
                                .fill(AppColor.borderSubtle)
                                .frame(height: AppBorder.hairline)
                                .padding(.leading, AppSpacing.xxLarge + AppSpacing.regular + AppSpacing.regular)
                        }
                    }
                }
            }
        }
    }

    private func dishRow(_ dish: CookingList.DishSnapshot) -> some View {
        let isSelected = selectedIDs.contains(dish.sourceRecipeID)
        let isRecordedToday = !state.unrecordedIDs.contains(dish.sourceRecipeID)
        return Button {
            if isSelected {
                selectedIDs.remove(dish.sourceRecipeID)
            } else {
                selectedIDs.insert(dish.sourceRecipeID)
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: AppSpacing.regular) {
                RecipeArtworkView(
                    recipeID: dish.sourceRecipeID,
                    variant: .thumbnail,
                    imagePath: dish.imagePath
                )
                .frame(width: AppSpacing.xxLarge, height: AppSpacing.xxLarge)

                VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                    Text(dish.name)
                        .appTypography(.bodyEmphasized)
                        .foregroundStyle(AppColor.textPrimary)
                        .lineLimit(1)

                    if isRecordedToday {
                        Text("cookingList.mealConfirm.recordedBadge")
                            .appTypography(.metadata)
                            .foregroundStyle(AppColor.textMuted)
                            .padding(.horizontal, AppSpacing.xSmall)
                            .padding(.vertical, 2)
                            .background(AppColor.surfaceSubtle, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ZStack {
                    Circle()
                        .fill(isSelected ? AppColor.brandPrimary : Color.clear)
                        .frame(width: 24, height: 24)
                        .overlay {
                            Circle().stroke(
                                isSelected ? AppColor.brandPrimary : AppColor.borderSubtle,
                                lineWidth: isSelected ? 0 : AppBorder.standard
                            )
                        }
                    if isSelected {
                        AppIconView(
                            icon: .check,
                            size: 14,
                            isDecorative: true,
                            tint: AppColor.textInverse
                        )
                    }
                }
            }
            .padding(.horizontal, AppSpacing.regular)
            .padding(.vertical, AppSpacing.small)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
