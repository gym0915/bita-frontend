# 全站贴纸风格统一、选盘去贴纸与食谱「吃了」资源交付 Spec

日期：2026-11-26（v2 · 全站统一贴纸版）  
状态：已实施 · 待真机验收  
目标工程：`youpu-mobilesam/youpu/`  
关联文档：
- [贴纸系统重构（StickerSystem / .dieCut）Spec](2026-11-26-sticker-system-spec.md)
- [先保存贴纸，再按需装盘](2026-10-27-sticker-first-optional-plating.md)
- [食谱食记营养分析 Spec](2026-11-10-recipe-meal-nutrition-spec.md)
- [食记照片摆盘 Spec](2026-11-20-meal-photo-plating-spec.md)
- [通用双列瀑布流组件 Spec](2026-11-26-masonry-grid-component-spec.md)

---

## 1. 背景与核心设计决策

### 1.1 问题背景
1. **视觉割裂**：拍照后的食物主体经 Vision 提取后已渲染为 `.dieCut` 模切白边贴纸，但选盘合成图（`PlateImageComposer`）此前输出的是无白边裸盘 PNG，导致食谱与食记中“白边贴纸”与“裸盘实物”混排割裂。
2. **双轨维护冗余**：若仅在食记侧贴纸化而食谱侧保留裸盘，会引入“食谱裸盘 / 食记盘子贴纸”两套展示资产、跨页二次烘焙、额外状态标记以及选盘页双模式预览，架构复杂且增加维护成本。
3. **选盘页选项语义冗余**：全站统一贴纸风格后，选盘结果本身也是贴纸；选盘页再保留「贴纸（无盘子）」分类既造成心智歧义，又让选盘页职责不纯。

### 1.2 确立的产品与视觉宪法
1. **全站统一 `.dieCut` 模切贴纸风格**：
   - **食谱（列表 & 详情）**与**食记（画布 & 详情）**统一采用已落地的 `.dieCut` 模切贴纸体系（`StickerAppearance.foodDieCut`，详见 [贴纸系统重构 Spec](2026-11-26-sticker-system-spec.md)）。
   - 无论食物是否装盘，最终呈现均为“等宽极净暖白纸边 + 0.5pt 微切口 + 顶光短促暖褐底影”的实体模切贴纸。
2. **合成源头单点烘焙（Single Source of Truth）**：
   - 盘子贴纸化前移至 `PlateImageComposer` 出口统一完成。选盘确认保存的产物直接是 `.dieCut` 盘子贴纸 PNG，食谱与食记共用同一管线与同一套视觉标准。
   - **严禁双层白边与双层阴影**：已烘焙 `.dieCut` 贴纸不再二次描边，容器侧不再叠加额外 `qiShiShadow` 造成脏影。
3. **选盘页纯化为「纯器皿选盘 / 换盘」**：
   - 从 `PlatePickerView` 中彻底移除「贴纸」分类与 `PlateTemplate.none` 选项；
   - 选盘预览区统一实时展示 `.dieCut` 盘子贴纸效果，做到真正的所见即所得。
4. **不做存量旧数据迁移**：
   - 遵循 `AGENTS.md` 规范，不编写历史旧数据兼容或自动迁移代码；新拍照、新选盘与新写入链路按新规范生效。

---

## 2. 食谱点击「吃了」→ 食记完整资源交付清单

点击食谱详情页「吃了」按钮后，执行链为：
`RecipeDetailView.addMeal()` → `RecipeDetailViewModel.addToMealRecord()` → `SwiftDataMealPhotoStore.createRecipe(...)` → `RootView.onMealAdded(id)`。

食谱将以下 **四大类资源** 独立拷贝并交付给食记（**物理隔离，食记后续编辑、营养修订或换盘均不会反向修改原食谱**）：

### 2.1 结构化业务快照（`MealSnapshot` → `MealInitialInputRecord`）
以 `sourceKind = "recipe"`、初始状态 `status = "pending"` 写入 `MealRecord.initialInputs`：

