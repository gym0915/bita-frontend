# Media/

> L2 | Parent: [Core](../AGENTS.md)

- AccountMediaCacheIndex.swift 原子保存资产 ID 和哈希索引。供上传复用、下载命中和无引用文件清理。
- AccountPendingMediaUploadStore.swift 原子保存版本化上传队列。按实体类型、实体 ID 和角色合并相对文件名。
- MediaDownloadCoordinator.swift 批量申请签名。按优先级合并同资产任务，查询缓存并核验下载文件。
- MediaImageNormalizer.swift 读取方向修正后的元数据，按体积限制覆写原图与透明 PNG，计算流式哈希。
- MediaUploadCoordinator.swift 持久化三步上传阶段。限制并发和哈希复用。区分食谱同步与单次识别上传。根据任务权限启动上传，为单次分析请求返回上传失败。
- MediaUploadPreparer.swift 按角色调用体积守护，保留坐标锁定前景图并生成上传元数据。

[PROTOCOL]: Update this header on change, then check AGENTS.md
