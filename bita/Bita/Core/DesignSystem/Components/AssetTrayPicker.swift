/**
 * [INPUT]: 依赖 SwiftUI 与设计系统 QiShiColor、QiShiSpacing、QiShiRadius、QiShiBorder、QiShiMotion、QiShiPlatePickerLayout。
 * [OUTPUT]: 提供 QiShiAssetTrayPicker，封装「品牌紫分类胶囊栏 + 固定多行可视窗纵向物料网格 + 品牌紫选中微抬动效」。
 * [POS]: Core/DesignSystem/Components 通用素材选择托盘，供选盘页（盘/碗/杯）及未来贴纸/纸纹/胶带选择器复用。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

/// 通用底部物料选择托盘：分类切换 + 固定 2 行可视高度的多列纵向网格（不足 2 行保持留白，超出自动垂直滚动并跟随选中项）。
struct QiShiAssetTrayPicker<
    Category: Hashable & Identifiable,
    Item: Hashable & Identifiable,
    CategoryLabel: View,
    ItemContent: View
>: View where Category.ID == String, Item.ID == String {
    let categories: [Category]
    let selectedCategory: Category
    let items: [Item]
    let selectedItem: Item
    var columns: Int = QiShiPlatePickerLayout.trayColumns
    var visibleRows: Int = QiShiPlatePickerLayout.trayVisibleRows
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
            repeating: GridItem(.flexible(), spacing: QiShiSpacing.small),
            count: max(1, columns)
        )
    }

    private var gridViewportHeight: CGFloat {
        let rows = CGFloat(max(1, visibleRows))
        let rowGaps = max(0, rows - 1) * QiShiSpacing.small
        return rows * QiShiPlatePickerLayout.trayItemSide + rowGaps + QiShiSpacing.xSmall * 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QiShiSpacing.xSmall) {
            categoriesBar
            assetGrid
        }
    }

    private var categoriesBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: QiShiSpacing.xSmall) {
                ForEach(categories) { category in
                    let isSelected = selectedCategory == category
                    Button {
                        onSelectCategory(category)
                    } label: {
                        categoryLabel(category, isSelected)
                            .qiShiTypography(.body)
                            .foregroundStyle(isSelected ? QiShiColor.textInverse : QiShiColor.textPrimary)
                            .padding(.horizontal, QiShiSpacing.regular)
                            .frame(minHeight: 36)
                            .background(
                                isSelected ? QiShiColor.brandPrimary : QiShiColor.surfaceSubtle.opacity(0.65),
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
            .padding(.horizontal, QiShiSpacing.large)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier(categoriesAccessibilityID)
    }

    private var assetGrid: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(columns: gridColumns, spacing: QiShiSpacing.small) {
                    ForEach(items) { item in
                        let isSelected = selectedItem == item
                        Button {
                            onSelectItem(item)
                        } label: {
                            itemContent(item, isSelected)
                                .frame(maxWidth: .infinity)
                                .frame(height: QiShiPlatePickerLayout.trayItemSide)
                                .background(
                                    RoundedRectangle(
                                        cornerRadius: QiShiPlatePickerLayout.trayItemCornerRadius,
                                        style: .continuous
                                    )
                                    .fill(
                                        isSelected
                                            ? QiShiColor.brandPrimary.opacity(0.09)
                                            : QiShiColor.surfaceSubtle.opacity(0.35)
                                    )
                                )
                                .overlay {
                                    RoundedRectangle(
                                        cornerRadius: QiShiPlatePickerLayout.trayItemCornerRadius,
                                        style: .continuous
                                    )
                                    .strokeBorder(
                                        isSelected ? QiShiColor.brandPrimary : Color.clear,
                                        lineWidth: QiShiBorder.emphasized
                                    )
                                }
                                .scaleEffect(
                                    isSelected
                                        ? QiShiPlatePickerLayout.traySelectedScale
                                        : QiShiPlatePickerLayout.trayUnselectedScale
                                )
                                .offset(y: isSelected ? -QiShiPlatePickerLayout.traySelectedLift : 0)
                                .animation(
                                    QiShiMotion.plateLift(reduceMotion: reduceMotion),
                                    value: isSelected
                                )
                                .contentShape(
                                    RoundedRectangle(
                                        cornerRadius: QiShiPlatePickerLayout.trayItemCornerRadius,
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
                .padding(.horizontal, QiShiSpacing.large)
                .padding(.vertical, QiShiSpacing.xSmall)
            }
            .frame(height: gridViewportHeight)
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier(itemsAccessibilityID)
            .onAppear {
                proxy.scrollTo(selectedItem.id, anchor: .center)
            }
            .onChange(of: selectedItem.id) { _, newID in
                withAnimation(QiShiMotion.navigationSelection(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }
}
