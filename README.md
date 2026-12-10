# YouPu MobileSAM

本目录是本轮菜谱 V16 升级的目标 iOS 项目。项目使用 SwiftUI、SwiftData、MVVM，并保留 Vision + 多模态 LLM + MobileSAM 的菜品主体分割流程。

当前运行代码和 App Bundle 已切换 V16。模型、业务和内容区已更新，目标构建、109 项相关单元/接口测试及 11 条 UI 路径通过。

## 本轮路径与事实来源

| 用途 | 绝对路径 |
| --- | --- |
| 用户指定的 worktree 目录 | `/Users/steve/project/有谱/youpu-mobilesam-1016` |
| 目标 iOS 项目 | `/Users/steve/project/有谱/youpu-mobilesam-1016/youpu-mobilesam` |
| 菜谱整理目标提示词 | `/Users/steve/project/有谱/docs/prompts/RecipePromptV18.md` |
| 当前运行提示词 | `/Users/steve/project/有谱/docs/prompts/RecipePromptV18.md` |
| 产品、视觉、内容和交互参考，只读 | `/Users/steve/project/有谱/demo code/Recipe app design-detailpage` |

当前指定目录没有独立的 `.git` 标识，Git 顶层仍为 `/Users/steve/project/有谱`。本轮按指定目录工作，不改变 Git 结构。

## 目录

- `youpu/`：iOS 工程，Xcode 项目为 `youpu/YouPu.xcodeproj`，scheme 为 `YouPu`。
- `runtime/apple/`：SAMKit 本地 Swift Package。
- `docs/`：Spec 和分阶段验证记录。
- `../../docs/prompts/`：共享 LLM 提示词源文件，实际路径为 `/Users/steve/project/有谱/docs/prompts/`。工程直接引用源文件，随 App 与测试 Bundle 打包，不保留副本。
- `image.jpg`：用户提供的 3024×4032 本地验证样本，不进入 App Bundle。

## 菜谱 V16 升级

差异、代码影响和实施顺序见 [V14 → V16 分析](docs/2026-10-18-recipe-v16-analysis.md)。

用户已确认：清空现有菜谱和灶单，从 V16 重新开始。不兼容读取两类旧 payload。保留 Key、偏好、任务原文和历史终态。V16 一次性清空已接入启动流程，使用独立完成标记；测试只使用隔离库。

| 变化 | 模型、业务与页面影响 |
| --- | --- |
| `quantity_unit` 删除，新增 `uses[].unit` | 单位随每次投入保存；同单位求和，不同单位并列。详情、步骤、灶单及来源明细同步更新，不将勺自动换算成克或毫升 |
| `flavor_profile` 改为 `flavor` | 保存可空 taste/mouthfeel，替换旧评分、口感数组和描述；详情更新对应显示 |
| 新增 `review` | 用户已决定延期，等通知后再接入和验证；本轮按未知字段处理，不新增对应模型或界面 |
| 料理范围与规则 | 聚焦中餐；允许登记必要补漏和修正；排除营销内容；新增单位与烹饪方式；search_tags 加入 taste/mouthfeel |
| 运行版本与升级 | 已切换根 V16、recipe-draft-v16 及 App/测试资源；V16 清空标记独立，取消旧版本可恢复任务 |

背景、顶部/底部导航和交互保持原样。首页继续不显示简介。用时仍为 stated 优先，否则四项净时间求和。timers 保存并展示时长，点击倒计时继续延期。菜谱 schema 保持 nil；区域 Schema 保留，提示词使用 V6。

实施顺序及 A01–A10 验收见 [V16 任务记录](docs/2026-10-18-recipe-v16-tasks.md)。review 已延期。详情原口感区域改为味道和口感，例如“麻辣 · 嫩滑”；单值直接显示，全空使用本地化缺省说明。本轮使用固定 JSON stub，不新增真实 DeepSeek 调用。一次性清空、混合单位、风味空值、照片回写、灶单独立快照和重启均已验证；证据见 `docs/evidence/t07-v16/`。V14 阶段记录的 7 项照片/图标测试失败及 Markdown 围栏解析问题，本轮未修复。

## V14 已完成范围与历史记录

以下记录描述 V14 实施及验收，不代表 V16 已完成。字段和页面差异以本轮分析文档为准。

实施依据：[V14 Spec](docs/2026-10-16-recipe-v14-spec.md)；执行顺序与模拟器验收：[分步任务](docs/2026-10-16-recipe-v14-tasks.md)。两份用户示例文案保存在 Spec 第 9 节。

T01–T10 已完成。功能变更：固定样例、V14 DTO、领域模型、持久化、CRUD、灶单快照、一次性重置、正式生成入口、首页瀑布流、菜谱详情及灶单已更新。物理 Schema 为 V5，新增数据库升级标记表；旧模型存储属性保持不变。App 和测试 Bundle 引用根 `RecipePromptV14.md`，任务版本为 `recipe-draft-v14`。已用 stub 验证生成、保存和恢复，本轮没有调用真实 DeepSeek。旧 V10 草案不代表现有模型。详情内容区参考 `DetailPage.tsx` 更新；背景和顶部/底部导航及交互保持原样。灶单三页使用 V14 数据，复用步骤用量、高亮、提醒和只读时长展示；双菜与勾选重启恢复已通过模拟器验证。

