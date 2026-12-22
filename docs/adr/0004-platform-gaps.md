# ADR 0004: Tern 平台能力差异与降级

## 背景

0.9.60 控制窗口偏差验证（2026-12-20）与插件类型 `tern.d.luau` 显示若干能力与上游 miniapp 的假设不一致。

## 决策/验证结果

0.9.61 复验（2026-12-20）：`cx.agents:start` 空提示词仍以「智能体的命令、cwd 和提示词均不能为空」失败，非空提示词正常返回 pane；`tern.route.link` 能收到系统 `open-url` 链接，但浏览器块内点击 `tern-learn-workbench://` 仍不进入 `route.link`（页面自行导航/忽略）；同样，`cx:open` 传自定义 scheme URL 也未触发 `route.link`。因此 `AGENT_START = "layout"`、`ROUTE_BRIDGE = false` 保持不变。

1. **`cx.agents:start` 拒绝空提示词**
   - 实测返回：`智能体的命令、cwd 和提示词均不能为空`。
   - 方案：`features.AGENT_START = "layout"`。新会话用 `cx.layout:split(panel, "right", { cwd=root, command="omp --session-id <uuid>" }, { focus=true })` 启动，再用 `cx.agents:ask(pane, prompt)` 发送提示词（启动后轮询重试直到成功）。`prompt == ""` 时不发消息。
   - 复用：`cx.agents:list()` 中 `command` 含 `--session-id <uuid>` 即匹配；`cx.agents:ask` 续发追问，`cx.agents:stop` 停止工作区 agent。关闭 pane 后同 UUID 重新打开可恢复同一 omp 会话（窗口仍能重新找到）。
2. **浏览器块导航自定义 scheme 不触发 `route.link`**
   - 实测：浏览器块加载 `tern-learn-workbench://spike?...` 后地址栏变为该 scheme，但窗口 `route.link` 回调未执行（kv 无记录）。
   - 方案：`features.ROUTE_BRIDGE = false`。课程视图不渲染划词气泡、不依赖 scheme 回传；批注由面板弹窗手填引用，或由 Tern `cx.browser:call({op="pick"})` 取 `quote/selector` 后打开弹窗；课程内相对链接由 `links.parse` 解析成面板列表并交文档块打开；桥脚本按 `window.__LEARN__.linkMap` 把指向其他课程的相对 `.html` 链接改写为目标课程视图副本，其余相对链接按下条规则处理或按 `<base href>` 导航。`assets/lesson-bridge.js` 仍保留高亮、代码复制、清单、翻转卡与 localStorage 阅读状态。
   - 窗口仍注册 `route.link` 处理 `annotate/ask/open`，作为未来平台支持的兼容入口。
   - 浏览器块内非 HTML 相对文件链接：`assets/lesson-bridge.js` 拦截点击并把目标相对路径写入 `#tlw-open=1&rel=...&line=...` 哈希标记；窗口半从浏览器块 URL 的 `.workbench/views/` 路径推导工作区根（不依赖一次性的 `view.roots` 登记），轮询 `cx.browser:call({op="blocks"})` 发现标记后调用 `open_doc_sync` 打开文件块，页面在 1.5 秒后清除标记。未命中 `linkMap` 的 `.html`/`.htm` 链接保持浏览器块按 `<base href>` 导航。该路径不依赖 `route.link`，`ROUTE_BRIDGE` 保持 `false`。实测（2026-12-21，隔离 Tern 窗口 + `tern browser`）：`eval` 设置 `location.hash` 后 `op="blocks"` 的 `url` 包含 `#tlw-open=...` 片段，`history.replaceState` 清除后恢复 base URL；实测（2026-12-22）：清空 `view.roots` 后点击文件链接仍打开文档块，课程链接按 `linkMap` 跳转到目标视图副本。
3. **浏览器块打开本地课程视图**
   - 实测：`cx.browser:call({op="open", owner=panel, url=file_url, how="beside"})` 返回 `{ok={block,url}}`；`op="blocks"` 可找到已有 URL 的块。
   - 方案：视图副本写到工作区 `.workbench/views/`，再查找相同 URL 块聚焦或打开；`reload_browser` 聚焦后调用 `browser.reload`。实测 Tern 浏览器块允许课程视图页通过 `<base href>` 相对链接导航到工作区其他文件。
4. **文档打开**
   - 实测：`cx.docs:open(abs, {how="beside", line=n})` 可用。
   - 方案：`features.DOCS_OPEN = true`；失败回退 `cx:open(abs, "beside")` 并 toast 说明当前 Tern 不支持定位行号。
5. **墙钟时间**
   - Tern 无墙钟 API；Luau 沙箱 `os.time` / `os.date` 可用。`resetAt` 与文件时间戳用 `os.time()*1000`，`tern.now` 未用于持久化时间。
6. **会话记录/快照**
   - `sessions.json` 只保存 `{id,kind,targetId,title,updatedAt,lastAssistant}`，最多 200 条，`lastAssistant` 截断 1500 字；不保存完整消息。
   - 快照以 JSON 写插件数据 `cache/<id>/snapshots/<pane>.json`，由 `policy.protected_specs(kind, target?)` 声明范围、`snapshot.capture/restore` 执行单文件 2 MiB / 总量 8 MiB / 目录 500 文件上限；快照文件本身允许写至 8 MiB。窗口 reload 后 `turn_end` 可从 `agent.track.<pane>` 与 `store.read_snapshot` 重建活动回合。

## 后果

- 课程页无页面内划词批注气泡；批注入口在面板，符合降级要求。
- 清空/重置必须经窗口 `stop_workspace_agents` 停掉 agent，避免回合结束时把快照写回覆盖清理结果。
- 若 Tern 后续支持浏览器块路由或非空 prompt 的 `agents:start`，只需切换 `features.luau` 常量并补回对应分支。

## 状态

已采纳（2026-12-20）。
