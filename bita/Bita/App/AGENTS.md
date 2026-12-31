# App/
> L2 | Parent: ../../../AGENTS.md

- AppDependencies+Debug.swift：构造调试环境与测试数据。默认测试注入已登录会话、复用重试原文并返回请求盘面种子的任务 API 替身和内存任务存储。`--auth-testing` 从空内存会话开始，连接 Debug 后端。食记菜单测试使用已分析的食记。
- AppDependencies.swift：为认证、入谱、同步和摆盘目录同步共享后端客户端。登录后为食谱、食记及灶单装配共用写入上下文，并创建同步状态和媒体管线。上传和下载共用账号媒体索引。注入食记任务接口与账号任务存储。设置界面测试使用内存同步状态。
- AppRoute.swift：定义应用页面、导航路径和路由状态。
- AppPushDelegate.swift：接收 APNs Device Token、前台远端推送静默分流与通知点击路由，兼容本地提醒。
- NotificationPrePromptSheet.swift：首次提交异步 AI 任务时展示通知价值前置引导弹层。
- AppSectionView.swift：装配食谱库、灶单和食记首页。传入日历日期索引、回填和可见图下载回调。
- CookingMealConfirmSheet.swift：显示已记录菜品列表，返回用户为本次食记选择的菜品。
- App.swift 注入账号订阅状态与动态摆盘目录同步服务，启动/切前台/恢复网络时触发目录条件拉取。持有账号媒体缓存和任务，并在首次安装未登录时前置展示新客引导页。关闭时释放账号内存和合成任务。成品落盘后按队列保护条件维护媒体配额。
- RootChromeState.swift：按路由同步顶部选中项和页面位置，保存导航外壳状态，将支持按压缩放与触感反馈的一级导航 Logo 作为当前栏目的设置入口。
- RootOverlays.swift 装配底部浮层、异步入谱和拍照。食记确认启动营养分析。主体展示还启动摆盘识别。
- RecipeCompletionToastView.swift：在前台显示新食谱。胶囊复用绑定盘面并转发打开和收起操作。
- RootToastCenter.swift：统一管理 5 类顶层轻提示状态、自动消失任务与顶部 Toast 叠层视图。
- RootPushRouteHandler.swift：处理远程推送深链同步校验与前台推送防抖刷新。
- RootView.swift：按账号权益分流入谱提交，持有全局会员提示弹层栈并挂载最上层消费宿主。装配账号导航、日期回填、图片下载与顶层弹层入口，委托 Toast 与推送路由模块。

[PROTOCOL]: Update this header on change, then check AGENTS.md
