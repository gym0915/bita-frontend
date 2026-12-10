# 选盘页交互升级（第一波：固定舞台托盘 + 装盘浮落动效）Spec

日期：2026-11-26  
状态：已实施 · 待真机验收  
目标工程：`youpu-mobilesam/youpu/`  
关联文档：
- [全站贴纸风格统一与选盘去贴纸 Spec](2026-11-26-meal-archive-sticker-unification-spec.md)
- [贴纸系统重构（StickerSystem / .dieCut）Spec](2026-11-26-sticker-system-spec.md)
- [通用双列瀑布流组件 Spec](2026-11-26-masonry-grid-component-spec.md)

---

## 1. 背景与设计目标

当前选盘页（`Features/PlatePicker/PlatePickerView.swift`）存在两个核心交互瓶颈：
1. **整页滚动割裂**：页头、预览盘、名称、分类与 3 列宫格全塞在同一个 `ScrollView` 中。一旦未来器皿目录扩充（更多盘子、碗、杯等），下滑选器皿会把预览盘滚出屏幕，无法所见即所得；同时 6 个虚线空槽占位偏多、浪费垂直空间。
2. **换盘缺少实体仪式感**：点击新盘子时仅做原地透明度淡入淡出，食物静止悬空，缺少“把菜端起 → 换上新盘 → 轻落入盘”的手作物理反馈，也无法在舞台区直接左右滑动翻盘。

本波目标（对标 Pinterest Collage / Shuffles 的轻快手作体验）：
- **结构升级**：重构为**固定创作舞台 + 底部可滑动物料托盘**，把 60%+ 视口还给主角「菜与盘子」，单手大拇指横扫即可无缝试遍所有器皿。
- **物理动效升级**：为换盘注入**「食物微浮 → 盘子方向性弹簧切入 → 食物轻落贴影」**三段式装盘编排，并支持在舞台空白/盘沿区域左右轻扫切盘。
- **设计系统沉淀**：将可跨页面复用的骨架与物料托盘抽离为通用 `QiShi*` 组件，服务未来的贴纸风格选择器（`.dieCut` / `.postage` / `.polaroid`）与自由手帐画布装饰抽屉。

---

## 2. 组件复用边界与架构拆分

遵循单一职责（SRP）与克制抽象（YAGNI）原则，明确“沉淀到设计系统”与“留在选盘业务内”的边界：

| 层次 | 模块 / 文件 | 职责与复用场景 |
| :--- | :--- | :--- |
| **设计系统 · 通用骨架** | `Core/DesignSystem/Components/QiShiStageTrayScaffold.swift` | **固定舞台 + 底部悬浮托盘页骨架**。<br>三段式垂直分配：`header`（固定顶栏）+ `stage`（弹性居中舞台，支持内容越界）+ `tray`（贴底柔和圆角托盘容器，自动适配底部安全区）。<br>**未来复用**：贴纸外形/纸纹选择器、手帐装饰抽屉、滤镜预览页。 |
| **设计系统 · 通用托盘选择器** | `Core/DesignSystem/Components/QiShiAssetTrayPicker.swift` | **分类切换 + 横向可滑动物料条**。<br>内置分类胶囊行 + `ScrollViewReader` 驱动的横向单行物料条（点击自动平滑居中、选中项微抬放大 + `matchedGeometryEffect` 柔亮选框、底部可选紧凑状态插槽）。<br>**未来复用**：器皿库（盘/碗/杯）、贴纸造型库、和纸胶带库、背景纸纹库。 |
| **设计系统 · 动效 Token** | `Core/DesignSystem/Tokens/MotionTokens.swift` | 补充 3 组可复用物理弹簧常量：`plateLift`（轻快抬起）、`plateSwap`（方向切入落定）、`foodSettle`（轻弹落回）。 |
| **设计系统 · 布局 Token** | `Core/DesignSystem/Tokens/LayoutTokens.swift` | 更新 `QiShiPlatePickerLayout`，收敛托盘高度、单卡尺寸、舞台占比与移除旧的 `emptySlots` / `stickerGlyphSize`。 |
| **业务层 · 装盘物理编排** | `Features/PlatePicker/PlatePickerView.swift`、`PlatePickerViewModel.swift` | 持有选盘专属的**三段式装盘状态机**（`liftPhase`、`swapDirection`、`swapGeneration` 防快速连点错乱）、舞台左右轻扫切盘手势与食物拖拽/缩放手势协调。不过度泛化到设计系统。 |

