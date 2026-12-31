# PlatePicker/
> L2 | Parent: [Features](../AGENTS.md)

- PlatePickerView.swift: 展示选盘舞台、双源器皿托盘与食物提取过渡页，打开时触发动态目录同步，为 Pro 限定器皿展示胡桃金角标并在保存时校验会员餐盘权益。
- PlatePickerViewModel.swift: 从在架目录恢复选盘状态，下架后切换到首个在架盘、器皿权限判定、云端器皿按需加载与轮廓缓存预热并提交合成结果。 权限优先读取 isPro，缺失时按基础盘 ID 判定。

[PROTOCOL]: Update this header on change, then check AGENTS.md
