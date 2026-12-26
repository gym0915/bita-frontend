# RecipeLibrary/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- InkBloom.metal 按扩散量显露透明花纹，并按显色量从淡彩过渡到釉下全彩。透明、零进度和满色像素提前返回。
- RecipeArtworkView.swift 按媒体角色显示成品或空盘。原图和盘图共用成品显示门控。
- RecipeLibraryGenerationCardPresentation.swift 按任务阶段和耗时生成叠牌文案与失败重试操作。
- RecipeLibraryView.swift 展示分诊反馈、候选选择和独立入谱任务卡。保留列表刷新与回填。
- RecipeLibraryRowCard.swift 显示食谱卡片，按可见性请求未摆盘展示图。
- RecipeLibraryViewModel.swift 查询菜谱及分类计数，并共享落库收尾状态。
- RecipeOrganizingCardView.swift 将待掌勺弧形字与盘图整体模切。以 30 fps 更新透明花纹。静态素盘复用正式卡的贴纸布局与缓存。离线时暂停状态脉动。失败卡底部并排放置两行原因和重试按钮。正文打开编辑，菜单用原文摘录确认删除。
- RecipeOrganizingPlateCatalog.swift 按 UUID 稳定映射成品、素盘和花纹资源。正式菜谱卡、详情页和食记共用成品图。为新菜谱生成匹配最少使用盘面的 UUID，同次数时避开最近盘面。

[PROTOCOL]: Update this header on change, then check AGENTS.md
