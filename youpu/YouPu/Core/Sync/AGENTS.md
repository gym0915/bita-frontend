# Sync/

> L2 | Parent: [Core](../AGENTS.md)

- MealSyncBridge.swift 先上传食记图片，再将完整食记入队。重试暂存与上传未完成的食记。
- ServerMealMapper.swift 双向转换食记图片角色和摆盘识别坐标。
- SyncCoordinator.swift 串行同步食谱与食记。食谱冲突合并后重试，食记冲突采用服务端版本。整页落库后提交游标。

[PROTOCOL]: Update this header on change, then check AGENTS.md
