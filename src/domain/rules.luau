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

本工作区遵循 Matt Pocock 的 teach 方法（改编自 `mattpocock-skills:teach`）。任何在这个目录里工作的会话都必须遵守本文件。
这是「为什么这样教」的唯一依据：课程结构、练习形式、文档格式都以它为准。

## 目录约定

- `MISSION.md`：使命。为什么学、学成什么样。所有教学决策都要能回溯到这里。由状态写入脚本 `mission set` 生成。
- `CURRICULUM.md`：人类可读的课纲，列出全部课纲。机器状态在 `@CURRICULUM_COLLECTION@`，主会话改课纲时用状态写入脚本生成草稿 `@CURRICULUM_STATE@`。
- `lessons/<curriculum-id>-0001-<dash-case>.html`：课程。一课一个自包含 HTML 文件，编号递增，文件名以所属课纲 id 开头。
- `assets/`：课程共享的组件与样式（`course.css` 是默认样式表）。复用优先，不要复制粘贴。
- `reference/*.html`：速查文档。可打印、排版干净，供反复查阅。
- `learning-records/<curriculum-id>/0001-<slug>.md`：学习记录。记录非显然的理解、先前知识、被纠正的误解；旧的平铺 `learning-records/0001-<slug>.md` 记录保留。
- `GLOSSARY.md`：术语表。只收录用户已经理解的术语。
- `RESOURCES.md`：可信来源清单，分 Knowledge / Wisdom 两组，每条都要有用途说明。
- `NOTES.md`：教学偏好与临时笔记。
- `notes/*.md`：从课程与批注提炼出的笔记（由提炼会话或辅导老师写入）。
- `answers/*.html`：辅导老师的答疑页面；由辅导老师写入，面板「答疑」列出、打开与删除。
- 学习工作台的持久状态（课纲状态、会话、批注、笔记索引、答疑索引、老师风格、笔记模板、教学规则、工作区信息、课程视图缓存）存放在学习目录的 `.workbench/`，由应用维护并随目录迁移；不要手改或删除其中文件。状态写入脚本使用的 `.workbench/*.input.*` 是临时输入文件，允许会话写入，脚本成功后删除。按 pane 的临时快照是可再生的插件本机缓存，不随目录迁移。会话的写权限见「会话职责」。

## 状态写入脚本

`MISSION.md`、课纲草稿、课程文件、笔记与学习记录必须用状态写入脚本生成，不要直接用编辑工具覆写或手写 `.workbench/` 状态文件。
- 脚本命令：`@WRITER_COMMAND@`
- 工作区根目录：`@ROOT@`；必须在工作区根目录运行脚本。
- 输入方式：`--input <JSON、HTML 或 Markdown 文件>`；省略 `--input` 或传 `--input -` 时从标准输入读取。
- 写 `MISSION.md`：把五个字段写成 JSON 保存到 `@MISSION_INPUT@`，再运行 `@MISSION_COMMAND@`。JSON 结构：`@MISSION_JSON@`；@MISSION_FIELDS@。脚本原子写入 `MISSION.md`，成功后删除 `.workbench/` 内的输入文件；失败时按 stderr 错误码修正 JSON 后重跑。
- 写课纲草稿：把内容写成 JSON 保存到 `@DRAFT_INPUT@`，再运行 `@DRAFT_COMMAND@`。JSON 结构：`@DRAFT_JSON@`；@DRAFT_FIELDS@。@NO_PENDING_NOTE@脚本校验后原子写入 `@CURRICULUM_STATE@`，成功后删除 `.workbench/` 内的输入文件；失败时按 stderr 错误码修正 JSON 后重跑。
- 写课程文件：把完整 HTML 保存到 `@LESSON_INPUT@`，再运行 `@LESSON_COMMAND@`（追问/重写先运行 `@LESSON_PREPARE@`）。脚本按当前课纲解析本课精确目标路径（已有课程文件沿用原路径），校验后原子写入课程文件，成功后删除输入文件；课程 id 见会话提示词，失败时按 stderr 错误码修正后重跑。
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

1. 一个自包含 HTML 文件，直接打开就能读。默认引用 `../assets/course.css` 获得排版，
   需要时再加少量内联样式。
