<!--
[INPUT]: 依赖入谱队列的正文与落库时间、墨晕 Shader 和项目贴纸组件。
[OUTPUT]: 定义整理卡的双层盘面、30 fps 花纹时钟、落库交接和待掌勺贴纸。
[POS]: 菜谱库入谱状态卡的产品与交互规格。
[PROTOCOL]: Update this header on change, then check AGENTS.md
-->
# 菜谱库「入谱整理实时状态卡」产品与交互 Spec

> 状态：设计定稿，任务拆解完成，待派发 Codex 执行 ｜ 日期：2026-12-04
> 分工：**Codex 按 T1 → T2 → T3 分阶段实现与单测，Gemini 负责逐阶段代码审查、真机/构建验收与细节微调**
> 交互参考原型：[ink-bloom-plates-concept-b.html](../designs/recipe-organizing-card/ink-bloom-plates-concept-b.html)
> 盘面资源位于 `YouPu/Resources/Assets.xcassets/RecipePlateArtwork/`。素盘、透明花纹和成品盘图均使用 1254×1254 RGBA 画布。
> 关联代码：`RecipeEntryView.swift`、`RecipeGenerationCoordinator.swift`、`DeepSeekAIClient.swift`、`RecipeLibraryView.swift`

---

## 1. 背景与核心目标

解决当前「入谱」提交后的三大体验断点：
1. **消除前台黑洞**：用户在「入谱」页点确认后，菜谱库立即承接 `generation.isActive`，即使原本是空菜谱库也能立刻看到新菜谱落位整理，避免重复提交；
2. **统一画廊美学**：抛弃割裂的“系统警告横条（黑按钮 + 红垃圾桶）”和“千篇一律的竹蒸笼占位图”，用与 `RecipeLibraryRowCard` 100% 同构的**现代手绘釉下彩瓷盘卡片**承接「整理中 → 整理完毕（待掌勺）→ 整理失败（原地停笔）」全生命周期；
3. **真实流式反馈 + 优雅容错**：接入现有 DeepSeek 流式响应，实时提取语义进度与菜名显影；多道并发支持**成功往下抽牌**与**失败批量重试**，全程只占列表顶部 1 张卡片高度，不弹额外底部队列 Sheet。

---

## 2. 视觉与 Shader 规范

### 2.1 卡片骨架（与 `RecipeLibraryRowCard` 100% 同构）
* **容器**：纯白 `QiShiColor.surfaceRaised`（`#FFFFFF`）、圆角 `20pt`、`0.5pt` `QiShiColor.borderSubtle` 描边、`surfaceFloating` 柔影；列表内横向边距与间距与常规菜谱卡完全一致。
* **左侧盘子舞台**：`136×136pt`，向上破框 `-22pt ~ -44pt`（对齐 `RecipeLibraryRowCard`）。素盘与成品图共用 `StickerView` 的模切白边、柔影和缓存。
* **1 + N 盘面配置**：
  * `Bases/` 保存按器型复用的素盘。锦鲤和柠檬共用 `RecipeOrganizingPlateVesselRound`。素盘位于时钟和 Shader 外。
  * `Patterns/` 保存透明花纹。花纹与对应素盘的画布对齐，居中叠放。边长为 `side / (1 + 2 * StickerStyle.paddingFraction)`。
  * `Composites/` 保存成品整盘图，供正式卡、详情页和食记共用。
  * `RecipeOrganizingPlateCatalog.plate(for:)` 按菜谱 UUID 做 FNV-1a 映射。`assetName(for:)` 继续返回成品图名。

### 2.2 透明花纹墨晕

* `inkBloomReveal` 只作用于透明花纹。透明像素和零扩散量直接返回透明色。扩散量与显色量均达到 0.995 时直接返回花纹原色。
* 4 层 fBM 扰动盘心向外的羽化前沿。花纹透明度等于原透明度乘以 `wash`，未显露处透出素盘。
* 思考期保留 34% 原色并混入暖白。正文期按显色量过渡到原彩，湿边轻微压深。Shader 输出预乘色。
* 花纹时钟最多每秒更新 30 次。切出菜谱库、退后台或开启「减少动态效果」时暂停。
* 「减少动态效果」下，思考期固定为 `(0.38, 0)`，正文期固定为 `(0.62, 0.72)`，落库直接显示满色。
* 失败时只显示静态素盘。正式卡只使用成品整盘图和弧形「待掌勺」贴纸。

---

## 3. 信息层级与流式数据展示

