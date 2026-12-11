# YouPuTests/

> L2 | Parent: [项目规范](../../AGENTS.md)

- CurrentRecipeFixtures.swift 创建食谱模型测试数据。
- CurrentRecipeModelTests.swift 检查食谱映射、盘面 JSON 载荷与旧载荷兼容。
- MealSyncTests.swift 验证食记映射、日期编码、冲突、图片同步、贴纸等待与摆盘恢复。
- MediaPipelineTests.swift 验证图片预处理、上传断点、对象传输安全、下载校验和会话失效。
- MealArchivePerformanceTests.swift 验证食记贴纸渲染、图像缓存、分页投影和取消刷新。
- MealEditAITests.swift 检查食记编辑请求和响应。
- MasonryLayoutTests.swift 检查瀑布流坐标、列归属、窗口裁剪和单列边界。
- RecipeEntryPolishTests.swift 提供入谱体验测试套件，验证失败卡摘录、草稿持久化与隔离、完成轻提示边界及新增中英文文案。
- RecipeSyncTests.swift 验证队列合并、飞行中编辑、冲突自愈、异常隔离、分页落库、会话失效、账号隔离与请求编码。
- RecipeEditingTests.swift 验证单位、编辑规则、修饰词展示、两阶段墨晕时钟。
- RecipeMealNutritionTests.swift 检查食谱和食记的营养数据、批量写入、盘面资源加载、新菜谱选盘、瓷盘贴纸及查重。
- WeeklyCalendarDatesTests.swift 检查周边界和日期选择。
- AppIntegrationTests.swift 包含应用级单元测试，覆盖入谱原文长度边界、队列去重、页脚与整理卡中英文文案、旧任务存储、通知和食记展示图降级。
- Fixtures/ 存放测试图片。

- AccountDataIsolationTests.swift 验证账号存储和图片隔离。验证退出或会话失效后保留队列与缓存、清理媒体临时文件和倒计时，以及重新挂载后续传。
- AuthSessionTests.swift 验证会话存储、安装标识、认证与任务共用单飞刷新、主动校验与会话状态。
- ServerRecipeJobTests.swift 验证阶梯轮询、429 幂等重试、旧任务解码和状态文案。也验证断网等待、盘面绑定和账号收口。

[PROTOCOL]: Update this header on change, then check AGENTS.md
