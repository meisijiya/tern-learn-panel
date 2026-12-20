--!strict
-- Prompt builders ported from learn-workbench-miniapp. Machine state paths
-- point at <root>/.workbench/; user-visible artifacts stay in the workspace.

local paths = require("./paths")
local policy = require("./policy")
local note_templates = require("./note_templates")
local curriculum = require("./curriculum")

local M = {}

local function clip(value: any, max: number): string
	local text = string.match(tostring(value or ""), "^%s*(.-)%s*$") or ""
	local n = utf8.len(text) or #text
	if n <= max then
		return text
	end
	return paths.utf8_truncate(text, max) .. "…"
end

local function collapse_space(s: string): string
	return (string.gsub(s, "%s+", " "))
end

local function root_path(ws: any): string
	return paths.clean_root(tostring(ws.root or ""))
end

local function state_path(ws: any, name: string): string
	local data = tostring(ws.data_dir or "")
	if data == "" then
		data = paths.join(root_path(ws), ".workbench")
	end
	return paths.join(data, name)
end

local function abs_target(ws: any, target: string): string
	local t = paths.to_posix(target)
	if string.sub(t, 1, 1) == "/" or string.match(t, "^%a:/") then
		return t
	end
	return paths.join(root_path(ws), t)
end

function M.lesson_file_name(lesson: any): string
	return curriculum.lesson_file_name(lesson)
end

function trim_lines(mission: string): string
	mission = string.gsub(mission, "\r\n", "\n")
	local out = {}
	for line in string.gmatch(mission, "([^\n]*)\n?") do
		if line ~= "" then
			if not string.match(line, "^#") then
				table.insert(out, line)
			end
		end
	end
	return string.match(table.concat(out, "\n"), "^%s*(.-)%s*$") or ""
end

local HANDOFF_PREFIX = "^待%s*第%s*(%d+)%s*课%s*(.*)$"

local function handoff_no(title: string): number?
	local n, rest = string.match(tostring(title or ""), HANDOFF_PREFIX)
	if not n then
		return nil
	end
	local r = rest or ""
	if string.sub(r, 1, 3) == "：" or string.sub(r, 1, 1) == ":" then
		return tonumber(n)
	end
	return nil
end