### 3.1 整理中态（纯展示，点击不弹底部 Sheet）
| 区域 | 内容规范 | 动效与规则 |
| :--- | :--- | :--- |
| **左侧盘子** | 静态盘底 + `inkBloomReveal` 中心墨晕显色 | 盘内景物静止；仅墨晕由盘心平滑向外由浅到深漫开 |
| **主标题** | 初始固定为 **`新菜谱整理中`**；流式扫出完整 `"name"` 后切换为**真实菜名**（如 `葱爆牛肉`） | 拿到菜名时柔焦渐显（`blur` 收清 + `opacity` 淡入，`Reduce Motion` 下直接切换） |
| **中间副文本** | **流式语义摘要（绝不展示原始 JSON）**：由 `RecipeStreamProgressParser` 从 `.contentDelta` 增量提取自然中文进度，如：`正在理解原文食材与做法…` → `识别食材：嫩牛肉、大葱…` → `整理备菜：…` → `整理步骤：…` → `正在校验用量与步骤顺序…` | 每次语义片段更新时轻柔上滑淡入（单行截断）；完成落库后收起 |
| **底部状态轻语** | 全程固定保持 **`● 正在识别食谱`**（带柔和呼吸胡桃棕圆点） | 文案全程不变，避免与中间流式摘要语义打架 |
| **多道计数胶囊** | 仅当活跃队列 `> 1` 时，在右下角显示 `当前序号 / 总数`（如 `1 / 3`），同时卡片底部露出 1–2 层微缩白卡叠边 | 复用 `RunningTimerCapsuleSlot` 同源叠卡语言 |
| **交互限制** | **整理中卡片不可点击，不弹出底部「整理队列」Sheet**，无按压缩放态 | 保持画廊极简克制 |

### 3.2 前端自主墨晕时钟

* **思考期**。以队首的 `startedAt` 计算经过时间 `t`，负值按零处理。基础扩散量 `base = 0.12 + 0.72 × (1 − exp(−t / 48))`。0、20、30、45 秒分别约为 12%、36.5%、45.5%、55.8%，长期趋近 84%。`chroma` 固定为 0。
* **正文输出期**。协调器在收到首个非空 `.contentDelta` 时记录 `contentStartedAt`，收到 `.reset` 时清空。前端计算正文经过时间 `u`，负值按零处理。`spread = base + (0.90 − base) × (1 − exp(−u / 8))`，`chroma = 0.92 × (1 − exp(−u / 4.5))`。切换瞬间两项连续。流式分片频率与语义进度只影响流式数据，Shader 的两个输入由时钟计算。
* **落库收尾**。取 `completedAt` 时的扩散量和显色量为起点，在 1.25 秒内推至 `(1, 1)`。扩散用三次减速曲线并提前达到 1，显色用 smoothstep。菜谱库读取完成后切入正式卡。
* 切回菜谱库时按实际经过时间计算。下一道成为队首时获得新的扩散起始时间，正文时间仍取该任务收到首个非空正文的时刻。没有语义摘要时，思考提示在第 7 秒和第 15 秒切换，共三句。

---

## 4. 全场景交互规格

### 4.1 整理成功（单道 vs 多道）
1. **仅 1 道食谱在整理**：
   * 墨晕在 `1.25s` 内漫满 `100%` 后，**原地直接转为正式菜谱卡**（零位移跳变）；
   * 流式摘要与底部 `● 正在识别食谱` 隐去，平滑显现元数据胶囊（用时 · 难度）与右下角 `+ 灶单` 按钮；
   * 满色静态盘沿右下 4–5 点钟圆弧轻落完结态标记（见 4.2）。
2. **多道食谱在整理（叠卡往下抽牌）**：
   * 当队列中某一道率先整理完成并漫满 `100%` 时，该道满色成菜卡片从顶部叠卡堆**下方顺滑抽出**（向下位移 + 缩放回正动画），落位到下方真实菜谱列表的第 1 位；
   * 顶部叠卡自动更新计数与叠边数量（如 `1/3 → 2/3`），切换至下一只盘子，按该任务的正文时间计算当前显色，直至最后一道原地落定。

### 4.2 整理完毕后的「未拍实拍图」空盘形态（已定稿：方案 1）
* **保留满色静态盘**：同菜谱在首页卡片与详情页 Hero 共用 `RecipeOrganizingPlateCatalog.assetName(for: recipeID)` 映射的满色静态盘（首期为 `RecipeOrganizingPlateKoi`）；
* **盘沿完结标记（锁定方案 1）**：
  * 在满色静态盘右下，用 `StickerView` 的 `.labelDieCut` 外观沿盘缘绘制「待掌勺」。136 pt 盘面使用最多 11 pt 的半粗文字和 4 pt 模切边。
  * 本期不做胡桃木筷备选方案。
