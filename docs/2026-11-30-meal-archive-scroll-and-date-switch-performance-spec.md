# 食记页滑动流畅度与切日加载性能优化 Spec

日期：2026-11-30  
状态：已实施

## 1. 背景与问题诊断

在单日 22 条食记、连续两日共 44 条食记的真实使用场景下，食记页（`MealArchiveCanvas`）出现两类可感知的性能退化：

1. **列表滑动掉帧 / 卡顿**：快速滚动跨过瀑布流虚拟化窗口步进，或触底加载第 2 页时，主线程出现明显阻塞与画面抖动。
2. **切换日期必现 loading 且耗时明显**：即使在刚刚浏览过的两天之间来回切换，依然先白屏转圈（`ProgressView`），并等待较长时间才出图。

### 1.1 根因定位汇总

| 现象 | 根因 | 涉及代码 | 性能影响量化 |
| --- | --- | --- | --- |
| 滑动掉帧（主因） | `StickerView.renderedBacking()` 在 SwiftUI `body` 求值阶段**同步在主线程**执行 `ImageRenderer.cgImage` + `DieCutStickerRenderer.renderBacking`（3 遍二维欧氏距离变换 EDT + 模糊合成）。 | [StickerView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/PhotoCapture/StickerView.swift#L716-L756)<br>[MealArchiveView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveView.swift#L310-L352) | 每滚动半屏（`viewportHeight / 2`）一次性挂载 4~6 张新卡片，未命中缓存的标签集中阻塞主线程。 |
| 翻页卡顿 | `fetchPage` 处于 `@MainActor`，对本页每条食记循环调用 `refreshMealRevision(id:)`，同步触发 `currentRevision`、`initialRevision`、`edits` 及每条 `edit.baseSnapshotID` 的查询与全量 JSON 解码。 | [MealArchiveViewModel.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveViewModel.swift#L326-L350)<br>[MealPhotoStore+RevisionsAndPlating.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Data/MealPhotoStore+RevisionsAndPlating.swift#L297-L322) | 单页 12 条触发 36~48 次主线程 SwiftData 同步查询与 20+ 次详情专用 JSON 解码。 |
| 滚动轻度跳动 | `estimatedHeight` 按固定 `+ 24pt` 估算标签高度，与 `MealNameSticker` 旋转后的实测高度存在偏差，新卡片滚入后触发 `heights` 更新与整页坐标重算。 | [MealArchiveView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveView.swift#L137-L140)<br>[QiShiMasonryGrid.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/DesignSystem/Components/QiShiMasonryGrid.swift#L142-L154) | 新挂载卡片持续触发瀑布流布局重排。 |
| 切日必白屏转圈 | 切日时 `MealArchiveViewModel.load(date:)` 无条件执行 `if !sameDay { photos = [] }` 与 `isLoading = true`，直接命中全屏 `ProgressView()`；且每次切日都在主线程全表扫 `recordedDates()`。 | [MealArchiveViewModel.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveViewModel.swift#L284-L301)<br>[MealPhotoStore.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Data/MealPhotoStore.swift#L300) | 即使切回刚看过的日期也会清空视图并全屏转圈。 |
| 切日 loading 耗时久 | 列表图请求 `900px`，被 `QiShiImagePipeline` 分档对齐到 `1024px`（单张 RGBA 约 4 MB）。80 MB `NSCache` 上限仅容约 20 张图，两日 44 张图（~176 MB）导致来回切日时缓存被反复淘汰，且 `photoPage` 阻塞等待整页 12 张图全部解码完成后才返回。 | [MealPhotoStore.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Data/MealPhotoStore.swift#L322-L356)<br>[QiShiImagePipeline.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Imaging/QiShiImagePipeline.swift#L25-L40) | 双日切换频繁回盘解码，叠加全表扫与 N+1 查询，形成肉眼可见的 loading 延迟。 |

---

## 2. 优化目标与范围

### 2.1 目标

1. **滑动丝滑**：在单日 ≥ 30 条食记场景下，上下快速滑动及触底翻页无明显掉帧，主线程不再出现同步 EDT 计算与 N+1 数据库阻塞。
2. **切日秒开**：在近期浏览过的日期（尤其是连续多日、每日常规 20+ 条）之间来回切换时，**0 白屏、0 全屏转圈**，直接命中内存缓存与图片缓存；首次切入未缓存日期时，loading 耗时显著缩短。
3. **画质与功能零退化**：列表卡片清晰度满足 3x 视网膜屏需求；进入食记详情页仍展示高清图、完整营养快照与编辑记录；拍摄落位动画、删除、换盘、编辑改名、重置等写操作数据严格一致。

### 2.2 本版范围

- **P0-1**：`StickerView` 文字贴纸底图后台异步渲染与任务取消；优化 `MealArchiveCanvas` 标签预估高度。
- **P0-2**：食记列表图与详情图分档降采样（列表 `640px` / 详情按需 `1024px`）。
- **P0-3**：剥离列表分页链路中的详情专用 `refreshMealRevision(id:)` 全量查询，改为单次轻量投影；`recordedDates()` 改为按需刷新而非每次切日全表扫描。
- **P1-4**：`MealArchiveViewModel` 增加按日有界快照缓存（LRU），实现切日无闪烁切换与后台静默校准。

### 2.3 本版不包含

- 改动 `QiShiMasonryGrid` 的最短列优先排列策略或视口虚拟化核心算法。
- 改造食物主体离线贴纸生成管线（`StickerImageRenderer` / MobileSAM 抠图流程）。
- 引入磁盘级二级缩略图缓存（先通过 `640px` 降采样 + 现有 `QiShiImagePipeline` 内存缓存解决核心瓶颈；若后续单日百条级数据再评估磁盘缩略图）。
- 修改 `MealRecord` 的 SwiftData Schema（无需数据迁移）。

---

## 3. 分项实施方案

### 3.1 P0-1：文字贴纸底图异步化与预估高度校准

#### 3.1.1 问题机制
当前 `StickerView.body` 直接调用 `renderedBacking()`，当 `StickerBackingCache` 未命中时，在主线程同步执行：
1. `ImageRenderer(content:).cgImage`（必须在 `@MainActor` 执行，但单次光栅化小尺寸文字耗时极短，通常 < 1 ms）；
2. `DieCutStickerRenderer.renderBacking(_:pixelScale:appearance:)`（CPU 密集型，包含 3 次全像素二维 EDT 与阴影卷积，耗时数毫秒至十余毫秒）。

#### 3.1.2 设计方案
1. **同步快路径 + 异步计算路径（[StickerView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/PhotoCapture/StickerView.swift)）**：
   - 将缓存查询拆分为纯同步只读方法 `cachedBacking(forKey:)`，在 `body` 中直接读取；**命中缓存时首帧同步出图，零闪烁**。
   - 未命中缓存时：
     - 首帧先渲染 `content` 前景（不阻塞主线程，保持布局尺寸完全一致）；
     - 通过 `.task(id: backingCacheKey)` 启动异步任务：
       1. 在 `@MainActor` 快速执行 `ImageRenderer.cgImage` 获取源 `CGImage`（`Sendable`）；
       2. 检查 `Task.isCancelled`（快速滚出视口的卡片立即中止，不浪费 CPU）；
       3. 通过 `Task.detached(priority: .userInitiated)` 在后台线程执行 `DieCutStickerRenderer.renderBacking(source, pixelScale: scale, appearance: appearance)`；
       4. 再次检查 `Task.isCancelled`，构造 `UIImage` 写入 `StickerBackingCache.shared`，并回写 `@State private var asyncBacking: UIImage?` 触发当前贴纸局部刷新（配合轻量淡入或不带布局变化的透明度过渡）。
   - **并发去重**：在 `StickerBackingCache` 中增加按 `fullKey` 的 in-flight 任务合并（参考 `QiShiImagePipeline` 的 `inFlight` 锁模式），避免相同文案（如多个 `"analyzing"` / `"retry"` / 同名餐品）同时触发重复 EDT 计算。
   - **内存边界**：保留 `StickerBackingCache.countLimit = 128`，补充 `totalCostLimit`（如 `16 * 1024 * 1024`，16 MB），并在收到 `didReceiveMemoryWarningNotification` 时清空缓存。

2. **收窄瀑布流高度估算误差（[MealArchiveView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveView.swift)）**：
   - 卡片结构为 `VStack(spacing: -20)` + `MealNameSticker`（文字高度 ~20pt + 上下 padding `24pt` + 旋转余量 ~10pt），净增量约 `34~44pt`（原估算固定 `+ 24`）。
   - 将 `estimatedHeight` 调整为按餐名长度与旋转角粗算：单行餐名估算 `+ 38pt`，超过单列宽度预估两行的餐名估算 `+ 58pt`，显著减少滚入视口后的高度回写次数与重排幅度。

---

### 3.2 P0-2：列表图与详情图分档降采样

#### 3.2.1 像素档位计算
- 双列瀑布流单列宽约 `170pt`（以 iPhone 390pt~430pt 屏宽扣减边距与列间距计算），`@3x` 物理像素为 `510px`。
- `QiShiImagePipeline.pixelBuckets = [320, 640, 1024, 1600]` 已内置 **`640`** 档位，完全覆盖 3x 列表清晰度需求。
- 内存对比：
  - 原 `900px` → 对齐 `1024px`：单张约 `1024 × 1024 × 4 ≈ 4.0 MB`，80 MB 缓存仅容 **~20 张**。
  - 新 `640px` → 对齐 `640px`：单张约 `640 × 640 × 4 ≈ 1.56 MB`，80 MB 缓存可容 **~51 张**（覆盖双日 44 条完整不淘汰）。

#### 3.2.2 设计方案
1. **列表降采样上限下调（[MealPhotoStore.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Data/MealPhotoStore.swift)）**：
   - 将 `mealDisplayMaxPixelDimension` 拆分为两个显式常量：
     - `mealListMaxPixelDimension: CGFloat = 640`（供 `photoPage` 使用）
     - `mealDetailMaxPixelDimension: CGFloat = 1024`（供详情页高清加载使用）
   - 在 `MealPhoto`（[MealPersistenceModels.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Data/MealPersistenceModels.swift)）中新增 `var displayImageURL: URL? = nil`，由 `photoPage` 填入 `display` 图片的本地文件路径，供详情页按需升清。

2. **详情页渐进式高清升级（[MealDetailView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealDetailView.swift)）**：
   - 详情页新增 `@State private var highResImage: UIImage?`。
   - 首帧渲染逻辑优先显示 `highResImage ?? photo.image`（保持转场动画与首帧零白屏）。
   - 添加 `.task(id: "\(id.uuidString)-\(photo?.imageVersion ?? "")")`：
     - 若 `photo?.displayImageURL` 非空，先同步查 `QiShiImagePipeline.shared.cachedImage(for: url, maxPixelDimension: 1024)`，命中则直接赋值；
     - 未命中则异步调用 `await QiShiImagePipeline.shared.load(url: url, maxPixelDimension: 1024)`，完成后在主线程更新 `highResImage`（不破坏已替换照片或贴纸过渡状态）。
   - 当 `imageVersion` 变化（如换盘、重拍、贴纸生成完毕）时自动重置并重新加载高清图。

3. **缓存失效一致性**：
   - 确认换盘、重拍、贴纸落盘更新 `display` 文件时，均调用 `QiShiImagePipeline.shared.invalidate(url:)`，同时清除 `640` 与 `1024` 两档缓存。

---

### 3.3 P0-3：列表分页加载链路瘦身

#### 3.3.1 剥离列表期的 `refreshMealRevision(id:)`
经核查，列表卡片（`MealArchiveCanvas`）仅消费每个食记的：
- `photo.image`、`photo.imageVersion`、`photo.stickerPending`
- 展示餐名（优先 `currentRevision` 的 `name`，其次 `initialInputs` 中的 `snapshot.name`）
- 识别状态（`isAnalyzing` / `failed`）

列表卡片**完全不消费** `nutritionSnapshots`（除 `name` 外的宏量/微量营养素）、`initialMealSummaries`、`initialMealSummaryDates`、`editChats`（历史多轮对话与 `before/after` 营养对比）。且 `MealDetailView.onAppear`（[MealDetailView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealDetailView.swift#L232)）已主动调用 `viewModel.refreshMealRevision(id: id)`。

#### 3.3.2 设计方案
1. **在 `MealPhotoStore.photoPage` 内单次投影列表展示摘要（[MealPhotoStore.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Data/MealPhotoStore.swift)）**：
   - 在已 fetch 出的 `pageRecords` 上直接提取轻量字段，避免回到 ViewModel 后再按 `id` 逐条二次查询 SwiftData：
     - **当前有效餐名**：若 `meal.currentSnapshotID` 存在，在 `meal.nutritionAnalyses` 中匹配对应记录，仅用轻量结构体 `private struct MealRevisionNameOnly: Decodable { let name: String }` 解码 `name`（跳过整个营养明细树解码）；若无则回退 `decodedSnapshot?.name`。
     - **识别失败/挂起标志**：在 `MealPhoto` 上新增轻量枚举或标志位（如 `var recognitionFailed: Bool = false`），直接根据 `meal.sourceKind`、`meal.imageRecognitionStatus` 或关联分析状态计算得出。
   - **彻底移除** `MealArchiveViewModel.fetchPage` 循环中的 `refreshMealRevision(id: photo.id)` 调用（[MealArchiveViewModel.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveViewModel.swift#L328)），以及循环内重复的 `recipeNutritionAnalysis(for:)` / `recognitionStatus(for:)` 单条查询。
   - 若用户正在进行中的内存态分析（`analysisTasks[photo.id] != nil`），保留现有优先逻辑，不被分页数据覆盖。

2. **精简 `recordedDates()` 调用时机（[MealArchiveViewModel.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/MealArchive/MealArchiveViewModel.swift) / [MealPhotoStore.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Core/Data/MealPhotoStore.swift)）**：
   - 在 `MealArchiveViewModel` 维护 `private var hasLoadedRecordedDates = false` 标记：
     - 首次启动加载时调用 `refreshRecordedDates()`；
     - 仅在发生**可能改变日期集合的写操作**（新增食记、删除食记、后台维护清理）时将其置脏并刷新；
     - **单纯切换日期浏览不再触发 `recordedDates()` 全表查询**。
   - 在 `MealPhotoStore.recordedDates()` 中为 `FetchDescriptor<MealRecord>` 设置 `propertiesToFetch = [\.mealDate]`，避免拉取整条 `MealRecord` 其余字段。

---

### 3.4 P1-4：按日有界快照缓存与无闪烁切日

#### 3.4.1 数据结构
在 `MealArchiveViewModel` 中引入按日缓存（Key 为 `calendar.startOfDay(for: date)` + `calendar.identifier` 构成的轻量 `DayCacheKey: Hashable`）：

```swift
private struct DayCacheEntry {
    var photos: [MealPhoto]
    var nextOffset: Int?
    var lastAccessedAt: ContinuousClock.Instant
}
```

- **容量上限**：`dayCacheLimit = 7`（保留最近访问的 7 天快照；超出时按 `lastAccessedAt` 淘汰最久未访问的一天）。
- **内存可控性**：`MealPhoto` 仅持有对已解码 `UIImage` 的引用（640px 档位下，单日 22 张图约 ~34 MB；7 天按实际访问天数动态占用，且收到内存警告时清空 `dayCache` 除当前选中日期外的条目）。

#### 3.4.2 切日加载流程（`load(date:calendar:)`）
1. 计算 `targetKey = DayCacheKey(dayStart: calendar.startOfDay(for: date), calendarID: calendar.identifier)`。
2. **命中按日缓存（非同一天切换）**：
   - 立即将 `photos = entry.photos`、`nextOffset = entry.nextOffset`，更新 `entry.lastAccessedAt = .now`；
   - **不置 `isLoading = true`**，界面 0 帧延迟直接渲染目标日期卡片；
   - 后台发起一次静默校验 `fetchPage(offset: 0, limit: max(pageSize, entry.photos.count), silent: true)`：
     - 若返回结果的 `id` 序列、`imageVersion`、`name`、`stickerPending`、`nextOffset` 与当前一致，不做无意义的状态写回（避免触发 SwiftUI 重绘）；
     - 若存在差异，平滑更新 `photos` 并回写 `dayCache[targetKey]`。
3. **未命中按日缓存（首次访问某日期）**：
   - 清空 `photos = []`，但不立即在 0ms 显示全屏 `ProgressView`：
     - 启动 `isLoading = true`，但在视图层或 ViewModel 层引入 `showsLoadingIndicator` 延迟门限（**120ms**），若本地 SwiftData + 图片解码在 120ms 内完成，则直接出图，避免“一闪而过的转圈”；超过 120ms 再显示 `ProgressView()`。
   - 加载成功后写入 `dayCache[targetKey]`。
4. **分页追加（`loadMore`）**：
   - 追加成功后同步更新 `dayCache[currentKey]` 的 `photos` 与 `nextOffset`，下次切回该日期时保留已加载页数（无需再重新触底加载第 2 页）。

#### 3.4.3 写操作缓存一致性契约
所有可能修改食记数据的入口必须同步维护 `dayCache`：

| 写操作 | 对 `dayCache` 的处理 |
| --- | --- |
| 新增食记（拍摄 / 从食谱导入） | 失效或更新对应 `mealDate` 的缓存条目，并刷新 `recordedDates` |
| 删除食记 | 从所有缓存条目中移除该 `id`（或失效对应日期缓存），并刷新 `recordedDates` |
| 贴纸生成完成 / 换盘 / 重拍更新图片 | 更新对应日期缓存中该 `id` 的 `MealPhoto` 或失效该日期缓存 |
| AI 识别完成 / 对话编辑改名 / 重置 | 更新对应日期缓存中该 `id` 的 `name` 与状态 |
| 收到 `UIApplication.didReceiveMemoryWarningNotification` | 清除非当前选中日期的所有 `dayCache` 条目 |

---

## 4. 实施顺序与风险控制

建议按依赖关系分 3 个独立可验证的阶段提交：

1. **阶段 1（滑动止血，P0-1 + P0-3）**：
   - 改造 `StickerView` 为异步 EDT + in-flight 去重 + 取消保护；校准 `MealArchiveCanvas` 标签预估高度；
   - 剥离 `fetchPage` 中的 `refreshMealRevision(id:)`，改为 `photoPage` 单次轻量投影；`recordedDates()` 改为按需刷新 + `propertiesToFetch`。
   - **风险点**：需确认列表中被用户编辑改名后的餐品，仍能正确显示最新 `currentRevision` 的 `name`，而非旧的 `initialInputs` 餐名。
2. **阶段 2（内存与切日解码减负，P0-2）**：
   - 列表降采样调整为 `640px`，`MealPhoto` 透传 `displayImageURL`；
   - `MealDetailView` 接入异步 `1024px` 升清。
   - **风险点**：确认拍摄落位动画（`landing`）及从列表点击进入详情页的共享转场（`matchedGeometryEffect` / `transitionImage`）不因 `highResImage` 异步替换产生尺寸跳动。
3. **阶段 3（切日零白屏，P1-4）**：
   - 实现 `MealArchiveViewModel` 按日 LRU 缓存与 120ms loading 防闪烁门限，补全所有写操作失效钩子。
   - **风险点**：快速连续点击日历条切日（A → B → C → A）时，须严格依赖 `loadGeneration` 丢弃过期异步任务，防止旧日期结果回写污染当前日期。

---

## 5. 验收标准（Acceptance Criteria）

### 5.1 量化性能验收（核心指标）

测试数据集：**连续 2 天，每天 22 条真实食记（含照片贴纸与中文长短餐名，共 44 条）**，真机或 Release 构建环境下使用 Instruments（Core Animation FPS + Time Profiler + Allocations）验证：

| 指标项 | 优化前基线 | 目标验收标准 | 验证方式 |
| --- | --- | --- | --- |
| 列表连续上下滑动帧率 | 明显掉帧（主线程同步 EDT 尖刺） | 60fps 设备稳定 ≥ 55 fps（120Hz ProMotion 设备无连续掉帧 hitch > 33ms） | Instruments Core Animation / SwiftUI 滚屏录屏 |
| 滑动期间主线程 EDT 耗时 | 主线程存在 `DieCutStickerRenderer.renderBacking` 同步调用栈 | Time Profiler 主线程调用栈中 `DieCutStickerRenderer.renderBacking` 占比为 **0%** | Instruments Time Profiler |
| 触底翻页（第 1 页 → 第 2 页）主线程耗时 | 36~48 次同步 SwiftData 查询 + 20+ 次 JSON 解码 | 单页加载不再调用 `refreshMealRevision(id:)`；主线程单次卡顿 < 16ms | Instruments + `StartupDiagnostics` 阶段日志 |
| 两天来回切换日期表现（缓存命中） | 每次切日先白屏显示 `ProgressView`，再等待回盘解码 | **0 白屏、0 转圈**，切日后 1 帧内（< 16ms）呈现目标日期卡片 | 真机/模拟器人工操作 + UI 测试断言 |
| 两天 44 张图图片缓存命中率 | 44 × 4 MB ≈ 176 MB > 80 MB，来回切换持续淘汰 | 44 × ~1.56 MB ≈ 69 MB < 80 MB；两天来回切换 3 轮后，第 2 轮起 `QiShiImagePipeline` 命中率 **100%**（无重复回盘解码） | 日志打点 / 单元测试 |
| 首次切入未缓存日期耗时 | 全表扫 `recordedDates` + 12 张 1024px 解码 + 12 次 `refreshMealRevision` | 较优化前整体耗时下降 ≥ 50%，且常规单页首次加载 < 200ms | `StartupDiagnostics` 阶段日志对比 |

### 5.2 功能与一致性验收

1. **视觉与交互一致**：
   - 文字贴纸在异步底图渲染完成后，模切白边、微翘阴影、旋转角度与优化前视觉完全一致；快速滚动后停下，当前可见区域所有标签底图均完整呈现，无缺失或错位。
   - 双列卡片图片在 `@3x` 屏幕上清晰无锯齿；进入 `MealDetailView` 后自动呈现 `1024px` 高清图，无闪烁或尺寸跳动。
2. **详情与编辑功能无回归**：
   - 进入任意食记详情页，营养明细、初始总结、历史编辑对话记录、继续追问编辑、重置食记功能均正常。
   - 在详情页通过对话修改餐名后返回食记页，该卡片标签立即显示修改后的新餐名；切到其他日期再切回，依然显示新餐名。
3. **写操作与缓存一致性**：
   - 在 A 日新拍/导入食记、删除食记、换盘后，切到 B 日再切回 A 日，列表内容与数据库完全一致，无已删卡片复活或旧图残留。
   - 快速连续点击日历条（如 0.5 秒内连点 4 个日期），最终停留在最后选中的日期，不会出现前一个日期数据覆盖当前页的竞态错乱。
4. **内存与无障碍**：
   - 模拟收到 `didReceiveMemoryWarningNotification` 后，非当前日期缓存与图片缓存正常释放，切回历史日期可自动重新加载不崩溃。
   - 开启无障碍大字号（`dynamicTypeSize.isAccessibilitySize == true`）降级为单列时，贴纸缓存键正确区分字号，排版无重叠。

### 5.3 自动化测试要求

新增或补充以下单元测试并全部通过：

1. **贴纸异步渲染与去重测试**：验证 `StickerBackingCache` 命中同步返回、未命中异步生成后写入缓存、并发相同 `cacheKey` 只触发一次渲染、内存警告触发清理。
2. **图片分档与缓存容量测试**：验证列表请求对齐 `640` 档位、详情请求对齐 `1024` 档位；44 张 640px 图片在 80 MB 上限内不发生全量淘汰。
3. **列表轻量加载测试**：验证 `MealArchiveViewModel.load` 与 `loadMore` 不触发 `initialRevision` / `edits` 查询，且正确展示 `currentRevision` 改名后的名称与识别失败态。
4. **按日缓存与竞态测试**：验证命中缓存切日不置空 `photos`、超过 7 天触发 LRU 淘汰、写操作（新增/删除/改名）正确失效或更新对应日期缓存、并发快速切日由 `loadGeneration` 保证只应用最新请求结果。
