# 入谱体验收口规格：失败卡摘要与直点编辑、草稿自动暂存、跨页完成轻提示

> **版本**：v1.0（2026-12-04）
> **范围**：仅包含已敲定的 3 项体验升级（不做客户端 API Key 预检、不做 Share Extension）。
> **涉及模块**：`Features/RecipeLibrary/`、`Features/RecipeEntry/`、`App/RootView.swift`、`Resources/Localizable.xcstrings`、`YouPuTests/YouPuTests.swift`。

---

## 一、失败卡信息层级与交互升级（议题 1）

### 1. 信息层级（方案 A · 同构三行）
- **第一行（状态标题）**：`未能完成整理`（多道失败时右侧可轻标 `共 N 道`，预留 `···` 空间不重叠）。
- **第二行（原文摘要）**：展示该失败任务原文的单行摘录（折叠换行与多余空白，`lineLimit(1)`，格式如 `“注意看，在花生里倒入滚烫的热水…”`），让用户一眼认出是哪道菜，**Show, don't tell**。
- **第三行（底部同行）**：
  - 左侧：极简失败原因（4–6 字，如 `整理中断`、`网络断开`、`请求超时`、`内容无法识别` 等，去掉冗长的「，原文已保留」），配极小暖色状态点；
  - 右侧：主操作胶囊按钮（单道失败 `↻ 重试`，多道失败 `↻ 全部重试`，校验失败 `编辑`）。

### 2. 交互升级
- **点击卡片正文区域 = 直接回填「入谱」页编辑**：
  - 除右下主按钮与右上 `···` 菜单外，轻点失败卡主体直接触发 `onEditSource` 打开 `RecipeEntryView` 并预填原文（与点击下方正式菜谱卡打开详情心智一致）；
  - 右上 `···` 菜单继续保留「编辑」与「删除」两项。
- **安全删除确认框带原文片段**：
  - 点击「删除」弹出底部 `confirmationDialog`，确认提示文案嵌入被删原文前 15 字摘要（如：`删除后会移除“注意看，在花生里倒入滚烫…”的原文，无法恢复。`），防止多道失败时误删。

---

## 二、未提交草稿本地自动暂存（议题 3）

### 1. 持久化与隔离规则
- 新建轻量本地存储（如 `RecipeEntryDraftStore`，基于 `UserDefaults` 存储未提交原文字符串，支持注入测试用 `UserDefaults`）。
- **严格隔离**：
  - 仅普通新建入谱（`replacingFailedTaskID == nil`）读写本地草稿；
  - 从失败卡点进来编辑（`replacingFailedTaskID != nil`）**绝对不读取、不覆盖、不清空**普通新建草稿。
- **自动保存与清理**：
  - 输入防抖 `300ms` 自动落盘；
  - 页面 `onDisappear` 或 `scenePhase` 离开 `.active` 时立即同步落盘（消除误下滑或后台被杀丢稿）；
  - 点击 `✓` 成功提交入队（返回 `.submitted`）时**立即清空本地草稿**；
  - 点击页脚「清空」后，若 4 秒撤销期结束未点击「撤销」（或直接关闭页面），同步清空本地草稿；若点击了「撤销」，恢复文本并重新保存。

### 2. 恢复体验（方案 A · 无感恢复 + 轻提示）
- 下次从 `+` 打开普通新建入谱且本地存在非空草稿时：
  - 自动将草稿文字还原到活页纸中；
  - 活页页脚左侧短暂浮现中性柔和胶囊提示 **`已恢复上次草稿`**（约 `2.5s` 后自动淡出，退回「清空」按钮；若用户开始输入或点清空则立即清除提示）；
  - 底部 `+` 按钮**不加红点或未读角标**，保持安静手账气质。

---

## 三、跨页面 / 跨分类生成完成轻提示（议题 4）

### 1. 克制的弹出边界（绝不重复打扰）
当 `RecipeGenerationCoordinator.lastCompletedRecipeID` 触发且 App 处于前台（`scenePhase == .active`）时，仅在**用户无法直接看到新菜落位**的情况下弹出顶部轻提示：
- **不弹**：
  - 用户正停在菜谱库根目录（`router.selectedSection == .home && router.path(for: .home).isEmpty`），且当前无搜索词（`searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty`），且当前选中的分类为「全部」（`selectedCategory == nil`）或恰好等于该新菜谱的 `category`；
  - 用户正处于全屏相机拍照/拍照落地流程中；
  - App 处于后台（后台继续走系统本地通知）。
