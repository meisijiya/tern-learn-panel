# ADR 0001: 插件运行时与五层结构

## 背景

上游 `learn-workbench-miniapp` 是本地 HTTP 服务 + 单页应用。Tern 插件运行时分为窗口 VM 与宿主块 VM，两者通过共享 kv 与 `cx.session:event` 通信；插件只由 `plugin.toml` 入口的 `host.luau` / `window.luau` 加载。

## 决策

- 采用单插件两入口：`host.luau` 定义 `workbench` 块（面板、业务流程、回合合并）；`window.luau` 注册 `open` 命令、`route.link`、全局窗口事件与 kv 动作执行。
- 分层固定为：
  - `src/domain/`：纯 Luau 领域模块，禁止 `tern.*`、fs、时间与窗口依赖；通过参数注入 hash/时钟，便于 `test/build.sh` 单测。
  - `src/adapters/`：唯一接触 `tern.*` 的层。`platform.luau` 平台事实、`store.luau` JSON 持久化与 prune、`scaffold.luau` 脚手架、`ui.luau` 节点构造包装、`features.luau` 平台能力常量。
  - `src/ui/`：`field.luau` 输入字段模型（UTF-16 光标与编辑），`render.luau` 视图构建；节点只通过 `adapters/ui.luau` 创建，动作只以字符串发出。
  - 根入口：`host.luau` / `window.luau`。
- 所有面板交互通过动作字符串与宿主 `event` 分派；视图层无业务副作用。

## 后果

- 领域逻辑可在本地 `luau.exe` 快速测试；Tern 相关能力集中可替换。
- 视图与动作处理分离，跨窗口刷新通过 kv 协议完成。

## 状态

已采纳（2026-12-20）。
