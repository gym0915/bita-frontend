# MealArchive/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- MealBalanceModels.swift 定义 8 大类与 18 细分饮食均衡模型、彩虹排序、整数供能比、食材别名去重与来源合并、七日营养数据与纯函数聚合器。
- MealPegboardSupport.swift 提供 浅核桃色交错竖孔背景、模切日期贴纸、回到今日按钮与三列盘图排布与摆放层级计算。
- MealIndexTabsView.swift 实现洞洞墙右上角顶边垂挂的 8 条手账彩纸索引贴（切日波浪伸缩、新类过冲贴签、同类呼吸、轻点/下拉阻尼呼出统计页、按住横向拨动速览与拖拽退让）。
- MealBalanceSheetView.swift 默认半屏起跳并支持上拉全屏与点选分类自动展开，用八类环形图、食材溯源与四项营养数据呈现当日摄入和本周记录日均（本周经 SubscriptionManager.hasFullNutritionHistory 校验，未解锁时呈现高斯模糊预览与解锁浮层卡并打开会员页）。
- MealArchiveStickerViews.swift 渲染洞洞墙单张贴纸盘图/原图转场、模切菜名标签及长按拖放 UIKit 手势桥接。
- MealArchiveView.swift 按归属日期在洞洞墙上展示可上滑滚动、长按拖拽和旋转的盘图贴纸与右上角彩虹入口。食物图与名称共用模切外沿，就绪后依次落下。回到前台时从队首继续入场。
- MealArchiveViewModel.swift 保存账号食记视图状态和按日分页缓存。汇总饮食平衡。
- MealDetailAnalysisCards.swift 使用通用扫光绘制营养分析骨架。提供独立的分析失败重试卡。
- MealDetailView.swift 展示派生成品、营养、手动分量编辑和语音调整入口。换图相机显示当前食记名。原图模式隐藏摆盘入口。
- MealEditChatView.swift 定义编辑状态模型。提供即时语音输入、进度条倒计时胶囊、拍照入口和无变更提示。
- MealArchiveViewModel+Analysis.swift 提交、取消和重试营养分析任务。按日和周汇总仓储快照与预览值。
- MealArchiveViewModel+ManualEdit.swift 按食记串行排队提交手动分量，连续编辑自动接力最新快照编号，预览后读取权威版本或回滚。
- MealPortionEditSheet.swift 编辑食物或食材的食用状态和克重，支持连按、直输和快捷增减。
- MealNutritionEstimateInfoSheet.swift 从免责声明打开热量换算与估算误差说明。
- MealArchiveViewModel+BatchSubmit.swift 编排多图连拍草稿的批量真实落库、独立营养分析与摆盘识别。
- MealArchiveViewModel+Media.swift 按需下载展示图片。换图后更新成品请求。更换原图时取消摆盘任务。

[PROTOCOL]: Update this header on change, then check AGENTS.md
