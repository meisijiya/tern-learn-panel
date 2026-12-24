--!strict
-- Prompt builders ported from learn-workbench-miniapp. Machine state paths
-- point at <root>/.workbench/; user-visible artifacts stay in the workspace.

local paths = require("./paths")
local policy = require("./policy")
local note_templates = require("./note_templates")
local curriculum = require("./curriculum")
local curriculum_domain = curriculum
local state_writer = require("./state_writer")
local lesson_template = require("./lesson_template")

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

local function mission_writer_block(ws: any): string
	local root = root_path(ws)
	local input = state_writer.mission_input_path(root)
	return "用状态写入脚本写 "
		.. paths.join(root, "MISSION.md")
		.. "（不要直接用编辑工具覆写，必须在工作区根目录运行脚本）：\n"
		.. "1. 把内容写成 JSON 保存到 "
		.. input
		.. "："
		.. state_writer.MISSION_JSON_EXAMPLE
		.. "（"
		.. state_writer.MISSION_FIELDS_NOTE
		.. "）。\n"
		.. "2. 运行："
		.. state_writer.mission_command(tostring(ws.writer_path), input)
		.. "\n"
		.. "脚本原子写入 MISSION.md 并删除输入文件；失败时按 stderr 错误码修正 JSON 后重跑。"
end

local function draft_writer_block(ws: any, draft_path: string, mode: string, target_id: string, restart: boolean): string
	local input = state_writer.draft_input_path(draft_path)
	local restart_text = if restart then "、restart:true" else ""
	return "用状态写入脚本写课纲草稿（不要直接写 "
		.. draft_path
		.. "，必须在工作区根目录运行脚本）：\n"
		.. "1. 把内容写成 JSON 保存到 "
		.. input
		.. "："
		.. state_writer.DRAFT_JSON_EXAMPLE
		.. "。"
		.. state_writer.DRAFT_FIELDS_NOTE
		.. "。\n"
		.. "2. 运行："
		.. state_writer.draft_command(tostring(ws.writer_path), input)
		.. "\n"
		.. '脚本读取待确认课纲请求（存在时锁定 mode:"'
		.. mode
		.. '" 与 targetId:"'
		.. target_id
		.. '"'
		.. restart_text
		.. "），校验后原子写入 "
		.. draft_path
		.. " 并删除输入文件；"
		.. state_writer.NO_PENDING_NOTE
		.. "失败时按 stderr 错误码修正 JSON 后重跑。\n"
		.. "脚本生成的草稿结构供核对："
		.. curriculum.draft_schema_text(mode, target_id, restart)
end

local function lesson_template_default(ws: any): any
	local raw = if type(ws) == "table" then ws.template else nil
	if type(raw) == "table" and raw.template then
		return raw
	end
	return lesson_template.resolve(raw)
end

local function lesson_draft_steps(ws: any, lesson: any, strict: boolean?): string
	local root = root_path(ws)
	local lesson_id = tostring(lesson.id)
	local writer = tostring(ws.writer_path)
	local draft_path = state_writer.lesson_draft_path(root, lesson_id)
	local input = state_writer.lesson_input_path(root, lesson_id)
	local active = lesson_template_default(ws)
	local build = state_writer.lesson_build_command(writer, lesson_id, draft_path, tostring(active.template))
	return "1. 把课程草稿保存到 "
		.. draft_path
		.. "\n2. 运行构建："
		.. build
		.. "\n3. 运行检查："
		.. state_writer.lesson_check_command(writer, input, lesson_id, strict)
		.. "；按输出的分阶段报告修掉所有 errors，逐条处理 warnings 或说明不适用原因。"
		.. "\n4. 运行发布："
		.. state_writer.lesson_publish_command(writer, lesson_id, input, strict)
		.. "\n脚本按当前课纲解析本课精确目标路径（已有课程文件沿用原路径），校验后原子写入，成功后删除输入文件与对应草稿；失败时按 stderr 错误码修正后重跑。"
end

local function lesson_am_skill_block(ws: any): string
	local guide = state_writer.design_guide_path(tostring(ws.writer_path))
	return "使用 /skill:answer-me-with-html 注入 answer-me-with-html Skill 的提示词，并按注入内容与课程设计指南 "
		.. guide
		.. " 完成课程草稿与互动块；若宿主未展开该 Skill 指令，则先读取 answer-me-with-html 的 SKILL.md 再继续。"
end

function M.lesson_draft_block(ws: any, lesson: any, strict: boolean?): string
	local active = lesson_template_default(ws)
	local guide = state_writer.design_guide_path(tostring(ws.writer_path))
	local draft_path = state_writer.lesson_draft_path(root_path(ws), tostring(lesson.id))
	return "课程草稿与构建方式（不要手写完整课程 HTML，不要直接改生成后的课程 DOM）：\n"
		.. "- 课程草稿是 answer-me-with-html Markdown 草稿加 lesson-* 互动块：frontmatter 支持 title/subtitle/template/theme/mode；默认使用 am 模板 "
		.. tostring(active.template)
		.. "，可在草稿 frontmatter 覆盖 template、theme、mode；页面配色与明暗由生成页的 am 工具栏切换。课程模板不改变教学契约与写入范围。\n"
		.. "- 正文用 ## 面板组织：至少一个标题含「演示/实验/演算/推演/模拟/探索/可视化/互动」的小节，至少一个标题含「练习/自测/检索/测验/检查点」的小节。禁止手写完整 HTML，禁止使用 html 或 svg 围栏。\n"
		.. "- 固定组件优先：lesson-step、lesson-state、lesson-compare、lesson-quiz、lesson-matcher、lesson-flow、lesson-sandbox；仅当固定组件覆盖不了时使用 lesson-custom（受限 HTML 骨架 + init(root, kit)）。字段协议见 "
		.. guide
		.. "。\n"
		.. "写入流程：\n"
		.. lesson_draft_steps(ws, lesson, strict)
		.. "\n草稿文件位置："
		.. draft_path
