# RecipeDetail/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- RecipeCookingFlight.swift 定义加入灶单时的抛物线飞行几何与覆盖层动效。
- RecipeDetailHero.swift 绘制菜盘舞台。缺少实拍图时使用食谱绑定的静态瓷盘。绘制器皿柔光晕、椭圆接触影、下拉微放与 Liquid Glass 摆盘按钮，并提供滚动进度纯计算。
- RecipeDetailOverview.swift 绘制菜系标签与一体式暖白概览仪表板卡片（时间、份量、难度与全宽口感栏）。
- RecipeDetailSections.swift 绘制去 Emoji 线性图标章节头、暖白食材卡、器具胶囊芯片、序号徽章步骤列表与暖杏贴士便签卡。
- RecipeDetailView.swift 编排弹性滚动详情页、连续渐显顶栏、暖纸内容承托层、拍照/摆盘流与底部操作栏。
  标题滚动位置控制共用的详情页顶部导航背景。相机打开和落地状态同步到 AppSession。
- RecipeDetailViewModel+Editing.swift 从仓库最新记录保存单条用量，并记录账号同步变更。
- RecipeUseAmountSheet.swift 以紧凑弹窗提供数量步进、单位胶囊和保存操作。
- RecipeDetailViewModel.swift 提供详情状态、食谱删除、贴纸取消和食记快照写入器。删除时清理本机灶单引用并记录账号同步变更。
- RecipeStepContent.swift 绘制步骤正文、独立用量点击层、粗体小标题、暖底内联用量胶囊、灶单高亮划线、只读步骤时长胶囊与步骤贴士。
- RecipeStepPresentation.swift 解析步骤锚点用量、修饰词、高亮字符偏移与时长份量格式。

[PROTOCOL]: Update this header on change, then check AGENTS.md
