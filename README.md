<p align="center">
  <img src="./assets/readme/hero.svg" width="100%"
       alt="学习工作台：Tern 插件，把本地学习目录变成带课纲、课程、批注、笔记与辅导老师的学习空间">
</p>

# 学习工作台（tern-learn-workbench）

Tern 插件：把本地学习目录变成带课纲、课程、批注、笔记与辅导老师的学习工作台。对话、窗口操作与文件保护都在 Tern 内完成；持久状态保存在学习目录的 `.workbench/`，随目录一起迁移。

## 界面

<table width="100%">
  <tr>
    <td width="38%" rowspan="2" valign="top">
      <img src="./assets/readme/curriculum.png" width="100%"
           alt="课纲模块与课程状态列表：按模块列出课程目标、完成状态与进行中状态">
    </td>
    <td width="62%" valign="top">
      <img src="./assets/readme/panel.png" width="100%"
           alt="学习工作台面板与课程页：左侧为当前课纲、会话与操作，右侧为浏览器块中打开的课程 HTML">
    </td>
  </tr>
  <tr>
    <td valign="top">
      <img src="./assets/readme/answers.png" width="100%"
           alt="答疑页签与辅导老师生成的答疑页面：左侧列出 answers/ 中的页面信息，右侧为可视化答疑 HTML">
    </td>
  </tr>
</table>

## 功能

- **课纲与课程**：主会话生成、调整或重写课纲，按课程标题保留分支会话与进度；课程页由 `answer-me-with-html` 草稿经课程构建器生成，提供可操作演示与即时反馈练习。点击“打开课程”后选择在 Tern 面板旁侧打开课程视图，或使用系统默认浏览器打开课程文件。面板支持微调、新开追问、整节重写与打开老师。
- **批注与笔记**：在面板手动添加批注、用 Tern 的 `pick` 选择课程段落，或把老师对话选区填入批注；按模板把选定课程、批注或答疑提炼为 Markdown 笔记。
- **辅导老师与答疑**：每个工作区一个常驻辅导会话，使用 `answer-me-with-html` 生成可视化答疑页面并存入 `answers/`，在面板「答疑」页签查看与删除。
- **老师风格与笔记模板**：内置 6 个老师风格预设（只影响讲解方式与语气）与 6 个笔记模板，各支持最多 12 个自定义项；新会话、重写与新开追问自动注入所选风格。
- **课程模板**：工作区可选择 am 模板：文档（`doc`）/ 看板（`sheet`），决定新生成、重写、微调与新开追问的默认版式；页面配色与明暗由生成页的 am 工具栏切换，已有课程不变。
- **文件保护与清理**：按会话类型限制可写范围，回合结束后恢复越界写入；清理产物、重置工作台与删除产物均有二次确认，重置保留 `notes/`、`answers/` 等指定文件。
- **状态写入脚本**：`tools/wb.mjs` 接收会话提交的结构化内容，校验后原子写入课纲、课程文件、笔记与学习记录，避免会话直接改写规范状态。

## 工作流

<p align="center">
  <img src="./assets/readme/workflow.svg" width="100%"
       alt="四类会话通过状态写入脚本与 .workbench 状态，把课纲、课程、笔记与答疑页面写回学习目录">
</p>

## 安装

要求 Tern 0.9.60+（已在 1.0.2 验证），本机可执行 `node` 与 `omp`。

```bash
tern plugin install github.com/meisijiya/tern-learn-workbench
tern plugin list --json
```

`tern plugin list --json` 中 `tern-learn-workbench` 状态为 `ready` 即加载成功，再按「开始使用」打开面板。

本地开发链接：

```bash
tern plugin link .
tern plugin reload tern-learn-workbench
```

## 开始使用

1. 打开「学习工作台」面板，新建或导入已有学习目录。首次打开只补齐缺失的脚手架，不覆盖已有文件。
2. 在主会话填写学习目标与覆盖资料，生成课纲。
3. 打开课程学习，在课程详情中微调、追问、整节重写或交给辅导老师。
4. 添加批注、提炼笔记，并在「答疑」页签查看辅导老师生成的页面。

底部小组件由用户放置：在命令面板运行 `Edit widgets…`，到「插件」区添加「学习工作台」。

## 依赖技能

设置页会检查以下技能的安装状态与最低版本，并在缺失或过低时给出可复制的安装/升级命令：

- `answer-me-with-html`（最低 0.6.4）

设置页与答疑页签在技能缺失或版本过低时提供一键安装/升级按钮，经二次确认后执行下列命令。手动安装与升级：

```bash
omp plugin marketplace add QingYunA/answer-me-with-html
omp plugin install answer-me-with-html@answer-me-with-html
omp plugin upgrade answer-me-with-html@answer-me-with-html
```

课程构建（`lesson build`）依赖该技能内的 `scripts/am.mjs`。

## 数据位置

- **学习目录**：`MISSION.md`、`CURRICULUM.md`、`lessons/`、`reference/`、`learning-records/`、`notes/`、`answers/`、`assets/` 等用户可见产物，以及 `.workbench/` 持久状态（课纲、批注、笔记索引、答疑索引、会话记录、老师风格、课程模板、笔记模板与课程视图）。
- **插件数据**：仅保留本机工作区列表 `registry.json`、临时 `kv.json` 与按 pane 的快照缓存；旧版工作区状态在首次打开时自动迁入学习目录的 `.workbench/`。

## 项目结构

- `host.luau`、`window.luau`、`plugin.toml`、`styles.css`：Tern 插件入口、面板 UI、清单与全局样式。
- `src/domain/`：纯领域逻辑与协议（课纲、课程、笔记、批注、答疑、提示词、权限策略与状态写入）；`src/adapters/`：Tern 平台、存储、脚手架与依赖适配；`src/ui/`：字段、浮层与渲染。
- `tools/wb.mjs`：状态写入与课程检查/发布 CLI；`tools/lesson/`：课程草稿构建器与注入页面的运行时样式、脚本。
- `assets/`：课程桥接脚本与 README 展示资源。
- `test/`：L1/L2 脚本、Luau/writer/bridge 测试与 fixtures；`tests/`：无头 Tern 场景文件（`tern plugin test .`）。
- `docs/`：课程设计、测试流程、ADR 与 Agent 协作文档。

## 文档

- 课程页设计指南：[docs/lesson-design.md](docs/lesson-design.md)
- 测试与验证：[docs/testing.md](docs/testing.md)
- 架构决策：[docs/adr/](docs/adr/)
- 领域词汇：[GLOSSARY.md](GLOSSARY.md)
- 上游归属：[NOTICE.md](NOTICE.md)
