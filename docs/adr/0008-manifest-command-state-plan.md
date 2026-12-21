# ADR 0008: 工件清单、命令协议、状态事务与课纲变更计划

## 背景

架构审查发现：工件路径、清理行、重置删除与保留集合散落在 policy、clean 与 host；宿主动作处理为长条件链，确认弹层、延迟动作与字段状态各自维护；store 直接读取状态并按用途拼接领域规则；窗口半重复实现 agent pane 解析；课纲合并的条件散落在宿主。

## 决策

- 工件清单：`policy.ArtifactSpec` 单一声明路径、写入角色、受保护范围、清理行元数据（`cleanRow`、`cleanLabel`、`cleanHint`、`cleanOrder`、`default`、`cleanRemoveWorkspace`）、重置删除与保留集合（`resetMode`、`resetDelete`、`keepOnReset`）及 `measureRoot`。`clean.rows`、`clean.reset_paths`、`clean.keep_on_reset` 由清单派生；清理状态行按 `row.remove_workspace` 调用 `store.remove_workspace`，不再按行键或 `@state` 路径特判。
- 路径包含：`paths.is_within` 作为唯一路径包含谓词，`policy` 与 `curriculum` 共用。
- 回合快照：`policy.protected_specs(kind, target?)` 输出 `ProtectedDir { dir, exts?, exclude? }` 声明；`src/domain/snapshot.luau` 的 `capture/restore` 在注入 `Scope` 与 `Io` 上执行单文件 2 MiB、总量 8 MiB、目录 500 文件限制；`host.snapshot_scope` 与 `restore_turn_snapshot` 负责接线与告警；`turn_end` 在内存活动回合缺失时由 `agent.track.<pane>` 与 `store.read_snapshot` 重建。
- 命令协议：`src/domain/command_registry.luau` 维护宿主命令注册表，每个命令声明 `needs_snapshot`、`needs_idle`、`keep_manager`、`primary_of`、`primary_check` 与处理函数。`handle_action` 仅经 `run_command` 分派；确认弹层携带 `command { act, value }`，`confirm_yes` 关闭弹层后执行挂起命令；`overlay_primary` 由 `primary_of` 与 `primary_check` 元数据查询；`stop_workspace_agents` 的延迟动作使用 `state.continuation` 闭包。
- 弹层表单：`src/ui/overlay_form.luau` 持有 `layer.ov.<key>` 字段、默认值、焦点、编辑操作与渲染 props，host 与 render 共用；取代 `state.fields`、`state.focus`、`field_meta` 与 `state.after_stop`。
- 状态事务：`src/domain/state_io.luau` 在注入 `Io` 上完成 checked 读取、`.bak` 恢复、损坏主文件另存 `.corrupt` 与大小限制；`src/adapters/store.luau` 仅经 `platform` 访问 Tern 的文件、JSON 编解码、kv 与插件数据，提供 `update_notes`、`update_teacher`、`update_templates`、`update_workspace_meta` 事务；领域规则与补丁运算位于 `notes`、`teacher`、`note_templates`、`workspace_meta` 的 `apply_patch`。`snap.meta` 是会话字段唯一来源；`snap.workspace` 持有工作区标识、显示名、根目录、创建时间、配置状态以及状态/视图/答疑路径字段，不复制会话字段。
- 窗口 agent pane：`src/domain/agent_resolver.luau` 统一校验参数、复用活动 pane、通过 agents API 或 layout split 启动、登记跟踪与返回失败原因；`window.resolve_or_start_agent` 注入 cx 适配层；`open_agent` 与 `inject_agent` 只保留聚焦、提示词投递与延迟逻辑。
- 课纲变更：`curriculum.plan_change` 生成 `ChangePlan { mode, targetId, restart, issues, error, collection, entry, topic, now }`，`merge_draft(plan)` 只消费该计划；`wants_rewrite` 对单字否定词“别”按完整词边界判断；`draft_schema_text` 与 `RESTART_RULE` 由 `prompts` 与 `rules` 共用。

## 后果

- 新增或调整工件、清理项、重置项只修改 `policy.ARTIFACTS`。
- 宿主命令的前置条件、弹层主操作与确认目标集中在命令注册表条目。
- 状态读取失败时所有事务写入中止，损坏主文件另存 `.corrupt` 且保留最后有效的 `.bak`。
- 领域补丁与协议模块可在本地 `luau.exe` 直接测试；Tern 依赖局限于 `src/adapters/` 与根入口。

## 状态

已采纳（2026-12-21）。
