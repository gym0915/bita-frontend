# Sync/

> L2 | Parent: [Core](../AGENTS.md)

- MealAnalysisJobCoordinator.swift 同步手动分量编辑并刷新冲突快照。提交营养、语音修改和摆盘任务。计费拒绝保留食记同步。原图只用于营养分析。摆盘任务临时绑定前景。
- MealSyncBridge.swift 按食记展示形态补齐上传。显式识别请求临时加入所需图片。保留同步合并基准。
- PlatingCatalogSyncService.swift 在启动、切前台和打开选盘页时合并同步请求，200 保存目录，304 持久化变更的 ETag。
- PlatingStateMapper.swift 双向映射食谱与食记摆盘。归一化图片坐标，将服务端矩形对角点展开为本地四角。
- RecipeSyncBridge.swift 为唯一展示角色准备上传副本。确认时回填资产元数据与账号文件路径。
- ServerMealMapper.swift 转换食记图片角色和分析任务的食谱冻结输入。
- SyncMergeBlocks.swift 比较食记的日期、标题与图片摆盘块。食谱正文沿用三路合并，图片摆盘整体择值。
- SyncConflictLogStore.swift 保存当前账号最近 20 条冲突，供 Debug 设置页查询。
- SyncCoordinator.swift 单飞编排账号推送、引导、增量拉取和回填。推送按 50 条分批，遇 400 校验错误按小批逐条、大批二分拆推隔离坏记录。失败后从持久化队列退避重试。
- SyncCoordinator+Conflicts.swift 合并推送冲突，保留删除优先，并在媒体就绪后用新幂等键重推。
- SyncCoordinator+Recovery.swift 逐页更新业务数据与游标。媒体参数更新时复用本机资产路径。保护待推记录与本机较新版本。

[PROTOCOL]: Update this header on change, then check AGENTS.md
