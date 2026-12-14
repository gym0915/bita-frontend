# MealArchive/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- MealArchiveModels.swift 定义识别进度和分类。按食记分析状态选择详情卡片与列表贴纸。
- MealBalanceModels.swift 定义 7 大类与 18 细分饮食均衡模型、盆栽花朵映射及纯函数聚合器。
- MealPlantCanvasView.swift 实现程序化贝塞尔枝干、手绘 PNG 优先加载与 4 套原生 SwiftUI 物理动效盆栽。
- MealBalanceSheetView.swift 提供顶部瓷釉叠色浮岛胶囊（Ceramic Swatch Pill）与今日/本周饮食色谱详情 Sheet（7 大类/18 细分菜品溯源）。
- MealArchiveView.swift 在日历下显示原生下拉刷新和照片瀑布流。空态显示加载错误。
- MealArchiveViewModel.swift 按归属日期读取和缓存照片。分页与详情按需下载展示图。新建、对话修改和重试调用账号任务协调器。同步后刷新营养、对话、饮食均衡和摆盘。前景就绪后提供文件 URL，再调用 MobileSAM。
- MealDetailAnalysisCards.swift 提供营养分析骨架、扫光与失败重试卡。
- MealDetailView.swift 按记录时区显示时分，按分析状态显示骨架、非食物总结、只读营养或重试。营养卡显示估算说明、未食用标签及食材成品重量。详情按需下载展示图和摆盘素材。更多菜单提供删除入口。
- MealEditChatView.swift 展示编辑消息、焙茶 3×3 `latticeOrbit` 对话加载指示器、输入框、失败文案和原地重试按钮。

[PROTOCOL]: Update this header on change, then check AGENTS.md