* **拍菜上桌闭环**：用户亲手做菜拍照抠图摆盘保存后，真实菜品贴纸替换空盘，「待掌勺」贴纸自动消失。

### 4.3 整理失败（单道 vs 多道）
1. **仅 1 道食谱整理失败（原地停笔）**：
   * 左侧盘子退回并静止为**素白瓷盘**，**不显示「待掌勺」贴纸**；
   * 主标题固定为干净的 **`未能完成整理`**（不拼数量后缀，右侧预留安全边距避免与 `···` 重叠）；
   * 中间一行温和展示真实失败原因（由 `task.lastErrorKey` 映射：`网络中断，原文已保留` / `请先在设置中配置 API Key` / `原文信息不足，可编辑后重试` / `请求超时，原文已保留`）；
   * 右下角复用 `+ 灶单` 同一胶囊位置，展示**单一对症主按钮**（网络/超时/中断 → `↻ 重试`；信息不足/校验失败 → `编辑原文`；未配置 Key → `去设置`）；
   * 右上角放置极淡 **`···`** 菜单，收纳低频操作（`编辑原文` / `放弃此次入谱`，删除前需二次确认或安全撤回），画廊正面不出现红色垃圾桶。
2. **多道食谱都整理失败**：
   * 顶部叠卡只占一张卡的高度。底部露出的叠边提示还有失败任务，正面显示队首任务和失败原因。
   * 主操作为重试时，按钮显示 **`↻ 全部重试`**。点击后，可恢复的失败和中断任务按创建时间加入同一会话。有运行中的会话时，任务追加到当前队列。
   * 任务入队后，整叠直接切回整理中状态。`编辑原文`、`去设置`和右上角 `···` 仍按队首任务提供对应操作。

### 4.4 空菜谱库与跨分类可见性
* **空菜谱库冷启动**：`RecipeLibraryView.showsLibraryControls` 需将 `generation.isActive` 纳入条件；提交首道菜返回菜谱库时，空态插画与虚线箭头立刻让位给顶部状态卡。
* **跨分类可见**：无论用户当前选中「全部」还是任意子分类 Tab（如「主食」「肉类」），顶部整理中/失败状态卡始终可见，不被分类筛选隐藏。

---

## 5. 状态机图

### 5.1 单道食谱整理生命周期状态机

```mermaid
stateDiagram-v2
    [*] --> Idle : "用户在「入谱」页编辑"
    Idle --> Waiting : "点击确认提交\n持久化 TaskRecord"

    state "整理中（纯展示 · 不可点弹 Sheet）" as Organizing {
        Waiting : "思考期（扩散从 12% 开始）\n淡彩墨晕 · 新菜谱整理中"
        StreamingUnnamed : "流式识读\n墨晕继续扩散并缓慢显色 · 流式食材摘要"
        StreamingNamed : "已出真名\n主标题柔焦显影菜名 · 流式步骤摘要"
        CompletingFill : "落库满色 (1.25s → 100%)\n顺滑漫满盘沿 · 无釉面微光"

        Waiting --> StreamingUnnamed : "收到首个非空正文"
        StreamingUnnamed --> StreamingNamed : "流式扫出 name 字段"
        StreamingNamed --> CompletingFill : "Recipe 校验并写入仓库"
        Waiting --> CompletingFill : "无正文分片时直接落库"
        StreamingUnnamed --> CompletingFill : "极快完成直达落库"
    }

    CompletingFill --> SettledEmptyPlate : "100% 静止满色盘\n落上「待掌勺」贴纸"
    SettledEmptyPlate --> PlatedRealDish : "用户做菜拍照摆盘\n真菜取代空盘并移除贴纸"
    PlatedRealDish --> [*]

    Organizing --> FailedBisque : "网络错误 / 超时 / 校验失败 / 系统中断\n盘面退回静止素白瓷盘（无待掌勺贴纸）"

    state "失败原地停笔（单道）" as FailedBisque {
        [*] --> ShowingReason : "标题：未能完成整理\n显示 lastErrorKey 原因"
    }

    FailedBisque --> Waiting : "点击「↻ 重试」\n原地重新开始墨晕"
    FailedBisque --> Idle : "点击「编辑原文」\n回填原文至入谱页"
    FailedBisque --> [*] : "「···」→ 放弃此次入谱"
```

