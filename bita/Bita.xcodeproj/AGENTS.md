# Bita.xcodeproj/

> L2 | Parent: [项目规范](../../AGENTS.md)

- project.pbxproj 登记应用和测试目标的源码、资源、依赖与构建配置。入谱草稿存储、完成轻提示、拍照视图辅助代码和食记分析状态卡归应用目标。账号存储、任务接口、任务存储和食谱映射归应用目标。食谱任务、冲突合并和恢复契约测试归单测目标。同步及媒体契约、食谱与食记同步桥、共用摆盘映射及媒体仓储归应用目标。图片编码、离屏贴纸渲染器和派生成品缓存归应用目标。媒体格式、配额和摆盘同步验证归单测目标。食记分析协调器、语音转写、任务存储、日期键和拍摄元数据归应用目标。语音状态机测试归单测目标。媒体管线、食记同步、服务端分析、对话修改、时区和界面状态测试归单测目标。账号隔离与入谱体验单测归单测目标。LaunchScreen.storyboard 和 LaunchLogo.png 归应用资源。
- project.xcworkspace/ 定义工程工作区和已解析的软件包版本。
- xcshareddata/ 保存供成员共同使用的 YouPu 构建和测试方案。
- xcuserdata/ 保存本机 Xcode 状态。

- Debug 的 Bita 目标使用 `Info-Debug.plist`。默认 `YOUPU_DEV_BACKEND_HOST` 为 `127.0.0.1`、`YOUPU_DEV_BACKEND_PORT` 为 `8000`，也可用运行环境变量 `YOUPU_DEV_BACKEND_URL` 覆盖地址。Debug 清单启用 NSAllowsLocalNetworking。Release 使用公共 `Info.plist` 并显式配置 `BACKEND_URL = https://api.bita.net.cn`。

[PROTOCOL]: Update this header on change, then check AGENTS.md
