# 入谱页面交互优化规格：上下限校验、提交防重与活页页脚工具栏

> **版本**：v1.0（2026-12-04）
> **涉及模块**：`YouPu/Features/RecipeEntry/`、`YouPu/App/RootView.swift`、`YouPu/Resources/Localizable.xcstrings`、`YouPuTests/YouPuTests.swift`
> **设计原则**：纸质手账感、安静护航（不训斥、不静默截断、不滥用确认弹窗）、单一真理来源（Single Source of Truth）。

---

## 一、背景与要解决的 3 个核心问题

1. **输入上下限校验失效且规则割裂**
   - 遗留 `RecipeEntryViewModel` 仍保留 `minimumSourceLength = 10`，但现行 `RecipeEntryView` 未接入该校验，仅判 `trimmedSourceLength == 0`，导致输入 1 个字即可触发 AI 请求，且粘贴超长文本无上限保护。
2. **重复提交无防抖与业务去重**
   - Sheet 退场动画期间连点右上角 `✓` 可能造成双发；用户将剪贴板同一份原文重复提交时，队列缺少规范化去重拦截。
3. **孤立字数统计升级为「活页页脚工具栏」**
   - 当前底栏左侧大面积空置、仅右侧孤立显示字数；需将其升级为贴合活页纸气质的动态页脚工具栏，统一承载「粘贴」「清空 + 原地撤销」「温和校验提示」「渐进式字数」与「收起键盘」。

---

## 二、需求 1：统一输入上下限校验（`RecipeSourceValidation`）

### 1. 单一真理来源
- 新建轻量纯值类型 `RecipeSourceValidation`（位于 `Features/RecipeEntry/RecipeSourceValidation.swift`），统一供 `RecipeEntryView`、`RecipeGenerationCoordinator` 与遗留 `RecipeEntryViewModel` 复用：
  - `minimumLength = 3`（覆盖用户仅输入 3 字菜名如「红烧肉」的高频场景）
  - `maximumLength = 1_200`（覆盖小红书/社交媒体带食材、步骤与小贴士的常见菜谱）
  - `warningThreshold = 1_080`（达到上限 90% 时露出分母）
  - 提供规范化方法 `normalizedForSubmission(_ raw: String) -> String`（去首尾空白）与去重规范化 `normalizedForDeduplication(_ raw: String) -> String`（去首尾空白 + 折叠连续空白符/换行为单个空格，用于队列去重比对）
  - 提供校验结果枚举 `RecipeSourceValidationResult`：`.valid(String)` / `.empty` / `.tooShort(length: Int)` / `.tooLong(length: Int)`。

### 2. 交互规则（方案 A · 温柔护航）
- **空文本（`0 字`）**：右上角 `✓` 禁用（不可点），纸面零提示。
- **不足下限（`1 ~ 2 字`）**：
  - 书写期间**不显示任何红字或拦截提示**；
  - 右上角 `✓` 视觉呈柔和弱化态（如不透明度 `0.38`），**保持可点击**；
  - 点击 `✓` 时不提交，触发轻触觉反馈（`.warning`），并在活页页脚左侧温和浮现单行提示：**「再多写几个字吧（至少 3 字）」**；
  - 继续输入至 ≥ 3 字时提示自动淡出，`✓` 恢复正常高亮态。
- **超过上限（`> 1,200 字`）**：
  - **允许完整粘贴，严禁静默截断文本**；
  - 右上角 `✓` 呈弱化态，点击触发轻触觉反馈（`.warning`）并在页脚左侧强调提示：**「内容偏长，精简至 1,200 字内更准」**（超限时页脚左侧也可直接显示该温和提示）；
  - 右侧字数转为克制暖警示色（`QiShiColor.statusError`），显示 `1,340 / 1,200`；
  - 删减至 ≤ 1,200 字后自动恢复可提交状态。
- **与遗留 `RecipeEntryViewModel` 对齐**：
  - `RecipeEntryViewModel.minimumSourceLength` 改为引用 `RecipeSourceValidation.minimumLength`（3），避免双份常量漂移。

---

## 三、需求 2：防连点与队列业务去重

### 1. 交互层防抖（手滑连点）
- `RecipeEntryView` 维护 `@State private var isSubmitting = false`；
- 校验通过并准备提交时立刻置 `isSubmitting = true`，锁死 `✓` 按钮，直至页面关闭（若提交被业务层拒绝如命中重复，则立即重置 `isSubmitting = false`）。

### 2. 业务层队列去重（方案 A · 温和拦截不弹窗）
- 在 `RecipeGenerationCoordinator` 中提供明确提交结果：
  ```swift
  enum RecipeGenerationSubmitResult: Equatable {
      case submitted
      case duplicateInActiveQueue
      case duplicateInFailedQueue
      case invalidInput
      case saveFailed
  }
  ```
- 去重逻辑：
  - 使用 `RecipeSourceValidation.normalizedForDeduplication(sourceText)` 规范化后，比对当前：
    1. 活跃队列中尚未完成的任务原文（排除 `replacingFailedTaskID`）；
    2. 失败/中断队列中的任务原文（**务必排除 `replacingFailedTaskID` 自身**，保证从失败卡「编辑」进入后即使微调或直接重提也不会误判重复！）。
  - **绝不拦截已入库菜谱**（允许用户收藏不同版本的同名菜谱）。
