# 食不食 iOS 客户端项目规范

## 品牌与命名规范

- 产品中文名称统一为 **「食不食」**（不再使用「有谱」等历史名称）。
- 业务术语统一使用 **「食谱」**（不使用「菜谱」）。
- 正式 Bundle ID：`com.guqinghua.bita`。
- 代码、配置、文档与文案统一使用中性通用业务命名（如 `Recipe`、`Meal`、`AppIcon`、`AppTheme`），不携带 App 品牌名或拼音前缀（逐步清理历史 `youpu`、`YouPu`、`QiShi` 命名，新增代码严禁使用）。

- iOS 项目的 Git 仓库根目录位于 `/Users/steve/project/Bita/bita_frontend`（远端 `git@github.com:gym0915/bita-frontend.git`，主分支 `main`）。代码、资源、测试和项目文档均写入该仓库。
- AI 任务由服务端执行。服务端从 `bita_backend/prompts/` 读取提示词。
- 不编写旧数据兼容或迁移代码。默认用户会自行清理旧数据，不主动删除用户数据。
- 设计组件复用：UI 开发优先复用 `bita/Bita/Core/DesignSystem/Components/` 中的现有设计组件（如 Sheet 右上角圆形确认钮统一使用 `AppButton(background: .color(AppColor.brandPrimary), size: .icon, fillsWidth: false)`，禁用态 `.opacity(0.38)`）；若现有组件不满足，先沉淀为新的通用组件再复用，不在业务页面散落手写同类样式。
- 编译时复用缓存的图标资源、现有 DerivedData 和 SwiftPM 缓存。普通代码修改不指定新的 DerivedData 路径，不清理缓存，不触发 PhosphorSwift 图标包冷编译。依赖、Xcode、SDK 或构建配置变化，以及缓存损坏时除外。
- `runtime/apple` 是本地 SAMKit Swift Package 的事实来源。App 只链接 `SAMKit` product。
- `/Users/steve/project/Bita/youpu` 是历史只读基线，不同步修改。`youpu-division/` 与本项目无关，不读取、不修改，也不作为参考。
- `image.jpg` 是用户提供的本地测试样本。只用于本项目验证，不打包进 App，也不上传到无关服务。
- 不提交 `.DS_Store`、`xcuserdata`、DerivedData、真实 API Key 或签名私有配置。

- `bita/Bita/App/` 装配认证入口、账号同步、业务上下文和应用级倒计时。
- `bita/Bita/Core/` 保存会话协调器、后端客户端、Keychain、账号仓库、订阅权益和同步状态机。
- `bita/Bita/Features/` 包含登录、食谱库、食谱详情、灶单、食记和设置。

[PROTOCOL]: Update this header on change, then check AGENTS.md
