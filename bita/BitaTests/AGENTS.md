# BitaTests/

> L2 | Parent: [项目规范](../../AGENTS.md)

- MealMultiCaptureCutoutTests.swift 验证连拍上限变化、草稿保留与并发抠图。
- BillingTests.swift 验证本地订阅商品、服务端快照、试用转免费后的活动券余额、账号隔离和配额提示。
- CurrentRecipeFixtures.swift 创建食谱模型测试数据。
- CurrentRecipeModelTests.swift 检查食谱映射、盘面载荷、媒体摆盘协议与远端清空。
- SyncMergeBlocksTests.swift 验证跨块合并、同块优先级、营养只读和队列基准。
- MealSyncConflictIntegrationTests.swift 验证替换图片后的资产就绪、冲突重推、营养落库与删除。
- MealSyncTests.swift 验证时间与冻结输入推送、营养和编辑记录落库、冲突、图片同步及摆盘恢复。
- ServerMealAnalysisJobTests.swift 验证原图 JPEG 上传、圆角模切暖纸、营养与摆盘任务分流、任务恢复和离线重试。
- ServerMealEditJobTests.swift 验证分量修改提交、快照刷新、无变更提示、失败重试、恢复及会话失效。覆盖根视图重建后原食记模型收到失败终态。
- MealJobAPIContractTests.swift 验证食记任务请求编码、响应解码、错误码与活跃任务文件账号隔离。
- SyncRecoveryAPIContractTests.swift 验证引导与回填的 HTTP 契约、回填游标精度和账号状态文件。
- MediaPipelineTests.swift 验证图片预处理、上传断点、下载校验、不可用资产记忆、会话失效、后台过期主线程桥接与单次续体并发守卫。
- MealBalanceAggregatorTests.swift 验证食材与营养聚合、贴纸排布和堆叠顺序。
- MealArchivePerformanceTests.swift 验证食记贴纸渲染、图像缓存、分页投影和取消刷新。
- MealDetailUIStateTests.swift 验证营养展示状态、远端失败重试、估算说明和未食用重量展示。
- MealTimezoneAndMetadataTests.swift 验证日期归属、日周统计、详情时分和裁剪后的拍摄时刻。
- MealVoiceInputTests.swift 验证短按、上滑、定稿提交和中断取消。
- MealManualEditViewModelTests.swift 使用模拟接口与 SwiftData 验证预览、持久化、互斥、冲突刷新和回滚。
- MealNutritionCalculatorTests.swift 验证分量换算、标签热量、食用状态联动、步长与快捷分量。
- MealEditAITests.swift 检查食记编辑请求和响应。
- MasonryLayoutTests.swift 检查瀑布流坐标、列归属、窗口裁剪和单列边界。
- RecipeEntryPolishTests.swift 提供入谱体验测试套件，验证失败卡摘录、草稿持久化与隔离、完成轻提示边界及新增中英文文案。
- RecipeSyncTests.swift 验证队列、冲突、分页、摆盘增量上传、回拉保留源路径和跨库引用保护。
- RecipeSharedMediaStoreTests.swift 验证缓存命中、详情按需下载、媒体落库和食谱食记跨库引用保护。
- RecipeEditingTests.swift 验证用量、摆盘展示图与首帧缓存、列表快照初始化和墨晕时钟。
- RecipeMealNutritionTests.swift 检查食谱和食记的营养数据、批量写入、盘面资源加载、新食谱选盘、瓷盘贴纸及查重。
- WeeklyCalendarDatesTests.swift 检查周边界和日期选择。
- OnboardingStoreTests.swift 验证首次安装引导状态持久化、仅展示一次与重置恢复。
- ProgressiveSheetTests.swift 验证渐进披露抽屉跨屏幕半屏高度计算与阶段映射。
- AppIntegrationTests.swift 覆盖入谱、队列、应用文案、任务存储、通知、食谱摆盘与换图、食记展示图降级和提示词打包。
- Fixtures/ 存放测试图片。

- AccountDataIsolationTests.swift 验证账号存储和图片隔离，以及未同步实体去重。验证退出或会话失效后保留队列与缓存、清理媒体临时文件和倒计时，以及重新挂载后续传。
- AuthSessionTests.swift 验证后端地址配置解析、会话存储、安装标识、认证与任务共用单飞刷新、主动校验、会话收口顺序和换号时清除提示。
- ServerRecipeJobTests.swift 验证计费拦截、分诊流转、菜名和进度展示、任务轮询、多菜精确重试和错误解码。

- SyncRecoveryTests.swift 验证引导与增量写入失败、回填版本守卫、墓碑、队列分批退避、400 毒丸拆分隔离与切号重建。
- Story66MediaTests.swift 验证透明像素边距、原图和盘图的成品门控、磁盘复用及缓存淘汰保护。
- MediaPipelineTestFixtures.swift 提供可控媒体 API、对象传输与合成图像样本。
- RecipeSyncTests+MediaAndRecovery.swift 覆盖食谱展示角色、摆盘资产复用、同步恢复和线协议。

- RecipePresentationAndCookingListTests.swift 验证详情、灶单快照、计时器和食谱分类。
- PlatingCatalogSyncTests.swift 验证在架选盘与历史图片隔离、器皿权限、旧缓存刷新、三图契约、相对路径、同 ID 下架优先级、离线图片复用、合成及 200/304 缓存与节流。

[PROTOCOL]: Update this header on change, then check AGENTS.md
