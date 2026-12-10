# Media/

> L2 | Parent: [Core](../AGENTS.md)

- AccountMediaCacheIndex.swift 原子保存资产 ID 和哈希索引。按引用集合清理账号图片。
- AccountPendingMediaUploadStore.swift 原子保存版本化上传队列。按实体与角色合并相对文件名。
- MediaDownloadCoordinator.swift 批量申请签名。按优先级合并同资产任务，核验临时文件并提交缓存。
- MediaImageNormalizer.swift 读取方向修正后的元数据，按体积限制覆写原图与透明 PNG，计算流式哈希。
- MediaUploadCoordinator.swift 持久化三步上传阶段。限制并发，按哈希复用，恢复确认断点并发送实体事件。
- MediaUploadPreparer.swift 按角色调用体积守护，保留坐标锁定前景图并生成上传元数据。

[PROTOCOL]: Update this header on change, then check AGENTS.md
