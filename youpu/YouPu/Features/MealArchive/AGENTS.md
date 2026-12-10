# MealArchive/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- MealArchiveModels.swift 定义识别进度、分类和分析结果。
- MealBalanceModels.swift 定义 7 大类与 18 细分饮食均衡模型、盆栽花朵映射及纯函数聚合器。
- MealPlantCanvasView.swift 实现程序化贝塞尔枝干、手绘 PNG 优先加载与 4 套原生 SwiftUI 物理动效盆栽。
- MealBalanceSheetView.swift 提供顶部瓷釉叠色浮岛胶囊（Ceramic Swatch Pill）与今日/本周饮食色谱详情 Sheet（7 大类/18 细分菜品溯源）。
- MealArchiveView.swift 连接日期、顶部瓷釉叠色浮岛胶囊、瀑布流和食记交互。
- MealArchiveViewModel.swift 按日期读取分页照片并刷新分析结果。账号关闭时停止 AI 任务并结束后台活动。
- MealDetailAnalysisCards.swift 提供营养分析骨架、扫光与失败重试卡。
- MealDetailView.swift 展示照片详情、Liquid Glass 摆盘入口、无文字同构骨架扫光加载态、营养摘要和食材明细。补拍相机打开和落地状态同步到 AppSession。
  照片滚动位置控制共用的详情页顶部导航背景。
- MealEditChatView.swift 展示编辑消息、焙茶 3×3 `latticeOrbit` 对话加载指示器、输入框和重试按钮。

[PROTOCOL]: Update this header on change, then check AGENTS.md
