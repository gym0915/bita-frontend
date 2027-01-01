# Network/

> L2 | Parent: [上级目录](../AGENTS.md)

- BillingAPI.swift 定义基础额度、活动券余额、订阅快照与计费错误，提交 Apple 交易，分发账号任务事件。
- BackendAPIClient.swift 从 /me 同步短 ID，发送鉴权请求与公开条件 GET（If-None-Match/304/ETag），报告任务事件并映射后端错误。
- PlatingCatalogAPI.swift 封装 GET /api/v1/catalog/plating-assets 公开只读摆盘目录拉取契约。
- MediaAPI.swift 定义媒体上传、核验、下载签名和删除接口。使用共享鉴权客户端批量签名。账号作用域通过适配器接收会话失效回调。
- ObjectStorageTransferClient.swift 使用独立会话把文件传入或传出对象存储，返回脱敏的传输错误。
- RecipeJobAPI.swift 定义分诊提交、候选确认、精确重试、盘面种子、任务菜名和进度契约。
- MealJobAPI.swift 同步提交手动分量编辑。提交食记任务。解码食记任务和食谱分诊结果。
- SingleFlightTokenRefresher.swift 按账号与会话写回短 ID，合并并发刷新。仅当前会话代际可持久化刷新结果。
- MealSyncDTO.swift 定义共用摆盘与媒体契约、食记同步正文和食谱冻结输入。
- SyncAPI.swift 通过共享鉴权客户端推送、拉取增量、引导首屏和回填历史。保留回填键时间精度。
- PushDeviceAPI.swift 封装推送设备登记（POST /api/v1/devices）与解绑（DELETE /api/v1/devices/:id）接口。

[PROTOCOL]: Update this header on change, then check AGENTS.md