| 字段 / 模块 | 来源（`Recipe`） | 用途与说明 |
| :--- | :--- | :--- |
| **来源追溯** | `id`、`name`、`updatedAt` | 写入 `source: .recipe`、`sourceRecipeID`、`sourceRecipeName`、`sourceRecipeUpdatedAt`，用于当日重复打卡检测（`hasRecipe`）与来源溯源。 |
| **菜品基础信息** | `name`、`category`、`emoji`、`cookingMethods` | 用于食记画布菜名贴纸（`MealNameSticker`）、食记详情标题及营养分析上下文。 |
| **份量信息** | `servings.stated`、`servings.estimatedPeople` | 写入 `recipeServingsText` 与 `recipeEstimatedPeople`；实际摄入字段 `consumedAmountText` / `consumedMultiplier` 初始为 `nil`。 |
| **食材快照** | `ingredients`（含 `uses` 用量） | 完整快照每个食材的 `name`、`category`、`emoji`、`isEstimated`、`sourceRecipeIngredientID`，并将各步骤用量拆为带唯一 `id` 的 `amounts` 数组（关联到对应步骤 `stepID`）。 |
| **步骤快照** | `preparation` + `orderedSteps` | 按 `phase = "preparation"`（备菜）与 `phase = "cooking"`（烹饪）顺序快照全部步骤详情，供食记营养分析估算吸油、调味与烹饪损耗。 |

### 2.2 图片资产交付（`RecipeImageStore` → 物理复制写入 `MealPhotoStore` 独立目录）
`addToMealRecord()` 从食谱读取以下 **5 个图片角色**（仅读取路径存在且可解码为有效 `UIImage` 的文件），以 `{mealID}-{uuid}.{role}` 命名独立落盘并记录到 `MealRecord.images`（不再交付冗余的 `sticker` 角色）：

| 食记图片角色 (`role`) | 来源（`Recipe` 字段） | 统一贴纸后的内容形态 | 交付给食记后的用途 |
| :--- | :--- | :--- | :--- |
| **`display`** | `recipe.imagePath` | **直接交付成品贴纸**：<br>• 若食谱已选盘：本身就是 `.dieCut` **盘子贴纸 PNG**；<br>• 若食谱未选盘但已拍照：本身就是 Vision `.dieCut` **主体贴纸 PNG**；<br>• 若食谱无图：不写入，食记列表自动回退占位图。 | **食记画布卡片与详情主展示图**。因为全站统一贴纸，直接原样复制即可，**零二次描边、零延迟、零转场跳变**。 |
| **`original`** | `recipe.originalImagePath` | 原始拍摄/导入照片 | 原始底图留档（不参与日常列表渲染）。 |
| **`foreground`** | `recipe.foregroundImagePath` | Vision 提取的透明前景图（与原图同坐标系） | **食记首次选盘的源图**：当食谱此前从未选过盘（缺少 `edible`）时，食记端基于此图 + 像素坐标框调用 MobileSAM 抠出食物。 |
| **`edible`** | `recipe.foodImagePath` | MobileSAM 抠出并居中补方的纯食物透明 PNG（仅当食谱曾做过选盘时存在） | **食记再次选盘的加速资产**：食记点调色盘时直接复用该 `edible`，**免重跑 MobileSAM，秒开选盘页**。 |
| **`crop`** | `recipe.croppedImagePath` | 裁剪工作图 | 工作图留档。 |

### 2.3 摆盘识别与当前摆盘状态（`MealRecognitionRecord` × 2）
仅当 `recipe.platableAnalysis != nil` 时，随食记创建同步写入两条识别记录（均关联食记本地复制后的 `foreground` 图片 ID 与 `promptVersion`）：

| 记录类型 (`kind`) | 写入内容 | 交付给食记后的作用 |
| :--- | :--- | :--- |
| **`objectPlating`** | `Recipe.PlatableAnalysis` 原始 JSON | 留存来源食谱的物体/摆盘分析原始快照。 |
| **`mealPhotoPlating`** | `MealPlatingRecord` JSON，包含：<br>• `recognition: ObjectRecognition`（`isPlatable`、`edible`、`subjectPoints`、`negativePoints`、`foregroundCoordinates` 像素框）<br>• `foregroundID`（指向食记本地 `foreground` 记录）<br>• `vesselID` ← `recipe.vesselID`<br>• `placement` ← `recipe.platePlacement`（`foodScale`、`offsetX`、`offsetY`、`plateAngle`） | **无缝继承可摆盘能力与当前摆盘参数**：<br>1. 食记打开详情后**无需重新调用 LLM 识别是否可摆盘**；<br>2. 点击调色盘按钮可直接还原来源食谱的盘子、角度、食物缩放与位移，继续微调或换盘。 |