- 命中重复时的交互：
  - 不重复创建任务、不关闭入谱页、不弹确认弹窗；
  - 触发轻触觉反馈（`.warning`），并在活页页脚左侧温和展示单行提示：
    - 命中活跃队列：**「这份菜谱已在整理中」**
    - 命中失败队列：**「已有相同原文待重试」**
  - 用户修改原文后提示自动清除。

---

## 四、需求 3：活页页脚工具栏（升级原孤立字数统计）

### 1. 视觉与布局
- 紧贴键盘上方（随键盘自然抬升，延续 `QiShiPaperTextureBackground` / 纸面质感）；
- 顶边一条极细分割线（`0.5pt`，`QiShiColor.borderSubtle.opacity(0.6)`）；
- 左侧内边距对齐纸张正文起点（`QiShiRecipePaperLayout.textInset + QiShiSpacing.regular`），避开左侧活页打孔；右侧对齐 `QiShiSpacing.large`；高度紧凑舒适（约 `44–48pt`）。

### 2. 左侧槽位（动态三态，同一时刻只展示 1 项）
按优先级从高到低切换（带轻柔 `.opacity` 过渡，遵循 `reduceMotion`）：

1. **提醒态（最高优先级）**：
   - 显示当前活跃的温和提示文案（不足 3 字 / 超过 1,200 字 / 已在整理中 / 已有相同原文待重试 / 剪贴板暂无文字），单行截断 `lineLimit(1)`。
2. **撤销清空态（次高优先级）**：
   - 用户点击「清空」后，**不弹确认框**，立即清空文本并缓存被清空内容，左侧原地变为 **`撤销`** 轻按钮（保持 **4 秒**，或直到用户再次输入任意文字后自动消失）；
   - 点击「撤销」立即恢复原文并取消计时器。
3. **常规动作态**：
   - **空纸态（`0 字`）**：显示温和纸面胶囊按钮 **`粘贴`**（点击读取 `UIPasteboard.general.string`；若非空则直接填入纸面并给轻触觉反馈 `.selection`；若剪贴板为空则在左侧轻提示「剪贴板暂无文字」约 2.5 秒）。
   - **书写态（`> 0 字`）**：显示低调克制的 **`清空`** 轻按钮（`QiShiColor.textSecondary`）。

### 3. 右侧槽位（渐进式字数 + 按需收键盘）
- **渐进式字数**（`.monospacedDigit()`）：
  - `0 ~ 1,079 字`：显示 `128 字`（次要墨色 `QiShiColor.textSecondary`）；
  - `1,080 ~ 1,200 字`：显示 `1,120 / 1,200`（次要墨色）；
  - `> 1,200 字`：显示 `1,340 / 1,200`（警示色 `QiShiColor.statusError`）。
- **收起键盘图标按钮**：
  - 仅在编辑器处于聚焦（键盘弹出）时，在字数右侧淡入显示 `keyboard.chevron.compact.down` 图标（44pt 隐形点击热区，收起第一响应者）；键盘收起时隐藏，不占常驻空间。

---

## 五、本地化词条清单（`Localizable.xcstrings`，补齐 `zh-Hans` 与 `en`）

| Key | zh-Hans | en |
| :--- | :--- | :--- |
| `recipeEntry.footer.paste` | `粘贴` | `Paste` |
| `recipeEntry.footer.clear` | `清空` | `Clear` |
| `recipeEntry.footer.undo` | `撤销` | `Undo` |
| `recipeEntry.footer.dismissKeyboard` | `收起键盘` | `Dismiss Keyboard` |
| `recipeEntry.footer.clipboardEmpty` | `剪贴板暂无文字` | `Clipboard is empty` |
| `recipeEntry.footer.tooShort` | `再多写几个字吧（至少 3 字）` | `Add a bit more (at least 3 characters)` |
| `recipeEntry.footer.tooLong` | `内容偏长，精简至 1,200 字内更准` | `Keep within 1,200 characters for best results` |
| `recipeEntry.footer.duplicateActive` | `这份菜谱已在整理中` | `Already organizing this recipe` |
| `recipeEntry.footer.duplicateFailed` | `已有相同原文待重试` | `Same recipe is waiting to retry` |

---

## 六、工程登记、单测与验收标准

1. **Xcode 工程登记**：将新建的 `RecipeSourceValidation.swift`（以及若拆出的页脚视图文件）注册到 `YouPu.xcodeproj/project.pbxproj` 的 `YouPu` target Sources。
2. **文件规范**：所有修改/新增文件 ≤ 800 行，具备完整 GEB L3 文件头注释，同步更新 `Features/RecipeEntry/AGENTS.md`。
3. **单元测试（`YouPuTests.swift`）**：
   - 覆盖 `RecipeSourceValidation` 边界（0 字、2 字、3 字、1,200 字、1,201 字、空白折叠去重）；
   - 覆盖 `RecipeGenerationCoordinator` 重复原文拦截（活跃队列重复、失败队列重复、`replacingFailedTaskID` 排除自身放行）；
   - 覆盖新增本地化词条存在性断言；
   - 复用默认 DerivedData 运行 `xcodebuild test`，确保全量编译通过且定向单测 `TEST SUCCEEDED`。
