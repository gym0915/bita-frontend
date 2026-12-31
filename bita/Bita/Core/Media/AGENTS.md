# Media/

> L2 | Parent: [Core](../AGENTS.md)

- AccountMediaCacheIndex.swift 按资产 ID、MIME 与 SHA-256 查找文件。记录访问时间，按账号配额淘汰已同步冷图和旧成品。
- AccountPendingMediaUploadStore.swift 原子保存版本化上传队列。按实体类型、实体 ID 和角色合并相对文件名。
- MediaDownloadCoordinator.swift 批量申请签名并合并同资产下载。校验完整文件后提交。向账号索引记录本地图访问。
- MediaImageNormalizer.swift 按展示角色编码 JPEG、带 Alpha HEIC 或回退 PNG。识别前景保留完整画布。计算流式 SHA-256。
- MediaUploadCoordinator.swift 持久化三步上传阶段。限制并发和哈希复用。区分食谱同步与单次识别上传。根据任务权限启动上传。食记重传前移除旧资产索引。
- MediaUploadPreparer.swift 按角色选用持久图编码。校验识别前景的固定画布和上传元数据。
- AlphaTightCropper.swift 扫描 Alpha 范围并保留三像素边距。用原始像素裁切持久图。
- DerivedDisplayCache.swift 按资产或本地文件版本缓存原图贴纸与盘图，支持云端与已下架器皿解析。离屏合成、原子落盘和解码后显示，向调用方报告成品就绪。回到前台时重试未完成的请求。关闭账号时取消任务。
- PlatingAssetImageLoader.swift 按槽位加载内置与远程图片，按盘子 ID 和 URL 摘要复用下架完整图缓存。

[PROTOCOL]: Update this header on change, then check AGENTS.md