### 5.2 顶部叠卡容器（多道抽牌与批量重试）状态机

```mermaid
stateDiagram-v2
    [*] --> Hidden : "无活跃任务且无失败任务"

    Hidden --> SingleOrganizing : "提交第 1 道食谱"
    SingleOrganizing --> MultiOrganizingDeck : "整理期间再提交新食谱"

    SingleOrganizing --> Hidden : "成功：原地转为正式菜谱卡（待掌勺）"
    SingleOrganizing --> SingleFailed : "失败：原地停笔为素白瓷盘卡"

    state "多道整理叠卡（仅占 1 卡高度）" as MultiOrganizingDeck {
        [*] --> RunningTop : "展示当前最前任务 + 计数 1/N"
        RunningTop --> DrawingOutCard : "某道完成 → 100% 满色"
        DrawingOutCard --> RunningTop : "成菜卡向下抽出落入下方列表\n上方切下一只盘子继续 (剩余 > 1)"
    }

    MultiOrganizingDeck --> SingleOrganizing : "抽出后仅剩最后 1 道"
    MultiOrganizingDeck --> MultiFailedDeck : "队列结束且 ≥ 2 道失败"
    MultiOrganizingDeck --> SingleFailed : "队列结束且仅 1 道失败"

    SingleFailed --> SingleOrganizing : "点击「↻ 重试」"
    SingleFailed --> Hidden : "「···」→ 放弃"

    state "多道失败叠卡" as MultiFailedDeck
    MultiFailedDeck --> MultiOrganizingDeck : "点击「↻ 全部重试」"
    MultiFailedDeck --> MultiFailedDeck : "放弃当前任务后仍有多道失败"
    MultiFailedDeck --> SingleFailed : "放弃当前任务后仅剩一道失败"
```

---

## 6. 分阶段任务拆解（Codex 执行 · Gemini 验收）

> 执行顺序：**T1 →（Gemini 验收）→ T2 →（Gemini 验收）→ T3 →（Gemini 终验与微调）**。
> 遵守 `youpu-mobilesam/AGENTS.md`：复用现有 DerivedData 与 SwiftPM 缓存，不清理缓存，不触发 PhosphorSwift 冷编译；所有修改文件需保持 ≤ 800 行并同步 L3 契约头。

### T1 · AI 流式增量解析与 Coordinator 队列状态层（Codex）
* **目标**：提供流式菜名、流式语义摘要、单条重试和单条删除。
* **涉及文件**：
  * `Core/AI/AIService.swift`、`Core/AI/DeepSeekAIClient.swift`：为 `RecipeSnapshotGenerating` 补齐 `streamDraft(snapshot:)`，复用 `streamDraft`。
  * `Features/RecipeEntry/RecipeStreamProgressParser.swift`（新增）：轻量纯 Swift 增量扫描器，从 `.contentDelta` 提取 `name`、已识别 `ingredients` 名称、当前 `preparation`/`steps` 标题，输出自然中文摘要（绝不透出 JSON）。现有解析测试仍覆盖旧锚点，盘面渲染独立计时。
  * `Features/RecipeEntry/RecipeGenerationCoordinator.swift`：改为消费流式事件；暴露可观测 `activeTasks`（含 `id`、`recipeID`、`resolvedName`、`streamingSummary`、`startedAt`、`contentStartedAt`）与 `failedTasks`（含 `id`、`recipeID`、`lastErrorKey`、`sourceText`）；提供 `retryTask(id:)` 和 `retryAllFailedTasks()`，把重试任务追加到当前队列；`deleteTask(id:)` 放弃单条任务。
  * `YouPuTests/YouPuTests.swift` 覆盖流式解析、队列更新、单条重试和删除。`YouPuTests/RecipeEditingTests.swift` 覆盖首个正文时间的记录与清空，以及两阶段墨晕。
* **Gemini 验收点**：定向单测全绿、零破坏现有后台任务恢复逻辑、增量解析器无阻塞主线程风险。

