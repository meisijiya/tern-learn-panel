# ADR 0005: 工作区状态随学习目录迁移

> 本条相关约定已被 ADR 0010 取代。

## 背景

原 ADR 0002 把课纲状态、会话、批注、笔记索引、老师风格、笔记模板与规则放在 Tern 插件数据目录，只把用户可见产物放在学习目录。该方案无法把学习目录移动到另一台机器后直接恢复会话与批注；面板重启也会丢失会话 ID。

## 决策

- 持久状态与课程视图放在学习目录的 `.workbench/`：
  `workspace.json`、`curricula.json`、`curricula.backup.json`、`annotations.json`、`notes.json`、`answers.json`、`sessions.json`、`teacher.json`、`note_templates.json`、`rules/teach.md`、`views/`；旧版 `curriculum.json`、`curriculum.backup.json`、`curriculum.pending.json` 只在读取与迁移时兼容。
- `notes`、`teacher`、`note_templates`、`workspace_meta` 的写入经 `src/adapters/store.luau` 事务接口（`update_notes`、`update_teacher`、`update_templates`、`update_workspace_meta`）：先 checked 读取，再由领域模块补丁函数修改并写回；读取失败时事务中止，不以默认值覆盖原文件。其他状态文件由各自的 checked/write 函数维护。`src/domain/state_io.luau` 在旧主文件有效时写 `.bak`，主文件损坏时另存 `.corrupt` 并保留最后有效的 `.bak`。
- 快照以 `snap.meta` 为会话字段（主/配置/辅导会话 ID、`mainSeededAt`、`resetAt`）的唯一来源；`snap.workspace` 持有工作区标识 `id`、显示名、根目录、创建时间、配置状态以及状态/视图/答疑路径，不复制会话字段。
- 清理行、重置删除路径与重置保留集合由 `policy.ARTIFACTS` 的工件清单派生；清理 `.workbench` 行由 `cleanRemoveWorkspace` 元数据触发 `store.remove_workspace`。
- 课程 HTML 仍在 `lessons/`、专题速查仍在 `reference/`、提炼笔记仍在 `notes/`；状态目录由应用维护，会话按 `policy` 写权限保护。
- 插件数据目录保留 `registry.json`（本机工作区列表）、临时 `kv.json`（面板动作通道、agent 跟踪、底部小组件摘要等只缓存状态），以及可再生的 `cache/<id>/snapshots/`（按 pane 的临时回合快照）；快照不随目录迁移。
- 回合快照只保护课纲、课程与他人文档等工件，不整体恢复 appState（会话、工作区、老师风格、批注索引、规则）；这些文件由宿主在回合中写入（如 `startedAt`、合并与用户编辑），整体回滚会抹掉宿主写入。状态写权限仍由 `policy.can_write` 限定。
- 打开旧工作区时自动把 `<plugin-data>/workspaces/<id>/` 中的持久状态复制迁移到 `<root>/.workbench/`（跳过 `views/`、`snapshots/` 缓存）；复制成功并确认 `workspace.json` 后删除旧目录；失败则继续从旧目录读取，避免数据丢失。
- “从列表移除”只删除注册登记，保留学习目录及 `.workbench/`，可重新导入恢复；清理/重置的产物删除有二次确认。
- 当前阶段状态文件按需读取（视图/快照在打开时按需生成或读取），暂不做远程/分页加载；接口保留 `store.state_path` 以便后续按需扩展。

## 状态

已采纳（2026-12-20），取代 ADR 0002 的状态存放决策；2026-12-21 补充事务写入、快照 meta 单一来源与清单派生规则。
