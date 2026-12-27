# PlatePicker/
> L2 | Parent: ../../../../AGENTS.md

- PlateImageComposer.swift: 合成器皿与食物，输出模切贴纸图片。
- PlatePickerView.swift: 展示选盘舞台、器皿托盘与食物提取过渡页。准备页接收已解析的前景 URL，保留底部状态文案与浮起投影，主体通过 `PlatingPreparationEffect` 默认驱动清透物理水面光学 `edibleCausalRipple`（Snell 折射、视差焦散、天光镜面高光与菲涅尔水膜），并保留 `edibleLiquidRipple`、`edibleLiquidFlow` 与 `edibleStickerLift` 备选。
- PlatePickerViewModel.swift: 维护选盘状态，预热轮廓缓存并提交合成结果。
- PlateSelection.swift: 定义器皿模板、选盘状态与合成布局常量。

[PROTOCOL]: Update this header on change, then check AGENTS.md