### 2.4 点击「吃了」后的异步下游触发（`RootView.onMealAdded`）
1. **触发食谱营养分析**：调用 `mealArchive.startRecipeAnalysis(id: id)`，基于已交付的 `MealSnapshot`（食材与步骤）异步生成 v1 `MealNutritionSnapshot`，不依赖图片重识别。
2. **刷新食记画布**：调用 `mealArchive.load(date: calendarSelection)`，当日食记画布立即可见新加入的贴纸卡片。

### 2.5 交付链路收敛与「重新给食谱拍照」生命周期
1. **交付零二次烘焙**：`addToMealRecord()` 与 `createRecipe()` 无需对 `display` 做任何“裸盘转贴纸”二次加工——食谱交付什么 `display`，食记就展示什么 `display`，两页天然像素级一致。
2. **彻底收敛选盘侧 `sticker` 冗余资产与强校验（已确认）**：
   - `RecipeDetailViewModel.addToMealRecord()` 不再拷贝 `("sticker", recipe.visionStickerImagePath)`，消除未选盘时同一张 PNG 写两份以及已选盘时拷贝废弃旧贴纸的浪费；
   - `MealPhotoStore+RevisionsAndPlating.savePlating()` 不再把首次选盘前的旧 `display` 备份为 `role = "sticker"`；
   - `MealPhotoStore+RevisionsAndPlating.platingAssets()`、`MealArchiveViewModel.loadSavedPlating()`、`RecipeDetailViewModel.loadSavedPlating()` 解除对 `sticker` / `visionStickerImagePath` 文件的强校验，秒开选盘页仅依赖有效 `edible`；
   - `RecipeDetailViewModel.savePlating()` 保存选盘后，同步置空 `updated.visionStickerImagePath = nil` 并清理旧 `imagePath` 与旧 `visionStickerImagePath`（去重删除），不留孤儿文件；
   - **保留的正常用途**：`Recipe.visionStickerImagePath` 仅继续用于「刚给食谱拍完照 → 后台 `RecipeStickerCoordinator` 异步生成无盘贴纸 → 驱动 `RecipeDetailView` 淡入落位动画」链路。
3. **重新给食谱拍照（Re-photograph）的完整重置保障**：
   - 用户随时可在食谱详情重新拍照（`RecipeDetailViewModel.savePhoto`），无论该食谱此前是否选过盘：
     1. 原子写入新照片的 `original` / `cropped` / `foreground` / `imagePath`（初始前景或新无盘 `.dieCut` 贴纸）与 `visionStickerImagePath`；
     2. 完整重置摆盘状态：`platableAnalysis = nil`、`vesselID = nil`、`platePlacement = nil`、`foodImagePath = nil`；
     3. 清理旧照片全量文件（含旧的盘子贴纸 `imagePath`、旧 `foodImagePath` 等），取消旧 `stickerCoordinator` 与旧 `platableTask`，重新触发新图的贴纸落位与可摆盘识别；
     4. **与既有食记隔离**：此前已点「吃了」生成的历史食记不受食谱重拍影响；重拍后再次点「吃了」则按新图当前状态（未选盘则交付新无盘 `.dieCut` 贴纸，重选盘后则交付新盘子贴纸）独立创建新食记。
   - 食记详情本身同样支持重拍替换照片（`replacePlatingPhoto` / `replaceDisplayPhoto`），重置该条食记的摆盘状态并回到新图无盘贴纸。

---

## 3. 全站盘子贴纸化渲染方案

### 3.1 合成出口统一升级（`PlateImageComposer`）
涉及文件：`Features/PlatePicker/PlateImageComposer.swift`、`Features/PhotoCapture/StickerView.swift`

将 `PlateImageComposer.compose(_:selection:)` 的输出管线升级为：
1. **裸盘合成**：按现有几何在透明画布上绘制旋转后的盘子素材 + 居中/缩放/偏移后的食物及食物接触阴影（`foodContactShadow`）。
2. **四边紧致透明裁切（新增）**：
   - 扫描合成图 Alpha 通道（阈值 `alpha > 2`），提取非透明内容最小外接矩形 `contentBounds`（上下左右四边均裁切），彻底消除 45° 旋转画布（`sqrt(2)`）带来的多余透明留白。
3. **统一安全留白 + `.dieCut` 模切渲染**：
   - 复用 `StickerStyle.paddingFraction`（`0.14`，相对 `max(contentBounds.width, contentBounds.height)`）扩出安全透明画布；
   - 调用 `StickerImageRenderer.render(paddedCGImage, appearance: .foodDieCut)`（精确欧氏距离场 EDT），沿盘沿（含花边盘、不规则陶盘及越出盘沿的食物轮廓）生成统一厚度的极净暖白模切纸边、微切口与顶光短底影。
