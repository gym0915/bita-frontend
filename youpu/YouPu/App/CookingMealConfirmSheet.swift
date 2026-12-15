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
        QiShiConfirmSheet(
            title: "cookingList.mealConfirm.title",
            message: state.hasUnrecorded ? "cookingList.mealConfirm.partialMessage" : "cookingList.mealConfirm.allMessage",
            icon: .nutritionAnalysis,
            primaryTitle: primaryTitle,
            primaryEnabled: !selectedDishes.isEmpty,
            primaryAction: { onConfirm(selectedDishes) }
        ) {
            QiShiSurface(role: .raised) {
                VStack(spacing: 0) {
                    ForEach(Array(state.all.enumerated()), id: \.element.sourceRecipeID) { index, dish in
                        dishRow(dish)
                        if index < state.all.count - 1 {
                            Rectangle()
                                .fill(QiShiColor.borderSubtle)
                                .frame(height: QiShiBorder.hairline)
                                .padding(.leading, QiShiSpacing.xxLarge + QiShiSpacing.regular + QiShiSpacing.regular)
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
            HStack(spacing: QiShiSpacing.regular) {
                RecipeArtworkView(
                    recipeID: dish.sourceRecipeID,
                    variant: .thumbnail,
                    imagePath: dish.imagePath
                )
                .frame(width: QiShiSpacing.xxLarge, height: QiShiSpacing.xxLarge)

                VStack(alignment: .leading, spacing: QiShiSpacing.xxSmall) {
                    Text(dish.name)
                        .qiShiTypography(.bodyEmphasized)
                        .foregroundStyle(QiShiColor.textPrimary)
                        .lineLimit(1)

                    if isRecordedToday {
                        Text("cookingList.mealConfirm.recordedBadge")
                            .qiShiTypography(.metadata)
                            .foregroundStyle(QiShiColor.textMuted)
                            .padding(.horizontal, QiShiSpacing.xSmall)
                            .padding(.vertical, 2)
                            .background(QiShiColor.surfaceSubtle, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ZStack {
                    Circle()
                        .fill(isSelected ? QiShiColor.brandPrimary : Color.clear)
                        .frame(width: 24, height: 24)
                        .overlay {
                            Circle().stroke(
                                isSelected ? QiShiColor.brandPrimary : QiShiColor.borderSubtle,
                                lineWidth: isSelected ? 0 : QiShiBorder.standard
                            )
                        }
                    if isSelected {
                        QiShiIconView(
                            icon: .check,
                            size: 14,
                            isDecorative: true,
                            tint: QiShiColor.textInverse
                        )
                    }
                }
            }
            .padding(.horizontal, QiShiSpacing.regular)
            .padding(.vertical, QiShiSpacing.small)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
