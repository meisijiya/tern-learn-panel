# ADR 0001: 插件运行时与五层结构

## 背景

上游 `learn-workbench-miniapp` 是本地 HTTP 服务 + 单页应用。Tern 插件运行时分为窗口 VM 与宿主块 VM，两者通过共享 kv 与 `cx.session:event` 通信；插件只由 `plugin.toml` 入口的 `host.luau` / `window.luau` 加载。

## 决策

- 采用单插件两入口：`host.luau` 定义 `workbench` 块（面板、业务流程、回合合并）；`window.luau` 注册 `open` 命令、`route.link`、全局窗口事件与 kv 动作执行。
- 分层固定为：
  - `src/domain/`：纯 Luau 领域与协议模块，禁止 `tern.*`、fs、时间与窗口依赖；通过参数注入 Io、hash、时钟与回调，便于 `test/build.sh` 单测。包含工件清单与写入策略（`policy`、`clean`、`paths`）、状态备份与恢复（`snapshot`、`state_io`）、状态补丁（`notes`、`teacher`、`note_templates`、`workspace_meta`）、课纲与提示词（`curriculum`、`prompts`、`rules`）、宿主命令协议（`command_registry`）与窗口 agent pane 解析（`agent_resolver`）。
  - `src/adapters/`：唯一接触 `tern.*` 的层。`platform.luau` 平台事实（fs、JSON 编解码、kv），`store.luau` 状态事务、备份恢复编排与 prune，`scaffold.luau` 脚手架，`ui.luau` 节点构造包装，`features.luau` 平台能力常量。
  - `src/ui/`：`field.luau` 输入字段模型（UTF-16 光标与编辑），`overlay_form.luau` 弹层字段状态（键、默认值、焦点、编辑与 props），`render.luau` 视图构建；节点只通过 `adapters/ui.luau` 创建，动作只以字符串发出。
  - 根入口：`host.luau` 使用命令注册表、确认挂起命令与 `state.continuation`；`window.luau` 经 `agent_resolver` 解析并启动 agent pane。
- 所有面板交互通过动作字符串与宿主 `event` 分派；视图层无业务副作用。

## 后果

- 领域逻辑可在本地 `luau.exe` 快速测试；Tern 相关能力集中可替换。
- 视图与动作处理分离，跨窗口刷新通过 kv 协议完成。
- 状态补丁与命令协议在领域层可独立测试；平台差异集中在 `src/adapters/`。

## 状态

已采纳（2026-12-20）；分层内容随 2026-12-21 实现更新，详见 ADR 0008。
