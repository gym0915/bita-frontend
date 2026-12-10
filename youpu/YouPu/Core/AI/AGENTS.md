# AI/

> L2 | Parent: [Core](../AGENTS.md)

- AIModelTransporting.swift 定义模型请求场景与传输接口。
- AIService.swift 定义菜谱生成、图像识别和连接测试的接口与错误。
- DeepSeekAIClient.swift 调用 DeepSeek，解析并校验模型响应。
- DeepSeekConfiguration.swift 定义模型请求配置、JSON 值和响应解码结构。
- DeepSeekTransport.swift 发送 DeepSeek 请求并解析流式响应。
- DishRegionAnalysis.swift 定义菜品分割输入点和模型响应映射。
- MealEditAI.swift 校验模型返回的食记编辑结果。
- MockRecipeDraftGenerator.swift 为 Debug 环境提供可配置的菜谱草稿和连接结果。
- RecipeBackgroundActivity.swift 为模型任务提供系统后台执行与进度。
- RecipeDraft.swift 定义食谱 v1 内容。同步边界校验必填字段、枚举和步骤引用。
- RecipeMealNutrition.swift 定义菜谱食记营养分析的请求与响应。

[PROTOCOL]: Update this header on change, then check AGENTS.md
