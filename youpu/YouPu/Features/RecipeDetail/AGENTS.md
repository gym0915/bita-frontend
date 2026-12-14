# RecipeDetail/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- RecipeCookingFlight.swift 定义加入灶单时的抛物线飞行几何与覆盖层动效。
- RecipeDetailHero.swift 优先显示账号缓存的最新合成图，再显示本机展示图。后台合成或解码高分辨率图。无可用图时显示空盘。
- RecipeDetailOverview.swift 绘制菜系标签与一体式暖白概览仪表板卡片（时间、份量、难度与全宽口感栏）。
- RecipeDetailSections.swift 绘制去 Emoji 线性图标章节头、暖白食材卡、器具胶囊芯片、序号徽章步骤列表与暖杏贴士便签卡。
- RecipeDetailView.swift 编排滚动详情、顶图缓存、媒体下载、食谱删除确认、选盘和拍照。相机状态同步到 AppSession。
- RecipeDetailViewModel+Editing.swift 从最新食谱保存用量并下载媒体。换图后通过账号同步清理旧图。
- RecipeUseAmountSheet.swift 以紧凑弹窗提供数量步进、单位胶囊和保存操作。
- RecipeDetailViewModel.swift 用食谱库快照初始化详情。摆盘保存写入展示图、预热列表图并更新详情合成图缓存。向账号协调器提交前景识别。
- RecipeMealRecorder.swift 写入食谱及灶单来源的食记。下载缺失的来源图片，按当前摆盘合成展示图。
- RecipeStepContent.swift 绘制步骤正文、独立用量点击层、粗体小标题、暖底内联用量胶囊、灶单高亮划线、只读步骤时长胶囊与步骤贴士。
- RecipeStepPresentation.swift 解析步骤锚点用量、修饰词、高亮字符偏移与时长份量格式。

[PROTOCOL]: Update this header on change, then check AGENTS.md