---

## 3. 组件详细设计

### 3.1 `QiShiStageTrayScaffold`
```swift
struct QiShiStageTrayScaffold<Header: View, Stage: View, Tray: View>: View {
    @ViewBuilder let header: () -> Header
    @ViewBuilder let stage: () -> Stage
    @ViewBuilder let tray: () -> Tray
}
```
- **布局规则**：
  - 根容器占满全屏，底图默认承载于调用方（如 `QiShiPaperTextureBackground()`）。
  - `header` 固定贴顶，位于最高 `zIndex`（`QiShiPlatePickerLayout.navigationLayer`），不随内容移动。
  - `stage` 占据 `header` 与 `tray` 之间的全部剩余高度（`frame(maxWidth: .infinity, maxHeight: .infinity)`），不加 `.clipped()`，允许盘子旋转或食物浮起时自然呼吸；位于 `floatingPlateLayer`。
  - `tray` 贴底停靠，表面使用暖纸同色系的轻抬卡片表面（`QiShiColor.surfaceRaised.opacity(0.92)` 或超薄玻璃材质 + 顶部 `QiShiRadius.sheet` 圆角 + `0.5pt` `QiShiColor.borderSubtle` 顶边细线 + 轻柔向上阴影），并自然延伸至底部安全区，内容区保持 `QiShiSpacing.regular` 底部留白。
- **小屏兼容（SE / Mini）**：`stage` 内部使用 `GeometryReader` 按 `min(availableWidth, availableHeight)` 自适应盘面直径（设合理上限如 `320pt`），保证无论 Pro Max 还是小屏 iPhone，舞台与托盘永远不重叠、不裁切。

### 3.2 `QiShiAssetTrayPicker`
```swift
struct QiShiAssetTrayPicker<
    Category: Hashable & Identifiable,
    Item: Hashable & Identifiable,
    CategoryLabel: View,
    ItemContent: View
>: View {
    let categories: [Category]
    let selectedCategory: Category
    let items: [Item]
    let selectedItem: Item
    let isDisabled: Bool
    let onSelectCategory: (Category) -> Void
    let onSelectItem: (Item) -> Void
    @ViewBuilder let categoryLabel: (Category, Bool) -> CategoryLabel
    @ViewBuilder let itemContent: (Item, Bool) -> ItemContent
}
```
- **交互与视觉规范**：
  1. **顶部分类栏**：横向 `ScrollView`，选中胶囊使用品牌紫 `QiShiColor.brandPrimary`（与全站筛选栏/Tab 选中态一致），点击区域高度 `>= 44pt`，保持 `accessibilityIdentifier("plate-picker-category-\(category.id)")` 不破坏既有无障碍与 UI 测试契约。
  2. **4 列 × 2 行可视窗纵向物料网格**：
     - 取消旧的 6 个虚线空槽，采用 **`LazyVGrid` 4 列 + 固定 2 行可视高度**（单槽高度 `76pt`，行列间距 `12pt`，水平内边距 `24pt`）；
     - 器皿 ≤ 4 个时第一行排满、第二行自然留白保持托盘高度恒定；器皿 > 8 个时在托盘内部顺滑纵向滚动，上方舞台始终固定不动；
     - **选中态物理反馈（品牌紫）**：
       - 选中槽：`scaleEffect(1.04)` + `offset(y: -3)` + `QiShiColor.brandPrimary` `2pt` 圆角边框（`matchedGeometryEffect` 在槽位间平滑滑动）+ `QiShiColor.brandPrimary.opacity(0.09)` 淡紫底晕；
       - 未选中槽：`scaleEffect(0.95)` + 轻柔和底色（`QiShiColor.surfaceSubtle.opacity(0.35)`）；
     - **自动居中跟随**：通过 `ScrollViewReader` 监听 `selectedItem.id`，舞台滑动切盘或外部选中跨行项时，自动以弹簧动画将当前选中项平滑滚入视野居中（`anchor: .center`）。
     - **保留无障碍标识**：每个物料槽保留 `accessibilityIdentifier("plate-picker-option-\(item.id)")` 与 `.isSelected` Trait。

---

