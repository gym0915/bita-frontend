# 通用双列瀑布流组件（QiShiMasonryGrid）Spec

日期：2026-11-26  
状态：待确认

## 1. 目标与范围

在设计系统中沉淀唯一通用的瀑布流列表组件 `QiShiMasonryGrid`，供食记及其他未来需要多列不等高排布的页面复用。

组件结合现有两套双列实现的优点：
- 吸收食谱旧版 `RecipeLibraryMasonry` 的**纯坐标布局引擎、视口窗口虚拟化与无障碍单列降级**，保证长列表滚动稳定、内存可控、逻辑可单测；
- 吸收食记现版双 `LazyVStack` 的**动态高度自适应与原生动效兼容性**，通过「估算优先 + 实测校正」和 `pinnedIDs` 保活机制，消除动态文案折行重叠与落位动画丢失问题。

本版范围：
- 新增设计系统组件 `Core/DesignSystem/Components/QiShiMasonryGrid.swift`；
- 将食记页 `MealArchiveCanvas`（[MealArchiveView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveView.swift)）的双列列表迁移至 `QiShiMasonryGrid`；
- 补齐布局引擎与关键边界条件的单元测试。

本版**不包含**：
- 清理 `RecipeLibraryView.swift` 中已未调用的旧瀑布流代码（`RecipeLibraryMasonry` / `RecipeMasonryLayout` 等），待新组件验证完善后再统一清理；
- 提供「左右交替」等额外排列策略（仅保留**最短列优先**单一策略）；
- 改动食谱页当前的单列列表布局；
- 食记自由摆放画布功能。

## 2. 组件架构与职责边界

新增文件：`youpu/YouPu/Core/DesignSystem/Components/QiShiMasonryGrid.swift`。

组件按职责拆分为两层，不依赖任何业务模型（不引用 `Recipe`、`MealPhoto` 等业务类型）：

| 层级 | 类型 | 职责 |
| --- | --- | --- |
| 布局引擎层 | `QiShiMasonryLayout<ID: Hashable>` | 纯值类型布局计算。根据容器宽度、列数、间距、每项高度与已有列归属，输出每项 `CGRect`、内容总高度及给定视口内的可见项。可直接做单元测试。 |
| 视图容器层 | `QiShiMasonryGrid<Data, ID, Content>` | SwiftUI 容器。维护实测高度与列归属缓存，按滚动视口窗口裁剪渲染子视图，透出单列宽度给调用方，并发出触底加载回调。 |

页面负责外层 `ScrollView`、折叠顶栏（`QiShiCollapsingNavigation`）、空态/加载态、业务交互及卡片内部视图；组件只负责网格内的坐标排版、视口虚拟化与高度校正。

## 3. 排列与布局规则

### 3.1 最短列优先

- 默认 2 列（`columns = 2`），单列宽度计算公式：
  ```text
  columnWidth = max(0, (availableWidth - CGFloat(effectiveColumns - 1) * columnSpacing) / CGFloat(effectiveColumns))
  ```
- 按数据顺序依次放入每一项：每放一项前，选择当前累计底部高度最小的一列；若多列高度相等（差值 `<= 0.5 pt`），选择最左侧一列。
- 每项在对应列内的坐标：
  - `minX = CGFloat(column) * (columnWidth + columnSpacing)`
  - `minY = 该列已有项底部 + rowSpacing`（该列首项为 `0`）
  - `width = columnWidth`
  - `height = max(0, resolvedHeight)`
- 总高度 `layout.height` 为所有列最大底部高度（空数据时为 `0`，不包含末尾多余 `rowSpacing`）。

### 3.2 列归属稳定（防卡片左右横跳）

动态测量高度或分页追加时，不得导致屏幕上已可见的卡片在左右列之间跳动：

1. **高度校正不换列**：某项挂载后回写实测高度时，**保留所有项当前的列归属**，只重新计算各列内部每项的 `minY` 和整表总高度。
2. **分页尾追加保留既有列归属**：当新数据是上一批数据的前缀扩展（前 `k` 项 ID 与顺序完全一致，仅末尾新增项）时，前 `k` 项沿用原有列归属，仅对新增项按当前各列实时底部高度执行最短列优先分配。
3. **增删、重排、切换数据或列数变化时重算**：当头部插入新项（如新拍食记落到顶部）、删除某项、切换日期或切换单/双列时，使用当前已知高度（已有实测高度优先，否则用估算高度）按最短列优先重新分配列归属。

### 3.3 无障碍大字号降级

- 默认开启 `collapsesToSingleColumnForAccessibility = true`。
- 当环境 `dynamicTypeSize.isAccessibilitySize` 为 `true` 时，有效列数自动降为 `1`，列宽等于 `availableWidth`，与现有项目无障碍规范保持一致。

## 4. 高度估算与实测校正

