# Data/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- AccountDataIsolation.swift 编码用户 ID，定义账号仓库、活跃任务、同步队列、游标、媒体队列、缓存索引及临时路径。
- AccountPendingSyncStore.swift 原子保存版本化账号队列与食谱待上传路径。按实体类型和 ID 合并尚未发出的变更。
- ActiveRecipeJobStore.swift 原子写入账号任务 JSON，提供内存替身。旧记录缺少尝试次数时按首次尝试恢复。
- ActiveMealJobStore.swift 原子保存食记和食谱摆盘任务，持久化服务端任务、对话标识及重试来源。
- CookingListRepository.swift 读写灶单。
- MealPersistenceModels.swift 定义食记归属日期、拍摄时刻、分析状态、远端资产和对话编辑的持久化契约。
- MealPhotoStore.swift 写入食记和图片。按归属日期读取分页、日历红点和营养汇总。共享文件清理同时检查食记与食谱引用。
- MealPhotoStore+Sync.swift 导出客户端字段，在同一事务落库服务端时间、营养、对话与摆盘前景绑定。按服务端编辑 ID 更新本地气泡，保留已有营养快照。
- MealPhotoStore+RevisionsAndPlating.swift 读写营养、对话、摆盘与贴纸。绑定服务端编辑 ID 并保留本地失败气泡。按前景绑定读取图片，换图后清理无引用文件。
- RecipeGenerationTaskStore.swift 持久化菜谱生成任务。
- RecipeImageStore.swift 读写当前账号食谱图片，并解析指向账号共享媒体的相对路径。
- RecipePersistenceModels.swift 定义食谱持久化模型。食谱 JSON 载荷保存照片绑定、摆盘、服务端版本和原始内容元数据。
- RecipeRepository.swift 读写食谱与分类，查询活跃图片引用，并在删除食谱时清理本机灶单引用。
- RecipeSharedMediaStore.swift 保留已匹配的本机展示图，从账号缓存回填其他路径。换图落库后释放无引用文件。
- RecipeThreeWayMerger.swift 三路合并本机与服务端食谱正文和盘面种子，校验步骤引用完整性。按整组传递本机媒体和摆盘值。
- ServerRecipeMapper.swift 双向映射食谱正文、媒体角色与摆盘。任务结果优先采用服务端盘面种子。拉取以服务端为准，推送确认保留本机文件路径。
- SyncCursorStore.swift 读写账号拉取游标，提供内存替身。

- AccountPendingChangesCounter.swift 只读账号同步和媒体队列，按实体键统计未同步数量。

[PROTOCOL]: Update this header on change, then check AGENTS.md
