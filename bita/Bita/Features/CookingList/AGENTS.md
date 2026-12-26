# CookingList/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- CookingCountdownStore.swift 保存当前账号的倒计时。账号上下文关闭时清空倒计时并取消 AlarmKit 提醒。
- CookingDishSectionViews.swift 提供准备与制作页签共用的菜品分组头、移除按钮、来源缺失提示与步骤详情组件。
- CookingListView.swift 编排灶单状态页、折叠导航、页签切换、底栏显隐与倒计时定位。
- CookingListViewModel.swift 连接灶单状态和仓库。
- CookingPreparationView.swift 渲染灶单准备页签的菜品备菜步骤与倒计时锚点。
- CookingShoppingView.swift 渲染灶单采购页签的分类食材、可替代提示、勾选重排与来源明细。
- CookingStepTimerContent.swift 展示步骤计时内容。
- CookingStepsView.swift 渲染灶单制作页签的烹饪步骤、菜品移除与倒计时锚点。
- CookingTimerFlowLayout.swift 排列步骤计时组件。
- CookingTimerSentence.swift 解析步骤正文中的计时内容。

[PROTOCOL]: Update this header on change, then check AGENTS.md
