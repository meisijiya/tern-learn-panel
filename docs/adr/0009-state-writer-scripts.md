# ADR 0009: 状态写入脚本与课纲草稿错误诊断

> 本条相关约定已被 ADR 0010 取代。

## 背景

`MISSION.md` 的 `configured` 判定依赖标题正则、`## Why` 正文与全文占位串检查；课纲草稿的合并依赖 `curriculum.pending.json` 的 `mode/targetId` 匹配、`new` 模式的 `name/intent` 与模块列表。会话直接写文件时，字段偏差只在回合结束的合并阶段暴露；`merge_main_turn` 当前只弹瞬时 toast，面板继续显示旧课纲，无法回溯失败原因。

## 决策

- 插件包提供 `tools/wb.mjs`（Node ESM，无第三方依赖），作为机器状态协议的写入入口；宿主在提示词与 `.workbench/rules/teach.md` 中注入插件目录下的绝对路径，并在加载工作区时刷新规则文本。脚本路径、输入路径、命令与字段说明集中在 `src/domain/state_writer.luau`，由规则、提示词、脚手架与宿主共同使用；脚本必须在工作区根目录运行。`.workbench/*.input.*` 是脚本临时输入文件，允许会话创建，脚本成功后删除；它们不属于应用维护的状态文件，不改变 `appState` 写入权限。
- `mission set` 接收 `title/why/success/constraints/out_of_scope` 字段，校验必填、单行数组项与占位串，按契约模板原子写入 `MISSION.md`。
- `curriculum draft` 接收 `name/intent/resources/modules/lessons` 内容 JSON；存在 `curriculum.pending.json` 时锁定 `mode/targetId/restart`，不存在时按 `curricula.json` 复刻 `plan_change` 的无 pending 目标解析（`new` 复用合法未占用的 `targetId` 或分配 `next_curriculum_id`；`adjust/rewrite` 回退 `currentId`，无当前课纲返回 `no_current`）。脚本按宿主相同规则默认模块标题、跳过无效课程与非法资源项并输出 warnings，校验必填字段与 pending 不一致，输出与宿主一致的错误码，原子写入 `.workbench/curriculum.draft.json`。
- 两个子命令成功后删除工作区 `.workbench/` 内的输入 JSON；`--input -` 或省略 `--input` 从标准输入读取。
- 宿主保留 `plan_change` 作为最终校验。课纲草稿读取或合并失败时通过 `curriculum.draft_error_record` 生成 `.workbench/curriculum.draft.error.json`（错误码、中文摘要、草稿实际的当前 `mode/targetId`、待确认的期望值、读取错误详情、时间）；面板概览显示校验失败摘要、错误码、当前与期望值、详情与时间。成功合并、清空草稿或取消待确认课纲时清除该文件。
- `lesson prepare` 接收 `--lesson-id`：构建格式课程从内嵌 `#wb-lesson-source` 抽出 `.workbench/lesson-<lesson-id>.draft.md`，不存在课程写空草稿，旧格式课程返回 `not_built_lesson`；课程草稿经 `lesson build` 生成 `.workbench/lesson-<lesson-id>.built.html`，`lesson check`/`lesson publish` 始终按新基线严格校验。
- `lesson publish` 接收 `--lesson-id` 与 built HTML 输入，读取 `curricula.json` 定位课程：优先沿用仍存在的 `lesson.file`，否则按宿主 `lesson_file_name` 的编号与前缀、标题 slug 规则计算 `lessons/` 下的目标路径；输出与宿主相同，拒绝空内容并限制 2 MiB，原子写入并删除 `.workbench/` 内的构建产物与草稿。旧格式课程只保留阅读、批注与查看，微调提示整节重写。
- `note publish` 接收 Markdown 输入：按与 `notes.parse_note` 一致的规则解析可选的 `<!-- wb-tags: ... -->` 标签行与 `# 标题`，规范化标签数量、去重与 UTF-8 截断，写回规范格式（无标签时不写标签行）；提供 `--target` 时校验路径位于 `notes/` 且以 `.md` 结尾并原子覆盖，未提供时按宿主 `unique_note_path` 的本地时间与 slug 规则生成唯一 `notes/YYYY-MM-DD-<slug>-<HHMM>.md` 路径；限制 2 MiB 并删除 `.workbench/` 内的输入文件。提炼会话提示词传入目标路径，辅导老师提示词省略目标路径并回报脚本输出的 `path`。
- `record publish` 接收 `--dir learning-records/<curriculum-id>` 与 Markdown 输入：校验 `# 标题` 与正文，扫描目标目录内 `NNNN-*.md` 取最大编号加一，按 `0001-<slug>.md` 与 `slug_title` 规则原子写入；限制 256 KiB 并删除 `.workbench/` 内的输入文件。课程写作规则、续接提示词与教学规则统一要求通过该命令发布学习记录。
- 本次覆盖 `MISSION.md`、课纲草稿、课程 HTML、笔记与学习记录；答疑页面继续由 `answer-me-with-html` 的 `am render`/`am patch` 写入。

## 后果

- Agent 只提交结构化内容，协议字段由脚本生成；字段错误在回合内以错误码返回，不再依赖 advisor 复核。
- 插件运行环境要求本机可执行 `node`。
- 写入脚本与 Luau 领域规则需要保持错误码与目标解析一致；`test/run_writer_tests.mjs` 覆盖两种运行态并验证输出结构。
- 草稿失败原因持久化在 `.workbench/curriculum.draft.error.json`，清理状态目录或重置时一并删除。

## 状态

已采纳（2026-12-22）。课程生成与发布部分已被 ADR 0011/0013 取代。
