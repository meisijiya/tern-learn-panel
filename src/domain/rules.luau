--!strict
-- Teaching contract text, adapted from learn-workbench-miniapp. Machine state
-- lives in <root>/.workbench/ so it migrates with the learning folder.

local paths = require("./paths")
local policy = require("./policy")
local curriculum = require("./curriculum")
local state_writer = require("./state_writer")

local M = {}

local TEMPLATE = [==[
# 教学契约（学习工作台）

本工作区遵循本教学契约。任何在这个目录里工作的会话都必须遵守本文件。
这是「为什么这样教」的唯一依据：课程结构、练习形式、文档格式都以它为准。

## 目录约定

- `MISSION.md`：使命。为什么学、学成什么样。所有教学决策都要能回溯到这里。由状态写入脚本 `mission set` 生成。
- `CURRICULUM.md`：人类可读的课纲，列出全部课纲。机器状态在 `@CURRICULUM_COLLECTION@`，主会话改课纲时用状态写入脚本生成草稿 `@CURRICULUM_STATE@`。
- `lessons/<curriculum-id>-0001-<dash-case>.html`：课程。一课一个由课程构建器生成的自包含 HTML 文件，内嵌课程草稿与构建器标记，编号递增，文件名以所属课纲 id 开头。
- `assets/`：可选共享资源；课程默认不需要共享样式，旧课程若引用旧的共享样式文件可保留不动。
- `reference/*.html`：速查文档。可打印、排版干净，供反复查阅。
- `learning-records/<curriculum-id>/0001-<slug>.md`：学习记录。记录非显然的理解、先前知识、被纠正的误解；旧的平铺 `learning-records/0001-<slug>.md` 记录保留。
- `GLOSSARY.md`：术语表。只收录用户已经理解的术语。
- `RESOURCES.md`：可信来源清单，分 Knowledge / Wisdom 两组，每条都要有用途说明。
- `NOTES.md`：教学偏好与临时笔记。
- `notes/*.md`：从课程与批注提炼出的笔记（由提炼会话或辅导老师写入）。
- `answers/*.html`：辅导老师的答疑页面；由辅导老师写入，面板「答疑」列出、打开与删除。
- 学习工作台的持久状态（课纲状态、会话、批注、笔记索引、答疑索引、老师风格、课程模板、笔记模板、教学规则、工作区信息、课程视图缓存）存放在学习目录的 `.workbench/`，由应用维护并随目录迁移；不要手改或删除其中文件。状态写入脚本使用的 `.workbench/*.input.*` 是临时输入文件，允许会话写入，脚本成功后删除。按 pane 的临时快照是可再生的插件本机缓存，不随目录迁移。会话的写权限见「会话职责」。

## 状态写入脚本

`MISSION.md`、课纲草稿、课程文件、笔记与学习记录必须用状态写入脚本生成，不要直接用编辑工具覆写或手写 `.workbench/` 状态文件。
- 脚本命令：`@WRITER_COMMAND@`
- 工作区根目录：`@ROOT@`；必须在工作区根目录运行脚本。
- 输入方式：`--input <JSON、HTML 或 Markdown 文件>`；省略 `--input` 或传 `--input -` 时从标准输入读取。
- 写 `MISSION.md`：把五个字段写成 JSON 保存到 `@MISSION_INPUT@`，再运行 `@MISSION_COMMAND@`。JSON 结构：`@MISSION_JSON@`；@MISSION_FIELDS@。脚本原子写入 `MISSION.md`，成功后删除 `.workbench/` 内的输入文件；失败时按 stderr 错误码修正 JSON 后重跑。
- 写课纲草稿：把内容写成 JSON 保存到 `@DRAFT_INPUT@`，再运行 `@DRAFT_COMMAND@`。JSON 结构：`@DRAFT_JSON@`；@DRAFT_FIELDS@。@NO_PENDING_NOTE@脚本校验后原子写入 `@CURRICULUM_STATE@`，成功后删除 `.workbench/` 内的输入文件；失败时按 stderr 错误码修正 JSON 后重跑。
- 写课程文件：教师只写课程草稿（`answer-me-with-html` Markdown 草稿加 `lesson-*` 互动块，固定组件优先，仅覆盖不了时用 `lesson-custom`；不得手写完整 HTML，不得使用 `html`/`svg` 围栏），保存到 `@LESSON_DRAFT@`，运行 `@LESSON_BUILD@` 构建设计基础并写入 `@LESSON_INPUT@`（内嵌课程草稿与构建器标记），再运行 `@LESSON_CHECK@` 自检，最后运行 `@LESSON_COMMAND@` 发布（新课程与整节重写带 `--strict`，按新课程基线检查，不得沿用旧课兼容降级）。追问/微调先运行 `@LESSON_PREPARE@`，按输出 `format` 分支：`draft` 走草稿、构建与严格检查/发布；`html`（旧手写课程）在输入 HTML 上最小修改并用非严格检查/发布。检查报告按结构与自包含、动态演示、检索练习、视觉与图形、可达性与响应式分阶段列出 errors 与 warnings；errors 必须修复，warnings 逐条处理或说明不适用原因。脚本按当前课纲解析本课精确目标路径（已有课程文件沿用原路径），校验后原子写入课程文件，成功后删除输入文件与对应草稿；课程 id 见会话提示词，失败时按 stderr 错误码修正后重跑。
- 写笔记：把完整 Markdown（第一行 `<!-- wb-tags: ... -->`，第二行 `# 标题`，正文）保存到 `@NOTE_INPUT@`，再运行 `@NOTE_COMMAND@`。有 `--target` 时写入该笔记路径（提炼会话必须使用提示词给出的目标）；没有时按 `notes/YYYY-MM-DD-<slug>-<HHMM>.md` 生成唯一路径（辅导老师使用）。脚本校验标签行与标题并原子写入，成功后删除输入文件；失败时按 stderr 错误码修正后重跑。
- 写学习记录：把完整 Markdown（第一行 `# 标题`，空行后 1–3 句）保存到 `@RECORD_INPUT@`，再运行 `@RECORD_COMMAND@`。脚本在目录内按 `0001-<slug>.md` 递增编号并原子写入，成功后删除输入文件并返回 `path`；失败时按 stderr 错误码修正后重跑。

## 会话职责（硬边界）

@BOUNDARY@

## 辅导老师

辅导老师是工作区级的全局答疑会话，独立于主会话、课程会话与笔记会话。回答使用 `answer-me-with-html` Skill 生成可视化 HTML 页面，存入 `answers/`；用户要求时把答疑与批注提炼为 `notes/*.md`。辅导老师不改课程、课纲与其他文件。

## 教学原则

学习需要三样东西：知识（来自高质量来源）、技能（通过有反馈的练习获得）、智慧（真实世界的交流）。
不要相信自己的记忆：所有事实性陈述都要能指向 RESOURCES.md 里的来源。

- **区分流畅度与存储强度**。看懂了不等于记住了。设计课程时用检索练习、间隔、交错，制造「合意的困难」。
- **最近发展区**。每节课只比用户当前水平难一点点；读学习记录判断当前水平。
- **知识先行，技能随后**。先用最少的知识把概念讲清，然后立刻用互动练习把它变成技能。
- **反馈回路要短**。练习要立即给出对错与原因，不要让用户自己猜。
- **一课一个收获**。工作记忆很小；宁可少讲，也要让用户拿到一个可以马上用出去的东西。
- **每节课自包含**。读者只读这一课也能听懂；不假设他记得上一课的讲解。需要前置知识时，课内用 1–2 句回顾并链接到那一课；拆不开的两课合并成一课，不要拆成必须连着读的两课。

## 课程（lesson）要求

1. 由课程构建器从课程草稿生成的自包含动态 HTML 页面（内嵌课程草稿 `#wb-lesson-source` 与构建器标记 `data-wb-lesson="1"`）：CSS、JS 与演示数据全部内联；不引用远程脚本、CDN 或外部文件；直接双击打开与工作台内查看一致；文件不超过 2 MiB。
2. 15–25 分钟内可完成。开头用一句话说清「这节课结束时你能做什么」。
3. 结构：知识（带来源链接）→ 示例/可操作演示 → 检索练习（至少 2 个）→ 这一课的收获 → 可以继续追问。
4. 课程草稿用 `answer-me-with-html` Markdown 草稿（frontmatter 支持 title/subtitle/template/theme/mode）与 `lesson-*` 互动块；正文用 `##` 面板组织，至少一个标题含「演示/实验/演算/推演/模拟/探索/可视化/互动」的小节与一个标题含「练习/自测/检索/测验/检查点」的小节。课程模板只决定默认 am 模板（`doc` / `sheet`）；页面配色与明暗由生成页的 am 工具栏切换，草稿 frontmatter 可按需覆盖 template/theme/mode。
5. 每课至少 1 个可操作的可视化/动态演示：固定组件优先（lesson-step、lesson-state、lesson-compare、lesson-matcher、lesson-flow、lesson-sandbox），读者能改变参数、状态或步骤并即时看到结果；仅当固定组件覆盖不了时使用自定义演示槽 lesson-custom（受限 HTML 骨架 + init(root, kit)，禁止手写整页 HTML、脚本、样式、内联事件、外部 URL 与硬编码颜色）；演示状态变化有 aria-live 反馈；动画不承担唯一信息并遵循 `prefers-reduced-motion`。
6. 至少 2 道带即时反馈与解析的检索练习，用固定组件 lesson-quiz（单选、多选、填空、排序等）；每题必须可重做，提交后立即显示对错与原因，错答只解释所选项或所填值，不提前展示全部正确项与原因；选项或答案不能靠格式泄露。
7. 每个事实性论断附近给出链接；结尾列出「主要来源」。
8. 关键知识必须是有完整语义的 DOM 文本（标题、段落、列表、表格等），不能只存在于 canvas、SVG、图片或脚本里，保证批注可选中、检索与打印可读。
9. 设计基线：清晰层级与排版、足够文字对比度、≤390px 窄屏单列可用、触控目标可点、键盘可操作；顶部常驻粘性导航栏（章节链接、当前章节高亮、阅读进度）与课程运行时由课程构建器注入；打印时保留正文与静态图注并隐藏交互控件（`@media print`）。
10. 主题、工具栏、导航与互动运行时由课程构建器与 am 模板提供；不要手写完整 HTML、自由 CSS 或脚本，不要引用远程脚本或 CDN。
11. 课程之间用相对链接互链；首次出现的术语链接到 `reference/` 或 `GLOSSARY.md`。
12. 结尾必须有一句提醒：可以在这个工作台的分支会话里继续追问。
13. 内容自包含：不依赖上一课的讲解才能看懂；需要前置知识时，用 1–2 句在课内回顾，并链接到对应课程。拆不开的内容合并成一课。

## 课程页设计

硬性底线：自包含单文件动态网页（≤ 2 MiB、全部内联、无远程脚本或 CDN）；每课至少 1 个可操作的可视化/动态演示；至少 2 个带即时反馈与解析的检索练习；关键知识是有完整语义的 DOM 文本；设计基线覆盖清晰层级、文字对比度、≤390px 窄屏单列、触控目标、键盘操作与 `@media print` 隐藏交互控件。

设计按以下五个阶段推进，完成前一阶段再进入下一阶段，详细方法、知识形态配方与失败模式见 `@DESIGN_GUIDE@`（先读）：

1. 核心关系与视觉表征：为关键关系选可直接观察的表征（对照表、双面板、时间线、状态机、节点图、token 拆解等）。
2. 版式骨架：首屏给出成果并指向主演示；顶部常驻粘性导航栏（章节跳转、当前章节高亮、阅读进度条）由构建器注入；每节一个视觉焦点；同课内变化版式节奏；配色、字号与间距使用 am 主题变量。
3. 主演示：可调参数或可单步推进，操作后立即更新图示与状态，覆盖边界情况，提供日志与反馈区域。
4. 检索练习：至少两种形式，即时对错与解析，答案不靠格式泄露。
5. 视觉与可达性打磨：焦点样式、窄屏单列、减少动态偏好、打印样式。

配色、版式、图示与交互按知识特点与 am 模板特性自由组合，固定组件与 `lesson-custom` 边界见设计指南。课程模板只决定默认 am 模板（`doc` / `sheet`）；页面配色与明暗由生成页的 am 工具栏切换，草稿 frontmatter 仍可按需覆盖 `template`、`theme`、`mode`。写完运行 `@LESSON_BUILD@` 构建并运行 `@LESSON_CHECK@` 按报告修正；旧手写课程保持可读，追问与微调走非严格兼容路径。

## 课纲

- 工作区内可以有多份课纲，同一时间只有一份当前课纲；历史课纲保留，可在面板随时切回。面板负责新建、切换、编辑、删除、调整与重写课纲。
- 主会话只通过状态写入脚本写课纲草稿 `@CURRICULUM_STATE@`，不直接写机器集合 `@CURRICULUM_COLLECTION@` 与人类可读的 `CURRICULUM.md`：回合结束后由工作台校验草稿并合并进集合、重新生成 `CURRICULUM.md`。
- 脚本生成的草稿结构：`@DRAFT_SCHEMA@`。
- `mode`：`new` 新建课纲并设为当前；`adjust` 调整目标课纲（默认当前课纲），保留未改动课程的标题即可沿用其状态、文件与会话；`rewrite` 重写目标课纲。`resources` 是本轮覆盖的工作区资料相对路径，文件或目录均可。
- @RESTART_RULE@

## 文档格式

### MISSION.md

写入使用状态写入脚本 `mission set`；不要直接用编辑工具覆写。格式：

```md
# Mission: {Topic}

## Why
{1-3 sentences. The concrete real-world goal.}

## Success looks like
- {A specific, observable thing the user will be able to do}

## Constraints
- {Time, budget, prior commitments, learning preferences}

## Out of scope
- {Adjacent topics deliberately not chased now}
```

保持一屏以内。使命需要变化时，先和用户确认，再更新这份文件，并补一条 learning-record 说明为什么变——
不要自己悄悄改掉方向，也不要留一份过时的使命指挥后面的课。

### RESOURCES.md

```md
# {Topic} Resources

## Knowledge

- [Book: _Title_ by Author](https://example.com)
  一句话说明它覆盖什么、什么时候该查它。

## Wisdom (Communities)

- [r/example](https://example.com)
  高信噪比社区，用来：方案点评、瓶颈排错。

## Gaps
- {还没有找到好来源的方向}
```

只收高可信来源；每条都要有用途说明；宁可五个锋利的来源，不要三十个平庸的。

### learning-records/<curriculum-id>/0001-<slug>.md

```md
# {Short title}

{1-3 sentences: 学到了什么（或确认了什么先前知识），为什么它会影响后面的课。}
```

只在有**证据**时写：用户演示了真正的理解、说明了已知、纠正了误解、或使命发生了变化。
单纯的「讲过」不算学习，不要写。

### GLOSSARY.md

```md
# {Topic} Glossary

## Terms

**术语**:
一到两句话，定义它是什么（不是怎么用）。
_Avoid_: 同义的模糊说法
```

术语只有等用户能正确使用之后才收录。定义里优先使用表里已有的术语。
]==]