T08 相关验证已完成：增量构建、105 项相关单元/接口测试和 9 条核心 UI 路径通过。扩大范围运行另有 7 项照片/图标测试失败未处理，详见任务文档的 T08 记录；未将全量测试标记为通过。T09 已完成：10 条 UI 路径和 11 项相关单元测试通过，覆盖升级、隔离 Key/偏好保留、原文入谱、详情、灶单、照片及无障碍；证据位于 `docs/evidence/t09-v14/`。T10 已完成，A01–A10 状态及剩余问题见任务文档末尾。Markdown 代码围栏响应仍无法直接解析，目前只补充了失败诊断日志。共享最大输出额度已调整为 32768 token。

1. 完整解析 V14 返回的全部 JSON 数据。同步调整领域模型、持久化、映射和已有增删改查方法。
2. 首页瀑布流去掉一句话简介，并移除对应的高度预留和无障碍简介文本。其他内容和交互保持现状。
3. 菜谱详情展示下表中的字段，内容和交互参考指定 demo，并采用原生 iOS 实现。
4. 灶单保留当前页面结构和交互，将显示内容映射到 V14；同步调整快照、持久化和购物清单用量。

| 菜谱详情内容 | V14 JSON 路径 |
| --- | --- |
| 菜名 | `name` |
| 菜系、菜品大类、季节 | `cuisine_tags`、`dish_categories`、`season` |
| 用时、份量 | `time`、`servings` |
| 主要器具、辅助工具 | `equipment`、`tools` |
| 口感 | `flavor_profile.mouthfeel_tags` |
| 食材 | `ingredients` |
| 备菜、制作 | `preparation`、`steps`，包括各项的 `timers`、`highlights`、`tips` |
| 全局提醒 | 顶层 `tips` |

V14 数据映射要点：

- `ingredients` 是平铺数组，不再区分主料、调料、酱料。每项包含 `name`、`quantity_unit`、`is_estimated`、`substitutes` 和 `uses`。
- 用量保存在 `uses[].quantity_value`，食材清单显示各次用量之和。`uses.at` 对应备菜或制作项的 `step`；`anchor` 对应正文原话，可为 null。
- `servings` 保留原文份量 `stated` 或估算人数 `estimated_people`。不得把原文份量强制转换为单一人数。
- `time` 保留 `stated`、`prep_active_minutes`、`prep_wait_minutes`、`steps_active_minutes`、`steps_wait_minutes` 和 `basis`。`stated` 不为 null 时显示其中的数据；否则显示四项时间之和。不增加机动时间，不沿用 V10 草案的 20% 或取整规则。
- 备菜和制作项完整保存 `timers`、`highlights`、`tips`。计时秒数保持原值，步骤提醒保留所属步骤。本期保存计时数据并展示时长，可点击倒计时后续再做。
- 灶单食材及购物清单来自平铺 `ingredients`。原酱料分组不再读取 `ingredients.sauce`；自制酱料的做法来自 `preparation` 或 `steps`。
- `cooking_methods`、`difficulty`、`scenario_tags`、完整 `flavor_profile` 和 `search_tags` 同样完整解析与保存。本轮不为这些字段增加额外详情区块。
- V14 没有 `short_description`，不从详细风味说明中生成替代简介。

App 与测试 Bundle 已同步切换为 V14，并更新共享提示词目录说明。加载器保留第六节之前的全部内容，实际原文单独传入。V14 菜谱请求不携带 Schema；区域识别仍使用 V5 和独立 Schema。恢复入口只接受 V14 任务。

用户已确认：升级时清空目标应用的旧菜谱和灶单，从 V14 重新开始，不迁移这两类旧数据。不清空其他应用的数据或目标应用的其他设置。T03 已接入启动重置：创建仓储前清空旧菜谱和灶单，并取消非 V14 的可恢复任务。任务原文及终态保留；清空与完成标记一次提交，失败回滚并在下次启动重试。再次启动保留 V14 数据，不删除图片目录。

## 构建

在本目录执行：

```bash
xcodebuild -project youpu/YouPu.xcodeproj -scheme YouPu \
  -destination 'platform=iOS Simulator,id=EDD74643-CA6F-4ABB-B151-06F1B03A5769' \
  -derivedDataPath .derived-data build
```

App 使用独立 Bundle ID `com.guqinghua.youpu.mobilesam` 和独立 SwiftData 库文件，不会覆盖正式有谱 App 的容器。


2026-10-20：运行提示词升级 V18。菜谱分类改为一级固定、二级开放的 `recipe_category`。食材保存 `category`。详情菜名下只显示 `cuisine_tags` 和二级分类；步骤不再加粗。既有数据读取时将旧菜品大类映射至一级分类。
