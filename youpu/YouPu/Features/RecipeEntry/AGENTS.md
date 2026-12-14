# RecipeEntry/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- RecipeEntryDraftStore.swift 仅为普通入谱按账号保存草稿。集中处理防抖写入、立即落盘和清空。
- RecipeEntryView.swift 提供原文编辑器和活页页脚。展示校验和去重提示，提供粘贴、清空、撤销、字数和收起键盘。普通入谱恢复草稿。提交被接收后清空草稿并立即关页。
- RecipeEntryViewModel.swift 复用原文校验规则，提供入谱草稿生成、编辑和保存。
- RecipeGenerationCoordinator.swift 提交本地盘面种子，按本地任务文件续查。按最短等待时长分阶轮询并同步尝试次数。并发超限时保留原文和幂等键。断网保留整理态。结果按服务端食谱 ID 落库。账号关闭时取消请求，保留已受理任务并将未受理提交标为失败。
- RecipeSourceValidation.swift 定义 3 至 3500 字校验、3150 字预警和去重规范化。
- RecipeStreamProgressParser.swift 增量读取菜名、食材和步骤。快照提供本地化摘要和进度。

[PROTOCOL]: Update this header on change, then check AGENTS.md