## 4. 选盘页舞台与「浮起 → 换盘 → 轻落」动效设计

### 4.1 舞台信息排版（极简聚焦）
在 `stage` 区域内，从上到下紧凑居中排布：
1. **盘子 + 食物核心预览舞台**（正方形，边长 `min(stageWidth - 24, stageHeight - 76, 336)`）：
   - 保持现有 `.dieCut` 纯白纸轮廓与盘子同步旋转 + 外层固定垂直朝下的单色厚底影；
   - 旋转按钮保留在预览区右下角（玻璃圆钮）。
2. **紧凑盘名 + 菜名（舞台下方、托盘上方）**：
   - 盘名（`.title`）+ 菜名（`.caption`，`textSecondary`）居中排布，换盘时盘名配合轻快 `.opacity` 过渡（移除原先多余的 32×6 粗黑胶囊条，让画面更轻盈高级）。
3. **保存态反馈**：
   - 确认保存中（`viewModel.isConfirming`）或失败（`viewModel.confirmationFailed`）以内联轻量胶囊提示在托盘顶部或舞台下方浮现，不引起舞台高度跳变。

### 4.2 「食物微浮 → 盘子滑换 → 食物轻落」三段式物理编排
当用户通过**点击底部托盘**或**在舞台左右轻扫**切换器皿（`oldTemplate != newTemplate`）时，触发完整装盘编排：

```text
t = 0ms        ──▶ [1. 食物浮起]  scale: 1.0 → 1.065, offsetY: 0 → -9pt
                                  食物接触阴影同步拉深变柔（blur × 1.8, offsetY × 2.4, opacity × 0.72）
                                  触觉：轻脆 .impactLight（抬起瞬态）

t = 35ms       ──▶ [2. 盘子滑换]  旧盘沿 -direction 方向滑出 44pt + 微旋 -direction×8° + 缩至 0.92 + 淡出
                                  新盘以 plateSwap 弹簧从 +direction 44pt + 微旋 +direction×8° 旋入落位
                                  （连续切盘方向由 index(new) - index(old) 决定）

t = 170ms      ──▶ [3. 食物轻落]  仅当 swapGeneration 未被新切盘覆盖时执行：
                                  食物以 foodSettle 弹簧落回 scale: 1.0, offsetY: 0
                                  接触阴影收紧回贴盘面，营造“稳稳落入盘心”的物理顿感
                                  触觉：柔和 .impactSoft（落盘顿感）
```

- **快速连点保护（防鬼畜/防卡死）**：
  - 每次切盘递增 `swapGeneration: UInt64`，取消上一次尚未执行的落位 `Task`；
  - 若用户在 160ms 内连续快速切换盘子，食物会一直优雅地**保持在悬浮态**，只看底下盘子一只只流畅滑过，等用户停手 160ms 后食物才稳稳落入最终停下的那只盘子！
- **触觉反馈（统一受 `AppSession.hapticsEnabled` 开关控制，绝不绕过用户偏好）**：
  - **切换盘子（点选托盘或舞台左右轻扫）**：食物浮起瞬间触发 `.impactLight`（`flexibility: .solid, intensity: 0.65`），食物落定新盘时触发 `.impactSoft`（`flexibility: .soft, intensity: 0.80`）；连续快切时仅在最终落盘时触发一次落定反馈，避免连震吵手；
  - **按住食物本身拖动**：手指拾起食物进入拖拽态触发 `.impactLight`，触碰盘沿边界限位时触发 `.selection`（单次碰边去重），松手落回盘面触发 `.impactSoft`。
- **无障碍降级（`accessibilityReduceMotion`）**：
  - 开启「减少动态效果」时，关闭浮起缩放、位移、盘子滑旋动画，直接平滑切换盘子。

### 4.3 舞台左右轻扫切盘（与食物拖拽零冲突）
- **手势分层**：
  - **食物图层**上的 `DragGesture`：继续独占「拖动调整食物在盘中的位置」；
  - **舞台背景 / 盘沿区域**（食物之外的预览区）上的水平 `DragGesture`：横向拖动距离超过 `44pt` 且横向分量大于纵向分量的 `1.5×` 时，触发 `selectAdjacentTemplate(step: translation < 0 ? 1 : -1)`（左滑看下一只盘子，右滑看上一只盘子；支持边界轻阻尼不越界，或循环切换——**评审确认：边界停住还是首尾循环？推荐首尾循环，4 只盘子随便一划就能逛一圈**）；
  - 双指 `MagnifyGesture` 保持对整个舞台生效，缩放期间屏蔽单指切盘手势。

