# Data/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- AccountDataIsolation.swift 编码用户 ID，定义账号仓库、同步队列、游标、媒体队列、缓存索引及临时路径。
- AccountPendingSyncStore.swift 原子保存版本化账号队列，合并尚未发出的食谱与食记变更。
- ActiveRecipeJobStore.swift 原子写入账号任务 JSON，提供内存替身。旧记录缺少尝试次数时按首次尝试恢复。
- CookingListRepository.swift 读写灶单。
- MealPersistenceModels.swift 定义食记持久化模型、远端资产字段与仓库接口。
- MealPhotoStore.swift 在指定目录写入食记、读取展示图和清理孤儿图片。菜谱缺少可读展示图时，按来源菜谱 ID 或食记 ID 选择瓷盘并渲染贴纸。写入前景图时限制体积，并按归一化后的尺寸转换食谱坐标。删除图片前检查其他食记引用。
- MealPhotoStore+Sync.swift 导出食记同步载荷，并在远端落库时重绑前景图片。
- MealPhotoStore+RevisionsAndPlating.swift 读写食记修订、营养分析、摆盘和贴纸。替换图片后仅清理无引用文件。
- PromptInvocationStore.swift 在账号上下文指定的库中保存提示词调用。
- RecipeGenerationTaskStore.swift 持久化菜谱生成任务。
- RecipeImageStore.swift 读写当前账号图片。删除食谱时清理其图片引用。
- RecipePersistenceModels.swift 定义菜谱持久化模型。菜谱 JSON 载荷保存盘面 ID、服务端版本和原始内容元数据。
- RecipeRepository.swift 读写食谱与分类，并在删除食谱时清理本机灶单引用。
- RecipeThreeWayMerger.swift 合并本机与服务端快照，校验步骤引用完整性。
- ServerRecipeMapper.swift 双向映射食谱 v1 内容，写入服务端版本并保留本机照片与摆盘。
- SyncCursorStore.swift 读写账号拉取游标，提供内存替身。

[PROTOCOL]: Update this header on change, then check AGENTS.md
