# 学习工作台（tern-learn-workbench）

Tern 插件：把本地学习目录变成带课纲、课程 HTML、批注与笔记的学习工作台。所有会话、窗口操作与文件保护都在 Tern 内完成；持久状态放在学习目录内的 `.workbench/`，随目录迁移，插件数据只保存工作区列表和临时缓存。

## 功能

- **课纲**：主会话生成/调整/重写课纲；按课程标题保留分支会话与进度，支持 `restart: true` 重置课程。配置会话与主会话分别复用缓存的 `setupSessionId` / `mainSessionId`；重写课纲会先与用户对齐。
- **课程**：每课一个自包含 HTML，经工作台生成本地视图副本（内联共享样式、CSP、批注高亮桥）后在浏览器块打开；相对链接可打开其他课程/参考/代码文件。面板详情提供「微调」「新开追问」「整节重写」「打开老师」：打开老师复用缓存的最近课程会话，微调在最近课程会话上继续，新开追问与整节重写新建会话；微调/重写提示词先与用户对齐再改文件。
- **老师风格**：6 个内置预设（平衡讲解、严谨教材、现场工程师、苏格拉底教练、视觉讲师、费曼式）与最多 12 个自定义风格；新会话/重写/新开追问注入前缀。
- **笔记模板**：6 个内置模板 + 最多 12 个自定义模板；自定义模板保存在 `.workbench/note_templates.json`，可用于提炼笔记选择。
- **批注**：课程面板手动添加、调用 Tern 的 `pick` 选择页面段落，或运行命令把老师对话选区填入批注；保存/删除后重建视图并刷新已打开的课程页。
- **笔记**：6 个内置提炼模板；为选定课程范围生成独立笔记会话，笔记落盘 `notes/<日期>-<标题>-<时间>.md`，带 `wb-tags` 标签行；辅导老师也可按用户要求把答疑与批注提炼为笔记。
- **辅导老师与答疑页面**：每工作区一个常驻辅导会话（`workspace.json` 的 `tutorSessionId`），独立于主会话、课程会话与笔记会话；回答使用 `answer-me-with-html` Skill 生成可视化 HTML 页面，存入工作区 `answers/`，会话最后一行给出页面链接。面板「答疑」页签列出页面、打开与删除；页面批注用页面自带 Remark/Reply 复制后粘贴回辅导会话，辅导老师按 Skill 规则原地更新同一页面。课程详情、批注详情与笔记详情提供「问辅导老师」带入上下文。
- **依赖技能检查**：设置页列出 `mattpocock-skills`（teach，最低 1.4.0）与 `answer-me-with-html`（最低 0.6.4）的安装状态与最低版本；缺失或过低时给出安装/升级命令并可一键复制。
- **清理与重置**：固定 8 行清理产物（dry-run 显示文件数与字节数，含 `answers/` 答疑页面）；勾选 `.workbench/ 状态目录` 会删除会话/批注/课纲/笔记索引/答疑索引/老师风格/自定义模板并移除列表登记，其余学习文件保留；清理所选、重置工作台、删除笔记/批注/答疑页面/自定义模板都有二次确认；重置保留 `notes/`、`answers/`、`assets/course.css`、老师风格、笔记模板、笔记索引与辅导会话。
- **管理工作区**：`打开工作台` 进入条目对应工作区；`清理产物…` 选择性删除生成内容；`重置工作台…` 清空课纲、课程、批注、会话和学习记录（保留 `notes/`、`answers/`、`assets/course.css`、老师风格、笔记模板、笔记索引与辅导会话）；`刷新登记` 重新读取目录名称并刷新列表登记，不改课程文件；`移除…` 只移除列表登记，学习目录和 `.workbench` 保留。在管理页清理/重置其它工作区时，取消或完成后回到原工作区。
- **状态写入脚本**：`tools/wb.mjs` 提供 `mission set`、`curriculum draft`、`lesson publish` 与 `note publish`，会话只提交结构化 JSON、HTML 或 Markdown，由脚本校验、补全 `MISSION.md`、课纲草稿、课程文件与笔记字段并原子写入；`lesson prepare` 将已有课程复制到输入文件供就地修改，`lesson publish` 由课纲解析课程目标路径并优先沿用已有 `lesson.file`；`note publish` 校验标签行与标题、支持指定目标或生成唯一时间路径；`record publish` 校验学习记录标题与正文、按目录递增编号写入并以 `path` 返回路径；课纲草稿校验失败写入 `.workbench/curriculum.draft.error.json`，面板概览显示错误摘要、错误码、当前与期望的 `mode/targetId`、详情与时间。
- **文件保护**：每轮会话开始按 `policy.protected_specs(kind, target?)` 捕获受保护文件/目录快照并限制单文件 2 MiB、总量 8 MiB、目录 500 文件；结束时恢复越界写入并合并本次产物，窗口半 reload 后可由持久化快照重建回合。
- **底部栏**：向 Tern 底部小组件栏提供「学习工作台」小组件（显示当前工作区名与课纲完成数；悬停卡片显示课纲进度条、批注数、笔记数；点击打开面板）。

