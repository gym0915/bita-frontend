# App/
> L2 | Parent: ../../../AGENTS.md

- AppDependencies+Debug.swift：构造调试环境与测试数据。默认测试注入已登录会话、任务 API 替身和内存任务存储。`--auth-testing` 从空内存会话开始，连接 Debug 后端。
- AppDependencies.swift：为认证、入谱和同步共享后端客户端。登录后装配账号仓库、同步存储和媒体管线。
- AppRoute.swift：定义应用页面、导航路径和路由状态。
- AppSectionView.swift：装配食谱库、灶单和食记首页。传入导航状态、刷新与分页回调。
- App.swift：按会话创建账号作用域、食记同步桥与协调器。关闭时取消同步、入谱和媒体任务，清扫媒体临时文件。
- RootChromeState.swift：保存导航外壳状态并汇总记录与图片状态，绘制首页设置按钮的未同步徽标。
- RootOverlays.swift：组装底部浮层、灶单营养按钮、入谱弹层和拍照流程。将账号草稿键传给入谱页。详情页订阅同步落库状态。
- RecipeCompletionToastView.swift：在前台显示新食谱。胶囊复用绑定盘面并转发打开和收起操作。
- RootView.swift：组装根视图并协调生命周期、导航和功能模块事件。触发启动、回前台和联网恢复时的同步与上传。进入后台时申请上传收尾时间。落库后刷新食谱库与灶单。合并手动刷新与同步落库触发的食记重载。转发失败任务编辑与落库事件，显示完成提示并打开详情。协调灶单批量加入食记和营养分析。账号关闭时停止根视图持有的任务。

[PROTOCOL]: Update this header on change, then check AGENTS.md
