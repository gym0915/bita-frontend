# Sync/

> L2 | Parent: [Core](../AGENTS.md)

- MealAnalysisJobCoordinator.swift 提交营养、摆盘和对话修改任务。恢复已受理轮询并同步结果。关闭时保留任务记录，未受理的提交标为失败。编辑冲突时先拉取食记，再更新失败气泡。Debug 日志标记受理、轮询和本机结果核对阶段。
- MealSyncBridge.swift 上传食记图片并确认骨架推送。食谱识别请求使用独立临时上传项。
- PlatingStateMapper.swift 双向映射食谱与食记摆盘。归一化图片坐标，将服务端矩形对角点展开为本地四角。
- RecipeSyncBridge.swift 准备食谱上传副本，复用缓存资产，并核对展示图资产的本机源路径。
- ServerMealMapper.swift 转换食记图片角色和分析任务的食谱冻结输入。
- SyncCoordinator.swift 串行同步食谱与食记。启动时重排队可重试的失败变更。图片就绪后推送食谱。回拉本机展示图时保留源路径。食谱冲突合并后重试，食记冲突采用服务端版本。整页落库后提交游标。

[PROTOCOL]: Update this header on change, then check AGENTS.md
