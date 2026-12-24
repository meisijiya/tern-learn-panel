# 测试与验证流程

本仓库的验证分三层，逐层收窄成本与覆盖范围。

## 1. 纯逻辑测试与静态编译

```bash
bash test/build.sh
```

- 检查 `test/modules.txt` 中模块存在。
- 运行 `test/run_tests.luau` 的纯 domain 与协议测试（课程、策略、工件清单、快照、状态事务补丁、命令注册表、agent pane 解析、弹层层字段、笔记/批注、模板、提示词等）。
- 运行 `test/run_writer_tests.mjs`（存在 `node` 时）：验证 `tools/wb.mjs` 的 `mission set`、`curriculum draft`、`lesson prepare`、`lesson build`、`lesson check`、`lesson publish`、`note publish` 与 `record publish`。课程相关覆盖：`lesson build` 用 `test/fixtures/fake_am.mjs` 构建含全部 7 个固定组件与 `lesson-custom` 的草稿、CSP 重算与草稿内嵌、组件与自定义槽校验失败不写 `.built.html`、`lesson prepare` 的已有构建格式/旧格式拒绝/新课程分支、所有检查与发布始终拒绝无构建器标记页面（`not_built_lesson`）且拒绝 `--strict` 参数、构建产物全部指标通过、桥接脚本不误判章节高亮，以及运行时纯函数 `runSandbox` / `matchLessonPattern` / `globToRegExp` 的命令子集与 flags 语义；另覆盖 pending 锁定与 restart 校验、无 pending 目标回退、路径/`lesson.file` 沿用、笔记标签规范化与唯一路径、学习记录递增编号、字段校验、输入文件清理与原子写入。
- 不依赖 Tern 进程；`state_io` 与 `snapshot` 通过注入内存 `Io` 验证 `.bak` 恢复、`.corrupt` 保留与限额。
- 仓库通过 `.gitattributes` 强制 `*.sh` 与 `test/modules.txt` 使用 LF 换行，Git Bash 中可直接执行 `bash test/build.sh` 与 `bash test/smoke.sh`。
- 真实 `answer-me-with-html` 端到端验证可显式传 `--am <技能目录>/scripts/am.mjs`（本机缓存路径 `~/.omp/plugins/cache/plugins/answer-me-with-html*/answer-me-with-html/scripts/am.mjs`），在临时工作区构建草稿、检查、发布并在浏览器打开生成页核对导航吸顶/进度/章节高亮、各组件交互、沙箱输出与无控制台错误；负向验证含 `html` 围栏或非法自定义槽的草稿返回 `lesson_build_failed` 且不生成 `.built.html`。

## 2. 插件加载与清单检查

```bash
bash test/smoke.sh
```

- 先运行 `test/build.sh`。
- 用 `luau-compile` 编译 `host.luau`、`window.luau`、`src/**/*.luau`。
- 执行 `tern plugin link .`、`tern plugin reload tern-learn-workbench`，确认 `tern plugin list --json` 状态为 `ready`。
- 无头场景：`tern plugin test .` 在独立无头 Tern 中加载插件并执行 `tests/*.txt`（命令挂载面板与选区批注提示），不启动守护进程，也不读取已安装插件。
- 不打开窗口，不调用模型。

## 3. 受控 Tern 窗口验证

需要验证真实 UI、会话或浏览器行为时使用受控窗口，禁止直接改用户工作区。

- 用独立配置和 socket 启动：
  `TERN_CONFIG_DIR=D:/tmp/<name> TERN_DAEMON_SOCKET=D:/tmp/<name>.sock tern --control <port>`
- 先在该配置中 `tern plugin link .`，再启动/打开面板；若窗口出现“重启以更新”提示，不要在临时窗口里反复重启，改到已打开的默认窗口做只读 DOM 检查或先关闭提示。
- 会话路由可用 PATH 前置 fake `omp`（验证 `agent.track`、`sessions.json`、`curricula.json` 是否复用/新建）；完整回合验证必须用真实 omp，并等待 `turn_end`、确认插件数据 `cache/<id>/snapshots` 清空、`sessions.json` 的 `startedAt`/`lastAssistant` 保留。
- 浏览器课程页链接用 `tern ctl --control <port> webcall '.tn-pane.on .kit-web-page' "function(){...click...}"` 驱动；`tern ctl click` 不进入原生 webview 内容。
- UI DOM 检查用 `tern ctl dump '<selector>'` 查类名与 rect（如 `.sf-item-value > .sf-t-pending`、`.sf-t-accent`、`[data-role='tlw-part']`）。
- 结束后 `tern ctl --control <port> quit`，删除临时配置/工作区与日志，确认没有残留进程。

## 4. 状态与迁移回归清单

- 损坏主 JSON + 有效 `.bak`：打开工作区应显示“已从备份恢复”告警；任意保存不得用损坏主文件覆盖 `.bak`，应另存 `.corrupt`。
- 主/备都损坏：读取提示失败，teacher/课程模板/笔记模板/笔记/批注/会话与工作区元数据事务写入必须中止，不得写回默认值。
- 工件清单回归：`clean.rows()` 顺序固定为课程→参考→学习记录→笔记→答疑→资源→前置文档→状态目录；状态行携带 `remove_workspace`；`reset_paths()` 无重复且与 `keep_on_reset()` 无交集；保留集合含 `assets/` 整目录与 `@state/template.json`，不含 `assets/course.css`。
- 命令协议回归：100 个宿主动作的 `needs_snapshot` 与旧名单一致；确认弹层通过 `command` 对象执行目标命令；`overlay_primary` 由命令元数据返回主操作。
- 新工作区初始状态文件不应触发读取失败告警；空文件与缺失文件要与损坏区分。
- 课纲对账只处理 `file == ""` 且 `sessions.json` 存在对应 lesson 会话、精确路径文件存在的情况；不得因文件暂时缺失回退已有 `file`/`status`。
- 模拟 `turn_end` 丢失：窗口轮询会重发 `turn_end` 直到 host 合并完成并 ack `agent.result.<pane>`；面板关闭后重开也会重试，课纲/笔记状态不得停留在旧值。
- 迁移失败/半成功：保留现有 `.workbench/`，不得删除或覆盖；`workspace.json` 最后写入，失败继续读旧目录。

## 5. Tern UI 自动化注意

- 标签页索引会随会话变化；操作前用 `tern ctl state` 确认当前标签，不要硬编码 tab 号。
- `tern ctl tree` 会包含聊天记录回显，不能仅靠文本搜索判断面板状态；按插件面板区域/按钮标签和 rect 定位。
- 向插件输入框输入前先确认焦点与字段文本，避免误输入到 omp 聊天输入框；优先使用清空后的受控输入。
- 临时工作区验证结束必须通过管理页移除登记并删除临时目录，确认 `registry.json` 无残留。

## 6. 默认窗口与数据安全

- 改完代码后执行 `tern plugin reload tern-learn-workbench`，在默认窗口的插件面板做只读检查（不点会写入用户数据的操作）。
- 真实用户工作区状态在 `<workspace>/.workbench/`；验证迁移/清理前先确认目标不是用户工作区。
- 提交前检查 `git diff HEAD --stat`、确保没有把临时测试目录或密钥写入仓库。