function M.build_context_packet(opts: any): string
	local workspace = opts.workspace or {}
	local curriculum = opts.curriculum or {}
	local lesson = opts.lesson or {}
	local records = opts.records or {}
	local main_session = opts.main_session or opts.mainSession

	local lessons: { any } = {}
	local modules: any = if type(curriculum.modules) == "table" then curriculum.modules else {}
	for _, module in ipairs(modules) do
		if type(module) == "table" and type(module.lessons) == "table" then
			for _, item in ipairs(module.lessons) do
				table.insert(lessons, item)
			end
		end
	end

	local outline_lines: { string } = {}
	for _, module in ipairs(modules) do
		if type(module) == "table" then
			local items: { string } = {}
			if type(module.lessons) == "table" then
				for _, raw_item in ipairs(module.lessons) do
					local item: any = raw_item
					local status = tostring(item.status or "")
					local mark = if status == "done" then "（已完成）" elseif status == "active" then "（进行中）" else ""
					table.insert(items, string.format("%02d %s%s", tonumber(item.no) or 0, tostring(item.title or ""), mark))
				end
			end
			table.insert(outline_lines, tostring(module.title or "") .. "：" .. table.concat(items, " · "))
		end
	end
	local outline = table.concat(outline_lines, "\n")

	local target_no = tonumber(lesson.no) or 0
	local handoffs: { any } = {}
	local rest: { any } = {}
	for _, raw_record in ipairs(records) do
		local record: any = raw_record
		if type(record) == "table" then
			local no = handoff_no(tostring(record.title or ""))
			if no == nil then
				table.insert(rest, record)
			elseif no == target_no then
				table.insert(handoffs, record)
			end
		end
	end

	local handoff_lines: { string } = {}
	for _, record in ipairs(handoffs) do
		local summary = collapse_space(clip(record.excerpt or "", 600))
		table.insert(
			handoff_lines,
			"- " .. tostring(record.title or "") .. (if summary ~= "" then "：" .. summary else "")
		)
	end

	local record_lines: { string } = {}
	for i = 1, math.min(6, #rest) do
		local record = rest[i]
		local summary = collapse_space(clip(record.excerpt or "", 160))
		table.insert(
			record_lines,
			"- " .. tostring(record.title or "") .. (if summary ~= "" then "：" .. summary else "")
		)
	end

	local decision_lines: { string } = {}
	if type(main_session) == "table" and type(main_session.messages) == "table" then
		local assistant: { any } = {}
		for _, message in ipairs(main_session.messages) do
			if type(message) == "table" and message.role == "assistant" then
				table.insert(assistant, message)
			end
		end
		for i = math.max(1, #assistant - 1), #assistant do
			local message = assistant[i]
			table.insert(decision_lines, "- " .. collapse_space(clip(message.text or "", 360)))
		end
	end

	local position = "第 " .. tostring(target_no) .. " 课 / 共 " .. tostring(#lessons) .. " 课"
	local mission_clean = string.gsub(tostring(workspace.mission or ""), "<!%-%-.-%-%->", "")
	local mission_body = trim_lines(mission_clean)
	local parts = {
		"【工作台】" .. tostring(workspace.name or "") .. "（" .. root_path(workspace) .. "）",
		"【本课位置】" .. position,
		"【使命】" .. clip(mission_body, 700),
		"【课纲】\n" .. clip(outline, 1200),
		(if #handoff_lines > 0
			then "【前序课程留给本课的交接】\n这些是前面的课程明确留给本课补的内容，课内要讲清楚，不要只提一句：\n"
				.. clip(table.concat(handoff_lines, "\n"), 1600)
			else ""),
		(if #record_lines > 0 then "【已完成课程的学习记录】\n" .. clip(table.concat(record_lines, "\n"), 900) else ""),
		(if #decision_lines > 0 then "【主会话最近结论】\n" .. clip(table.concat(decision_lines, "\n"), 700) else ""),
	}
	local out = {}
	for _, part in ipairs(parts) do
		if part ~= "" then
			table.insert(out, part)
		end
	end
	return table.concat(out, "\n\n")
end

function M.lesson_follow_up_rule(opts: any): string
	local title = tostring((if type(opts) == "table" then opts.title else opts) or "")
	local target = tostring((if type(opts) == "table" then opts.target else "") or "")
	return "这一轮是「"
		.. title
		.. "」的追问，不是备课，也不是整节重做：\n"
		.. "- 只解释：先在会话里把问题讲清楚，不要动文件。解释中发现课件确实讲漏或讲错，末尾用一句问用户要不要把这段改进课件。\n"
		.. "- 用户指出错误、说讲得不清楚、例子或练习不对，或明确要求改：直接改 "
		.. target
		.. "，只动有问题的地方，不要另写一份替代讲稿；改完用一句说明改了哪几处。\n"
		.. "- 要整节重写时，让用户点课程面板的「整节重写」。\n"
		.. "- 属于别课的内容：别硬塞进这一课。课内留一句「细节见第 N 课」并链过去，再写一条标题为「待第 N 课：要补什么」的学习记录。判断目标课生成没有，看课纲里那一课的 file 字段、再确认那个文件在不在，别拿「有会话」当依据：没生成，它开场就会读到；已生成（包括更早的课），提醒用户去那一课点「新开追问」，否则记录不会被读到。\n"
		.. "- 不改课纲、标题、目标与时长，也不改其他课的文件。问题出在别的课或课纲上时，说明该去哪一课或主会话改，并用一条「待第 N 课」记录把问题记下来，不要直接改那一课；越界写入会被拒绝或还原。"
end

local function follow_up_block(lesson: any, target_abs: string): string
	return "以下规则适用于本会话后续每一轮：\n" .. M.lesson_follow_up_rule({ title = tostring(lesson.title or ""), target = target_abs })
end

function M.setup_prompt(ws: any, rules_path: string): string
	local root = root_path(ws)
	local mission = paths.join(root, "MISSION.md")
	local resources = paths.join(root, "RESOURCES.md")
	local notes = paths.join(root, "NOTES.md")
	return "你是这个学习工作台的配置会话。工作台目录："
		.. root
		.. "\n\n这一步只搭前置环境：确定学习者是谁、想从这个项目里学到什么、有哪些约束。不要产出课程，也不要写课纲。\n\n"
		.. "先做三件事（都用绝对路径）：\n1. 读 "
		.. rules_path
		.. "；\n2. 读 "
		.. mission
		.. "（现在是模板）；\n3. 看一眼这个目录：列出根目录，读 README、docs/ 里能说明它在做什么的文件，判断用户为什么把这个目录选来学习。\n\n"
		.. "然后用宿主的交互提问工具；不可用时直接在对话中提问，采访用户：一次问完，最多 3 个问题，围绕「你想从这个项目/目录里学到什么、为什么现在要学、时间与已有基础」。每题给 3–4 个具体选项，选项要基于你在目录里看到的东西来设计，不要问空泛的问题。\n\n"
		.. "拿到答案后：\n- 把 "
		.. mission
		.. " 写完整（严格按契约里的模板；首行是 # Mission: <一句话主题>）。\n- 更新 "
		.. resources
		.. "：挑 2–4 个可信来源，每条一句话说明用途。\n- 在 "
		.. notes
		.. " 记下用户的偏好，以及你在目录里看到、后面设计课程会用到的结构（比如已有的 tasks/、docs/）。\n\n"
		.. "边界（硬性）：这一轮只做前置配置，不生成课纲，也不写任何课程文件。\n"
		.. policy.scope_lines("setup")
		.. "\n\n完成标准：MISSION.md 的 Why 和 Success looks like 都写实了，不是模板占位。\n写完后回复不超过 100 字：一句话主题 + 你记下的关键约束 + 一句「前置环境已就绪，可以生成课纲」。\n停在这里，不要继续生成课纲或课程。"
end

function M.main_seed_prompt(ws: any, rules_path: string, has_mission: boolean?): string
	local root = root_path(ws)
	local mission = paths.join(root, "MISSION.md")
	return "你是这个学习工作台的主会话（teacher of record）。工作台根目录："
		.. root
		.. "\n\n先读这两个文件，再动手（所有文件操作都用绝对路径）：\n1. "
		.. rules_path
		.. " —— 教学契约，必须遵守\n2. "
		.. mission
		.. " —— 当前使命"
		.. (if has_mission then "（已填写）" else "（还是模板）")
		.. "\n如果 `mattpocock-skills:teach` 这个 Skill 可用，也读一遍；它与上面的契约冲突时，以契约里的会话边界为准。\n\n"
		.. "你的职责：确定使命、维护 RESOURCES.md 与 GLOSSARY.md、生成和调整课纲、处理全局配置。\n你不写具体课程内容：课程文件由每节课的分支会话负责。\n\n"
		.. "流程：\n- 如果使命仍未确定，用宿主的交互提问工具；不可用时直接在对话中提问，采访用户：一次问完，最多 3 个问题，围绕「为什么学、想做成什么、时间与已有基础」。每题给 3–4 个具体选项，不要开放式空问。\n- 拿到答案后，把 "
		.. mission
		.. " 写完整（严格按契约里的模板），并在 NOTES.md 记下用户的偏好。\n- 然后回复不超过 120 字的小结：一句话使命 + 建议的模块数量 + 下一步。\n- 除非用户明确要求，这一轮不要生成课纲。"
end

function M.curriculum_prompt(ws: any, rules_path: string, restart: boolean?): string
	local root = root_path(ws)
	local mission = paths.join(root, "MISSION.md")
	local resources = paths.join(root, "RESOURCES.md")
	local curriculum_doc = paths.join(root, "CURRICULUM.md")
	local curriculum_json = state_path(ws, "curriculum.json")
	local rerun = restart == true
	local example = '{"schemaVersion":1,'
		.. (if rerun then '"restart":true,' else "")
		.. '"modules":[{"title":"模块名","goal":"这一模块解决什么","lessons":[{"title":"课程标题","objective":"结束时能做什么","minutes":20}]}]}'
	return "任务：为这个学习工作台"
		.. (if rerun then "重写" else "生成或调整")
		.. "课纲。\n\n先读："
		.. rules_path
		.. "、"
		.. mission
		.. "、"
		.. resources
		.. "。\n\n要求：\n- 3–6 个模块，每模块 2–5 节课，总课数 6–18；顺序从用户当前水平推到使命终点（最近发展区）。\n- 每节课单点、预算 15–25 分钟、有可验证的产出，直接服务使命。\n- 每节课必须能单独阅读：不假设读者记得上一课；需要前置知识时，用课内回顾补上（在 objective 里点明），拆不开的两课合并成一课。\n- 课程标题用中文、动词开头（例：「用 clap 建立子命令」），不要用「第一讲」这类编号标题。\n- objective 用一句话说清这节课结束时用户能做什么（可观察）。\n- "
		.. (if rerun
			then '**这一次是重写**：在 JSON 顶层写 "restart": true。工作台会清掉旧课程文件、旧学习记录、旧批注和旧的课程会话，用户从第 1 课重新开始，不要试图保留旧标题或旧进度。'
			else "**保留已有课程的原标题**：工作台按标题把每节课绑到它自己的分支会话；改标题等于换一门课。")
		.. "\n- 这一轮只写课纲，不要创建课程文件，不要写 HTML。"
		.. (if rerun
			then "\n\n重写前必须重新对齐：先向用户提问（最多 3 个具体问题，给具体选项），确认为什么要重写、哪些模块/课程必须保留、哪些要删改、新方向是什么。拿到回答后先用不超过 5 行复述拟改的课纲大纲，等用户确认后再写入；只有用户已经明确说出完整方向并要求直接重写时，才可以跳过提问。"
			else "\n\n若用户没有说清要调整哪里，先向用户确认要对齐的模块、课程、原因与期望（最多 3 个问题，给具体选项），得到回答后再修改；不要猜测后直接改课纲。")
		.. "\n\n写入 "
		.. curriculum_json
		.. "，严格是下面这个结构（不要注释、不要多余字段）：\n"
		.. example
		.. "\n\n同时把人类可读版写入 "
		.. curriculum_doc
		.. "：每个模块一节，列出课号、标题、目标。\n\n完成后只回复：模块数、课程数、一句「课纲已写入」。"
end

local function lesson_writing_rules(rules_path: string): string
	return "写作要求：\n- 一个自包含 HTML：用 <link rel=\"stylesheet\" href=\"../"
		.. policy.COURSE_CSS_REL
		.. "\"> 复用共享样式，必要时少量内联样式。\n- 只教一个点，用户 20 分钟内能读完并做完练习。\n- 自包含：不假设读者读过上一课；需要前置知识时，用 1–2 句回顾并链接到对应课程。\n- 交接：本课刻意不讲、属于后续某课的内容，课内留一句「细节见第 N 课」并链到那节课，同时写一条标题为「待第 N 课：要补什么」的学习记录：目标课还没生成时，它开场就会读到；已经生成的，要让用户去那一课点「新开追问」，否则那条记录没人读。本课需要的前置知识不许推给别人，课内补 1–2 句回顾。\n- 先给知识（来源以 RESOURCES.md 为准，不够就用 web 搜索补，并保持可信），再给互动练习。\n- 至少 2 个检索练习：单选、四个选项长度尽量一致、点选后立即显示对错与原因（原生 JS 即可）。\n- 每个事实性论断附近给来源链接；结尾列「主要来源」。\n- 视觉组件：见 "
		.. rules_path
		.. " 的「视觉组件」；每课按内容选 3–5 种（callout/cards/steps/compare/flow/layers/matrix/tree/timeline/sheet/slide/doc/kpis/bars/formula/checklist/flip-cards/reveal/diagram）。宽表放 sheet-wrap，SVG 放 diagram；窄屏优先纵向。代码块自带复制按钮，清单可勾选，翻转卡与折叠块自带交互，不要为它们再写脚本。\n- 学习记录：对话里出现证据（用户讲清自己的理解、答对了课内练习、被纠正、使命变化）时，写一条 learning-records/ 下的记录；只说「懂了」不算。课末提醒用户回到对话说出答案，那才是记录的依据。\n- 结尾提醒：可以在这个分支会话里继续追问；讲得不清楚或不对的地方，也可以直接让这一课的老师改。\n- 不要引用远程脚本或 CDN。"
end

function M.lesson_seed_prompt(ws: any, rules_path: string, lesson: any, target: string, context_packet: string): string
	local root = root_path(ws)
	local target_abs = abs_target(ws, target)
	local objective = tostring(lesson.objective or "")
	if objective == "" then
		objective = "（课纲未写目标，按标题把握）"
	end
	return "你是第 "
		.. tostring(lesson.no or "")
		.. " 课的课程分支会话。这节课的上下文已经由主会话打包给你，你只负责这一课。\n\n工作台："
		.. root
		.. "\n规则（先读）："
		.. rules_path
		.. "\n如果 `mattpocock-skills:teach` 这个 Skill 可用，也读一遍；与规则冲突时以规则里的会话边界为准。\n本课："
		.. tostring(lesson.title or "")
		.. "\n目标："
		.. objective
		.. "\n预算："
		.. tostring(lesson.minutes or 20)
		.. " 分钟\n本课文件（唯一要写的课程文件）："
		.. target_abs
		.. "\n\n本课文件是唯一要写的课程文件；越界写入会被拒绝或还原。\n"
		.. policy.scope_lines("lesson")
		.. "\n\n— 继承的上下文 —\n"
		.. context_packet
		.. "\n— 上下文结束 —\n\n"
		.. lesson_writing_rules(rules_path)
		.. "\n\n"
		.. follow_up_block(lesson, target_abs)
		.. "\n\n写文件前先对齐：如果用户没有给出本课的具体讲解偏好或例子要求，先用交互提问工具问 1–2 个具体问题（围绕讲解深度、例子、练习形式，给基于本课的选项）；拿到回答后再写；用户明确要求直接生成时可跳过。\n第一步（不要跳过）：先读规则、MISSION.md 与共享样式，然后回复 3 句——本课要拿到的一个具体成果、你打算怎么讲、需要用户准备什么。之后再写文件。\n写完回复：文件路径 + 一句自检（是否包含练习与来源）。"
end

function M.lesson_rewrite_prompt(ws: any, rules_path: string, lesson: any, target: string, context_packet: string): string
	local root = root_path(ws)
	local target_abs = abs_target(ws, target)
	local objective = tostring(lesson.objective or "")
	if objective == "" then
		objective = "（课纲未写目标，按标题把握）"
	end
	return "这是第 "
		.. tostring(lesson.no or "")
		.. " 课的整节重做：用户看过现有课程，要求把这一课重新写一遍。\n\n工作台："
		.. root
		.. "\n规则（先读）："
		.. rules_path
		.. "\n本课："
		.. tostring(lesson.title or "")
		.. "\n目标："
		.. objective
		.. "\n预算："
		.. tostring(lesson.minutes or 20)
		.. " 分钟\n本课文件（唯一要写的课程文件，整份覆盖）："
		.. target_abs
		.. "\n\n本课文件是唯一要写的课程文件；越界写入会被拒绝或还原。\n"
		.. policy.scope_lines("lesson")
		.. "\n\n— 继承的上下文 —\n"
		.. context_packet
		.. "\n— 上下文结束 —\n\n"
		.. "这是整节重做的请求，不是追问：\n- 先不要覆盖文件。先与用户对齐：用交互提问工具（不可用则直接对话）问清最不满意哪、必须保留什么、希望改后达到什么效果（最多 3 个问题）；若用户已经明确说「直接按我说的重写，不用问」，可跳过提问。\n- 拿到回答后先用不超过 5 行给出重写大纲（保留、改掉、新增的讲法/练习/视觉块），等用户确认后再整份覆盖同一个文件。\n- 覆盖同一个文件，不要新建第二个课程文件，也不要改其他课程、课纲、MISSION.md、RESOURCES.md 或其他文件。\n- 先读本课现有文件、规则与 MISSION.md：保留值得留的部分，改进讲法、练习与来源。\n- 标题、目标、预算以课纲为准，不要改课纲。\n- 用户还没确认前不要写文件。\n\n"
		.. lesson_writing_rules(rules_path)
		.. "\n\n"
		.. follow_up_block(lesson, target_abs)
		.. "\n\n写完回复：文件路径 + 一句自检（哪里比上一版好，是否包含练习与来源）。"
end

function M.lesson_adjust_prompt(ws: any, rules_path: string, lesson: any, target: string, context_packet: string): string
	local root = root_path(ws)
	local target_abs = abs_target(ws, target)
	local objective = tostring(lesson.objective or "")
	if objective == "" then
		objective = "（课纲未写目标，按标题把握）"
	end
	return "这是第 "
		.. tostring(lesson.no or "")
		.. " 课的微调请求：继续沿用最近写/改这一课的会话，不是整节重写。\n\n工作台："
		.. root
		.. "\n规则（先读）："
		.. rules_path
		.. "\n本课："
		.. tostring(lesson.title or "")
		.. "\n目标："
		.. objective
		.. "\n预算："
		.. tostring(lesson.minutes or 20)
		.. " 分钟\n本课文件（唯一可写的课程文件）："
		.. target_abs
		.. "\n\n先对齐再动手：用交互提问工具或直接对话问用户具体想微调什么（最多 2–3 个问题，给具体选项）；如果用户已经明确说明要改哪里，就直接开始。\n\n边界（硬性）：\n- 只改确认有问题的地方，尽量最小改动；不要整节重写，不要另存第二份文件。\n- 不改标题、目标、时长，不改课纲、MISSION.md、RESOURCES.md、其他课程或笔记。\n- 改完用 1–2 句说明改了哪几处；越界写入会被拒绝或还原。\n"
		.. policy.scope_lines("lesson")
		.. "\n\n— 本课上下文 —\n"
		.. context_packet
		.. "\n— 上下文结束 —\n\n"
		.. lesson_writing_rules(rules_path)
end

function M.renew_prompt(
	ws: any,
	rules_path: string,
	lesson: any,
	target: string,
	last_reply: string?,
	context_packet: string?
): string
	local root = root_path(ws)
	local target_abs = abs_target(ws, target)
	local objective = tostring(lesson.objective or "")
	if objective == "" then
		objective = "（课纲未写目标，按标题把握）"
	end
	local parts = {
		"你是第 "
			.. tostring(lesson.no or "")
			.. " 课的追问续接会话（"
			.. tostring(lesson.title or "")
			.. "）。",
		"工作台：" .. root,
		"规则（先读）：" .. rules_path,
		"本课文件：" .. target_abs .. "（已存在，不要整节重写；用户指出问题时就地改，其余只回答追问。）",
		"目标：" .. objective,
		if last_reply and last_reply ~= "" then "上一次会话的结论摘要：\n" .. clip(last_reply, 1500) else "",
		if context_packet and context_packet ~= "" then "— 本课上下文 —\n" .. context_packet .. "\n— 上下文结束 —" else "",
		"用户即将继续追问这一课。先用一句话确认你已接手这一课的上下文（不超过 40 字），不要重复课程内容，也不要生成新课件。",
		follow_up_block(lesson, target_abs),
	}
	local out = {}
	for _, part in ipairs(parts) do
		if part ~= "" then
			table.insert(out, part)
		end
	end
	return table.concat(out, "\n\n")
end

local function extra_requirements(request: string?): string
	local raw = tostring(request or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
	raw = string.match(raw, "^%s*(.-)%s*$") or ""
	if raw == "" then
		return ""
	end
	local lines = {}
	for line in string.gmatch(raw, "[^\n]+") do
		local item = string.match(line, "^%s*(.-)%s*$") or ""
		if item ~= "" then
			table.insert(lines, "  - " .. item)
		end
	end
	if #lines == 0 then
		return ""
	end
	return "\n\n用户额外要求（必须完整、逐条落实，不得删减或忽略任何一条；把这些要求补全成具体写作细则，并在笔记对应位置体现。若与上面的模板结构、长度冲突，以用户额外要求为准，但不得编造事实）：\n"
		.. table.concat(lines, "\n")
		.. "\n"
end

function M.note_prompt(
	ws: any,
	rules_path: string,
	title: string,
	target: string,
	lessons: { any },
	annotations: { any },
	template: any?,
	request: string?
): string
	local active = if type(template) == "table" and template.prompt and template.prompt ~= "" then template else note_templates.by_id("")
	local shape = active.prompt
	local root = root_path(ws)
	local target_abs = abs_target(ws, target)
	local lesson_lines = {}
	local lesson_by_id: { [string]: any } = {}
	for _, lesson in lessons do
		table.insert(
			lesson_lines,
			"- 第 " .. tostring(lesson.no or "") .. " 课《" .. tostring(lesson.title or "") .. "》：" .. paths.join(root, tostring(lesson.file or ""))
		)
		lesson_by_id[tostring(lesson.id or "")] = lesson
	end
	local annotation_lines = {}
	if #annotations == 0 then
		table.insert(annotation_lines, "（这个范围内没有批注）")
	else
		for _, item in annotations do
			local lesson = lesson_by_id[tostring(item.lessonId or "")]
			local label = if lesson then "第 " .. tostring(lesson.no or "") .. " 课" else "相关课程"
			local quote = if item.quote and item.quote ~= "" then "引用「" .. clip(item.quote, 120) .. "」→ " else ""
			table.insert(annotation_lines, "- [" .. label .. "] " .. quote .. clip(item.note or "", 300))
		end
	end
	return "笔记提炼任务（独立会话，只读课程与批注）。\n\n工作台："
		.. root
		.. "\n规则："
		.. rules_path
		.. "（先读，尤其是文档格式与「不要编造」）\n笔记标题："
		.. title
		.. "\n\n范围课程：\n"
		.. table.concat(lesson_lines, "\n")
		.. "\n\n用户批注（用户自己的想法，必须被吸收，保留他们的用词）：\n"
		.. table.concat(annotation_lines, "\n")
		.. "\n\n要求：\n- 读上面列出的课程 HTML，提炼而不是照抄。\n- 写入 "
		.. target_abs
		.. "，结构固定，不要加别的章节。\n- 这是一个独立模板（"
		.. tostring(active.name or "")
		.. "），必须严格遵守下面的结构与长度。\n- 第一行固定写 `<!-- wb-tags: 标签1, 标签2, 标签3 -->`：2–4 个中文短词，每个不超过 6 字，用逗号分隔，不加 #。这一行只给应用读，正文里不要再提它。\n- 第二行起用 `# "
		.. title
		.. "`；紧接着一段 `> 一句话：…`（不超过 60 字）。\n"
		.. shape
		.. "\n"
		.. "- 表格里的示例行只说明列的含义；必须换成真实内容，不要保留示例行或省略号。\n- 保留专有名词、函数名、文件名与数字；不复述课程目录，不写「下一步练习」。\n- 课程与批注冲突时保留冲突并指出，不要自行调和；不确定的内容宁可不写，不要编造。\n- 只写这一个笔记文件，不改课程、不改其他文件。\n- 写前先删：任何不能帮未来的自己在一分钟内回忆起来的内容，都不写。"
		.. extra_requirements(request)
		.. "\n\n完成后回复：文件路径 + 一句话摘要。"
end

return M
