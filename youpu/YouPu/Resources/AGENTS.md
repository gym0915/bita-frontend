# Resources/

> L2 | Parent: [项目规范](../../../AGENTS.md)

- Assets.xcassets/ 保存应用图像与颜色资源。
  - Icons/ 保存 AppIcon、品牌徽标、菜谱分类图标和灶单阶段图标。该资源组关闭 Provides Namespace。
  - RecipePlateArtwork/Bases/ 保存按器型复用的素盘。
  - RecipePlateArtwork/Patterns/ 保存与素盘画布对齐的透明花纹，供整理卡显色。
  - RecipePlateArtwork/Composites/ 保存正式菜谱卡、详情页和食记共用的成品盘图。
  - PlatePicker/ 保存 VesselCatalog 和选盘、合成共用的整盘图。VesselCatalog 的默认插图引用成品锦鲤盘。
  - 盘图资源组关闭 Provides Namespace，代码按资源名加载。
- Fonts/ 保存应用字体。
- Info.plist 定义应用包配置，并指定 LaunchScreen.storyboard 为系统启动页。
- LaunchLogo.png 提供系统启动页使用的饼干图标。
- LaunchScreen.storyboard 居中排列饼干图标和「食不食」文字标签。
- InfoPlist.xcstrings 提供应用包配置本地化。
- Localizable.xcstrings
  - [INPUT]: 界面与认证文案键、失败任务数量、原文摘录和菜名。
  - [OUTPUT]: 提供中英文界面文案、营养估算说明、同步状态、食谱删除确认和格式参数。
  - [POS]: 全应用共用文案目录。退出和会话失效提示说明数据保留及烹饪计时停止。登录页提示未同步实体数量。提供入谱草稿、任务长耗时、自动重试、失败码兜底和完成轻提示。对话失败文案覆盖离线、快照冲突和任务正在处理。
  - [PROTOCOL]: Update this header on change, then check AGENTS.md
- Models/ 保存应用模型资源。

- Info-Debug.plist 注入开发后端地址、本地网络权限说明和 NSAllowsLocalNetworking。
- Localizable.xcstrings 也提供认证状态、错误和确认文案。

[PROTOCOL]: Update this header on change, then check AGENTS.md
