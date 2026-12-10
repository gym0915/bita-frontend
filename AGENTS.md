# YouPu MobileSAM 项目规范

- 默认项目为 `/Users/steve/project/有谱/youpu-mobilesam-1117/`，iOS 工程位于其中的 `youpu-mobilesam/`。代码、资源、测试和项目文档写入该项目。
- iOS 项目的 Git 仓库根目录位于 `/Users/steve/project/有谱/youpu-mobilesam-1206/youpu-mobilesam`（远端 `git@github.com:gym0915/bita-frontend.git`，主分支 `main`）。
- 共享 LLM 提示词存放在 `/Users/steve/project/有谱/docs/prompts/`。工程直接引用并打包，不在项目内保留副本。
- 不编写旧数据兼容或迁移代码。默认用户会自行清理旧数据，不主动删除用户数据。
- 编译时复用缓存的图标资源、现有 DerivedData 和 SwiftPM 缓存。普通代码修改不指定新的 DerivedData 路径，不清理缓存，不触发 PhosphorSwift 图标包冷编译。依赖、Xcode、SDK 或构建配置变化，以及缓存损坏时除外。
- `runtime/apple` 是本地 SAMKit Swift Package 的事实来源。App 只链接 `SAMKit` product。
- `/Users/steve/project/有谱/youpu` 是历史只读基线，不同步修改。`youpu-division/` 与本项目无关，不读取、不修改，也不作为参考。
- `image.jpg` 是用户提供的本地测试样本。只用于本项目验证，不打包进 App，也不上传到无关服务。
- 不提交 `.DS_Store`、`xcuserdata`、DerivedData、真实 API Key 或签名私有配置。

- `youpu/YouPu/App/` 装配认证入口、账号同步、业务上下文和应用级倒计时。
- `youpu/YouPu/Core/` 保存会话协调器、后端客户端、Keychain、账号仓库和同步状态机。
- `youpu/YouPu/Features/` 包含登录、食谱库、食谱详情、灶单、食记和设置。

[PROTOCOL]: Update this header on change, then check AGENTS.md
