# RecipeDetail/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- RecipeCookingFlight.swift 定义加入灶单时的抛物线飞行几何与覆盖层动效。
- RecipeDetailHero.swift 从食谱媒体构建原图与盘图请求。通过同一门控展示成品。
- RecipeDetailOverview.swift 绘制菜系标签与一体式暖白概览仪表板卡片（时间、份量、难度与全宽口感栏）。
- RecipeDetailSections.swift 绘制去 Emoji 线性图标章节头、暖白食材卡、器具胶囊芯片、序号徽章步骤列表与暖杏贴士便签卡。
- RecipeDetailView.swift 编排滚动详情、下拉刷新、食谱删除确认、选盘和拍照。把图像加载失败传给根视图。
- RecipeDetailViewModel+Editing.swift 使用同步队列保存编辑。未摆盘展示图和选盘所需素材分别按需加载。
- RecipeUseAmountSheet.swift 以紧凑弹窗提供数量步进、单位胶囊和保存操作。
- RecipeDetailViewModel.swift 保存原图或主体照片。原图取消摆盘任务。主体使用已保存的前景识别和分割。原图与盘图由成品门控加载。
- RecipeMealRecorder.swift 冻结食谱为食记。复制当前展示形态和摆盘素材。
- RecipeStepContent.swift 绘制步骤正文、独立用量点击层、粗体小标题、暖底内联用量胶囊、灶单高亮划线、只读步骤时长胶囊与步骤贴士。
- RecipeStepPresentation.swift 解析步骤锚点用量、修饰词、高亮字符偏移与时长份量格式。

[PROTOCOL]: Update this header on change, then check AGENTS.md