4. **PNG 编码输出**：
   - 直接输出标准透明 PNG，**不再写入 `plateReferenceSide` 元数据**（因为四边紧致裁切 + 统一 `paddingFraction` 已让旋转盘与正摆盘具有一致的容器视觉占比，无需 `LocalImageView` 再做画布放大补偿）。

### 3.2 展示端零双影检查
| 页面 / 组件 | 关键文件 | 检查与调整 |
| :--- | :--- | :--- |
| **食谱列表卡片** | `Features/RecipeLibrary/RecipeLibraryView.swift` (`RecipeArtworkView`) | `.card` 与 `.thumbnail` 的 `showsTransparentImageShadow` 已为 `false`，直接展示 `.dieCut` 盘子贴纸，无双层阴影。 |
| **食谱详情顶图** | `Features/RecipeDetail/RecipeDetailView.swift` (`detailHero`) | `LocalImageView` 的 `showsTransparentImageShadow` 已为 `false`；将 `RecipeArtworkView` 中 `.hero` 分支也统一为 `false`，避免任何复用处叠出双层阴影。 |
| **食记画布 & 详情** | `Features/MealArchive/MealArchiveView.swift`、`MealDetailView.swift` | 直接展示 `photo.image`，滚动零实时离屏描边开销。 |

---

## 4. 选盘页微调方案（去贴纸选项 + 贴纸化实时预览）

涉及文件：
- `Features/PlatePicker/PlateSelection.swift`
- `Features/PlatePicker/PlatePickerViewModel.swift`
- `Features/PlatePicker/PlatePickerView.swift`
- `Features/RecipeDetail/RecipeDetailViewModel.swift` (`savedPlateSelection`、`savePlating`)
- `Features/MealArchive/MealArchiveViewModel.swift` (`savedPlatingSelection`、`loadSavedPlating`)
- `Core/Data/MealPhotoStore+RevisionsAndPlating.swift` (`savePlating`)

### 4.1 去掉「贴纸」选项
1. **模型层收敛（`PlateSelection.swift`）**：
   - 移除 `PlatePickerCategory.sticker`，`PlatePickerCategory.options` 仅包含器皿目录中的真实 `vesselType`（当前为 `[.vessel("plate")]`，未来新增碗/杯等自动透出）。
   - 移除 `PlateTemplate.none` 作为选盘页可选模板（`PlateSelection` 始终持有有效器皿 `template`）。
2. **视图与交互收敛（`PlatePickerView.swift` & `PlatePickerViewModel.swift`）**：
   - 顶部类别栏不再显示「贴纸」胶囊；
   - 网格不再展示 `StickerWhiteOutlineStyle` 卡片；
   - 移除 `stickerPreviewImage`、`restoredSticker` 以及所有 `template == .none` / `category == .sticker` 分支判断；
   - 移除仅服务于该选项的资源与文案（`StickerWhiteOutlineStyle.imageset`、`platePicker.category.sticker`、`platePicker.sticker.whiteOutline`，待确认无其他引用后清理）。
3. **初始选中态与保存校验更新**：
   - **食谱详情**（`RecipeDetailViewModel.savedPlateSelection`）与 **食记详情**（`MealArchiveViewModel.savedPlatingSelection`）：若当前菜品尚未选盘（`vesselID == nil`），进入选盘页默认选中 `PlateTemplate.defaultOption()`（首个盘子）；若已选盘，则还原已保存的 `vesselID` 与 `platePlacement`。
   - **保存约束收紧**：`RecipeDetailViewModel.savePlating` 与 `MealPhotoStore.savePlating` 明确要求 `result.vesselID != nil && result.platePlacement != nil`。
   - **入口前提**：当前食谱详情与食记详情仅在 `isPlatable == true` 时展示选盘入口，去掉「贴纸」选项不会产生不可摆盘菜品的死胡同。

### 4.2 选盘预览区所见即所得（`.dieCut` 贴纸化预览）
1. **移除预览容器硬叠的外阴影**：移除 `PlatePickerView.preview` 上的 `.qiShiShadow(.imageSoft)`，改由 `.dieCut` 模切底纸本身提供统一的暖褐短底影。
2. **丝滑交互 + 精准轮廓**：
   - 选盘页支持 60/120fps 的食物拖拽（`DragGesture`）、双指缩放（`MagnifyGesture`）与盘子旋转（`rotate()`）。
   - **推荐渲染策略**：
     - 盘子层在后台按 `(template.id, angle)` 异步渲染并缓存对应的 `.dieCut` 模切底纸（或直接使用 `DieCutStickerRenderer.renderBacking` 对实时盘面生成底纸，耗时 < 15ms 且同盘同角度零重复计算），旋转与切盘平滑过渡；
     - 食物拖拽/缩放期间保持盘内食物 120fps 实时跟手；若用户将食物拖出盘沿或放手后，由 `preparePreview()` 异步产出与最终保存完全一致的合成贴纸预览，确保**预览与保存像素一致**。

