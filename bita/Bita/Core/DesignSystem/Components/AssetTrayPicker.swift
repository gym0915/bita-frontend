/**
 * [INPUT]: 依赖 SwiftUI 与设计系统 AppColor、AppSpacing、AppRadius、AppBorder、AppMotion、AppPlatePickerLayout。
 * [OUTPUT]: 提供 AppAssetTrayPicker，封装「品牌紫分类胶囊栏 + 固定多行可视窗纵向物料网格 + 品牌紫选中微抬动效」。
 * [POS]: Core/DesignSystem/Components 通用素材选择托盘，供选盘页（盘/碗/杯）及未来贴纸/纸纹/胶带选择器复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 通用底部物料选择托盘：分类切换 + 固定 2 行可视高度的多列纵向网格（不足 2 行保持留白，超出自动垂直滚动并跟随选中项）。
struct AppAssetTrayPicker<
    Category: Hashable & Identifiable,
    Item: Hashable & Identifiable,
    CategoryLabel: View,
    ItemContent: View
>: View where Category.ID == String, Item.ID == String {
    let categories: [Category]
    let selectedCategory: Category
    let items: [Item]
    let selectedItem: Item
    var columns: Int = AppPlatePickerLayout.trayColumns
    var visibleRows: Int = AppPlatePickerLayout.trayVisibleRows
    let isDisabled: Bool
    let categoryAccessibilityPrefix: String
    let categoriesAccessibilityID: String
    let itemAccessibilityPrefix: String
    let itemsAccessibilityID: String
    let itemAccessibilityLabel: (Item) -> Text
    let onSelectCategory: (Category) -> Void
    let onSelectItem: (Item) -> Void
    @ViewBuilder let categoryLabel: (Category, Bool) -> CategoryLabel
    @ViewBuilder let itemContent: (Item, Bool) -> ItemContent

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: AppSpacing.small),
            count: max(1, columns)
        )
    }

    private var gridViewportHeight: CGFloat {
        let rows = CGFloat(max(1, visibleRows))
        let rowGaps = max(0, rows - 1) * AppSpacing.small
        return rows * AppPlatePickerLayout.trayItemSide + rowGaps + AppSpacing.xSmall * 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xSmall) {
            categoriesBar
            assetGrid
        }
    }

    private var categoriesBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: AppSpacing.xSmall) {
                ForEach(categories) { category in
                    let isSelected = selectedCategory == category
                    Button {
                        onSelectCategory(category)
                    } label: {
                        categoryLabel(category, isSelected)
                            .appTypography(.body)
                            .foregroundStyle(isSelected ? AppColor.textInverse : AppColor.textPrimary)
                            .padding(.horizontal, AppSpacing.regular)
                            .frame(minHeight: 36)
                            .background(
                                isSelected ? AppColor.brandPrimary : AppColor.surfaceSubtle.opacity(0.65),
                                in: Capsule()
                            )
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier(categoryAccessibilityPrefix + category.id)
                }
            }
            .padding(.horizontal, AppSpacing.large)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier(categoriesAccessibilityID)
    }

    private var assetGrid: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(columns: gridColumns, spacing: AppSpacing.small) {
                    ForEach(items) { item in
                        let isSelected = selectedItem == item
                        Button {
                            onSelectItem(item)
                        } label: {
                            itemContent(item, isSelected)
                                .frame(maxWidth: .infinity)
                                .frame(height: AppPlatePickerLayout.trayItemSide)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: AppPlatePickerLayout.trayItemCornerRadius,
                                        style: .continuous
                                    )
                                    .fill(
                                        isSelected
                                            ? AppColor.brandPrimary.opacity(0.09)
                                            : AppColor.surfaceSubtle.opacity(0.35)
                                    )
                                )
                                .overlay {
                                    RoundedRectangle(
                                        cornerRadius: AppPlatePickerLayout.trayItemCornerRadius,
                                        style: .continuous
                                    )
                                    .strokeBorder(
                                        isSelected ? AppColor.brandPrimary : Color.clear,
                                        lineWidth: AppBorder.emphasized
                                    )
                                }
                                .scaleEffect(
                                    isSelected
                                        ? AppPlatePickerLayout.traySelectedScale
                                        : AppPlatePickerLayout.trayUnselectedScale
                                )
                                .offset(y: isSelected ? -AppPlatePickerLayout.traySelectedLift : 0)
                                .animation(
                                    AppMotion.plateLift(reduceMotion: reduceMotion),
                                    value: isSelected
                                )
                                .contentShape(
                                    RoundedRectangle(
                                        cornerRadius: AppPlatePickerLayout.trayItemCornerRadius,
                                        style: .continuous
                                    )
                                )
                        }
                        .id(item.id)
                        .buttonStyle(.plain)
                        .disabled(isDisabled)
                        .accessibilityLabel(itemAccessibilityLabel(item))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier(itemAccessibilityPrefix + item.id)
                    }
                }
                .padding(.horizontal, AppSpacing.large)
                .padding(.vertical, AppSpacing.xSmall)
            }
            .frame(height: gridViewportHeight)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier(itemsAccessibilityID)
            .onAppear {
                proxy.scrollTo(selectedItem.id, anchor: .center)
            }
            .onChange(of: selectedItem.id) { _, newID in
                withAnimation(AppMotion.navigationSelection(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }
}
