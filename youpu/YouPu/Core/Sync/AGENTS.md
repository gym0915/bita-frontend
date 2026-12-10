# Sync/

> L2 | Parent: [Core](../AGENTS.md)

- SyncCoordinator.swift 串行推送账号变更并分页拉取。协调器持久化幂等键与待确认状态，重推版本冲突，隔离失败项，并在整页落库后提交游标。

[PROTOCOL]: Update this header on change, then check AGENTS.md