### T2 · Metal 墨晕 Shader 与状态卡独立组件（Codex）
* **目标**：交付可独立预览、零盘内景物动画、带右下「待掌勺」贴纸的完整卡片组件。
* **涉及文件**：
  * `Features/RecipeLibrary/InkBloom.metal`用 4 层 fBM 显露透明花纹，支持独立的扩散量与显色量。
  * `Features/RecipeLibrary/RecipeOrganizingPlateCatalog.swift`按菜谱 UUID 映射成品、素盘和花纹。
  * `Features/RecipeLibrary/RecipeOrganizingCardView.swift` 提供双层盘面、30 fps 花纹时钟及卡片布局。
    * 与 `RecipeLibraryRowCard` 100% 同构（`20pt` 圆角、`0.5pt` 描边、`surfaceFloating` 柔影、左侧 `136×136` 破框盘子 + `.dieCut` 白边）；
    * 整理态：纯展示（**不可点弹底部 Sheet、无右侧扫光**），主标题柔焦显影、中间流式语义摘要上滑淡入、底部固定 `● 正在识别食谱`、多道叠卡边缘 + `1 / N` 计数；
    * 完结态静态盘组件：`RecipeEmptyPlateArtworkView`（满色静态盘 + 右下 4–5 点钟模切文字贴纸「待掌勺」）；
    * 失败态：静止素白瓷盘（**无「待掌勺」贴纸**）、干净标题 `未能完成整理`（不带数量后缀、右侧留安全边距防与 `···` 重叠）、具体失败原因、右下单一对症按钮（`↻ 重试` / `↻ 全部重试` / `编辑原文` / `去设置`）、右上 `···` 菜单（编辑原文 / 放弃此次入谱）、多道失败时通过叠边提示剩余任务，点击「全部重试」后切回整理中。
* **Gemini 验收点**：Metal 编译通过、SwiftUI Preview 视觉与参数对照原型无偏差、`TimelineView` 在非活跃或 Reduce Motion 下暂停。失败态与正式卡卸载花纹时钟。

### T3 · 菜谱库接入、抽牌动效、空盘替换与联调（Codex）
* **目标**：将状态卡与空盘正式接入菜谱库与详情页，完成全链路闭环。
* **涉及文件**：
  * `Features/RecipeLibrary/RecipeLibraryView.swift`：
    * `showsLibraryControls` 纳入 `generation.isActive`（拯救空菜谱库冷启动），且顶部状态卡跨分类始终可见；
    * 挂载 `RecipeOrganizingCardView`，实现**单道成功原地落定**与**多道成功成菜卡向下抽出落入列表、上方切下一盘继续**；
    * 在 `RecipeArtworkView` 中使用 `RecipeEmptyPlateArtworkView`（满色静态 `RecipeOrganizingPlateKoi` + 「待掌勺」贴纸）；
    * 移除旧 `RecipeUnfinishedTaskCard`；
    * 对接「编辑原文」（回填至 `RecipeEntryView`）与「去设置」跳转路由。
  * `Features/RecipeEntry/RecipeEntryView.swift` & `App/RootView.swift` / `App/RootOverlays.swift`：支持传入初始原文（用于失败卡点击「编辑原文」回填）。
  * `Resources/Localizable.xcstrings`：补齐中英文词条（`新菜谱整理中`、`正在识别食谱`、`未能完成整理`、`待掌勺`、`编辑原文`、`去设置`、`放弃此次入谱` 等）。
  * `YouPuTests/YouPuTests.swift`：补齐词条完整性与空态/失败态逻辑单测。
* **Gemini 终验与微调**：完整构建 + 定向测试全绿、逐项核对第 7 节验收清单、检查 `RecipeLibraryView.swift` 行数与死代码清理、同步 GEB 文档。

---

## 7. 验收标准

- [ ] **视觉与 Shader**：盘内景物完全静止、无完成釉面微光、右侧卡片无斜向扫光；墨水从盘心有机渗化晕开、由浅入深，完成时 `1.25s` 顺滑漫满 `100%`。
- [ ] **流式展示**：主标题从 `新菜谱整理中` 柔焦显影为流式真名；中间行实时滚动干净中文语义摘要（无原始 JSON）；底部固定 `● 正在识别食谱`。
- [ ] **交互纪律**：整理中点击卡片不弹任何 Sheet；单道成功原地落定为「待掌勺」满色静态盘；多道成功从叠卡下方抽出成菜卡、上方继续整理。
- [ ] **失败体验**：失败态左侧为静止素白瓷盘（无「待掌勺」贴纸），标题固定 `未能完成整理`（无重叠），展示具体失败原因与对症主按钮，`···` 收纳编辑与放弃；多道失败时保留叠边，点击 `↻ 全部重试` 后切回整理叠卡。
- [ ] **空态与性能**：空菜谱库提交首道菜立即隐藏空态引导并展示状态卡；切 Tab / 退后台 / `Reduce Motion` 下花纹时钟暂停；三张盘面资源均可加载，相关单测通过。