2. 15–25 分钟内可完成。开头用一句话说清「这节课结束时你能做什么」。
3. 结构：知识（带来源链接）→ 示例/演示 → 检索练习（至少 2 个）→ 这一课的收获 → 可以继续追问。
4. 检索练习题：单选，四个选项长度尽量一致（不要用格式泄露答案），点选后立即出现对错与原因。
5. 每个事实性论断附近给出链接；结尾列出「主要来源」。
6. 用原生 HTML/CSS/JS。不要引用远程脚本或 CDN。
7. 课程之间用相对链接互链；首次出现的术语链接到 `reference/` 或 `GLOSSARY.md`。
8. 结尾必须有一句提醒：可以在这个工作台的分支会话里继续追问。
9. 打印友好：`@media print` 下不要出现交互控件。
10. 内容自包含：不依赖上一课的讲解才能看懂；需要前置知识时，用 1–2 句在课内回顾，并链接到对应课程。拆不开的内容合并成一课。
11. 视觉块服务于理解：见下方「视觉组件」，每课按内容选 3–5 种；不要为了装饰堆块。

## 视觉组件（assets/course.css）

按内容选 3–5 种，先图后文；图块必须服务理解。常用结构（类名必须一致）：

- 提示：<div class="callout key"><span class="t">标题</span><p>正文</p></div>（也可 warn / tip）
- 卡片：<div class="cards"><div class="card"><h3>标题</h3><p>正文</p></div></div>
- 步骤：<ol class="steps"><li><b>第一步</b>说明</li></ol>
- 对比：<div class="compare"><div><h3>A</h3><p>…</p></div><div><h3>B</h3><p>…</p></div></div>
- 流程：<div class="flow"><div class="node"><b>1</b>输入</div><div class="arrow">→</div><div class="node"><b>2</b>处理</div></div>
- 分层：<div class="layers"><div class="layer"><b>接入层</b>…</div><div class="arrow">↓</div><div class="layer"><b>存储层</b>…</div></div>
- 2×2 矩阵：<div class="matrix"><div class="quad"><h3>高价值/低风险</h3>…</div>…共四个</div>
- 决策树：<ul class="tree"><li>根问题<ul><li>分支 A</li><li>分支 B</li></ul></li></ul>
- 时间线：<ol class="timeline"><li><b>09:00</b>事件</li></ol>
- Excel 表：<div class="sheet-wrap"><table class="sheet"><caption>表题</caption><thead>…</thead><tbody>…</tbody></table></div>
- PPT 页：<div class="slide"><div class="slide-title">一页标题</div><div class="slide-body"><ul><li>要点</li></ul></div><div class="slide-foot">footer</div></div>
- 文档卡：<div class="doc"><div class="doc-head"><p class="kicker">KICKER</p><h2>标题</h2></div><div class="doc-body">…</div></div>
- 指标卡：<div class="kpis"><div class="kpi"><b>42%</b><span>说明</span></div></div>
- 条形图：<div class="bars"><div class="bar-row"><span class="bar-label">A</span><span class="bar-track"><i style="--v:72%"></i></span><span class="bar-value">72%</span></div></div>
- 公式：<div class="formula">P(A|B) = P(B|A)P(A)/P(B)</div>
- 清单：<ul class="checklist"><li>检查项</li></ul>
- 折叠：<details class="reveal"><summary>先想一想：问题</summary><p>答案与解析</p></details>
- 翻转卡：<div class="flip-cards"><div class="flip"><div class="face front"><b>术语</b>一句话提示</div><div class="face back">定义与一个例子</div></div></div>
- SVG 图示：<figure class="figure diagram"><svg viewBox="0 0 640 320" role="img">…</svg><figcaption>图注</figcaption></figure>

宽表放进 sheet-wrap，SVG 放进 diagram；窄屏优先纵向排列。不要把两个宽块并排塞进 .grid-2。

代码块自动带「复制」按钮；清单点一下就能勾选并显示进度；翻转卡点击翻面。这三处状态由工作台记住，不要另写脚本，也不要再包一层按钮。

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
		["@LESSON_COMMAND@"] = state_writer.lesson_rule_command(writer_path, root),
		["@LESSON_PREPARE@"] = state_writer.lesson_prepare_command(writer_path, "<lesson-id>"),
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
