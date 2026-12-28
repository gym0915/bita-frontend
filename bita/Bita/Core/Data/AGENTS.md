# Data/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- AccountDataIsolation.swift 编码用户 ID，定义业务库、图片、派生成品、任务和同步文件的账号路径。
- AccountPendingSyncStore.swift 原子保存账号队列、首条合并基准和图片就绪状态。按实体类型和 ID 合并尚未发出的变更。
- ActiveRecipeJobStore.swift 原子保存账号分诊、候选确认、食谱任务、菜名和进度。提供内存替身。
- ActiveMealJobStore.swift 原子保存食记和食谱摆盘任务，持久化服务端任务、对话标识及重试来源。
- CookingListRepository.swift 读写灶单。同步删除与食谱共用写入上下文。
- MealMediaFileStore.swift 按仓储实例管理食记图片原子落盘、活跃写入路径保护、待删队列与延迟孤儿清扫。
- MealPersistenceModels.swift 定义食记日期、营养、同步版本与手动编辑序号、贴纸位置与层级、图片角色、原图贴纸标记和原图、盘图请求。
- MealPhotoStore.swift 保存和分页读取食记，委托 MealMediaFileStore 管理物理图片文件。按展示角色提供原图或盘图请求。原图模式只写 original。
- MealPhotoStore+Sync.swift 按展示形态导出图片绑定。原图模式只导出 original。手动编辑和同步页共用快照写入。同步页另存摆盘和编辑记录。构建原图和盘图的媒体下载描述。
- MealPhotoStore+RevisionsAndPlating.swift 保存营养、对话与摆盘。更换原图时移除前景引用。选盘参数更新时复用食物资产。
- RecipeGenerationTaskStore.swift 持久化食谱生成任务。
- RecipeImageStore.swift 读写账号食谱图。原图模式只保存原图。识别前景使用固定画布。
- RecipePersistenceModels.swift 定义食谱持久化模型。食谱 JSON 载荷保存照片绑定、摆盘、服务端版本和原始内容元数据。
- RecipeRepository.swift 读写食谱与分类。通过账号上下文逐页提交食谱、食记和灶单投影，并查询活跃图片引用。
- RecipeSharedMediaStore.swift 同步落库时查本机缓存。可见食谱及详情按需下载，记录媒体访问并清理无引用文件。
- RecipeThreeWayMerger.swift 三路合并本机与服务端食谱正文和盘面种子，校验步骤引用完整性。按整组传递本机媒体和摆盘值。
- ServerRecipeMapper.swift 双向映射食谱正文和媒体角色。原图只绑定 original。确认推送时保留本地路径。
- SyncStateStore.swift 原子保存账号增量游标、回填进度及日历日期。提供内存替身。

- AccountPendingChangesCounter.swift 只读账号同步和媒体队列，按实体键统计未同步数量。

[PROTOCOL]: Update this header on change, then check AGENTS.md
