# ADR 0006: 辅导老师会话与答疑页面

> 依赖技能约定已被 ADR 0010 取代。

## 背景

工作台已有主会话（全局配置与课纲）、课程分支会话（每课讲解与追问）与笔记提炼会话（从课程与批注生成笔记）。用户需要一个独立的全局答疑入口：不绑定某节课，可从工作台整体视角回答问题，并把解释类回答沉淀为可反复打开、可批注的 HTML 页面，同时不破坏课程、课纲与其他产物的写边界。

## 决策

- 每个工作区一个常驻辅导会话，ID 存 `workspace.json` 的 `tutorSessionId`；`sessions.json` 记录 `kind = "tutor"`，复用现有 `open_agent` 通道，面板打开或再次打开时复用同一 omp 会话。重置/重写课程保留 `tutorSessionId` 与答疑页面。
- 答疑页面放在工作区 `answers/`，由纯领域模块 `answers.luau` 与 `.workbench/answers.json` 索引路径、标题、内容哈希、字节数与时间；工作区加载与辅导回合结束时合并磁盘文件，删除文件时清掉条目。索引仅保存页面元数据，不缓存页面正文。
- 页面生成由 `answer-me-with-html` Skill 判定并产出：解释、对比、流程、结构、排错、多步骤类问题必须出页面，寒暄与简单确认可纯文本。辅导提示词要求先读该 Skill 的 SKILL.md，用 `am render` 只写到 `answers/YYYY-MM-DD-<slug>-<HHMM>.html`（`-o <绝对路径> --no-open`），不写 `~/.answer-me-with-html/pages/`，不自动打开外部浏览器，回复最后一行给页面链接。
- 页面批注复用页面自带的 Remark/Reply 复制流程：用户粘贴 `# Re: <页面标题>` 到辅导会话，辅导老师按该 Skill 第 5 节处理 Decisions/Comments/Remarks，必要时 `am patch` 原地更新同一页面，不新增插件侧批注存储。
- 辅导老师可写 `answers/*.html` 与 `notes/`（用户要求把答疑或批注提炼成笔记时写入 `notes/YYYY-MM-DD-<slug>-<HHMM>.md`，首行 `wb-tags` 由宿主剥离）；其余课程、课纲、学习记录与状态文件由 `policy` 拒绝写入并在回合结束时还原。`answers` 与 `notes` 不设目录所有权，以便辅导回合可新建多个页面/笔记。
- 答疑页面清理只做手动入口：`clean.rows()` 增加 `answers/` 行（默认勾选），概览/设置「清理产物」dry-run 显示文件数与字节数；答疑页签在页面数超过 50 或总字节超过 20 MiB 时给出清理提示。重置保留 `answers/` 与 `answers.json`。单页删除通过确认弹窗同时删除 HTML 文件与索引条目。
- 依赖技能清单固定登记 `answer-me-with-html@answer-me-with-html`（最低 0.6.4）；设置页与答疑页签读取 `~/.omp/plugins/installed_plugins.json` 判断 `missing` / `outdated` / `ok`，展示、复制安装/升级命令，并在一键安装/升级按钮经用户二次确认后执行 `omp` 命令；插件不静默安装。
- 课程详情、批注详情与笔记详情提供「问辅导老师」入口，把课程目标与文件绝对路径、引用与批注、笔记标题与路径作为上下文交给常驻辅导会话；已开过且有回复的辅导会话收到上下文后只确认接手，不立即生成页面。

## 后果

- 工作区多一个 `answers/` 目录与 `.workbench/answers.json` 状态文件；清理产物固定行从 7 行变为 8 行，重置说明同步更新。
- 依赖技能缺失或版本过低时答疑页签与设置页显示警告，不阻断会话打开；课程构建（`lesson build`）与页面生成取决于 `answer-me-with-html` 提供的 `scripts/am.mjs`。
- 面板不保存页面批注副本；批注改动通过 `am patch` 写回页面后，索引在回合结束时按内容哈希更新时间。
- 重置后若 `sessions.json` 被删除，下次打开辅导老师会用保留的 `tutorSessionId` 重建会话记录并复用同一 omp 会话。

## 状态

已采纳（2026-12-21）；依赖技能清单已按 ADR 0010 移除 `mattpocock-skills`，只保留 `answer-me-with-html`。
