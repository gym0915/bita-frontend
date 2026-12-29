# RecipeEntry/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- RecipeEntryDraftStore.swift 仅为普通入谱按账号保存草稿。集中处理防抖写入、立即落盘和清空。
- RecipeEntryView.swift 提供原文编辑器、空白态示例填充芯片和活页页脚。展示校验和去重提示，提供粘贴、清空、撤销、字数和收起键盘。普通入谱恢复草稿。提交被接收后清空草稿并关页，计费拦截时保留草稿留在当前页。
- RecipeEntryViewModel.swift 复用原文校验规则，提供入谱草稿生成、编辑和保存。
- RecipeGenerationCoordinator.swift 保存分诊、候选和确认请求，区分 Pro 后台提交与免费原地提交。单菜转入子任务，多菜确认后独立轮询。传递任务菜名和阶段。保留拒绝原文供修改。多菜子任务按服务端任务 ID 精确重试。缺少任务 ID 时重新分诊。
- RecipeSourceValidation.swift 按 UTF-16 校验 1 至 20000 单元，在 18000 单元预警，并规范化去重文本。
- RecipeStreamProgressParser.swift 增量读取菜名、食材和步骤。快照提供本地化摘要和进度。

[PROTOCOL]: Update this header on change, then check AGENTS.md