测试与验证流程见 `docs/testing.md`。

## 安装与运行

要求 Tern 0.9.60+（1.0.1 已验证；`tern.d.luau` 由 1.0.1 的 `tern plugin types .` 重新生成）。状态写入脚本要求本机可执行 `node`。

从 GitHub 安装：

```bash
tern plugin install github.com/meisijiya/tern-learn-panel
```

本地开发链接：

```bash
tern plugin link .
tern plugin reload tern-learn-workbench
tern ctl plugins run plugin.tern-learn-workbench.open
```

也可在 Tern 中打开「学习工作台」面板。首次打开是工作区列表：新建/导入已有学习目录（只补齐缺失脚手架，拒绝主目录和磁盘根目录）。

底部小组件由用户放置（Tern 不允许插件自行摆放）：命令面板运行 `Edit widgets…`（或右下角小组件栏菜单），在「插件」区添加「学习工作台」。点击底部小组件即可打开/聚焦「学习工作台」面板。

开发验证：

```bash
bash test/build.sh            # 领域纯模块单元测试（luau.exe）
bash test/smoke.sh            # 单元测试 + 全量静态编译 + 插件 link/reload + 状态 ready
```

## 目录

```
host.luau              宿主面板块：状态、流程、动作通道、turn_start/turn_end 合并
window.luau            窗口半：命令、路由、agent 跟踪、kv 动作执行
plugin.toml            Tern 插件清单
styles.css             块级样式（只使用 Tern 主题 token）
tern.d.luau            生成的 SDK 类型
assets/                共享课程样式、课程桥脚本、速查文档模板
src/domain/            纯领域模块（不访问 tern.*，可单测）
src/adapters/          适配层：Tern 能力、fs/store、脚手架、UI 包装、平台能力常量
src/ui/                字段编辑模型、视图构建
test/                  领域测试与 smoke
docs/adr/              架构决策
GLOSSARY.md            领域词汇
NOTICE.md              上游 MIT 归属
```

## 数据位置

- 学习目录：`MISSION.md`、`CURRICULUM.md`、`lessons/`、`reference/`、`learning-records/`、`notes/`、`answers/`、`assets/` 等用户可见产物，以及 `.workbench/` 持久状态（`workspace.json`、`curricula.json`、`curricula.backup.json`、`curriculum.draft.json`、`curriculum.draft.error.json`、`curriculum.pending.json`、`annotations.json`、`notes.json`、`answers.json`、`sessions.json`、`teacher.json`、`note_templates.json`、`rules/teach.md`、`views/`；旧版 `curriculum.json` 与 `curriculum.backup.json` 仅兼容读取与清理）。
- 插件数据（`<plugin-data>/tern-learn-workbench/`）：只保留 `registry.json`（本机工作区列表）、临时 `kv.json`，以及按 pane 的临时 `cache/<id>/snapshots/`；旧版 `workspaces/<id>/` 中的持久状态会在首次打开工作区时自动迁移到 `.workbench/`（快照缓存不迁移）并删除旧目录。
- 批注、笔记索引、会话记录、老师风格与规则分文件存放，按需读取；课程视图与回合快照在打开或回合时按需生成，状态随学习目录迁移。

## 平台差异

见 `docs/adr/0004-platform-gaps.md`。要点：

- `cx.agents:start` 空提示词会被拒绝，因此新会话通过 `cx.layout:split` 启动 `omp --session-id <uuid>`，再用 `cx.agents:ask` 发提示词。
- 课程页内非 HTML 相对文件链接由桥脚本写入 `#tlw-open=` 哈希，窗口半发现后打开文档块；HTML 链接按 `<base href>` 在浏览器块导航；自定义 scheme `tern-learn-workbench://` 仍不进 `route.link`。
- 浏览器块自行导航 `tern-learn-workbench://`，窗口路由收不到，因此不做页面划词气泡；批注通过面板 `pick` 与手动引用完成。
- 文档打开用 `cx.docs:open`，不可用时退回 `cx:open`（不支持定位行号会 toast 提示）。
