/**
 * [INPUT]: 依赖 SwiftUI、AppSession、CookingListViewModel、RecipeDisplayFormat 与设计系统 Token。
 * [OUTPUT]: 提供 CookingShoppingView（灶单采购页签）。
 * [POS]: Features/CookingList 的采购清单视图，封装分类分组、勾选重排动画、可替代食材与来源展开状态。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

private struct CookingShoppingGroup: Identifiable {
    let category: String
    let items: [CookingList.ShoppingItem]

    var id: String { category }

    var title: LocalizedStringKey {
        let key: String
        switch category {
        case "肉类": key = "cookingList.shoppingCategory.meat"
        case "水产类": key = "cookingList.shoppingCategory.seafood"
        case "蔬菜": key = "cookingList.shoppingCategory.vegetables"
        case "谷薯类": key = "cookingList.shoppingCategory.grainsPotatoes"
        case "豆类": key = "cookingList.shoppingCategory.beans"
        case "菌菇藻类": key = "cookingList.shoppingCategory.mushroomsSeaweed"
        case "蛋类": key = "cookingList.shoppingCategory.eggs"
        case "乳制品": key = "cookingList.shoppingCategory.dairy"
        case "油脂类": key = "cookingList.shoppingCategory.oils"
        case "调味品": key = "cookingList.shoppingCategory.seasonings"
        case "坚果类": key = "cookingList.shoppingCategory.nuts"
        case "水果": key = "cookingList.shoppingCategory.fruit"
        case "饮品类": key = "cookingList.shoppingCategory.beverages"
        default: key = "cookingList.shoppingCategory.other"
        }
        return LocalizedStringKey(key)
    }
}

private struct ShoppingCheckmark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.width * 0.25, y: rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.width * 0.43, y: rect.height * 0.70))
        path.addLine(to: CGPoint(x: rect.width * 0.76, y: rect.height * 0.32))
        return path
    }
}

struct CookingShoppingView: View {
    @Bindable var viewModel: CookingListViewModel
    var onOpenPreparation: (() -> Void)? = nil

    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var expandedSourceItems: Set<CookingList.ShoppingItemID> = []
    @State private var shoppingSortOverrides: [CookingList.ShoppingItemID: Bool] = [:]
    @State private var shoppingSortTasks: [CookingList.ShoppingItemID: Task<Void, Never>] = [:]

    private static let leadingColumnWidth = AppTouchTarget.minimum
    private static let trailingControlWidth = AppLibraryControls.touchMinimumHeight
    private static let rowColumnSpacing = AppSpacing.xSmall

    var body: some View {
        LazyVStack(alignment: .leading, spacing: AppSpacing.small) {
            let groups = shoppingGroups
            if groups.isEmpty {
                VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                    Text("cookingList.ingredients.empty")
                        .appTypography(.body)
                        .foregroundStyle(AppColor.textSecondary)
                    if let onOpenPreparation {
                        Button(action: onOpenPreparation) {
                            HStack(spacing: AppSpacing.xxSmall) {
                                Text("cookingList.ingredients.emptyAction")
                                Image(systemName: "chevron.right")
                                    .font(AppTypography.symbolFont(11, weight: .semibold))
                                    .accessibilityHidden(true)
                            }
                            .appTypography(.caption)
                            .fontWeight(.medium)
                            .foregroundStyle(AppColor.brandPrimary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("cooking-shopping-empty-action")
                    }
                }
            } else {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                        Text(group.title)
                            .appTypography(.sectionLabel)
                            .foregroundStyle(AppColor.textMuted)
                            .padding(.bottom, AppSpacing.xxSmall)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("cooking-shopping-category-" + group.category)

                        ForEach(group.items) { item in
                            shoppingRow(item)
                        }
                    }
                    .padding(.top, group.id == groups.first?.id ? 0 : AppSpacing.regular)
                }
            }
        }
        .onDisappear {
            shoppingSortTasks.values.forEach { $0.cancel() }
            shoppingSortTasks.removeAll()
            shoppingSortOverrides.removeAll()
        }
    }

    // =========================================================================
    // 分组排序
    // =========================================================================

    private var shoppingGroups: [CookingShoppingGroup] {
        let items = viewModel.cookingList.shoppingItems
        return Recipe.Ingredient.categoryOrder.compactMap { category in
            let categoryItems = items.enumerated()
                .filter { $0.element.category == category }
                .sorted { lhs, rhs in
                    let lhsChecked = shoppingSortOverrides[lhs.element.id] ?? viewModel.cookingList.isShoppingItemCompleted(lhs.element)
                    let rhsChecked = shoppingSortOverrides[rhs.element.id] ?? viewModel.cookingList.isShoppingItemCompleted(rhs.element)
                    return lhsChecked == rhsChecked ? lhs.offset < rhs.offset : !lhsChecked
                }
                .map(\.element)
            return categoryItems.isEmpty ? nil : CookingShoppingGroup(category: category, items: categoryItems)
        }
    }

    // =========================================================================
    // 采购行与来源明细
    // =========================================================================

    private func shoppingRow(_ item: CookingList.ShoppingItem) -> some View {
        let isChecked = viewModel.cookingList.isShoppingItemCompleted(item)
        let isExpanded = expandedSourceItems.contains(item.id)
        let amount = shoppingAmount(item.sources)
        let substitutesText = RecipeDisplayFormat.ingredientSubstitutes(item.substitutes, locale: locale)
        let checkboxVerticalInset = (AppTouchTarget.minimum - AppIconSize.medium) / 2

        return VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            HStack(alignment: .top, spacing: Self.rowColumnSpacing) {
                Button {
                    toggleShoppingItem(item, isChecked: isChecked)
                } label: {
                    HStack(alignment: .top, spacing: Self.rowColumnSpacing) {
                        shoppingCheckbox(isChecked)
                            .frame(width: Self.leadingColumnWidth, height: AppIconSize.medium)

                        VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: AppSpacing.small) {
                                    shoppingItemNameText(item.name, isChecked: isChecked)
                                        .fixedSize()
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if let amount {
                                        Text(amount)
                                            .monospacedDigit()
                                            .appTypography(.callout)
                                            .foregroundStyle(AppColor.textSecondary)
                                            .fixedSize()
                                    }
                                }

                                VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                                    shoppingItemNameText(item.name, isChecked: isChecked)
                                    if let amount {
                                        Text(amount)
                                            .monospacedDigit()
                                            .appTypography(.caption)
                                            .foregroundStyle(AppColor.textSecondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(minHeight: AppIconSize.medium, alignment: .leading)

                            if let substitutesText {
                                Text(substitutesText)
                                    .appTypography(.caption, lineSpacing: 0)
                                    .foregroundStyle(AppColor.textMuted)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, checkboxVerticalInset)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text([item.name, amount, substitutesText].compactMap { $0 }.joined(separator: " ")))
                .accessibilityValue(Text(isChecked ? "cookingList.item.checked" : "cookingList.item.unchecked"))
                .accessibilityAddTraits(isChecked ? .isSelected : [])
                .accessibilityIdentifier(shoppingItemIdentifier(item))

                sourceDisclosure(item, isExpanded: isExpanded)
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
                    ForEach(item.sourceRecipeIDs, id: \.self) { recipeID in
                        let recipeSources = item.sources.filter { $0.recipeID == recipeID }
                        if let source = recipeSources.first {
                            sourceLine(
                                recipeName: source.recipeName,
                                amount: shoppingAmount(recipeSources)
                            )
                        }
                    }
                }
                .padding(.leading, Self.leadingColumnWidth + Self.rowColumnSpacing)
                .padding(.trailing, Self.trailingControlWidth + Self.rowColumnSpacing)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(AppColor.borderSubtle)
                        .frame(width: AppBorder.hairline)
                        .frame(width: Self.leadingColumnWidth, alignment: .center)
                        .accessibilityHidden(true)
                }
                .accessibilityIdentifier("cooking-shopping-source-list-" + shoppingItemSuffix(item))
            }
        }
        .padding(.vertical, AppSpacing.xxSmall)
        .accessibilityElement(children: .contain)
    }

    private func shoppingItemNameText(_ name: String, isChecked: Bool) -> some View {
        Text(name)
            .appTypography(.body)
            .foregroundStyle(isChecked ? AppColor.textSecondary : AppColor.textPrimary)
            .overlay {
                Rectangle()
                    .fill(AppColor.textSecondary)
                    .frame(height: 1)
                    .scaleEffect(x: isChecked ? 1 : 0, y: 1, anchor: .leading)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.28).delay(isChecked ? 0.12 : 0), value: isChecked)
            }
    }

    private func shoppingCheckbox(_ isChecked: Bool) -> some View {
        RoundedRectangle(cornerRadius: AppRadius.controlSmall)
            .fill(AppColor.brandPrimary)
            .scaleEffect(isChecked ? 1 : 0.01)
            .frame(width: AppIconSize.medium, height: AppIconSize.medium)
            .overlay {
                RoundedRectangle(cornerRadius: AppRadius.controlSmall)
                    .strokeBorder(
                        isChecked ? AppColor.brandPrimary : AppColor.textMuted.opacity(0.45),
                        lineWidth: 1.5
                    )
            }
            .overlay {
                ShoppingCheckmark()
                    .trim(from: 0, to: isChecked ? 1 : 0)
                    .stroke(AppColor.textInverse, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.2), value: isChecked)
            .accessibilityHidden(true)
    }

    private func toggleShoppingItem(_ item: CookingList.ShoppingItem, isChecked: Bool) {
        shoppingSortTasks[item.id]?.cancel()
        if shoppingSortOverrides[item.id] == nil {
            shoppingSortOverrides[item.id] = isChecked
        }

        let result = completeAction { viewModel.toggleShoppingItem(item.id) }
        guard result == .changed, !reduceMotion else {
            shoppingSortOverrides[item.id] = nil
            shoppingSortTasks[item.id] = nil
            return
        }

        shoppingSortTasks[item.id] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            withAnimation(AppMotion.feedback(reduceMotion: reduceMotion)) {
                shoppingSortOverrides[item.id] = nil
            }
            shoppingSortTasks[item.id] = nil
        }
    }

    private func shoppingItemIdentifier(_ item: CookingList.ShoppingItem) -> String {
        "cooking-shopping-item-" + shoppingItemSuffix(item)
    }

    private func shoppingItemSuffix(_ item: CookingList.ShoppingItem) -> String {
        let suffix: String
        switch item.id {
        case .name(let name):
            suffix = name
        case .ingredient(let recipeID, let ingredientID):
            suffix = recipeID.uuidString + "-" + ingredientID.uuidString
        }
        return suffix
    }

    private func sourceDisclosure(
        _ item: CookingList.ShoppingItem,
        isExpanded: Bool
    ) -> some View {
        Button {
            if isExpanded {
                expandedSourceItems.remove(item.id)
            } else {
                expandedSourceItems.insert(item.id)
            }
        } label: {
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.caption2)
                .foregroundStyle(AppColor.textSecondary)
                .frame(width: Self.trailingControlWidth, height: Self.trailingControlWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(item.name))
        .accessibilityHint(isExpanded ? Text("cookingList.source.hide") : Text("cookingList.source.show"))
        .accessibilityIdentifier("cooking-shopping-sources-" + shoppingItemSuffix(item))
    }

    private func sourceLine(recipeName: String, amount: String?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: AppSpacing.small) {
                Text(recipeName)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let amount {
                    Text(amount)
                        .monospacedDigit()
                        .fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: AppSpacing.xxSmall) {
                Text(recipeName)
                if let amount {
                    Text(amount)
                        .monospacedDigit()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appTypography(.caption)
        .foregroundStyle(AppColor.textSecondary)
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
    }

    private func shoppingAmount(_ sources: [CookingList.ShoppingSource]) -> String? {
        let amounts = CookingList.ShoppingItem.quantities(from: sources).map {
            RecipeDisplayFormat.amount($0.value, unit: $0.unit, modifier: $0.modifier, locale: locale)
        }
        return amounts.isEmpty ? nil : amounts.joined(separator: " + ")
    }

    @discardableResult
    private func completeAction(_ action: () -> CookingListChangeResult) -> CookingListChangeResult {
        let result = withAnimation(AppMotion.feedback(reduceMotion: reduceMotion), action)
        switch result {
        case .changed:
            session.emitFeedback(.success)
        case .unchanged:
            break
        case .failed:
            session.emitFeedback(.warning)
        }
        return result
    }
}
