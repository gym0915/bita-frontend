# Domain/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- CookingList.swift 定义灶单快照、采购项和用量汇总。
- MealLocalDateFormatter.swift 将归属日期转换为公历键和查询日历日期。按记录时区格式化时分。
- MealNutritionCalculator.swift 按每 100g 基准重算食材、食物与整餐，定义手动编辑意图和分量步长。
- MealSnapshot.swift 定义食记快照与食材用量。
- PlateSelection.swift 定义单盘三图器皿模板（含可选 Pro 标记、素盘和纹理）、选盘分类、选择状态与合成布局常量。
- PlatingCatalog.swift 定义 vessels 契约、相对路径解析、云端上架与下架优先的目录合并、按权限字段完整性恢复 ETag 和可观测状态。
- Recipe.swift 定义食谱值模型、照片绑定、摆盘状态、服务端版本、有效盘面 ID 和步骤用量投影。
- RecipeEditing.swift 定义单条食谱用量编辑纯函数。
- RecipeFixtures.swift 提供食谱样本。
- RecipeGenerationTask.swift 定义食谱生成任务。

[PROTOCOL]: Update this header on change, then check AGENTS.md
