# RecipeLibrary/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- InkBloom.metal 按扩散量显露透明花纹，并按显色量从淡彩过渡到釉下全彩。透明、零进度和满色像素提前返回。
- RecipeArtworkView.swift 加载展示图并定义卡片和顶图的解码尺寸。展示图下载期间显示空盘和进度。
- RecipeLibraryGenerationCardPresentation.swift 按任务阶段、时长和尝试次数生成状态文案。离线和落库收尾状态优先显示。失败卡优先显示服务端原因，按失败数量选择重试操作，并提供删除摘录。
- RecipeLibraryView.swift 在分类栏下显示原生下拉刷新。将状态卡挂在分类列表前，并在落库后切换到正式菜谱卡。首次整理满 30 秒时刷新文案。卡片入场随标签页切换，详情返回时不重播。后台图片元数据任务固定启动时的账号目录。
- RecipeLibraryViewModel.swift 查询菜谱及分类计数，并共享落库收尾状态。
- RecipeOrganizingCardView.swift 以 30 fps 更新透明花纹。静态素盘复用正式卡的贴纸布局与缓存。离线时暂停状态脉动。失败卡底部并排放置两行原因和重试按钮。正文打开编辑，菜单用原文摘录确认删除。
- RecipeOrganizingPlateCatalog.swift 按 UUID 稳定映射成品、素盘和花纹资源。正式菜谱卡、详情页和食记共用成品图。为新菜谱生成匹配最少使用盘面的 UUID，同次数时避开最近盘面。

[PROTOCOL]: Update this header on change, then check AGENTS.md
