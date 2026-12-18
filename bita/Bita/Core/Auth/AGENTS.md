# Auth/

> L2 | Parent: [上级目录](../AGENTS.md)

- SessionCoordinator.swift 将启动、探活、主动校验、接管和退出结果转换为会话状态。公开网络可达状态。认证请求与食谱任务请求共用会话失效入口。清除会话前关闭账号作用域并统计未同步实体。冷启动使用已保存账号统计。
- PushNotificationCoordinator.swift 管理远程推送授权状态、价值前置引导、APNs Token 去重上报、登出/失效解绑及点击路由暂存。

[PROTOCOL]: Update this header on change, then check AGENTS.md
