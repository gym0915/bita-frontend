# App/
> L2 | Parent: ../../../AGENTS.md

- AppDependencies+Debug.swift：构造调试环境与测试数据。默认测试注入已登录会话、返回请求盘面种子的任务 API 替身和内存任务存储。`--auth-testing` 从空内存会话开始，连接 Debug 后端。食记菜单测试使用已分析的食记。
- AppDependencies.swift：为认证、入谱和同步共享后端客户端。登录后装配账号仓库、同步存储和媒体管线。上传和下载共用账号媒体索引。注入食记任务接口与账号任务存储。设置界面测试使用内存同步游标。
- AppRoute.swift：定义应用页面、导航路径和路由状态。
- AppSectionView.swift：装配食谱库、灶单和食记首页。传入导航状态、刷新与分页回调。
- App.swift：按账号持有合成图缓存、同步桥、协调器和食记模型。会话结束前关闭账号作用域。关闭账号时清除合成图，取消账号任务并清扫媒体临时文件。
- RootChromeState.swift：保存导航外壳状态并汇总记录与图片状态，绘制首页设置按钮的未同步徽标。
- RootOverlays.swift：组装底部浮层、入谱和拍照流程。向详情传入食谱快照与账号缓存，并订阅同步落库状态。
- RecipeCompletionToastView.swift：在前台显示新食谱。胶囊复用绑定盘面并转发打开和收起操作。
- RootView.swift：组装导航和账号生命周期。以食谱库快照初始化详情。启动、回前台和联网恢复时触发同步与食记轮询。时区变更时保留食记归属日期。协调灶单批量食记、食记刷新和入谱完成提示。

[PROTOCOL]: Update this header on change, then check AGENTS.md
