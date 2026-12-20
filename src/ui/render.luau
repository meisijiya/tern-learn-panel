--!strict
-- View builders for the workbench block. Views only read state and emit
-- action strings; all decisions happen in host.luau's event handler.

local ui = require("../adapters/ui")
local paths = require("../domain/paths")
local note_templates = require("../domain/note_templates")
local teacher = require("../domain/teacher")

local M = {}

local function format_bytes(n: number): string
	if n >= 1024 * 1024 then
		return string.format("%.1f MB", n / (1024 * 1024))
	elseif n >= 1024 then
		return string.format("%.1f KB", n / 1024)
	end
	return tostring(n) .. " B"
end

local function status_label(status: string): string
	if status == "done" then
		return "已完成"
	elseif status == "active" then
		return "进行中"
	elseif status == "ready" then
		return "已就绪"
	elseif status == "running" then
		return "生成中"
	elseif status == "failed" then
		return "失败"
	end
	return "计划中"
end

local function status_tone(status: string): string
	if status == "done" or status == "ready" then
		return "success"
	elseif status == "active" then
		return "accent"
	elseif status == "running" then
		return "info"
	elseif status == "failed" then
		return "error"
	end
	return "pending"
end

local function list_node(key: string, items: { any }, empty_text: string?, max_lines: number?): any
	local children = {}
	for _, item in ipairs(items) do
		local p: { [string]: any } = {
			key = tostring(item.id),
			label = item.label or "",
			detail = item.detail,
			value = item.value,
			icon = item.icon,
			tone = item.tone,
			disabled = item.disabled,
		}
		if item.action then
			p.actions = { click = item.action }
		end
		table.insert(children, ui.node("item", p, {}))
	end
	return ui.node("list", { key = key, empty = empty_text or "（空）", max = if max_lines then { lines = max_lines } else nil }, children)
end

local function field_id(key: string): string
	return "layer.ov." .. key
end

local function ensure_field(state: any, key: string): any
	local f = state.fields[field_id(key)]
	if not f then
		return { text = "", cursor = 0, placeholder = nil, multi = false }
	end
	return f
end

local function field_node(state: any, key: string): any
	local f = ensure_field(state, key)
	local props = {
		key = key,
		text = f.text,
		cursor = f.cursor,
		placeholder = f.placeholder,
	}
	if f.multi then
		return ui.node("editor", props)
	end
	return ui.node("input", props)
end

local function add_field(children: { any }, state: any, key: string, label: string?)
	if label then
		table.insert(children, ui.text({ ui.span(label, "muted") }))
	end
	table.insert(children, field_node(state, key))
end

local function foot_row(buttons: { any }): any
	return ui.node("row", { key = "foot", gap = "sm", justify = "end", wrap = true }, buttons)
end

local function button_group(buttons: { any }): any
	return ui.node("row", { gap = "sm", wrap = true, align = "center" }, buttons)
end

-- Tern reports the block's width in character cells; stack two-column views on
-- narrow panes instead of squeezing both cards side by side.
local function compact_layout(cx: any): boolean
	local cols = tonumber(cx and cx.cols) or 0
	return cols > 0 and cols < require("../domain/policy").NARROW_COLS
end

local function lesson_file_exists(snap: any, lesson: any): boolean
	if not lesson or type(lesson.file) ~= "string" or lesson.file == "" then
		return false
	end
	return snap.lesson_file_set ~= nil and snap.lesson_file_set[lesson.file] == true
end

local function find_lesson(snap: any, id: string?): any?
	if not id then
		return nil
	end
	for _, lesson in ipairs(require("../domain/curriculum").all_lessons(snap.curriculum)) do
		if lesson.id == id then
			return lesson
		end
	end
	return nil
end

local function find_note(snap: any, id: string?): any?
	if not id then
		return nil
	end
	for _, item in ipairs(snap.notes) do
		if item.id == id then
			return item
		end
	end
	return nil
end

local function lessons_with_files(snap: any): { any }
	local out: { any } = {}
	local curriculum = require("../domain/curriculum")
	for _, lesson in ipairs(curriculum.all_lessons(snap.curriculum)) do
		if lesson_file_exists(snap, lesson) then
			table.insert(out, lesson)
		end
	end
	return out
end

local function default_pick_title(snap: any): string
	local numbers = {}
	for _, lesson in ipairs(lessons_with_files(snap)) do
		table.insert(numbers, tostring(lesson.no))
	end
	if #numbers == 0 then
		return "学习笔记"
	end
	return "第 " .. table.concat(numbers, "、") .. " 课笔记"
end

-- ------------------------------------------------------------------ landing

local function render_landing(state: any, _cx: any): { any }
	local registry = state.registry or {}
	local rows = {}
	for _, ws in ipairs(registry) do
		local detail = ws.root
		if ws.missing then
			detail = ws.root .. " · 目录不存在"
		end
		table.insert(rows, {
			id = ws.id,
			label = { ui.span(ws.name or paths.basename(ws.root)), ui.span(if ws.missing then "  [目录不存在]" else "", "error") },
			detail = detail,
			icon = "folder",
			tone = if ws.missing then "error" else nil,
			action = "open_ws=" .. ws.id,
			disabled = if ws.missing then "目录不存在，可在「管理」中移除" else false,
		})
	end

	local recent
	if #rows == 0 then
		recent = ui.text({ ui.span("还没有学习工作区。新建一个学习目录，或导入已有目录。", "muted") })
	else
		recent = list_node("recent", rows, "还没有学习工作区", 8)
	end

	local head = ui.row({
		ui.text({ ui.span("学习工作台", "title"), ui.span("  本地学习目录的课纲、课程、批注与笔记", "muted") }),
		ui.row({
			ui.button("新建学习工作台", { variant = "primary", icon = "plus", actions = { click = "new_ws" } }),
			ui.button("导入已有目录", { icon = "folder", actions = { click = "import_ws" } }),
			ui.button("管理", { variant = "quiet", actions = { click = "manager" } }),
		}, { gap = "sm" }),
	}, { key = "head", justify = "between", align = "center", wrap = true })

	local main = ui.col({
		head,
		ui.text({
			ui.span("选一个目录当作学习目录：工作台维护 MISSION、课纲、课程 HTML、批注和笔记；状态保存在学习目录的 .workbench/ 中，随目录一起迁移。", "muted"),
		}),
		ui.text({ ui.span("最近工作区", "strong") }),
		recent,
	})

	return { main = main }
