# PlatePicker/
> L2 | Parent: ../../../../AGENTS.md

- PlateImageComposer.swift: 合成器皿与食物，输出模切贴纸图片。
- PlatePickerView.swift: 展示选盘舞台、器皿托盘与食物提取过渡页。准备页接收已解析的前景 URL，主体以贴纸浮起特效呈现，`PlatingPreparationEffect` 选择 edibleStickerLift 或回滚用的 edibleLiquidRipple。
- PlatePickerViewModel.swift: 维护选盘状态，预热轮廓缓存并提交合成结果。
- PlateSelection.swift: 定义器皿模板、选盘状态与合成布局常量。

[PROTOCOL]: Update this header on change, then check AGENTS.md
