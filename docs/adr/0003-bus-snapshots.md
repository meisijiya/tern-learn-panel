# ADR 0003: 面板↔窗口动作通道、回合快照与合并

## 背景

Tern 的宿主块不能直接调用窗口能力（浏览器、文档、agent、layout）。上游通过 HTTP API 完成同一件事。另上游用同步拷贝保护受保护文件，而 Tern 的 agent 回合由窗口事件驱动。

## 决策

- 面板与窗口半通过 Tern kv 通信：面板生成递增 `seq`，写 `bus.req.<pane>`；窗口轮询读取、执行能力、清空请求、写 `bus.res.<pane>` 并发 `{ev="action",id="bus",act="refresh"}`；同一面板同一时间只允许一个未完成动作。窗口 reload 后按 `bus.req` 重新驱动。
- 窗口路由对 `tern-learn-workbench://annotate|ask|open` 的请求写 `bus.pending.<panel>` 并可 toast/复制引用；路由能力受 `features.ROUTE_BRIDGE` 控制，浏览器导航实际收不到（见 ADR 0004）。
- 回合生命周期：
  1. `agent_state` 从非 `working` 进入 `working` 时，宿主经 `snapshot_mod.capture` 捕获受保护快照并落盘插件数据 `cache/<id>/snapshots/<pane>.json`；主会话额外备份课纲。
  2. `agent_finished` 读取 transcript 最近消息（lastUser/lastAssistant 截断 1500 字）写 `agent.result.<pane>`，发送 `turn_end`。
  3. `pane_closed` 若回合未结束则发送一次 `turn_end` 并清理跟踪。
  4. `turn_end` 先经 `snapshot_mod.restore` 恢复快照（写回被改动的受保护文件，删除受保护目录中新增文件，跳过超限文件并告警），再按 kind 合并：setup 更新配置状态与注册表名称；main 经 `curriculum.plan_change`/`merge_draft` 合并课纲、处理 restart 重置、重写 `CURRICULUM.md`；lesson 校验目标文件并更新 file/status/sessionId；note 解析标签、删除首行标签注释并更新索引状态；最后写入会话 `lastAssistant`。
  5. 窗口 reload 后内存活动回合丢失时，`turn_end` 从 `agent.track.<pane>` 与 `store.read_snapshot` 重建活动回合再恢复与合并。
- 快照保护范围由 `policy.protected_specs(kind, target?)` 输出的 `ProtectedDir { dir, exts?, exclude? }` 声明：目录列出时排除本课自己的文件；单文件上限 2 MiB、总量 8 MiB、目录最多 500 文件；超限跳过并提示。
- 宿主命令由 `src/domain/command_registry.luau` 注册：每个命令声明快照/空闲前置条件与处理函数；弹层主操作由 `primary_of`/`primary_check` 元数据查询；确认弹层携带 `command { act, value }`，`confirm_yes` 关闭后执行目标命令；stop 后延迟动作使用 `state.continuation` 闭包。
- 清理/重置先发 `stop_workspace_agents` 等窗口停止本工作区 agent 后再执行删除；`reset` 递增 `resetAt` 并重建脚手架。清理行与重置保留集合由 `policy.ARTIFACTS` 派生。

## 后果

- 面板不持有窗口能力，窗口半无业务状态。
- 保护逻辑在宿主块 VM；窗口半 reload 后宿主可由内存活动回合或 `store.read_snapshot` 重建的持久化快照恢复。宿主块重建时 init 清理残留快照，避免旧快照跨重启误恢复。
- kv 动作通道有约 250ms 轮询延迟，但每个用户动作仍即时反馈等待状态。

## 状态

已采纳（2026-12-20）；2026-12-21 补充快照模块接口、reload 恢复与命令协议。