end

local function format_branch_lines(p: any): string
	local function mark(command: string): string
		return if p.code then "`" .. command .. "`" else command
	end
	local lead = p.indent or ""
	return lead
		.. "- format 为 draft（构建器生成的课程）：直接修改草稿 "
		.. p.draft_path
		.. " 中有问题的地方，不要手改生成后的课程 HTML；然后依次运行构建 "
		.. mark(p.build)
		.. "、检查 "
		.. mark(p.strict_check)
		.. " 并修复 errors、发布 "
		.. mark(p.strict_publish)
		.. "。\n"
		.. lead
		.. "- format 为 html（旧手写课程）：只在输入文件 "
		.. p.input
		.. " 上最小修改有问题的地方，不要凭记忆重写整份讲稿，不要另写一份替代讲稿；先运行检查 "
		.. mark(p.check)
		.. " 并修复 errors，再运行发布 "
		.. mark(p.publish)
		.. " 到 "
		.. p.target
		.. "。\n"
end

local function lesson_follow_format_block(ws: any, lesson: any, target_abs: string): string
	local root = root_path(ws)
	local lesson_id = tostring(lesson.id)
	local writer = tostring(ws.writer_path)
	local draft_path = state_writer.lesson_draft_path(root, lesson_id)
	local input = state_writer.lesson_input_path(root, lesson_id)
	local active = lesson_template_default(ws)
	local build = state_writer.lesson_build_command(writer, lesson_id, draft_path, tostring(active.template))
	return "先运行 "
		.. state_writer.lesson_prepare_command(writer, lesson_id)
		.. " 获取编辑对象（若输入文件已存在则直接用），按输出 format 分支：\n"
		.. format_branch_lines({
			draft_path = draft_path,
			build = build,
			strict_check = state_writer.lesson_check_command(writer, input, lesson_id, true),
			strict_publish = state_writer.lesson_publish_command(writer, lesson_id, input, true),
			input = input,
			check = state_writer.lesson_check_command(writer, input, lesson_id, false),
			publish = state_writer.lesson_publish_command(writer, lesson_id, input, false),
			target = target_abs,
		})
		.. "脚本按当前课纲解析本课精确目标路径（"
		.. target_abs
		.. "；已有课程文件沿用原路径），校验后原子写入，成功后删除输入文件与对应草稿；失败时按 stderr 错误码修正后重跑。"
end

local function note_publish_block(ws: any, target: string, target_abs: string): string
	local key = string.gsub(paths.basename(target), "%.md$", "")
	local input = state_writer.note_input_path(root_path(ws), key)
	return "用状态写入脚本发布笔记（不要直接用编辑工具写 "
		.. target_abs
		.. "，必须在工作区根目录运行脚本）：\n1. 把完整笔记 Markdown（第一行 `<!-- wb-tags: ... -->`，第二行 `# 标题`，正文按模板）保存到 "
		.. input
		.. "\n2. 运行："
		.. state_writer.note_publish_command(tostring(ws.writer_path), input, target)
		.. "\n脚本按同一解析规则校验标签行与 `# 标题`、规范化标签并原子写入 "
		.. target_abs
		.. "，成功后删除输入文件；失败时按 stderr 错误码修正后重跑。"
end

local function record_writer_block(ws: any, record_dir: string): string
	local key = string.match(record_dir, "([^/]+)$")
	local input = state_writer.record_input_path(root_path(ws), key)
	local command = state_writer.record_publish_command(tostring(ws.writer_path), record_dir, input)
	return "用状态写入脚本发布学习记录：把完整 Markdown（第一行 `# 标题`，空行后 1–3 句）保存到 "
		.. input
		.. "，再运行 "
		.. command
		.. "。脚本按 `0001-<slug>.md` 递增编号并原子写入 "
		.. record_dir
		.. "/，成功后删除输入文件并返回 `path`；失败时按 stderr 错误码修正后重跑。"
end


function M.curriculum_history(collection: any): string
	local lines: { string } = {}
	local list = if type(collection) == "table" and type(collection.curricula) == "table" then collection.curricula else {}
	local current_id = if type(collection) == "table" then tostring(collection.currentId or "") else ""
	for _, curr in ipairs(list) do
		if type(curr) == "table" then
			local lessons = curriculum.all_lessons(curr)
			local done, total = curriculum.progress(curr)
			local resources = if type(curr.resources) == "table" and #curr.resources > 0
				then table.concat(curr.resources, "、")
				else "（无）"
			local parts: { string } = {}
			for _, lesson in ipairs(lessons) do
				if type(lesson) == "table" then
					table.insert(
						parts,
						string.format("%d %s %s", tonumber(lesson.no) or 0, tostring(lesson.title or ""), tostring(lesson.status or "planned"))
					)
				end
			end
			local mark = if current_id ~= "" and tostring(curr.id or "") == current_id then "当前" else "历史"
			table.insert(
				lines,
				string.format(
					"- %s「%s」[%s]：路线说明：%s；覆盖资料：%s；进度 %d/%d；课程：%s",
					tostring(curr.id or ""),
					tostring(curr.name or ""),
					mark,
					tostring(curr.intent or ""),
					resources,
					done,
					total,
					if #parts > 0 then table.concat(parts, "、") else "（无）"
				)
			)
		end
	end
	local out = table.concat(lines, "\n")
	local length = utf8.len(out)
	if length and length > 4000 then
		out = paths.utf8_truncate(out, 4000) .. "…"
	end
	return out
end

local function resource_lines(items: any, limit: number): (string, boolean)
	local out: { string } = {}
	local count = 0
	if type(items) == "table" then
		count = #items
		for i = 1, math.min(count, limit) do
			table.insert(out, "- " .. tostring(items[i]))
		end
	end
	return table.concat(out, "\n"), count > limit
end