解决纯预计算无法适应动态文案折行/贴纸旋转、以及纯 `LazyVStack` 滚动估算跳动的矛盾：

1. **首帧估算占位**：调用方通过 `estimatedHeight(element, columnWidth)` 提供首帧估算高度（例如图片按宽高比计算的高度 + 标签预估高度）。输入为非法值（`NaN`、无穷大或 `<= 0`）时兜底为 `1`。
2. **渲染不锁高**：容器仅对子视图施加 `.frame(width: item.frame.width, alignment: .top)`，不锁死 `height`，允许内部文案折行、旋转、状态切换自然撑开。
3. **静默实测校正**：
   - 每个已挂载的子视图通过 `.onGeometryChange(for: CGFloat.self) { $0.size.height }` 监听实际渲染高度；
   - 仅当 `abs(measured - currentHeight) > 1`（1 pt 防抖阈值）时更新 `measuredHeights[id]`，避免浮点误差引发重排循环；
   - 高度回写放在关闭动画的 `Transaction` 中执行，避免首屏测量时卡片集体弹跳；外部业务触发的 `withAnimation`（如删除卡片后的补位）正常生效。
4. **缓存失效清理**：
   - 当 `columnWidth` 变化超过 `0.5 pt`（如横竖屏、分屏、单双列切换）或 `dynamicTypeSize` 变化时，清空 `measuredHeights` 重新测量；
   - 当 `data` 变化时，移除不再存在于当前数据中的旧 ID 缓存，防止长期运行内存累积。

## 5. 视口虚拟化与保活机制

### 5.1 半屏步进视口裁剪

- 容器通过 `.onGeometryChange(for: CGFloat.self)` 读取自身在 `.scrollView(axis: .vertical)` 中的 `minY`，计算当前视口顶部偏移 `viewportTop`，按步长 `step = max(1, viewportHeight / 2)` 量化，避免每个滚动像素都重建视图树。
- 默认渲染区间：`[viewportTop - viewportHeight, viewportTop + viewportHeight * 2]`（当前屏 + 上下各一屏缓冲）。
- `ZStack(alignment: .topLeading)` 外层固定 `.frame(width: availableWidth, height: layout.height, alignment: .topLeading)`，保证 `ScrollView` 内容高度从首帧起即精确可用。

### 5.2 `pinnedIDs` 保活

- 容器接受 `pinnedIDs: Set<ID>` 参数。
- 凡在 `pinnedIDs` 中且存在于当前 `data` 的项，无论是否处于视口缓冲区间内，都强制保留在 `visibleItems` 渲染列表中，不因视口裁剪被销毁。
- 用途：保障食记拍照确认后的 `matchedGeometryEffect` 落位目标，以及长按进入删除态的卡片在交互期间始终存活。

### 5.3 无障碍阅读顺序

- `visibleItems` 始终按原始数据 `index` 升序排列后再渲染进 `ZStack`，保证 VoiceOver 焦点按业务数据顺序移动。

## 6. 分页与外层滚动协作

- **触底分页**：当存在 `onReachEnd` 回调且数据非空时，若视口底部接近布局底部（`viewportTop + viewportHeight * 1.5 >= layout.height`）或最后一项已进入可见区间，触发 `onReachEnd()`。每次数据列表最后一项 ID 变化或布局高度增长后允许再次触发，避免同一批数据在滚动中重复密集回调。
- **折叠顶栏兼容**：由于容器首帧即给出精确 `layout.height`，外层 `QiShiCollapsingNavigation` 的 `contentOverflows` 判定与 `.scrollDisabled(!contentOverflows)` 不再依赖 `LazyVStack` 延迟估算。
- **入场动效兼容**：子视图以真实 `.offset(x:y:)` 定位在 `ZStack` 中，后续页面如需配合 `QiShiStagger`（读取 `.frame(in: .global)`）可直接接入。

## 7. 组件接口定义

```swift
struct QiShiMasonryLayout<ID: Hashable>: Equatable {
    struct Entry: Equatable {
        let id: ID
        let height: CGFloat
    }

    struct Item: Identifiable, Equatable {
        let id: ID
        let index: Int
        let column: Int
        let frame: CGRect
    }

    let columnWidth: CGFloat
    let items: [Item]
    let height: CGFloat
    let columnAssignments: [ID: Int]

    init(
        entries: [Entry],
        width: CGFloat,
        columns: Int,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        preservedColumns: [ID: Int] = [:]
    )

    func visibleItems(
        top: CGFloat,
        height viewportHeight: CGFloat,
        overscan: CGFloat = 1,
        pinnedIDs: Set<ID> = []
    ) -> [Item]
}

struct QiShiMasonryGrid<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
    let data: Data
    let id: KeyPath<Data.Element, ID>
    let availableWidth: CGFloat
    let viewportHeight: CGFloat
    var columns: Int = 2
    var collapsesToSingleColumnForAccessibility: Bool = true
    var columnSpacing: CGFloat = QiShiSpacing.medium
    var rowSpacing: CGFloat = QiShiSpacing.regular
    var pinnedIDs: Set<ID> = []
    var onReachEnd: (() -> Void)? = nil
    let estimatedHeight: (Data.Element, CGFloat) -> CGFloat
    @ViewBuilder let content: (Data.Element, Int, CGFloat) -> Content
}
```