- **弹**：
  - 用户在「灶单」「食记」「设置」或其他 Tab；
  - 用户正在查看另一道菜谱的详情页（`!router.path(for: .home).isEmpty`）；
  - 用户在菜谱库但停在**不匹配的分类 Tab** 或 **正在搜索中**。

### 2. 视觉与交互设计（顶部悬浮暖白纸感胶囊）
- 挂载在 `RootView` 顶层 `.overlay(alignment: .top)`（与现有 `showsCookingMealToast` 同层级，互不冲突）：
  - **左侧**：`24pt` 微缩对应成品彩绘瓷盘（`RecipeOrganizingPlateCatalog.assetName(for: recipeID)`）；
  - **中间**：`「菜名」已整理好`（单行截断 `lineLimit(1)`，`QiShiColor.textPrimary`，`caption` / `subheadline` 级别）；
  - **右侧**：`查看 ›`（`QiShiColor.brandPrimary`，`fontWeight(.medium)`）；
  - **容器**：暖白纸面胶囊（`QiShiColor.surfaceRaised` + `0.5pt` `QiShiColor.borderSubtle.opacity(0.6)` 描边 + `.qiShiShadow(.surfaceFloating)`），遵循 `reduceMotion` 的柔和下滑/淡出动画。
- **手势与生命周期**：
  - **轻点整颗胶囊**：立即收起 Toast，切到 `.home` 并导航至该菜谱详情页（同时确保 `recipeLibrary.load()` 已刷新）；
  - **向上轻扫（`DragGesture` 向上偏移 > 20pt）**：立即收起；
  - **自动收起**：驻留 **`3.5 秒`** 后自动上滑淡出；
  - **多菜连续完成**：原地平滑刷新为最新完成的菜谱信息并重置 3.5 秒计时器，**绝不堆叠多条**。

---

## 四、本地化词条清单（`Localizable.xcstrings`，补齐 `zh-Hans` 与 `en`）

| Key | zh-Hans | en |
| :--- | :--- | :--- |
| `recipeGeneration.card.failedCount` | `共 %lld 道` | `%lld failed` |
| `recipeGeneration.card.discardConfirmMessageWithExcerpt` | `删除后会移除“%@”的原文，无法恢复。` | `Deleting removes "%@" and cannot be undone.` |
| `recipeEntry.footer.draftRestored` | `已恢复上次草稿` | `Draft restored` |
| `recipeGeneration.toast.completed` | `「%@」已整理好` | `"%@" is ready` |
| `recipeGeneration.toast.view` | `查看` | `View` |

*(同时精简 `recipeGeneration.card.reason.*` 的中文/英文文案，去掉冗长的「，原文已保留」使其在底部单行与主按钮并排时清爽不挤。)*

---

## 五、工程登记与测试要求

1. 若新建 Swift 文件（如 `RecipeEntryDraftStore.swift` / `RecipeCompletionToastView.swift`），**务必登记到 `YouPu.xcodeproj/project.pbxproj`** 的 `YouPu` target Sources。
2. 保持所有修改/新增文件 ≤ 800 行，具备完整 GEB L3 文件头并同步更新相关目录 `AGENTS.md`。
3. 在 `YouPuTests.swift` 中补充单测：
   - 失败卡原文摘录截断与确认文案格式化；
   - `RecipeEntryDraftStore` 自动保存、恢复、提交后清空、与失败卡编辑隔离；
   - 完成 Toast 弹出判定逻辑（可见落位不弹、跨分类/跨 Tab/详情页弹、搜索中弹）；
   - 新增本地化词条存在性断言。
4. **严禁清理缓存或新建 `-derivedDataPath`**，复用默认 DerivedData 在模拟器 `'platform=iOS Simulator,id=EDD74643-CA6F-4ABB-B151-06F1B03A5769'` 上运行 `xcodebuild test`，确保全量编译与定向单测 `TEST SUCCEEDED`。