local function curriculum_constraints(): string
	return table.concat({
		"要求：",
		"- 3–6 个模块，每模块 2–5 节课，总课数 6–18；顺序从用户当前水平推到使命终点（最近发展区）。",
		"- 每节课单点、预算 15–25 分钟、有可验证的产出，直接服务使命。",
		"- 每节课必须能单独阅读：不假设读者记得上一课；需要前置知识时，用课内回顾补上（在 objective 里点明），拆不开的两课合并成一课。",
		"- 课程标题用中文、动词开头（例：「用 clap 建立子命令」），不要用「第一讲」这类编号标题。",
		"- objective 用一句话说清这节课结束时用户能做什么（可观察）。",
	}, "\n")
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
	local all_curricula: { any } = if type(opts.curricula) == "table" then opts.curricula else {}
	local current_id = tostring(opts.current_curriculum_id or curriculum.id or "")
	local curriculum_names: { [string]: string } = {}
	for _, entry in ipairs(all_curricula) do
		if type(entry) == "table" and tostring(entry.id or "") ~= "" then
			curriculum_names[tostring(entry.id)] = tostring(entry.name or "")
		end
	end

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

	local function record_title(record: any): string
		local title = tostring(record.title or "")
		local cid = tostring(record.curriculumId or "")
		local cname = if cid ~= "" then curriculum_names[cid] else nil
		if cname and cname ~= "" then
			return title .. "（课纲：" .. cname .. "）"
		end
		return title
	end

	local handoff_lines: { string } = {}
	for _, record in ipairs(handoffs) do
		local summary = collapse_space(clip(record.excerpt or "", 600))
		table.insert(
			handoff_lines,
			"- " .. record_title(record) .. (if summary ~= "" then "：" .. summary else "")
		)
	end

	local record_lines: { string } = {}
	for i = 1, math.min(6, #rest) do
		local record = rest[i]
		local summary = collapse_space(clip(record.excerpt or "", 160))
		table.insert(
			record_lines,
			"- " .. record_title(record) .. (if summary ~= "" then "：" .. summary else "")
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

	local current_name = tostring(curriculum.name or "")
	local current_intent = tostring(curriculum.intent or "")
	local position = "第 " .. tostring(target_no) .. " 课 / 共 " .. tostring(#lessons) .. " 课"
		.. (if current_name ~= "" then "（当前课纲：" .. current_name .. "）" else "")
	local mission_clean = string.gsub(tostring(workspace.mission or ""), "<!%-%-.-%-%->", "")
	local mission_body = trim_lines(mission_clean)
	local other_lines: { string } = {}
	for _, entry in ipairs(all_curricula) do
		if type(entry) == "table" then
			local cid = tostring(entry.id or "")
			if cid ~= current_id then
				local done, total = curriculum_domain.progress(entry)
				table.insert(
					other_lines,
					string.format("- %s（进度 %d/%d）：%s", tostring(entry.name or ""), done, total, tostring(entry.intent or ""))
				)
			end
		end
	end
	local curriculum_head = current_name
	if current_intent ~= "" then
		curriculum_head = if curriculum_head ~= "" then curriculum_head .. "：" .. current_intent else current_intent
	end
	local parts = {
		"【工作台】" .. tostring(workspace.name or "") .. "（" .. root_path(workspace) .. "）",
		"【本课位置】" .. position,
		"【使命】" .. clip(mission_body, 700),
		"【课纲】" .. (if curriculum_head ~= "" then curriculum_head .. "\n" else "\n") .. clip(outline, 1200),
		(if #other_lines > 0 then "【其他课纲】\n" .. clip(table.concat(other_lines, "\n"), 800) else ""),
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
	local prepare_command = tostring((if type(opts) == "table" then opts.prepare_command else "") or "")
	local check_command = tostring((if type(opts) == "table" then opts.check_command else "") or "")
	local draft_path = tostring((if type(opts) == "table" then opts.draft_path else "") or "")
	local input_path = tostring((if type(opts) == "table" then opts.input_path else "") or "")
	local build_command = tostring((if type(opts) == "table" then opts.build_command else "") or "")
	local strict_check_command = tostring((if type(opts) == "table" then opts.strict_check_command else "") or "")
	local strict_publish_command = tostring((if type(opts) == "table" then opts.strict_publish_command else "") or "")
	local publish_command = tostring((if type(opts) == "table" then opts.publish_command else "") or "")
	local branch_block = if build_command ~= ""
		then "- 用户指出错误、说讲得不清楚、例子或练习不对，或明确要求改：先运行 `"
			.. prepare_command
			.. "` 获取编辑对象（若输入文件已存在则直接使用），按输出 format 分支：\n"
			.. format_branch_lines({
				indent = "  ",
				code = true,
				draft_path = draft_path,
				build = build_command,
				strict_check = strict_check_command,
				strict_publish = strict_publish_command,
				input = input_path,
				check = check_command,
				publish = publish_command,
				target = target,
			})
			.. "  不要直接用编辑工具覆写课程文件；改完用一句说明改了哪几处。\n"
		else "- 用户指出错误、说讲得不清楚、例子或练习不对，或明确要求改：先运行 `"
			.. prepare_command
			.. "` 把现有文件复制到输入文件（若输入文件已存在则直接用），只在输入文件上修改有问题的地方"
			.. (if check_command ~= "" then "，先运行 " .. check_command .. " 检查并修复报告中的 errors" else "")
			.. "，然后用状态写入脚本把完整 HTML 重新发布到 "
			.. target
			.. "；不要直接用编辑工具覆写，不要凭记忆重写整份讲稿，不要另写一份替代讲稿；改完用一句说明改了哪几处。\n"
	return "这一轮是「"
		.. title
		.. "」的追问，不是备课，也不是整节重做：\n"
		.. "- 只解释：先在会话里把问题讲清楚，不要动文件。解释中发现课件确实讲漏或讲错，末尾用一句问用户要不要把这段改进课件。\n"
		.. branch_block
		.. "- 要整节重写时，让用户点课程面板的「整节重写」。\n"
		.. "- 属于别课的内容：别硬塞进这一课。课内留一句「细节见第 N 课」并链过去，再写一条标题为「待第 N 课：要补什么」的学习记录。判断目标课生成没有，看课纲里那一课的 file 字段、再确认那个文件在不在，别拿「有会话」当依据：没生成，它开场就会读到；已生成（包括更早的课），提醒用户去那一课点「新开追问」，否则记录不会被读到。\n"
		.. "- 不改课纲、标题、目标与时长，也不改其他课的文件。问题出在别的课或课纲上时，说明该去哪一课或主会话改，并用一条「待第 N 课」记录把问题记下来，不要直接改那一课；越界写入会被拒绝或还原。"
end

local function follow_up_block(ws: any, lesson: any, target_abs: string): string
	local root = root_path(ws)
	local lesson_id = tostring(lesson.id)
	local writer = tostring(ws.writer_path)
	local prepare_command = state_writer.lesson_prepare_command(writer, lesson_id)
	local input = state_writer.lesson_input_path(root, lesson_id)
	local draft_path = state_writer.lesson_draft_path(root, lesson_id)
	local active = lesson_template_default(ws)
	local build_command = state_writer.lesson_build_command(writer, lesson_id, draft_path, tostring(active.template))
	return "以下规则适用于本会话后续每一轮：\n"
		.. M.lesson_follow_up_rule({
			title = tostring(lesson.title or ""),
			target = target_abs,
			prepare_command = prepare_command,
			check_command = state_writer.lesson_check_command(writer, input, lesson_id, false),
			draft_path = draft_path,
			input_path = input,
			build_command = build_command,
			strict_check_command = state_writer.lesson_check_command(writer, input, lesson_id, true),
			strict_publish_command = state_writer.lesson_publish_command(writer, lesson_id, input, true),
			publish_command = state_writer.lesson_publish_command(writer, lesson_id, input, false),
		})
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
		.. "拿到答案后：\n- "
		.. mission_writer_block(ws)
		.. "\n- 更新 "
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
		.. "\n\n"
		.. "你的职责：确定使命、维护 RESOURCES.md 与 GLOSSARY.md、处理全局配置；通过面板维护多份课纲，用状态写入脚本生成课纲草稿，不直接写 `.workbench/curricula.json` 与 `CURRICULUM.md`。\n你不写具体课程内容：课程文件由每节课的分支会话负责。\n\n"
		.. "流程：\n- 如果使命仍未确定，用宿主的交互提问工具；不可用时直接在对话中提问，采访用户：一次问完，最多 3 个问题，围绕「为什么学、想做成什么、时间与已有基础」。每题给 3–4 个具体选项，不要开放式空问。\n- 拿到答案后，"
		.. mission_writer_block(ws)
		.. " 并在 NOTES.md 记下用户的偏好。\n- 然后回复不超过 120 字的小结：一句话使命 + 建议的模块数量 + 下一步。\n- 除非用户明确要求，这一轮不要生成课纲。"
end

local function curriculum_target_block(collection: any): string
	local history = M.curriculum_history(collection)
	if history == "" then
		return "历史课纲摘要：（无）"
	end
	return "历史课纲摘要：\n" .. history
end

local function curriculum_read_paths(root: string, rules_path: string): string
	return "先读："
		.. rules_path
		.. "、"
		.. paths.join(root, "MISSION.md")
		.. "、"
		.. paths.join(root, "RESOURCES.md")
		.. "、"
		.. paths.join(root, "CURRICULUM.md")
end

local function alignment_protocol(intent: string, subject: string): string
	if intent ~= "" then
		return "对齐协议（写入草稿前必须执行）：\n- 写入前先向用户提问（最多 3 个具体问题，每题给具体选项），"
			.. subject
			.. "；用宿主的交互提问工具，不可用时直接在对话中提问。\n- 得到回答后，用不超过 5 行复述最终名称、路线说明、覆盖资料与模块大纲，等用户明确确认后再写草稿。\n- 用户已经给出完整方向并要求直接写入时，可跳过提问直接写草稿。"
	end
	return "对齐协议（写入草稿前必须执行）：\n- 路线说明为空：必须用宿主的交互提问工具逐题对齐（不可用时直接在对话中提问）；每次只问一个具体问题并给出选项，根据回答追问，直到"
		.. subject
		.. "全部明确，不设固定问题数量上限。不可跳过提问直接写草稿；提问对齐完成后用不超过 5 行复述最终名称、路线说明、覆盖资料与模块大纲，等用户明确确认后再写草稿，草稿中的 name、intent 与 resources 使用用户确认后的结果。"
end

function M.curriculum_new_prompt(ws: any, rules_path: string, opts: any): string
	local root = root_path(ws)
	local o: any = if type(opts) == "table" then opts else {}
	local draft_path = tostring(o.draft_path or state_path(ws, "curriculum.draft.json"))
	local target_id = tostring(o.target_id or "")
	local name = tostring(o.name or "")
	local intent = tostring(o.intent or "")
	local request = tostring(o.request or "")
	local selected = if type(o.resources_selected) == "table" then o.resources_selected else {}
	local uncovered_block, uncovered_truncated = resource_lines(o.uncovered_resources, 1000)
	local _, candidates_truncated = resource_lines(o.candidate_resources, 1000)
	local candidate_count = if type(o.candidate_resources) == "table" then #o.candidate_resources else 0
	local selected_text = if #selected > 0 then table.concat(selected, "、") else "（未勾选，由你按路线提议）"
	local truncation_notes: { string } = {}
	if o.candidate_truncated == true then
		table.insert(truncation_notes, "工作区候选资料超过 1000 个，清单已截断；以上未覆盖资料仅列出前 1000 个候选路径。")
	elseif uncovered_truncated or candidates_truncated then
		table.insert(
			truncation_notes,
			string.format("未覆盖资料清单已截断，只列出前 1000 个候选路径（工作区候选共 %d 个）。", candidate_count)
		)
	end
	local parts = {
		"任务：为这个学习工作台新建一份课纲。",
		curriculum_read_paths(root, rules_path) .. "；再查看工作区资料（" .. root .. "），重点核对下面的未覆盖资料清单。",
		"面板提交：\n- 名称："
			.. name
			.. "\n- 本轮学习路线与安排："
			.. (if intent ~= "" then intent else "（未填写：路线说明为空，必须先提问对齐后再写入）")
			.. "\n- 已勾选优先覆盖资料："
			.. selected_text
			.. "\n- 额外要求："
			.. (if request ~= "" then request else "（无）"),
		"名称与路线说明只是起点；如果你在对齐中提出修改，按用户确认结果写入草稿。",
		curriculum_target_block(o.collection),
		"未覆盖资料清单（工作区中尚未被任何课纲覆盖的路径）：\n"
			.. (if uncovered_block ~= "" then uncovered_block else "（无）")
			.. (if #truncation_notes > 0 then "\n" .. table.concat(truncation_notes, "\n") else ""),
		alignment_protocol(intent, "本轮学习路线、覆盖范围（先用哪些资料）、资料优先级、是否与旧课纲重复"),
		curriculum_constraints(),
		draft_writer_block(ws, draft_path, "new", target_id, false)
			.. "\n- resources 可补充用户确认新增的路径，必须为工作区相对路径（文件或目录，不带前导 ./ 或盘符）。\n- 只生成这份课纲草稿，不要创建课程 HTML，不要写其他文件；不要直接改 .workbench/curricula.json 与 CURRICULUM.md。",
		"完成后只回复：模块数、课程数、一句「课纲草稿已写入」。",
	}
	return table.concat(parts, "\n\n")
end

function M.curriculum_rewrite_prompt(ws: any, rules_path: string, opts: any): string
	local root = root_path(ws)
	local o: any = if type(opts) == "table" then opts else {}
	local draft_path = tostring(o.draft_path or state_path(ws, "curriculum.draft.json"))
	local current_id = tostring(o.current_id or o.target_id or "")
	local name = tostring(o.name or "")
	local intent = tostring(o.intent or "")
	local request = tostring(o.request or "")
	local current_resources = if type(o.resources) == "table" and #o.resources > 0 then table.concat(o.resources, "、") else "（无）"
	local selected = if type(o.resources_selected) == "table" then o.resources_selected else {}
	local selected_text = if #selected > 0 then table.concat(selected, "、") else "（无新增勾选）"
	local uncovered_block, uncovered_truncated = resource_lines(o.uncovered_resources, 1000)
	local truncation = if o.candidate_truncated == true
		then "\n（工作区候选资料超过 1000 个，清单已截断；以上仅为前 1000 个候选路径）"
		elseif uncovered_truncated then "\n（清单超过 1000 项，已截断）"
		else ""
	local parts = {
		"任务：重写当前课纲 " .. current_id .. "「" .. name .. "」。",
		"只重写当前课纲 "
			.. current_id
			.. "；其他课纲、独立笔记、学习记录保留，不要修改。重写会只重置当前课纲的旧课程文件、学习记录、批注与课程会话，其他课纲与独立笔记、学习记录保留。",
		curriculum_read_paths(root, rules_path) .. "；再查看工作区资料（" .. root .. "），重点核对未覆盖资料清单。",
		"面板提交：\n- 名称："
			.. name
			.. "\n- 本轮学习路线与安排："
			.. (if intent ~= "" then intent else "（未填写：路线说明为空，必须先提问对齐后再写入）")
			.. "\n- 当前已覆盖资料："
			.. current_resources
			.. "\n- 本轮新增勾选资料："
			.. selected_text
			.. "\n- 额外要求："
			.. (if request ~= "" then request else "（无）"),
		"名称、路线说明与覆盖资料以当前课纲值为起点，可由用户在对齐中修改。",
		curriculum_target_block(o.collection),
		"尚未覆盖的工作区资料：\n" .. (if uncovered_block ~= "" then uncovered_block else "（无）") .. truncation,
		alignment_protocol(intent, "为什么重写、哪些模块/课程必须保留、哪些要删改、新方向、覆盖范围与旧课纲去重"),
		curriculum_constraints(),
		draft_writer_block(ws, draft_path, "rewrite", current_id, true)
			.. "\n- "
			.. curriculum.RESTART_RULE
			.. "\n- resources 可补充用户确认新增的路径，必须为工作区相对路径。\n- 只生成这份课纲草稿，不要创建课程 HTML，不要写其他文件；不要直接改 .workbench/curricula.json 与 CURRICULUM.md。",
		"完成后只回复：模块数、课程数、一句「课纲草稿已写入」。",
	}
	return table.concat(parts, "\n\n")
end

function M.curriculum_prompt(ws: any, rules_path: string, opts: any): string
	local root = root_path(ws)
	local o: any = if type(opts) == "table" then opts else {}
	local draft_path = tostring(o.draft_path or state_path(ws, "curriculum.draft.json"))
	local target_id = tostring(o.target_id or "")
	local name = tostring(o.name or "")
	local intent = tostring(o.intent or "")
	local request = tostring(o.request or "")
	local resources_text = if type(o.resources) == "table" and #o.resources > 0 then table.concat(o.resources, "、") else "（无）"
	local parts = {
		"任务：调整课纲 " .. target_id .. "「" .. name .. "」。",
		"先读："
			.. rules_path
			.. "、"
			.. paths.join(root, "MISSION.md")
			.. "、"
			.. paths.join(root, "RESOURCES.md")
			.. "、"
			.. paths.join(root, "CURRICULUM.md"),
		"当前课纲：\n- 名称："
			.. name
			.. "\n- 路线说明："
			.. intent
			.. "\n- 覆盖资料："
			.. resources_text
			.. "\n- 用户额外要求："
			.. (if request ~= "" then request else "（无）"),
		curriculum_target_block(o.collection),
		alignment_protocol(intent, "要对齐的路线、模块、课程、原因与期望"),
		curriculum_constraints(),
		"合并规则（重要）：\n- 常规调整保留未改动课程的标题：工作台按标题与 id 把每节课绑定到它自己的状态、文件与分支会话；改标题等于换一门课。\n- "
			.. curriculum.RESTART_RULE,
		draft_writer_block(ws, draft_path, "adjust", target_id, false)
			.. "\n- targetId 必须是 "
			.. target_id
			.. "；resources 可补充用户确认新增的工作区相对路径。\n- 只生成这份课纲草稿，不要创建课程 HTML，不要写其他文件；不要直接改 .workbench/curricula.json 与 CURRICULUM.md。",
		"完成后只回复：模块数、课程数、一句「课纲草稿已写入」。",
	}
	return table.concat(parts, "\n\n")
end

local function lesson_writing_rules(ws: any, rules_path: string, record_dir: string): string
	local records = record_dir
	local guide = state_writer.design_guide_path(tostring(ws.writer_path))
	return "写作要求：\n- 按课程设计指南 "
		.. guide
		.. " 的五个阶段推进（核心关系与视觉表征 → 版式骨架 → 主演示 → 检索练习 → 视觉与可达性打磨），完成前一阶段再进入下一阶段。\n- 课程页是由课程构建器生成的单个自包含动态网页：不要手写完整 HTML，不要写 html 或 svg 围栏，不要直接改生成后的课程 DOM；追问与微调改课程草稿后重建。\n- 课程草稿用 answer-me-with-html Markdown 草稿加 lesson-* 互动块：frontmatter 支持 title/subtitle/template/theme/mode；正文用 ## 面板组织，至少一个面板标题含「演示/实验/演算/推演/模拟/探索/可视化/互动」，至少一个含「练习/自测/检索/测验/检查点」。\n- 固定组件优先：lesson-step（分步推演）、lesson-state（参数状态机）、lesson-compare（对照切换）、lesson-quiz（即时练习）、lesson-matcher（模式匹配器）、lesson-flow（流程图逐步高亮）、lesson-sandbox（教学命令沙箱）；仅当固定组件覆盖不了时使用 lesson-custom（受限 HTML 骨架 + init(root, kit)），组件协议与字段见设计指南。\n- 只教一个点，用户 20 分钟内能读完并做完练习。\n- 自包含：不假设读者读过上一课；需要前置知识时，用 1–2 句回顾并链接到对应课程。\n- 交接：本课刻意不讲、属于后续某课的内容，课内留一句「细节见第 N 课」并链到那节课，同时写一条标题为「待第 N 课：要补什么」的学习记录（写入 "
		.. records
		.. "/；"
		.. record_writer_block(ws, record_dir)
		.. "）：目标课还没生成时，它开场就会读到；已经生成的，要让用户去那一课点「新开追问」，否则那条记录没人读。本课需要的前置知识不许推给别人，课内补 1–2 句回顾。\n- 先给知识（来源以 RESOURCES.md 为准，不够就用 web 搜索补，并保持可信），再给互动练习；每课至少 1 个可操作演示块与至少 2 道带即时反馈与解析的检索练习，关键知识是有完整语义的 DOM 文本，每个事实性论断附近给来源链接并列出「主要来源」。\n- 检索练习必须可重做，提交后立即显示对错与原因，提供重做或清空入口；错答时只解释所选项或所填值，不提前展示全部正确项与原因。\n- 顶部常驻粘性导航栏、阅读进度条、主题、工具栏与可达性基线由课程构建器与 am 模板提供，不要在草稿中重复手写；设计基线仍需覆盖清晰层级、文字对比度、≤390px 窄屏单列、触控目标、键盘操作与 @media print 隐藏交互控件。\n- 课程之间用相对链接互链；首次出现的术语链接到 reference/ 或 GLOSSARY.md；上下文给出相邻课程时在页尾提供上一课与下一课链接；不要引用远程脚本或 CDN。\n- 教学契约与课程页设计底线见 "
		.. rules_path
		.. "，冲突时以契约为准。\n- 学习记录：对话里出现证据（用户讲清自己的理解、答对了课内练习、被纠正、使命变化）时，"
		.. record_writer_block(ws, record_dir)
		.. " 只说「懂了」不算。课末提醒用户回到对话说出答案，那才是记录的依据。\n- 结尾提醒：可以在这个分支会话里继续追问；讲得不清楚或不对的地方，也可以直接让这一课的老师改。"
end

function M.lesson_seed_prompt(
	ws: any,
	rules_path: string,
	lesson: any,
	target: string,
	context_packet: string,
	record_dir: string
): string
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
		.. "\n本课："
		.. tostring(lesson.title or "")
		.. "\n目标："
		.. objective
		.. "\n预算："
		.. tostring(lesson.minutes or 20)
		.. " 分钟\n本课目标文件（发布脚本写入的唯一课程文件）："
		.. target_abs
		.. "\n\n"
		.. lesson_am_skill_block(ws)
		.. "\n\n"
		.. M.lesson_draft_block(ws, lesson, true)
		.. "\n\n本课文件是唯一要写的课程文件；越界写入会被拒绝或还原。\n"
		.. policy.scope_lines("lesson")
		.. "\n\n— 继承的上下文 —\n"
		.. context_packet
		.. "\n— 上下文结束 —\n\n"
		.. lesson_writing_rules(ws, rules_path, record_dir)
		.. "\n\n"
		.. follow_up_block(ws, lesson, target_abs)
		.. "\n\n写文件前先对齐：如果用户没有给出本课的具体讲解偏好或例子要求，先用交互提问工具问 1–2 个具体问题（围绕讲解深度、例子、练习形式，给基于本课的选项）；拿到回答后再写；用户明确要求直接生成时可跳过。\n第一步（不要跳过）：先读规则与 MISSION.md，然后回复 3 句——本课要拿到的一个具体成果、你打算怎么讲、需要用户准备什么。之后再写文件。\n写完回复：文件路径 + 一句自检（是否包含练习与来源）。"
end

function M.lesson_rewrite_prompt(
	ws: any,
	rules_path: string,
	lesson: any,
	target: string,
	context_packet: string,
	record_dir: string
): string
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
		.. " 分钟\n本课目标文件（由课程构建器发布覆盖的唯一课程文件）："
		.. target_abs
		.. "\n\n"
		.. lesson_am_skill_block(ws)
		.. "\n\n"
		.. M.lesson_draft_block(ws, lesson, true)
		.. "\n\n本课文件是唯一要写的课程文件；越界写入会被拒绝或还原。\n"
		.. policy.scope_lines("lesson")
		.. "\n\n— 继承的上下文 —\n"
		.. context_packet
		.. "\n— 上下文结束 —\n\n"
		.. "这是整节重做的请求，不是追问：\n- 先不要覆盖文件。先与用户对齐：用交互提问工具（不可用则直接对话）问清最不满意哪、必须保留什么、希望改后达到什么效果（最多 3 个问题）；若用户已经明确说「直接按我说的重写，不用问」，可跳过提问。\n- 拿到回答后先用不超过 5 行给出重写大纲（保留、改掉、新增的讲法/练习/展示方式），等用户确认后再重写草稿并重建同一个课程文件。\n- 重建同一个课程文件，不要新建第二个课程文件，也不要改其他课程、课纲、MISSION.md、RESOURCES.md 或其他文件。\n- 先读本课现有文件、规则与 MISSION.md：保留值得留的部分，改进讲法、练习与来源；需要参考现有课程内容时先运行 lesson prepare 取出草稿或原文件。\n- 标题、目标、预算以课纲为准，不要改课纲。\n- 用户还没确认前不要写文件。\n\n"
		.. lesson_writing_rules(ws, rules_path, record_dir)
		.. "\n\n"
		.. follow_up_block(ws, lesson, target_abs)
		.. "\n\n写完回复：文件路径 + 一句自检（哪里比上一版好，是否包含练习与来源）。"
end

function M.lesson_adjust_prompt(
	ws: any,
	rules_path: string,
	lesson: any,
	target: string,
	context_packet: string,
	record_dir: string
): string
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
		.. " 分钟\n本课目标文件（唯一可写的课程文件）："
		.. target_abs
		.. "\n\n"
		.. lesson_am_skill_block(ws)
		.. "\n\n"
		.. lesson_follow_format_block(ws, lesson, target_abs)
		.. "\n\n先对齐再动手：用交互提问工具或直接对话问用户具体想微调什么（最多 2–3 个问题，给具体选项）；如果用户已经明确说明要改哪里，就直接开始。\n\n边界（硬性）：\n- 只改确认有问题的地方，尽量最小改动；不要整节重写，不要另存第二份文件。\n- 不改标题、目标、时长，不改课纲、MISSION.md、RESOURCES.md、其他课程或笔记。\n- 改完用 1–2 句说明改了哪几处；越界写入会被拒绝或还原。\n"
		.. policy.scope_lines("lesson")
		.. "\n\n— 本课上下文 —\n"
		.. context_packet
		.. "\n— 上下文结束 —\n\n"
		.. lesson_writing_rules(ws, rules_path, record_dir)
end

function M.renew_prompt(
	ws: any,
	rules_path: string,
	lesson: any,
	target: string,
	last_reply: string?,
	context_packet: string?,
	record_dir: string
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
		"本课目标文件：" .. target_abs .. "（已存在，不要整节重写；用户指出问题时就地改，其余只回答追问。）",
		lesson_am_skill_block(ws),
		lesson_follow_format_block(ws, lesson, target_abs),
		"目标：" .. objective,
		"学习记录目录：" .. record_dir .. "/",
		record_writer_block(ws, record_dir),
		if last_reply and last_reply ~= "" then "上一次会话的结论摘要：\n" .. clip(last_reply, 1500) else "",
		if context_packet and context_packet ~= "" then "— 本课上下文 —\n" .. context_packet .. "\n— 上下文结束 —" else "",
		"用户即将继续追问这一课。先用一句话确认你已接手这一课的上下文（不超过 40 字），不要重复课程内容，也不要生成新课件。",
		follow_up_block(ws, lesson, target_abs),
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
		.. "\n\n要求：\n- 读上面列出的课程 HTML，提炼而不是照抄。\n- "
		.. note_publish_block(ws, target, target_abs)
		.. "\n- 写入目标："
		.. target_abs
		.. "（项目内相对路径 "
		.. target
		.. "），结构固定，不要加别的章节。\n- 这是一个独立模板（"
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

local function tutor_status_label(status: string): string
	if status == "done" then
		return "已完成"
	elseif status == "active" then
		return "进行中"
	end
	return "计划中"
end

function M.tutor_brief(opts: any): string
	local workspace = opts.workspace or {}
	local curriculum_data = opts.curriculum or {}
	local notes_index = opts.notes or {}
	local records = opts.records or {}
	local root = root_path(workspace)
	local mission_clean = string.gsub(tostring(workspace.mission or ""), "<!%-%-.-%-%->", "")
	local outline_lines: { string } = {}
	for _, raw_module in ipairs(if type(curriculum_data.modules) == "table" then curriculum_data.modules else {}) do
		local module = raw_module :: any
		if type(module) == "table" then
			table.insert(outline_lines, "模块：" .. tostring(module.title or ""))
			for _, raw_lesson in ipairs(if type(module.lessons) == "table" then module.lessons else {}) do
				local lesson = raw_lesson :: any
				if type(lesson) == "table" then
					local file = tostring(lesson.file or "")
					table.insert(
						outline_lines,
						string.format(
							"- %02d %s（%s）%s",
							tonumber(lesson.no) or 0,
							tostring(lesson.title or ""),
							tutor_status_label(tostring(lesson.status or "planned")),
							if file ~= "" then " · " .. file else ""
						)
					)
				end
			end
		end
	end
	local note_lines: { string } = {}
	for i = 1, math.min(20, #(if type(notes_index) == "table" then notes_index else {})) do
		local note = notes_index[i]
		if type(note) == "table" then
			table.insert(note_lines, tostring(note.title or "") .. "：" .. tostring(note.path or ""))
		end
	end
	local record_lines: { string } = {}
	for i = 1, math.min(10, #(if type(records) == "table" then records else {})) do
		local record = records[i]
		if type(record) == "table" then
			table.insert(record_lines, tostring(record.title or ""))
		end
	end
	local all_curricula_lines: { string } = {}
	local current_id = tostring(opts.current_curriculum_id or curriculum_data.id or "")
	if type(opts.curricula) == "table" then
		for _, entry in ipairs(opts.curricula) do
			if type(entry) == "table" then
				local done, total = curriculum.progress(entry)
				local mark = if tostring(entry.id or "") == current_id and current_id ~= "" then "（当前）" else ""
				table.insert(
					all_curricula_lines,
					string.format(
						"- %s%s：进度 %d/%d；路线说明：%s",
						tostring(entry.name or ""),
						mark,
						done,
						total,
						clip(entry.intent or "", 120)
					)
				)
			end
		end
	end
	local parts = {
		"【工作台】" .. tostring(workspace.name or "") .. "（" .. root .. "）",
		"【使命】" .. clip(trim_lines(mission_clean), 500),
		(if #all_curricula_lines > 0 then "【全部课纲】\n" .. clip(table.concat(all_curricula_lines, "\n"), 1200) else ""),
		"【课纲】\n" .. clip(table.concat(outline_lines, "\n"), 1200),
		(if #note_lines > 0 then "【已有笔记】\n" .. table.concat(note_lines, "\n") else "【已有笔记】\n（无）"),
		(if #record_lines > 0 then "【学习记录】\n" .. table.concat(record_lines, "\n") else "【学习记录】\n（无）"),
		"【答疑目录】" .. paths.join(root, "answers") .. "/",
	}
	return table.concat(parts, "\n\n")
end

function M.tutor_seed_prompt(ws: any, rules_path: string, brief: string, handoff: string?): string
	local parts = {
		"你是这个学习工作台的辅导老师（全局答疑会话），独立于主会话、课程会话与笔记会话。回答范围不限于工作区内容；可以按需读取工作区内任何文件（用绝对路径），先读 "
			.. rules_path
			.. "。",
		"边界（硬性）：越界写入会被拒绝或还原。\n" .. policy.scope_lines("tutor"),
		"回答与解释必须使用 `answer-me-with-html` Skill 生成可视化 HTML 页面：先读取该 Skill 的 SKILL.md 并按它的规范写草稿、调用 `am render`；只写到工作区 `answers/`，文件名用 `answers/YYYY-MM-DD-<slug>-<HHMM>.html`，命令带 `-o <页面绝对路径> --no-open`，不要写到 `~/.answer-me-with-html/pages/`，不要自动打开外部浏览器。最终回复只用 2–3 行，最后一行按该 Skill 规范给出该页面的 Markdown 文件链接，不要粘贴 HTML。",
		"按 `answer-me-with-html` 自身判定：解释、对比、流程、结构、排错、多步骤类问题必须出页面；寒暄、简单确认可纯文本。",
		"页面自带 Remark/Reply。用户粘贴 `# Re: <页面标题>` 时，按该 Skill 第 5 节处理 Decisions/Comments/Remarks，必要时用 `am patch <该页面路径>` 原地更新，回复末尾继续给同一路径链接；不要新建重复页面。",
		"用户要求把答疑/批注提炼成笔记时，用状态写入脚本发布笔记：把完整 Markdown（第一行 `<!-- wb-tags: 标签1, 标签2 -->`，第二行 `# 标题`，正文按下方默认模板结构）保存到 "
			.. state_writer.note_input_path(root_path(ws), "tutor")
			.. "，再运行 "
			.. state_writer.note_publish_new_command(tostring(ws.writer_path), state_writer.note_input_path(root_path(ws), "tutor"))
			.. "。脚本校验标签行与 `# 标题`，按 `notes/YYYY-MM-DD-<slug>-<HHMM>.md` 生成唯一笔记路径并原子写入，成功后删除输入文件并返回 `path`；最终回复要包含该路径。只写被要求提炼的笔记文件，不改其他文件。\n"
			.. note_templates.by_id("").prompt,
		brief,
	}
	if handoff and handoff ~= "" then
		table.insert(parts, handoff)
		table.insert(parts, "先只回复一句已接手上下文（不超过 40 字），不要展开回答，也不要生成页面，等用户提问。")
	else
		table.insert(parts, "收到后只回复一句「辅导老师已就绪」（不超过 20 字），不要生成页面。")
	end
	return table.concat(parts, "\n\n")
end

function M.tutor_handoff_prompt(ws: any, rules_path: string, handoff: string): string
	return table.concat({
		"继续作为本工作区的辅导老师。工作台：" .. root_path(ws) .. "；规则：" .. rules_path .. "。",
		handoff,
		"先只回复一句已接手上下文（不超过 40 字），不要展开回答，也不要生成页面，等用户提问。",
		"后续回答与更新页面继续使用 `answer-me-with-html` Skill，页面写入 `answers/`。",
	}, "\n\n")
end

function M.tutor_note_context(ws: any, note: any): string
	local root = root_path(ws)
	return "笔记：《"
		.. tostring(note.title or "")
		.. "》\n文件："
		.. paths.join(root, tostring(note.path or ""))
		.. "\n学习目录："
		.. root
end

return M
