# Network/

> L2 | Parent: [上级目录](../AGENTS.md)

- BackendAPIClient.swift 发送鉴权请求。统一令牌刷新、请求截止时间、错误码和 ISO8601 日期。映射快照冲突、编辑并发、缺少快照、任务并发上限及媒体引用数。
- MediaAPI.swift 定义媒体上传、核验、下载签名和删除接口。使用共享鉴权客户端批量签名。账号作用域通过适配器接收会话失效回调。
- ObjectStorageTransferClient.swift 使用独立会话把文件传入或传出对象存储，返回脱敏的传输错误。
- RecipeJobAPI.swift 定义携带盘面种子的食谱任务提交、通用任务摘要和详情查询。食记和食谱任务共用详情解码。
- MealJobAPI.swift 提交图片分析、摆盘定位、食谱营养和食记对话修改任务。解码任务列表与结构化结果。
- SingleFlightTokenRefresher.swift 合并并发刷新。仅当前会话代际可持久化刷新结果。
- MealSyncDTO.swift 定义共用摆盘与媒体契约、食记同步正文和食谱冻结输入。
- SyncAPI.swift 通过共享鉴权客户端推送、拉取增量、引导首屏和回填历史。保留回填键时间精度。

[PROTOCOL]: Update this header on change, then check AGENTS.md
