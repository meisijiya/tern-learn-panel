# ADR 0007: 多课纲集合、草稿合并与注入/打开拆分

## 背景

原状态每个工作区只保存一份课纲（`.workbench/curriculum.json`）。用户学完大部分内容后，在工作区新增资料时调整或重写课纲会覆盖已有课程、进度与会话；面板动作也把“注入提示词”和“打开会话”绑在一起，注入会抢占焦点或另开重复 pane。

## 决策

- 课纲改为集合模型：`.workbench/curricula.json` 保存 `schemaVersion: 2` 的 `{ topic, updatedAt, currentId, curricula }`，每份课纲含 `id/name/intent/resources/createdAt/updatedAt/resetAt/modules`。同一时间只有一份当前课纲（`currentId`），历史课纲保留并可随时切换；切换只改变 `currentId` 与 `CURRICULUM.md`，不改各课纲的课程状态与会话。
- 规范集合由宿主维护，主会话只写唯一草稿 `.workbench/curriculum.draft.json`。草稿模式为 `new`/`adjust`/`rewrite`，带 `targetId`、`name`、`intent`、`resources` 与 `modules`；面板提交新建/调整/重写时把目标与表单值写入 `.workbench/curriculum.pending.json`，主会话回合结束时由宿主校验待确认目标并合并草稿；合并失败保留旧集合、草稿与待确认请求。
- 课程文件按课纲隔离命名 `lessons/<curriculum-id>-<4位编号>-<slug>.html`；学习记录新文件写入 `learning-records/<curriculumId>/`，旧平铺记录保留。课程 id 跨课纲全局唯一，新生成的课程 id 带课纲前缀。
- 重写重置与删除课纲只影响目标课纲：删除或清空目标课程文件、`learning-records/<id>/`、目标课程批注、课程会话与课程视图，并从笔记索引移除已删课程引用；保留独立笔记、学习记录与其他课纲。删除课纲后若删除的是当前课纲，`currentId` 指向剩余课纲中最近更新者（并列取后加入者）；没有剩余时为空。
- 新建或重写课纲前在面板收集本轮学习路线与覆盖资料：草稿生成提示词携带历史课纲摘要（`curriculum_history`）与尚未被任何课纲覆盖的工作区资料清单，对齐协议要求主会话先向用户提问、复述最终名称/路线/覆盖资料/模块大纲并确认后再写草稿。每份课纲保存 `intent` 与 `resources`，`resources` 为工作区相对路径（文件或目录），用于计算尚未覆盖资料。调整模式提供当前路线与覆盖资料，主会话未改动课程标题即可沿用其状态、文件与会话。
- 提示词注入与打开会话拆分：窗口动作 `inject_agent` 只投递提示词，不聚焦，复用已打开会话 pane 或后台启动新 pane 延迟投递；`open_agent` 只打开或聚焦已有会话 pane，不发送提示词。宿主所有会话入口（配置、主会话、课程、笔记、辅导老师）分别提供注入动作与打开动作。
- 旧单课纲迁移：`curricula.json` 不存在且旧 `curriculum.json` 存在时首次读取自动迁移为一份 `c1`“第 1 期”课纲（保留课程 `id/no/title/objective/minutes/status/file/sessionId/notes`，`currentId = "c1"`），并写入 `curricula.json`；旧 `curriculum.json` 与 `curriculum.backup.json` 原样保留，只在重置工作台或清理 `.workbench/` 时一并删除。迁移失败或新旧文件都损坏时返回空集合与错误，不覆盖损坏文件。

## 后果

- 每次打开工作区多一次目录扫描（最多 1000 个文件）用于未覆盖资料清单；资料清单按路径与历史 `resources` 覆盖记录判断新增，已覆盖文件的内容修改由主会话在提示词要求下读取发现。
- `CURRICULUM.md` 由宿主按集合生成，列出全部课纲与进度；主会话不再直接写该文件与 `curricula.json`。
- 旧 `curriculum.json` 保留为迁移遗留文件，重置路径包含新旧状态文件。

## 状态

已采纳（2026-12-21）。
