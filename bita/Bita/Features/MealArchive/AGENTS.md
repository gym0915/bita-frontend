# MealArchive/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- MealArchiveModels.swift 定义识别进度和分类。按食记分析状态选择详情卡片与列表贴纸。
- MealBalanceModels.swift 定义 7 大类与 18 细分饮食均衡模型、彩虹排序、四大营养素汇总、7 日节奏点与纯函数聚合器。
- MealPegboardSupport.swift 提供 4 套 GPU 平铺洞洞墙背景、无天气模切日期贴纸、调色盘切换器与一行 3 盘图防重叠排布算法。
- MealRainbowStickerView.swift 实现右上角同心四分之一圆模切彩虹贴纸（厚度按食材种数加权、角标显示分类与食材种数、切换日期绽放动效）。
- MealPlantCanvasView.swift 实现程序化贝塞尔枝干、手绘 PNG 优先加载与 4 套原生 SwiftUI 物理动效盆栽。
- MealBalanceSheetView.swift 提供现代画廊风营养统计 Sheet（今日/本周总能量、三大供能比例带、蛋白质/碳水/脂肪/膳食纤维 2×2 Bento 卡片、彩虹色谱分段条、7 日节奏柱与食材溯源）。
- MealArchiveView.swift 按归属日期在洞洞墙上展示可拖拽/旋转/揭起落地的盘图贴纸与右上角彩虹入口。原图和盘图共用成品显示门控。
- MealArchiveViewModel.swift 保存账号食记视图状态和按日分页缓存。汇总饮食平衡。
- MealDetailAnalysisCards.swift 使用通用扫光绘制营养分析骨架。提供独立的分析失败重试卡。
- MealDetailView.swift 展示派生成品、营养和语音调整入口。原图模式隐藏摆盘入口。
- MealEditChatView.swift 定义编辑状态模型。提供语音输入、拍照入口和无变更提示。
- MealArchiveViewModel+Analysis.swift 提交、取消和重试营养分析任务。
- MealArchiveViewModel+BatchSubmit.swift 编排多图连拍草稿的批量真实落库、独立营养分析与摆盘识别。
- MealArchiveViewModel+Media.swift 按需下载展示图片。换图后更新成品请求。更换原图时取消摆盘任务。
- MealDetailNutritionViews.swift 绘制食记营养摘要与食物行。

[PROTOCOL]: Update this header on change, then check AGENTS.md