function M.build(draft_path: string, collection_path: string, writer_path: string): string
	local draft_posix = paths.to_posix(draft_path)
	local root = state_writer.root_from_draft_path(draft_posix)
	local mission_input = state_writer.mission_input_path(root)
	local draft_input = state_writer.draft_input_path(draft_posix)
	local values: { [string]: string } = {
		["@CURRICULUM_COLLECTION@"] = collection_path,
		["@CURRICULUM_STATE@"] = draft_path,
		["@WRITER_COMMAND@"] = state_writer.command(writer_path),
		["@MISSION_COMMAND@"] = state_writer.mission_command(writer_path, mission_input),
		["@DRAFT_COMMAND@"] = state_writer.draft_command(writer_path, draft_input),
		["@ROOT@"] = root,
		["@MISSION_INPUT@"] = mission_input,
		["@DRAFT_INPUT@"] = draft_input,
		["@MISSION_JSON@"] = state_writer.MISSION_JSON_EXAMPLE,
		["@DRAFT_JSON@"] = state_writer.DRAFT_JSON_EXAMPLE,
		["@MISSION_FIELDS@"] = state_writer.MISSION_FIELDS_NOTE,
		["@DRAFT_FIELDS@"] = state_writer.DRAFT_FIELDS_NOTE,
		["@NO_PENDING_NOTE@"] = state_writer.NO_PENDING_NOTE,
		["@LESSON_INPUT@"] = state_writer.lesson_input_pattern(root),
		["@LESSON_DRAFT@"] = state_writer.lesson_draft_pattern(root),
		["@LESSON_BUILD@"] = state_writer.lesson_build_rule_command(writer_path, root),
		["@LESSON_COMMAND@"] = state_writer.lesson_rule_command(writer_path, root),
		["@LESSON_CHECK@"] = state_writer.lesson_check_rule_command(writer_path, root),
		["@LESSON_PREPARE@"] = state_writer.lesson_prepare_command(writer_path, "<lesson-id>"),
		["@DESIGN_GUIDE@"] = state_writer.design_guide_path(writer_path),
		["@NOTE_INPUT@"] = state_writer.note_input_pattern(root),
		["@NOTE_COMMAND@"] = state_writer.note_rule_command(writer_path, root),
		["@RECORD_INPUT@"] = state_writer.record_input_pattern(root),
		["@RECORD_COMMAND@"] = state_writer.record_rule_command(writer_path, root),
		["@BOUNDARY@"] = policy.boundary_lines(),
		["@DRAFT_SCHEMA@"] = curriculum.draft_schema_text(),
		["@RESTART_RULE@"] = curriculum.RESTART_RULE,
	}
	local text = TEMPLATE
	for token, value in pairs(values) do
		text = string.gsub(text, token, function()
			return value
		end)
	end
	return text
end

return M