end

-- --------------------------------------------------------------- workspace

local function overlay_select_template(value: string, custom: any?): any
	local options = {}
	for _, item in ipairs(note_templates.public(custom)) do
		table.insert(options, { value = item.id, label = item.name, detail = item.summary })
	end
	return ui.node("select", { key = "template", value = value, options = options, size = "sm" })
end

local function lesson_detail_body(snap: any, lesson: any, found_links: { any }?): { any }
	local has_file = lesson_file_exists(snap, lesson)
	local lesson_id_s = tostring(lesson.id)
	local body: { any } = {}
	table.insert(body, ui.kv({
		{ "目标", tostring(lesson.objective or "（未填写）") },
		{ "时长", tostring(lesson.minutes or 20) .. " 分钟" },
		{ "状态", ui.span(status_label(tostring(lesson.status or "planned")), status_tone(tostring(lesson.status or "planned"))) },
		{ "文件", if lesson.file ~= "" then ui.span(tostring(lesson.file), "path") else "尚未生成" },
	}))
	local open_btn = ui.button("打开课程", {
		variant = "primary",
		disabled = if not has_file then "先生成这一课" else false,
		actions = { click = "open_course=" .. lesson_id_s },
	})
	local teacher_label = if has_file then "打开老师" else "开始这一课"
	local teacher_btn = ui.button(teacher_label, { actions = { click = "lesson_teacher=" .. lesson_id_s } })
	local rewrite_btn = ui.button("整节重写", {
		disabled = if not has_file then "先生成这一课" else false,
		actions = { click = "lesson_rewrite_dialog=" .. lesson_id_s },
	})
	local renew_btn = ui.button("新开追问", {
		disabled = if not has_file then "先生成这一课" else false,
		actions = { click = "lesson_renew=" .. lesson_id_s },
	})
	local adjust_btn = ui.button("微调", {
		disabled = if not has_file then "先生成这一课" else false,
		actions = { click = "lesson_adjust=" .. lesson_id_s },
	})
	local done_status = tostring(lesson.status or "planned")
	local toggle_btn
	if done_status == "done" then
		toggle_btn = ui.button("标记进行中", { actions = { click = "toggle_done=" .. lesson_id_s } })
	elseif done_status == "active" then
		toggle_btn = ui.button("标记完成", { actions = { click = "toggle_done=" .. lesson_id_s } })
	else
		toggle_btn = ui.button("标记完成", { disabled = "先开始这一课", actions = { click = "toggle_done=" .. lesson_id_s } })
	end
	table.insert(body, button_group({ open_btn, teacher_btn, adjust_btn }))
	table.insert(body, button_group({ renew_btn, rewrite_btn, toggle_btn }))

	-- Annotations for this lesson.
	local lesson_annos = {}
	for _, item in ipairs(snap.annotations or {}) do
		if item.lessonId == lesson.id then
			table.insert(lesson_annos, item)
		end
	end
	table.insert(body, ui.text({ ui.span("批注（" .. tostring(#lesson_annos) .. "）", "strong") }))
	table.insert(body, button_group({
		ui.button("添加批注", { size = "sm", actions = { click = "anno_new=" .. lesson_id_s } }),
		ui.button("选择段落", { size = "sm", icon = "search", actions = { click = "anno_pick=" .. lesson_id_s } }),
	}))
	if #lesson_annos == 0 then
		table.insert(body, ui.text({ ui.span("还没有批注。可点「选择段落」从课程页取引用，或手动添加引用。", "muted") }))
	else
		for _, item in ipairs(lesson_annos) do
			local quote_text = if item.quote ~= "" then "「" .. item.quote .. "」" else ""
			table.insert(body, ui.node("row", { key = "an_" .. item.id, gap = "sm", align = "center", wrap = true }, {
				ui.text({ ui.span(quote_text .. " → " .. item.note) }),
				ui.button("编辑", { size = "sm", variant = "quiet", actions = { click = "anno_edit=" .. item.id } }),
				ui.button("删除", { size = "sm", variant = "quiet", actions = { click = "anno_delete=" .. item.id } }),
			}))
		end
	end

	-- Code links were parsed by the host for the selected lesson.
	local found = found_links or {}
	if #found > 0 then
		table.insert(body, ui.text({ ui.span("本课代码链接", "strong") }))
		local link_items = {}
		for idx, link in ipairs(found) do
			table.insert(link_items, {
				id = tostring(idx),
				label = link.label or link.rel,
				detail = link.rel
					.. (if link.line
						then ":" .. tostring(link.line) .. (if link.endLine then "-" .. tostring(link.endLine) else "")
						else ""),
				icon = "code",
				action = "open_code_link=" .. lesson_id_s .. "|" .. tostring(idx),
			})
		end
		table.insert(body, list_node("code_links", link_items, "没有代码链接"))
	end
	return body
end

local function render_overlay(state: any, _cx: any): any?
	local overlay = state.overlay
	if type(overlay) ~= "table" then
		return nil
	end
	local kind = overlay.kind
	local data = overlay.data or {}
	local children: { any } = {}
	local foot_buttons: { any } = {}
	local head = ""
	local size = "md"
	local modal = true

	if kind == "new" or kind == "import" then
		local is_new = kind == "new"
		head = if is_new then "新建学习工作台" else "导入已有目录"
		local intro = if is_new
			then "在该目录创建缺失的学习脚手架（不覆盖已有文件，也不会清空目录）。"
			else "选择已有的学习目录；只补齐缺失文件，不覆盖已有文件。"
		table.insert(children, ui.text({ ui.span(intro, "muted") }))
		add_field(children, state, "path", "学习目录绝对路径")
		local valid = data.path_valid
		local err = data.path_error
		local root_row = {}
		for _, root in ipairs(data.roots or {}) do
			table.insert(root_row, ui.button(root, { size = "sm", actions = { click = "dir_nav=" .. root } }))
		end
		if #root_row > 0 then
			table.insert(children, ui.row({ ui.text({ ui.span("磁盘根目录", "muted") }), ui.row(root_row, { gap = "xs" }) }, { gap = "sm", align = "center" }))
		end
		table.insert(children, button_group({
			ui.button("上一级", { size = "sm", icon = "arrow-up", actions = { click = "dir_parent" } }),
			ui.button("读取", { size = "sm", icon = "refresh", actions = { click = "dir_read" } }),
		}))
		local dir_items = {}
		for _, entry in ipairs(data.entries or {}) do
			table.insert(dir_items, {
				id = entry.path,
				label = entry.name,
				detail = entry.path,
				icon = "folder",
				action = "dir_nav=" .. entry.path,
			})
		end
		table.insert(children, list_node("dirs", dir_items, "没有子目录", 6))
		if err then
			table.insert(children, ui.text({ ui.span(err == "parent_not_found" and "目录不存在" or (if err == "home_not_allowed" then "不能把主目录当作学习目录" else (if err == "drive_root_not_allowed" then "不能把磁盘根目录当作学习目录" else err)), "error") }))
		else
			table.insert(children, ui.text({ ui.span("将使用：" .. tostring(valid), "muted") }))
		end
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button(if is_new then "新建" else "导入", {
			variant = "primary",
			disabled = if valid == nil then "路径必须是已存在目录，且不能是主目录或磁盘根目录" else false,
			actions = { click = if is_new then "do_create" else "do_import" },
		}))
		size = "md"
	elseif kind == "manager" then
		head = "管理工作区"
		local registry = state.registry or {}
		if #registry == 0 then
			table.insert(children, ui.text({ ui.span("还没有工作区。", "muted") }))
		end
		table.insert(children, ui.text({ ui.span("清理产物：选择性删除已生成内容；重置工作台：清空课纲、课程、批注、会话和学习记录，保留 notes、老师风格与笔记索引；刷新登记：重新读取目录名称并刷新列表登记，不改课程文件；移除：只移除列表登记，学习目录与 .workbench 保留。", "muted") }))
		for _, ws in ipairs(registry) do
			local can_open = not ws.missing
			local row = ui.node("row", { gap = "xs", wrap = true }, {
				ui.button("打开工作台", { size = "sm", variant = "primary", disabled = not can_open and "目录不存在" or false, actions = { click = "open_ws=" .. ws.id } }),
				ui.button("清理产物", { size = "sm", disabled = not can_open and "目录不存在" or false, actions = { click = "manager_clean=" .. ws.id } }),
				ui.button("重置工作台", { size = "sm", disabled = not can_open and "目录不存在" or false, actions = { click = "manager_reset=" .. ws.id } }),
				ui.button("刷新登记", { size = "sm", actions = { click = "manager_register=" .. ws.id } }),
				ui.button("移除", { size = "sm", variant = "danger", actions = { click = "remove_ws_dialog=" .. ws.id } }),
			})
			table.insert(children, ui.node("card", {
				key = ws.id,
				head = ws.name or paths.basename(ws.root),
				meta = ws.root,
				tone = if ws.missing then "error" else nil,
			}, {
				ui.text({ ui.span(if ws.missing then "目录不存在（条目保留在列表里）" else "学习目录可用", if ws.missing then "error" else "muted") }),
				row,
			}))
		end
		table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		size = "lg"
	elseif kind == "annotate" then
		local editing = data.id ~= nil and data.id ~= ""
		head = if editing then "编辑批注" else "添加批注"
		local lesson = find_lesson(state.snap, data.lessonId)
		if lesson then
			table.insert(children, ui.text({ ui.span("第 " .. tostring(lesson.no) .. " 课 · " .. tostring(lesson.title), "muted") }))
		end
		add_field(children, state, "quote", "引用（可选，面板 pick 或手动粘贴）")
		add_field(children, state, "note", "批注内容")
		table.insert(children, ui.text({ ui.span("批注挂在这一课；课程页打开时会高亮引用，提炼笔记时一起带上。", "muted") }))
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button(if editing then "保存" else "添加批注", { variant = "primary", actions = { click = "anno_save" } }))
	elseif kind == "rules" then
		head = "教学规则与目录"
		local snap = state.snap
		table.insert(children, ui.kv({
			{ "学习目录", ui.span(snap.workspace.root, "path") },
			{ "工作区状态", ui.span(snap.workspace.data_dir, "path") },
			{ "规则文件", ui.span(snap.workspace.rules_path, "path") },
			{ "课程视图", ui.span(snap.workspace.views_dir, "path") },
		}))
		table.insert(children, ui.md(data.text or ""))
		table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		size = "lg"
	elseif kind == "rewrite" then
		head = "重写课纲"
		table.insert(children, ui.text({ ui.span("只微调会保留已有课程的标题、文件与分支会话；重写并重置课程会清空 lessons/、学习记录、批注和课程会话，让课纲从第 1 课重新开始。") }))
		table.insert(children, ui.text({ ui.span("两种方式都会把任务发给主会话，并先备份当前课纲。", "muted") }))
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("只微调", { actions = { click = "curriculum_adjust" } }))
		table.insert(foot_buttons, ui.button("重写并重置课程", { variant = "danger", actions = { click = "curriculum_rewrite" } }))
	elseif kind == "confirm" then
		head = tostring(data.title or "确认")
		table.insert(children, ui.text({ ui.span(tostring(data.body or "")) }))
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button(tostring(data.confirm_label or "确认"), {
			variant = if data.danger then "danger" else "primary",
			actions = { click = "confirm_yes" },
		}))
		size = "sm"
	elseif kind == "clean" then
		head = "清理产物"
		table.insert(children, ui.text({ ui.span("选择要删除的产物。勾选 .workbench/ 会删除状态目录并移除列表登记（其余学习文件保留）；点击清理后会再次确认。", "muted") }))
		local selected = data.selected or {}
		local items = {}
		for _, row in ipairs(data.rows or {}) do
			local checked = selected[row.key] == true
			local measure = row.measure
			local summary = if measure and measure.files and measure.files > 0
				then string.format(" · %d 个文件 · %s", measure.files, format_bytes(measure.bytes or 0))
				else " · 路径不存在"
			local detail = table.concat(row.paths or {}, "、") .. " · " .. tostring(row.hint or "") .. summary
			table.insert(items, {
				id = row.key,
				label = (if checked then "[x] " else "[ ] ") .. tostring(row.label or row.key),
				detail = detail,
				action = "toggle_clean=" .. row.key,
			})
		end
		table.insert(children, list_node("clean_rows", items, "没有可清理的项", 8))
		local any_selected = false
		for _, on in selected do
			if on then
				any_selected = true
			end
		end
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("清理所选", {
			variant = "danger",
			disabled = if not any_selected then "先勾选要清理的产物" else false,
			actions = { click = "clean_confirm" },
		}))
		size = "lg"
	elseif kind == "reset" then
		head = "重置工作台"
		table.insert(children, ui.text({ ui.span("将删除下列全部路径与 .workbench 状态；保留 notes/、assets/course.css、老师风格与笔记索引。") }))
		local items = {}
		for _, row in ipairs(data.rows or {}) do
			table.insert(items, {
				id = row.rel,
				label = row.rel,
				detail = string.format("%d 个文件 · %s", row.files or 0, format_bytes(row.bytes or 0)),
				icon = if row.kind == "dir" then "folder" else "file",
			})
		end
		table.insert(children, list_node("reset_rows", items, "没有需要删除的路径"))
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("重置工作台", { variant = "danger", actions = { click = "reset_confirm" } }))
		size = "lg"
	elseif kind == "note_pick" then
		head = "提炼笔记"
		add_field(children, state, "title", "笔记标题（必填）")
		table.insert(children, ui.text({ ui.span("模板", "muted") }))
		table.insert(children, overlay_select_template(data.template or note_templates.DEFAULT_NOTE_TEMPLATE, state.snap.note_templates_state))
		table.insert(children, ui.text({ ui.span("范围（已生成课程可多选）", "muted") }))
		local items = {}
		local with_files = lessons_with_files(state.snap)
		for _, lesson in ipairs(with_files) do
			local picked = data.picked and data.picked[lesson.id] == true
			table.insert(items, {
				id = lesson.id,
				label = (if picked then "[x] " else "[ ] ") .. string.format("%02d %s", lesson.no, lesson.title),
				detail = lesson.objective or "",
				action = "note_toggle=" .. lesson.id,
			})
		end
		table.insert(children, list_node("note_lessons", items, "还没有生成任何课程文件", 6))
		add_field(children, state, "request", "额外要求（可选）")
		local picked_count = 0
		for _ in pairs(data.picked or {}) do
			picked_count += 1
		end
		local title_text = (ensure_field(state, "title").text or ""):gsub("^%s+", ""):gsub("%s+$", "")
		local disabled_reason = if picked_count == 0 then "至少选择一课" elseif title_text == "" then "填写笔记标题" else false
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("开始提炼", { variant = "primary", disabled = disabled_reason, actions = { click = "note_start" } }))
		size = "lg"
	elseif kind == "note_detail" then
		local note = find_note(state.snap, tostring(data.noteId or ""))
		if not note then
			head = "笔记详情"
			table.insert(children, ui.text({ ui.span("笔记不存在或已被删除。", "error") }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		else
			head = tostring(note.title or "笔记")
			size = "lg"
			local template = note_templates.by_id(note.templateId, state.snap.note_templates_state)
			table.insert(children, ui.kv({
				{ "标题", tostring(note.title or "") },
				{ "模板", tostring(template.name or "") },
				{ "状态", ui.span(status_label(tostring(note.status or "running")), status_tone(tostring(note.status or "running"))) },
				{ "文件", ui.span(tostring(note.path or ""), "path") },
				{ "标签", table.concat(note.tags or {}, ", ") },
				{ "创建时间", tostring(note.createdLabel or "") },
			}))
			if tostring(note.request or "") ~= "" then
				table.insert(children, ui.text({ ui.span("额外要求", "strong") }))
				table.insert(children, ui.text({ ui.span(tostring(note.request), "muted") }))
			end
			if note.status == "running" then
				table.insert(children, ui.text({ ui.span("提炼会话正在生成笔记…", "muted") }))
			elseif note.status == "failed" then
				table.insert(children, ui.text({ ui.span("这一轮没有写出笔记文件，可点「重新生成」。", "error") }))
			else
				local cached = state.note_body
				local body = if cached and cached.id == note.id then tostring(cached.body or "") else ""
				if body == "" then
					table.insert(children, ui.text({ ui.span("笔记文件不存在或为空。", "error") }))
				else
					table.insert(children, ui.md(body))
				end
			end
			table.insert(foot_buttons, ui.button("在编辑器中打开", { size = "sm", icon = "file", disabled = if note.path == "" then "尚无文件" else false, actions = { click = "note_doc" } }))
			table.insert(foot_buttons, ui.button("改标题", { size = "sm", actions = { click = "note_rename_dialog" } }))
			table.insert(foot_buttons, ui.button("标签", { size = "sm", actions = { click = "note_tags_dialog" } }))
			table.insert(foot_buttons, ui.button("重新生成", { size = "sm", disabled = if note.status == "running" then "正在生成" else false, actions = { click = "note_regen_dialog" } }))
			table.insert(foot_buttons, ui.button("删除", { size = "sm", variant = "danger", disabled = if note.status == "running" then "正在生成" else false, actions = { click = "note_delete_dialog" } }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		end
	elseif kind == "annotation_detail" then
		local found = nil
		for _, item in ipairs(state.snap.annotations or {}) do
			if item.id == data.id then
				found = item
				break
			end
		end
		if not found then
			head = "批注详情"
			table.insert(children, ui.text({ ui.span("批注不存在或已被删除。", "error") }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		else
			local lesson = find_lesson(state.snap, found.lessonId)
			head = if lesson then string.format("批注 · 第 %s 课", tostring(lesson.no)) else "批注详情"
			size = "lg"
			if lesson then
				table.insert(children, ui.text({ ui.span(tostring(lesson.title or ""), "muted") }))
			end
			table.insert(children, ui.text({ ui.span("引用", "strong") }))
			table.insert(children, ui.text({ ui.span(if found.quote ~= "" then found.quote else "（无引用）", "muted") }))
			table.insert(children, ui.text({ ui.span("批注内容", "strong") }))
			table.insert(children, ui.md(tostring(found.note or "")))
			table.insert(children, ui.text({ ui.span("更新时间：" .. tostring(found.updatedLabel or found.createdLabel or ""), "muted") }))
			table.insert(foot_buttons, ui.button("编辑", { size = "sm", actions = { click = "anno_edit=" .. found.id } }))
			table.insert(foot_buttons, ui.button("删除", { size = "sm", variant = "danger", actions = { click = "anno_delete=" .. found.id } }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		end
	elseif kind == "note_template_edit" then
		head = if data.id and data.id ~= "" then "编辑笔记模板" else "新建笔记模板"
		size = "lg"
		add_field(children, state, "name", "名称（≤24 字）")
		add_field(children, state, "summary", "摘要（≤120 字）")
		add_field(children, state, "prompt", "模板结构与写作提示词（≤2000 字）")
		table.insert(children, ui.text({ ui.span("提示词决定笔记章节结构、长度与写作要求；会完整注入提炼会话。", "muted") }))
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("保存", { variant = "primary", actions = { click = "note_template_save" } }))
	elseif kind == "note_template_view" then
		head = tostring(data.name or "笔记模板")
		size = "lg"
		table.insert(children, ui.text({ ui.span(tostring(data.summary or ""), "muted") }))
		table.insert(children, ui.md(tostring(data.prompt or "")))
		table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
	elseif kind == "note_rename" then
		head = "改标题"
		add_field(children, state, "title", "笔记标题")
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("保存", { variant = "primary", actions = { click = "note_rename_save" } }))
		size = "sm"
	elseif kind == "note_tags" then
		head = "笔记标签"
		add_field(children, state, "tags", "标签（逗号分隔，最多 6 个，每个 ≤ 24 字）")
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("保存", { variant = "primary", actions = { click = "note_tags_save" } }))
		size = "sm"
	elseif kind == "teacher_edit" then
		head = if data.id then "编辑自定义风格" else "新建自定义风格"
		add_field(children, state, "name", "名称（≤24 字）")
		add_field(children, state, "prompt", "风格提示词（≤2000 字；只影响讲解方式，不改变契约）")
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("保存", { variant = "primary", actions = { click = "teacher_save" } }))
	elseif kind == "lesson_detail" then
		local lesson = find_lesson(state.snap, tostring(data.lessonId or ""))
		size = "lg"
		if lesson then
			head = { ui.span(string.format("%02d ", lesson.no or 0), "mono"), ui.span(tostring(lesson.title or ""), "strong") }
			for _, node in ipairs(lesson_detail_body(state.snap, lesson, state.lesson_links)) do
				table.insert(children, node)
			end
		else
			head = "课程详情"
			table.insert(children, ui.text({ ui.span("未找到该课程。", "warning") }))
		end
		table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
	elseif kind == "teacher_view" then
		head = "老师风格 · " .. tostring(data.name or "")
		table.insert(children, ui.text({ ui.span(tostring(data.summary or ""), "muted") }))
		table.insert(children, ui.md(tostring(data.prompt or "")))
		table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
	else
		head = "提示"
		table.insert(children, ui.text({ ui.span("未知弹窗") }))
		table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
	end

	table.insert(children, foot_row(foot_buttons))
	local overlay_node = ui.node("overlay", {
		key = "ov",
		head = head,
		size = size,
		modal = modal,
		foot = "layer.ov.foot",
		actions = { outside = "close" },
	}, children)
	return ui.col({ overlay_node })
end

-- --------------------------------------------------------- overview/lessons

local function render_overview(state: any, cx: any): any
	local snap = state.snap
	local snap_curriculum = require("../domain/curriculum")
	local all = snap_curriculum.all_lessons(snap.curriculum)
	local lesson = find_lesson(snap, state.lesson_id)
	local configured = snap.workspace.configured
	local compact = compact_layout(cx)

	local setup_btn = ui.button(
		if not configured then "继续配置" else "配置会话",
		{ variant = if not configured then "primary" else nil, icon = "user", actions = { click = "open_setup" } }
	)
	local main_btn = ui.button("主会话", { actions = { click = "open_main" } })
	local curriculum_disabled = if not configured then "先完成配置" else false
	local curriculum_btn = ui.button("生成/调整课纲", {
		variant = if configured then "primary" else nil,
		icon = "list",
		disabled = curriculum_disabled,
		actions = { click = "curriculum_start" },
	})
	local rewrite_btn = ui.button("重写课纲", { disabled = curriculum_disabled, actions = { click = "curriculum_rewrite_dialog" } })
	local rules_btn = ui.button("查看规则与目录", { actions = { click = "open_rules" } })
	local primary_controls = if configured
		then button_group({ main_btn, curriculum_btn })
		else button_group({ setup_btn, main_btn })
	local secondary_controls = if configured
		then button_group({ setup_btn, rewrite_btn, rules_btn })
		else button_group({ curriculum_btn, rewrite_btn, rules_btn })
	local utility_controls = button_group({
		ui.button("重新读取状态", { icon = "refresh", keys = { "r" }, actions = { click = "refresh" } }),
		ui.button("清理产物", { variant = "quiet", icon = "trash", actions = { click = "clean_dialog" } }),
		ui.button("重置工作台", { variant = "quiet", actions = { click = "reset_dialog" } }),
	})
	local controls = ui.node("col", { key = "overview_controls", gap = "sm" }, {
		primary_controls,
		secondary_controls,
		utility_controls,
	})

	local mission_excerpt = snap.mission_info.excerpt
	if not configured or mission_excerpt == "" then
		mission_excerpt = "使命尚未配置或仍是模板。运行「继续配置」让配置会话写完整 MISSION.md。"
	end
	local mission_text = ui.text({ ui.span("使命摘要", "strong"), ui.span("  " .. mission_excerpt, "muted") })

	local teacher_options = {}
	for _, preset in ipairs(teacher.presets_public()) do
		table.insert(teacher_options, { value = preset.id, label = preset.name, detail = preset.summary })
	end
	for _, item in ipairs(snap.teacher_state.custom or {}) do
		table.insert(teacher_options, { value = item.id, label = item.name, detail = "自定义风格" })
	end
	local teacher_row = ui.row({
		ui.text({ ui.span("老师风格", "muted") }),
		ui.node("select", { key = "teacher", value = snap.teacher_state.selected, options = teacher_options, size = "sm" }),
		ui.text({ ui.span("切换后对新会话、重写、微调和新开追问生效；已有会话不热更新。", "muted") }),
	}, { gap = "sm", align = "center", wrap = true })

	local warnings = {}
	if snap.curriculum_error then
		table.insert(warnings, ui.text({ ui.span("课纲状态读取失败：" .. tostring(snap.curriculum_error) .. "（已保留旧课纲）", "warning") }))
	end
	if snap.curriculum_issues and #snap.curriculum_issues > 0 then
		table.insert(warnings, ui.text({ ui.span("课纲问题：" .. table.concat(snap.curriculum_issues, "；"), "warning") }))
	end
	if snap.state_errors and #snap.state_errors > 0 then
		table.insert(warnings, ui.text({ ui.span("状态文件读取失败：" .. table.concat(snap.state_errors, "；") .. "（已使用默认值）", "warning") }))
	end

	local master_children = {}
	if #all == 0 then
		table.insert(master_children, ui.text({ ui.span("还没有课纲。先完成配置，再点「生成/调整课纲」。", "muted") }))
	else
		for index, module in ipairs(snap.curriculum.modules or {}) do
			local items = {}
			for _, item in ipairs(module.lessons or {}) do
				table.insert(items, {
					id = item.id,
					label = { ui.span(string.format("%02d ", item.no or 0), "mono"), ui.span(tostring(item.title or "")) },
					detail = tostring(item.objective or ""),
					value = { ui.span(status_label(tostring(item.status or "planned")), status_tone(tostring(item.status or "planned"))) },
					icon = "file",
					action = "lesson=" .. tostring(item.id),
				})
			end
			local body: { any } = {}
			local goal = tostring(module.goal or "")
			if goal ~= "" then
				table.insert(body, ui.text({ ui.span(goal, "muted") }))
			end
			table.insert(body, list_node("ls_" .. tostring(module.id or index), items, "没有课程"))
			table.insert(master_children, ui.node("card", {
				key = "part_" .. tostring(module.id or index),
				role = "tlw-part",
				head = {
					ui.span(string.format("模块 %02d  ", tonumber(module.no) or index), "muted"),
					ui.span(tostring(module.title or "模块"), "title"),
				},
				meta = string.format("%d 节", #items),
			}, { ui.node("col", { key = "part_body", gap = "sm" }, body) }))
		end
	end
	if compact and #all > 0 then
		table.insert(master_children, ui.text({ ui.span("点击任意课程行，在悬浮面板中查看详情。", "muted") }))
	end
	local master_props: any = { key = "master", gap = "md" }
	if not compact then
		master_props.grow = 1
		master_props.basis = 0
		master_props.shrink = 1
	end
	local master = ui.node("col", master_props, master_children)

	local detail: any = nil
	if not compact then
		if not lesson then
			detail = ui.node("card", { key = "detail", head = "课程详情" }, {
				ui.text({ ui.span("选择左侧一节课，查看目标、文件与操作。", "muted") }),
			})
		else
			detail = ui.node("card", {
				key = "detail",
				head = { ui.span(string.format("%02d ", lesson.no or 0), "mono"), ui.span(tostring(lesson.title or ""), "strong") },
				meta = string.format("%s 分钟", tostring(lesson.minutes or 20)),
				["end"] = nil,
			}, lesson_detail_body(snap, lesson, state.lesson_links))
		end
	end

	local master_detail: any
	if compact then
		master_detail = master
	else
		ui.with(detail, { shrink = 0, basis = 0.42 })
		master_detail = ui.node("row", { key = "master_detail", gap = "lg", align = "stretch" }, { master, detail })
	end
	local top = ui.node("card", { key = "overview_top", head = { ui.span("使命与操作", "strong") } }, {
		ui.node("col", { key = "overview_top_body", gap = "md" }, { mission_text, controls, teacher_row }),
	})
	local result_children = { top }
	for _, w in ipairs(warnings) do
		table.insert(result_children, w)
	end
	table.insert(result_children, master_detail)
	return ui.col(result_children)
end

-- ------------------------------------------------------------------- notes

local function render_notes(state: any, _cx: any): any
	local snap = state.snap
	local sort_asc = state.note_sort == "asc"
	local ordered = {}
	for _, note in ipairs(snap.notes) do
		table.insert(ordered, note)
	end
	table.sort(ordered, function(a: any, b: any): boolean
		local ta = tonumber(a.createdAt) or 0
		local tb = tonumber(b.createdAt) or 0
		if ta == tb then
			ta = tonumber(a.updatedAt) or 0
			tb = tonumber(b.updatedAt) or 0
		end
		if ta == tb then
			return tostring(a.id or "") < tostring(b.id or "")
		end
		return if sort_asc then ta < tb else ta > tb
	end)
	local items = {}
	for _, note in ipairs(ordered) do
		local template = note_templates.by_id(note.templateId, snap.note_templates_state)
		local scope = {}
		for _, lid in ipairs(note.lessonIds or {}) do
			local lesson = find_lesson(snap, lid)
			if lesson then
				table.insert(scope, tostring(lesson.no))
			end
		end
		local tags = if #(note.tags or {}) > 0 then " · #" .. table.concat(note.tags, " #") else ""
		local scope_text = if #scope > 0 then " · 第 " .. table.concat(scope, "、") .. " 课" else ""
		table.insert(items, {
			id = note.id,
			label = { ui.span(tostring(note.title or "笔记")), ui.span(tags, "muted") },
			detail = string.format("%s%s · %s", tostring(template.name or ""), scope_text, tostring(note.createdLabel or "")),
			value = { ui.span(status_label(tostring(note.status or "running")), status_tone(tostring(note.status or "running"))) },
			icon = "note",
			action = "open_note=" .. note.id,
		})
	end
	local sort_label = if sort_asc then "时间：旧 → 新" else "时间：新 → 旧"
	local toolbar = ui.row({
		ui.button("提炼笔记", { variant = "primary", icon = "plus", actions = { click = "note_new" } }),
		ui.button(sort_label, { actions = { click = "note_sort_toggle" } }),
		ui.button("刷新", { icon = "refresh", actions = { click = "refresh" } }),
	}, { gap = "sm", wrap = true, align = "center" })
	local card = ui.node("card", {
		key = "notes_card",
		head = "笔记",
		meta = tostring(#items),
	}, {
		ui.node("col", { key = "notes_body", gap = "md" }, {
			toolbar,
			list_node("notes_list", items, "还没有笔记", 20),
			ui.text({ ui.span("点击任意笔记条目，在悬浮面板中查看正文与操作。", "muted") }),
		}),
	})
	return ui.col({ card })
end

-- -------------------------------------------------------------- annotations

local function render_annotations(state: any, _cx: any): any
	local snap = state.snap
	local curriculum = require("../domain/curriculum")
	local groups = {}
	for _, item in ipairs(snap.annotations) do
		if not groups[item.lessonId] then
			groups[item.lessonId] = {}
		end
		table.insert(groups[item.lessonId], item)
	end
	if #snap.annotations == 0 then
		return ui.col({ ui.text({ ui.span("还没有批注。打开一节课，在课程详情里添加批注或选择段落。", "muted") }) })
	end
	local children = {}
	for _, lesson in ipairs(curriculum.all_lessons(snap.curriculum)) do
		local items = groups[lesson.id]
		if items and #items > 0 then
			table.sort(items, function(a: any, b: any): boolean
				local ta = tonumber(a.updatedAt or a.createdAt) or 0
				local tb = tonumber(b.updatedAt or b.createdAt) or 0
				if ta == tb then
					return tostring(a.id or "") < tostring(b.id or "")
				end
				return ta > tb
			end)
			local rows = {}
			for _, item in ipairs(items) do
				local quote_preview = if item.quote ~= "" then "「" .. paths.utf8_truncate(tostring(item.quote), 40) .. "」" else ""
				local note_preview = paths.utf8_truncate(tostring(item.note or ""), 60)
				table.insert(rows, {
					id = item.id,
					label = if quote_preview ~= "" then quote_preview .. " → " .. note_preview else note_preview,
					detail = tostring(item.updatedLabel or item.createdLabel or "") .. " · 点击查看详情",
					icon = "note",
					action = "anno_open=" .. item.id,
				})
			end
			table.insert(children, ui.node("card", {
				key = "anno_" .. tostring(lesson.id),
				role = "tlw-anno",
				head = {
					ui.span(string.format("%02d  ", lesson.no or 0), "mono"),
					ui.span(tostring(lesson.title or ""), "strong"),
				},
				meta = string.format("%d 条", #items),
			}, { list_node("anno_list_" .. tostring(lesson.id), rows, "没有批注", 20) }))
		end
	end
	return ui.col(children)
end

-- ------------------------------------------------------------------ settings

local function render_settings(state: any, _cx: any): any
	local snap = state.snap
	local teacher_children = {}
	local function teacher_row(id: string, name: string, summary: string, kind: string, prompt: string)
		local custom = kind == "custom"
		local actions = {
			ui.button("查看提示词", { size = "sm", variant = "quiet", actions = { click = "teacher_view=" .. id } }),
		}
		if custom then
			table.insert(actions, ui.button("编辑", { size = "sm", actions = { click = "teacher_edit=" .. id } }))
			table.insert(actions, ui.button("删除", { size = "sm", variant = "quiet", actions = { click = "teacher_delete_dialog=" .. id } }))
		end
		table.insert(teacher_children, ui.node("row", { key = "t_" .. id, gap = "sm", align = "center", wrap = true }, {
			ui.text({ ui.span(name, "strong"), ui.span("  " .. summary, "muted") }),
			ui.node("row", { gap = "xs", wrap = true }, actions),
		}))
		_ = prompt
	end
	for _, preset in ipairs(teacher.presets_public()) do
		teacher_row(preset.id, preset.name, preset.summary, "preset", preset.prompt)
	end
	for _, item in ipairs(snap.teacher_state.custom or {}) do
		teacher_row(item.id, item.name, "自定义风格", "custom", item.prompt)
	end
	local teacher_count = #(snap.teacher_state.custom or {})
	local teacher_section = ui.node("card", { key = "teacher_section", head = "老师风格", meta = string.format("自定义 %d/12", teacher_count), ["end"] = nil }, {
		ui.node("col", { key = "teacher_rows", gap = "sm" }, teacher_children),
		button_group({
			ui.button("新建自定义风格", { size = "sm", icon = "plus", disabled = if teacher_count >= 12 then "自定义风格已达 12 个" else false, actions = { click = "teacher_new" } }),
		}),
		ui.text({ ui.span("切换老师风格后，对新会话、重写和「新开追问」生效；已有会话不热更新。", "muted") }),
	})

	local template_rows = {}
	local custom_templates = (snap.note_templates_state and snap.note_templates_state.custom) or {}
	local function template_row(id: string, name: string, summary: string, kind: string)
		local actions = {
			ui.button("查看提示词", { size = "sm", variant = "quiet", actions = { click = "note_template_view=" .. id } }),
		}
		if kind == "custom" then
			table.insert(actions, ui.button("编辑", { size = "sm", actions = { click = "note_template_edit=" .. id } }))
			table.insert(actions, ui.button("删除", { size = "sm", variant = "quiet", actions = { click = "note_template_delete_dialog=" .. id } }))
		end
		table.insert(template_rows, ui.node("row", { key = "nt_" .. id, gap = "sm", align = "center", wrap = true }, {
			ui.text({ ui.span(name, "strong"), ui.span("  " .. summary, "muted") }),
			ui.node("row", { gap = "xs", wrap = true }, actions),
		}))
	end
	for _, item in ipairs(note_templates.public(snap.note_templates_state)) do
		template_row(item.id, item.name, item.summary, tostring(item.kind or "builtin"))
	end
	local template_section = ui.node("card", {
		key = "template_section",
		head = "笔记模板",
		meta = string.format("自定义 %d/%d", #custom_templates, note_templates.MAX_CUSTOM),
	}, {
		ui.node("col", { key = "template_rows", gap = "sm" }, template_rows),
		button_group({
			ui.button("新建自定义模板", {
				size = "sm",
				icon = "plus",
				disabled = if #custom_templates >= note_templates.MAX_CUSTOM then "自定义模板已达 12 个" else false,
				actions = { click = "note_template_new" },
			}),
		}),
		ui.text({ ui.span("自定义模板会出现在「提炼笔记」的模板选择中；删除前会二次确认。", "muted") }),
	})

	local rules_text = tostring(snap.rules_text or "")
	local paths_section = ui.node("card", { key = "paths_section", head = "目录与数据" }, {
		ui.kv({
			{ "学习目录", ui.span(snap.workspace.root, "path") },
			{ "工作区状态", ui.span(snap.workspace.data_dir, "path") },
			{ "老师数据", ui.span(paths.join(snap.workspace.data_dir, "teacher.json"), "path") },
			{ "规则文件", ui.span(snap.workspace.rules_path, "path") },
		}),
		button_group({
			ui.button("查看教学规则", { size = "sm", actions = { click = "open_rules" } }),
			ui.button("清理产物", { size = "sm", icon = "trash", actions = { click = "clean_dialog" } }),
			ui.button("重置工作台", { size = "sm", actions = { click = "reset_dialog" } }),
			ui.button("从列表移除", { size = "sm", variant = "danger", actions = { click = "remove_ws_dialog=" .. snap.workspace.id } }),
		}),
		ui.text({ ui.span("规则文件长度 " .. tostring(#rules_text) .. " 字节。状态随学习目录迁移；清理/重置有二次确认，从列表移除保留目录与 .workbench。", "muted") }),
	})

	return ui.col({ teacher_section, template_section, paths_section })
end

local function render_workspace(state: any, cx: any): { any }
	local snap = state.snap
	local ws = snap.workspace
	local tab = state.tab
	if tab == "lessons" then
		tab = "overview"
	end
	if tab ~= "overview" and tab ~= "annotations" and tab ~= "notes" and tab ~= "settings" then
		tab = "overview"
	end

	local head = ui.row({
		ui.text({ ui.span(tostring(ws.name or ""), "title"), ui.span("  " .. paths.utf8_truncate(tostring(ws.root or ""), 64), "path muted") }),
		ui.row({
			ui.button("刷新", { icon = "refresh", keys = { "r" }, actions = { click = "refresh" } }),
			ui.button("切换工作区", { variant = "quiet", actions = { click = "switch_ws" } }),
			ui.button("配置会话", { actions = { click = "open_setup" } }),
		}, { gap = "sm", wrap = true }),
	}, { key = "head", justify = "between", align = "center", wrap = true })

	local done = 0
	for _, item in ipairs(require("../domain/curriculum").all_lessons(snap.curriculum)) do
		if item.status == "done" then
			done += 1
		end
	end
	local stats = ui.stats({
		{ label = "完成课程", value = tostring(done) .. "/" .. tostring(snap.summary.total) },
		{ label = "批注", value = tostring(snap.summary.annotations) },
		{ label = "笔记", value = tostring(snap.summary.notes) },
		{ label = "配置", value = if ws.configured then "已配置" else "待配置" },
	})

	local tabs = ui.node("tabs", {
		key = "tabs",
		active = tab,
		items = {
			{ id = "overview", label = "课纲", badge = tostring(snap.summary.total) },
			{ id = "annotations", label = "批注", badge = tostring(snap.summary.annotations) },
			{ id = "notes", label = "笔记", badge = tostring(snap.summary.notes) },
			{ id = "settings", label = "设置" },
		},
	})

	local content: any
	if tab == "annotations" then
		content = render_annotations(state, cx)
	elseif tab == "notes" then
		content = render_notes(state, cx)
	elseif tab == "settings" then
		content = render_settings(state, cx)
	else
		content = render_overview(state, cx)
	end

	local children = { head, stats, tabs, content }
	if state.pending_seq then
		table.insert(children, ui.text({ ui.span("等待窗口执行操作…", "muted") }))
	end
	for pane in pairs(state.active_turns or {}) do
		table.insert(children, ui.text({ ui.span("会话进行中（pane " .. tostring(pane) .. "），结束后自动恢复受保护文件并合并结果。", "muted") }))
	end
	local dock = ui.text({
		ui.span("R 刷新 · [ ] 切页 · Esc 关闭弹窗 · Enter 确认（多行输入用 Ctrl+Enter）", "muted"),
	})
	return { main = ui.col(children), dock = dock }
end

function M.render(state: any, cx: any): any
	local view: any
	if not state.ws_id or not state.snap then
		view = render_landing(state, cx)
	else
		view = render_workspace(state, cx)
	end
	local layer = render_overlay(state, cx)
	if layer then
		view.layer = layer
	end
	return view
end

return M