`preservedColumns` 语义：若 `preservedColumns[entry.id]` 存在且在 `0..<columnCount` 范围内，布局引擎直接将该项放入指定列；否则将该项放入当前底部最浅的列。视图层在「仅高度变化」和「尾部分页追加」场景下传入上一次的 `columnAssignments`，即可同时实现高度校正不换列与分页追加不重排。

## 8. 食记页面接入方案

改动文件：`youpu/YouPu/Features/MealArchive/MealArchiveView.swift`。

1. **替换列表容器**：将 `MealArchiveCanvas.archiveContent` 中的 `HStack` + 双 `LazyVStack` 替换为 `QiShiMasonryGrid`。
2. **视觉参数对齐**：
   - 容器可用宽度：`gridWidth = max(0, viewportWidth - QiShiSpacing.regular * 2)`；
   - `columns = 2`，`columnSpacing = 8`，`rowSpacing = QiShiSpacing.xxLarge`（等价于原 `LazyVStack(spacing: 16)` + 项上下各 `12 pt` 间距）；
   - 单项内部保留水平 `.padding(.horizontal, QiShiSpacing.small)`，图片宽度 `imageWidth = max(0, columnWidth - QiShiSpacing.small * 2)`，与原尺寸公式一致；
   - 移除原有的 `.padding(.top, index < 2 ? 0 : QiShiSpacing.small)` 与 `.padding(.bottom, QiShiSpacing.small)` 排版补丁，改由外层 `.padding(.bottom, QiShiSpacing.regular + QiShiSpacing.small)` 统一控制底边距。
3. **首帧估算高度**：
   ```swift
   let imageWidth = max(0, columnWidth - QiShiSpacing.small * 2)
   let ratio = max(0.25, photoAspectRatio(photo))
   let imageHeight = imageWidth / ratio
   return imageHeight + 24 // 扣减 VStack(-20) 重叠后的贴纸预估附加高度
   ```
4. **保活与分页**：
   - `pinnedIDs`: `Set([landing?.id, selectedForDeletion].compactMap { $0 })`；
   - `onReachEnd`: 传入 `{ onLoadMore(photos.last?.id) }`，沿用 `MealArchiveViewModel.loadMore(after:)` 现有分页契约。
5. **保留现有能力**：
   - 所有卡片的点击进入详情、长按弹出删除按钮、5 秒自动取消、删除动画、拍照 `matchedGeometryEffect` 落位、以及全部 `accessibilityIdentifier` 保持不变；
   - `RecipeLibraryView.swift` 本次不做修改，旧瀑布流组件先原样保留。

## 9. 验收标准

### 单元测试（`YouPuTests`）
1. **最短列优先**：连续放入高图与多张矮图时，较矮项自动补入较短列，同高度时优先左列，同列相邻项严格满足 `a.frame.maxY + rowSpacing == b.frame.minY`，总高度等于最深列底部。
2. **高度校正不横跳**：传入 `preservedColumns` 并增大某项高度后，所有项列归属不变，仅该列下方元素顺延下移且无重叠。
3. **分页尾追加稳定**：前 `N` 项传入 `preservedColumns` 后再追加新项，前 `N` 项列归属不变，新增项按当时最短列落位。
4. **视口裁剪与保活**：100 项长列表只返回视口附近子集；位于列表末尾的 `pinnedID` 在视口位于顶部时依然包含在 `visibleItems` 中，且输出顺序保持 `index` 升序。
5. **边界与降级**：空数据高度为 `0`、`availableWidth <= 0` 不崩溃、单列模式（`columns = 1`）退化为严格单列纵向排列。

### 食记页面实机/模拟器验证
1. 一日内包含高图与扁图混排时，两列底部明显较旧版齐平，无大块单侧留白。
2. 长菜名折行、旋转角度不同的 `MealNameSticker`、以及“分析中 → 实际菜名”切换后，上下卡片不重叠、不裁切。
3. 拍照确认返回食记页时，`matchedGeometryEffect` 落位动画正常，无闪烁或目标丢失。
4. 长按显示删除按钮、点击删除后动画补位正常；分页加载更多时已有卡片不跨列跳动。
5. 开启系统无障碍大字号时自动切换单列，图片与菜名正常适配；VoiceOver 按食记顺序遍历。
6. 食谱页及现有全部单测保持通过。