### 4.3 已确认的产品交互边界
1. **已选盘后不可逆回无盘贴纸**：一旦完成选盘保存，后续再次打开选盘页仅在器皿之间换盘与微调位置/缩放/旋转，不提供“移出盘子”按钮；若用户想回到无盘贴纸状态，通过**重新拍照**自然重置。
2. **顶部器皿分类栏保留展示**：去掉「贴纸」后，顶部横向类别胶囊栏继续保留（当前展示「盘子」单胶囊），后续新增碗、杯等器皿类型时自动透出、布局零跳变。

---

## 5. 验收标准

### 5.1 单元测试（`YouPuTests`）
1. **盘子贴纸合成管线**：
   - `PlateImageComposer.compose` 输出的 PNG 具备透明外缘、`alpha == 0` 四边零裁切安全边距，且盘沿外侧存在 `.foodDieCut` 暖白纸边像素；
   - 旋转 `0°` 与 `45°` 的同一盘子经四边紧致裁切后，主体占画布宽比误差在 `±5%` 内，且不再依赖 `plateReferenceSide` 缩放元数据。
2. **选盘模型去贴纸 & 解除 `sticker` 强校验**：
   - `PlatePickerCategory.options` 不包含 `.sticker`；
   - `savedPlateSelection`（食谱）与 `savedPlatingSelection`（食记）在 `vesselID == nil` 时均返回 `PlateTemplate.defaultOption()`；
   - `PlatePickerViewModel.confirm` 必然产出非空 `vesselID` 与 `platePlacement`；
   - 食谱 `savePlating` 保存后清理旧 `visionStickerImagePath`，再次打开选盘页仅依赖 `foodImagePath` 即可秒开；食记 `savePlating` 不写入 `sticker` 角色，再次打开选盘页仅依赖 `edible` 即可秒开。
3. **食谱重拍 & 点「吃了」资源交付**：
   - 已选盘食谱重新拍照（`savePhoto`）后，完整重置 `vesselID` / `platePlacement` / `platableAnalysis` / `foodImagePath`，旧盘子贴纸文件被清理，新照片按无盘 `.dieCut` 贴纸落位并重新识别可摆盘；
   - 已选盘食谱点击「吃了」后，食记 `display` 字节与来源食谱 `imagePath`（盘子贴纸 PNG）完全一致，无二次描边，且不再写入冗余 `sticker` 角色；
   - 食记同步收到 `MealSnapshot`、`foreground`、`edible`、`objectPlating` 与 `mealPhotoPlating`（含原 `vesselID` 与 `platePlacement`）；
   - 在食记内换盘保存或对原食谱重新拍照后，两侧资产互不污染。

### 5.2 实机视觉与交互验收
1. **全站统一感**：食谱列表、食谱详情、食记画布、食记详情四处展示的“未装盘食物”与“已装盘食物”均为统一的 `.dieCut` 模切贴纸风格，白边厚度、切口净度与暖褐底影完全一致，无双层白边、无双层阴影、无边缘硬切。
2. **选盘页体验**：进入选盘页保留顶部器皿分类栏（当前「盘子」），不再看到「贴纸」分类或白边示意卡；默认选中已选盘子或首个盘子；预览区盘子实时带 `.dieCut` 白边与底影，拖拽/缩放食物及旋转盘子流畅跟手；点确认后返回详情页，视觉效果与选盘预览完全一致。
3. **食谱重拍 & 食谱 → 食记闭环**：
   - 在食谱详情选盘保存 → 点击「吃了」→ 切到食记画布，立即看到同款盘子贴纸与菜名贴纸，营养分析自动开始；点进食记详情再点调色盘，秒开选盘页且已精准回显原盘子与食物位置，换盘后不影响原食谱；
   - 回到该食谱详情重新拍照 → 顶图恢复为新拍食物的无盘 `.dieCut` 贴纸（异步淡入落位正常），旧摆盘状态完全清空；此前已经点「吃了」生成的食记不受影响。