### 4.4 `MotionTokens` 新增弹簧参数
在 `Core/DesignSystem/Tokens/MotionTokens.swift` 中新增：
- `plateLift(reduceMotion:)`：`.spring(response: 0.22, dampingFraction: 0.78)`
- `plateSwap(reduceMotion:)`：`.spring(response: 0.36, dampingFraction: 0.80)`
- `foodSettle(reduceMotion:)`：`.spring(response: 0.30, dampingFraction: 0.70)`（极克制微回弹，模拟落盘顿感）

---

## 5. 涉及文件清单

| 操作 | 文件路径 | 说明 |
| :--- | :--- | :--- |
| 新增 | `Core/DesignSystem/Components/QiShiStageTrayScaffold.swift` | 通用固定舞台 + 底部托盘骨架组件 |
| 新增 | `Core/DesignSystem/Components/QiShiAssetTrayPicker.swift` | 通用分类 + 横向可滑动物料条组件 |
| 更新 | `Core/DesignSystem/Components/AGENTS.md` | 按 GEB 协议登记 2 个新组件 |
| 更新 | `Core/DesignSystem/Tokens/MotionTokens.swift` | 新增 `plateLift` / `plateSwap` / `foodSettle` |
| 更新 | `Core/DesignSystem/Tokens/LayoutTokens.swift` | 更新 `QiShiPlatePickerLayout` 托盘与舞台常量 |
| 更新 | `Features/PlatePicker/PlatePickerViewModel.swift` | 新增 `selectAdjacentTemplate(step:)` 与方向计算辅助 |
| 更新 | `Features/PlatePicker/PlatePickerView.swift` | 接入 `QiShiStageTrayScaffold`、`QiShiAssetTrayPicker`、三段式装盘浮落编排与舞台横扫手势 |
| 更新 | `YouPuTests/YouPuTests.swift` | 补充 `selectAdjacentTemplate` 边界/循环与切盘方向单元测试 |

---

## 6. 验收标准

### 6.1 单元测试（`YouPuTests`）
1. `PlatePickerViewModel.selectAdjacentTemplate(step:)` 正确按当前分类内模板顺序切换，并在确认中/完成后拒绝切换；
2. 连续切换后 `selection.template`、`selectedVessels`、已调整的 `foodScale` / `foodOffset` / `angle` 均完整保留，不意外重置；
3. 现有全部选盘与摆盘单元测试保持 100% 通过。

### 6.2 真机交互与视觉验收
1. **固定舞台 + 底部托盘**：进入选盘页，盘子与食物始终稳居上半区视觉中心；左右滑动底部托盘时舞台纹丝不动，无多余虚线空槽；点选任意盘子后托盘自动平滑居中对齐。
2. **浮起 → 换盘 → 轻落**：点击另一只盘子时，肉眼清晰看到“食物微微抬起 + 阴影变柔 → 旧盘顺方向轻旋滑走、新盘弹簧旋入 → 食物轻柔落回盘心”；快速连点 4 只盘子时食物保持优雅悬浮，停手后稳稳落定，无闪烁或错位。
3. **舞台横扫 & 手势隔离**：按住食物拖动仍精准微调菜品位置；手指在盘沿或盘外空白处左右轻扫可直接切盘；双指缩放不误触切盘。
4. **选盘结果一致性**：旋转、拖拽、缩放、切盘任意组合后点 ✓ 确认，返回食谱详情 / 食记详情后的最终 `.dieCut` 盘子贴纸与预览完全一致。
5. **无障碍兼容**：开启系统「减少动态效果」后，切盘干净直接切换，无多余弹跳。

---

## 7. 已落地的交互与视觉决策
1. **舞台左右轻扫首尾循环**：滑到第一只/最后一只盘子时无缝循环切换，单手划动逛完所有器皿。
2. **温润暖白实体托盘卡面**：底部托盘采用 `QiShiColor.surfaceRaised` 实体圆角卡面（与食谱列表卡片同族），叠加 `0.5pt` 顶边细线与轻柔浮影，保证器皿缩略图显色纯正不发灰。
