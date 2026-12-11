# Network/

> L2 | Parent: [上级目录](../AGENTS.md)

- BackendAPIClient.swift 发送鉴权请求。统一令牌刷新、请求截止时间、错误码和 ISO8601 日期。解析任务并发上限及媒体引用数。
- MediaAPI.swift 定义媒体上传、核验、下载签名和删除接口。使用共享鉴权客户端批量签名。账号作用域通过适配器接收会话失效回调。
- ObjectStorageTransferClient.swift 使用独立会话把文件传入或传出对象存储，返回脱敏的传输错误。
- RecipeJobAPI.swift 定义食谱任务提交与详情契约。协调器通过协议注入真实客户端或替身。
- SingleFlightTokenRefresher.swift 合并并发刷新。仅当前会话代际可持久化刷新结果。
- MealSyncDTO.swift 定义食记同步图片、摆盘和服务端记录。
- SyncAPI.swift 定义食谱与食记推送及拉取契约，通过共享客户端发送带令牌的请求。

[PROTOCOL]: Update this header on change, then check AGENTS.md
