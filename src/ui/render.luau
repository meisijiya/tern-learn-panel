--!strict
-- View builders for the workbench block. Views only read state and emit
-- action strings; all decisions happen in host.luau's event handler.

local ui = require("../adapters/ui")
local paths = require("../domain/paths")
local note_templates = require("../domain/note_templates")
local teacher = require("../domain/teacher")
local lesson_template = require("../domain/lesson_template")
local answers_domain = require("../domain/answers")
local overlay_form = require("./overlay_form")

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

local function field_node(state: any, key: string): any
	local props = overlay_form.props(state.form, key)
	if props.multi then
		return ui.node("editor", { key = props.key, text = props.text, cursor = props.cursor, placeholder = props.placeholder })
	end
	return ui.node("input", { key = props.key, text = props.text, cursor = props.cursor, placeholder = props.placeholder })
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
	local curriculum = require("../domain/curriculum")
	local collection = if type(snap.collection) == "table"
		then snap.collection
		else { schemaVersion = 2, currentId = snap.current_curriculum_id or "", curricula = snap.curricula or {} }
	local _, owned = curriculum.find_lesson_owner(collection, id)
	if owned then
		return owned
	end
	for _, lesson in ipairs(curriculum.all_lessons(snap.curriculum)) do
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

local function find_answer(snap: any, id: string?): any?
	if not id or id == "" then
		return nil
	end
	for _, item in ipairs(snap.answers or {}) do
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
		button_group({
			ui.button("新建学习工作台", { variant = "primary", icon = "plus", actions = { click = "new_ws" } }),
			ui.button("导入已有目录", { icon = "folder", actions = { click = "import_ws" } }),
			ui.button("管理", { variant = "quiet", actions = { click = "manager" } }),
		}),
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
	local session_btn = ui.button("课程会话", { actions = { click = "lesson_open=" .. lesson_id_s } })
	local done_status = tostring(lesson.status or "planned")
	local toggle_btn
	if done_status == "done" then
		toggle_btn = ui.button("标记进行中", { actions = { click = "toggle_done=" .. lesson_id_s } })
	elseif done_status == "active" then
		toggle_btn = ui.button("标记完成", { actions = { click = "toggle_done=" .. lesson_id_s } })
	else
		toggle_btn = ui.button("标记完成", { disabled = "先开始这一课", actions = { click = "toggle_done=" .. lesson_id_s } })
	end
	table.insert(body, button_group({ open_btn, session_btn, toggle_btn }))
	local inject_row: { any } = {}
	if has_file then
		table.insert(inject_row, ui.button("微调", { actions = { click = "lesson_adjust=" .. lesson_id_s } }))
		table.insert(inject_row, ui.button("新开追问", { actions = { click = "lesson_renew=" .. lesson_id_s } }))
		table.insert(inject_row, ui.button("整节重写", { actions = { click = "lesson_rewrite_dialog=" .. lesson_id_s } }))
	else
		table.insert(inject_row, ui.button("开始这一课", {
			variant = "primary",
			actions = { click = "lesson_seed=" .. lesson_id_s },
		}))
	end
	table.insert(body, button_group(inject_row))
	table.insert(body, ui.text({
		ui.span("课程疑问、追问、微调与重写都在课程会话里；跨课程或学习路线问题用「答疑」页的辅导老师。", "muted"),
	}))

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
		table.insert(children, ui.text({ ui.span("清理产物：选择性删除已生成内容；重置工作台：清空课纲、课程、批注、会话和学习记录，保留 notes、answers、老师风格、课程模板与笔记索引；刷新登记：重新读取目录名称并刷新列表登记，不改课程文件；移除：只移除列表登记，学习目录与 .workbench 保留。", "muted") }))
		for _, ws in ipairs(registry) do
			local can_open = not ws.missing
			local row = ui.node("row", {
				gap = "sm",
				wrap = true,
				align = "center",
				justify = "between",
			}, {
				button_group({
					ui.button("打开工作台", { size = "sm", variant = "primary", disabled = not can_open and "目录不存在" or false, actions = { click = "open_ws=" .. ws.id } }),
					ui.button("清理产物", { size = "sm", disabled = not can_open and "目录不存在" or false, actions = { click = "manager_clean=" .. ws.id } }),
					ui.button("重置工作台", { size = "sm", disabled = not can_open and "目录不存在" or false, actions = { click = "manager_reset=" .. ws.id } }),
					ui.button("刷新登记", { size = "sm", actions = { click = "manager_register=" .. ws.id } }),
				}),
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
	elseif kind == "curriculum_form" then
		local snap = state.snap
		local is_rewrite = tostring(data.mode or "new") == "rewrite"
		head = if is_rewrite then "重写当前课纲" else "新建课纲"
		size = "lg"
		local name_text = (overlay_form.ensure(state.form, "name").text or ""):gsub("^%s+", ""):gsub("%s+$", "")
		if is_rewrite then
			table.insert(children, ui.text({
				ui.span(
					"只重置当前课纲《"
						.. name_text
						.. "》的课程、学习记录、批注与课程会话；其他课纲、独立笔记与学习记录保留。",
					"warning"
				),
			}))
		else
			local current = require("../domain/curriculum").current(snap.collection)
			if current and tostring(current.intent or "") ~= "" then
				table.insert(children, ui.text({
					ui.span("上一期路线说明：" .. tostring(current.intent), "muted"),
				}))
			end
		end
		add_field(children, state, "name", "课纲名称（≤40 字）")
		add_field(children, state, "intent", "本轮学习路线与安排（可选，留空则由主会话提问对齐；已带入上一期可修改）")
		add_field(children, state, "request", "额外要求（可选）")
		local base_resources = data.base_resources or {}
		if is_rewrite and #base_resources > 0 then
			table.insert(children, ui.text({
				ui.span("当前已覆盖：" .. table.concat(base_resources, "、"), "muted"),
			}))
		end
		local candidates = data.candidates or {}
		table.insert(children, ui.text({
			ui.span(
				string.format(
					"尚未覆盖的工作区资料（共 %d 个，可勾选本轮优先覆盖；不勾选由主会话按路线提议）",
					#candidates
				),
				"muted"
			),
		}))
		if snap.resource_files_truncated then
			table.insert(children, ui.text({
				ui.span("工作区候选资料超过 1000 个，清单已截断，仅列出前 1000 个未覆盖路径。", "warning"),
			}))
		end
		local selected_idx = data.selected or {}
		local items = {}
		for i = 1, math.min(#candidates, 12) do
			local checked = selected_idx[i] == true or selected_idx[tostring(i)] == true
			table.insert(items, {
				id = tostring(i),
				label = (if checked then "[x] " else "[ ] ") .. tostring(candidates[i]),
				action = "curriculum_res_toggle=" .. tostring(i),
			})
		end
		table.insert(children, list_node("curriculum_resources", items, "没有未覆盖的工作区资料", 12))
		if #candidates > 12 then
			table.insert(children, ui.text({
				ui.span(string.format("另有 %d 个未显示，主会话会读取完整清单", #candidates - 12), "muted"),
			}))
		end
		local disabled_reason: any = false
		if snap.pending_curriculum then
			disabled_reason = "先完成或取消待确认课纲"
		elseif name_text == "" then
			disabled_reason = "填写课纲名称"
		end
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button(if is_rewrite then "注入重写提示词" else "注入生成提示词", {
			variant = if is_rewrite then "danger" else "primary",
			disabled = disabled_reason,
			actions = { click = "curriculum_submit" },
		}))
	elseif kind == "curriculum_edit" then
		head = "编辑课纲"
		size = "lg"
		add_field(children, state, "name", "课纲名称（≤40 字）")
		add_field(children, state, "intent", "本轮学习路线与安排")
		add_field(children, state, "resources", "覆盖资料（一行一个相对路径，也接受逗号分隔）")
		local name_text = (overlay_form.ensure(state.form, "name").text or ""):gsub("^%s+", ""):gsub("%s+$", "")
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("保存", {
			variant = "primary",
			disabled = if name_text == "" then "填写课纲名称" else false,
			actions = { click = "curriculum_edit_save=" .. tostring(data.id or "") },
		}))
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
		table.insert(children, ui.text({ ui.span("将删除下列全部路径与 .workbench 状态；保留 " .. tostring(data.keep or "") .. "。") }))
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
		local with_file_ids: { [string]: boolean } = {}
		for _, lesson in ipairs(with_files) do
			with_file_ids[lesson.id] = true
		end
		local picked_count = 0
		for id, on in pairs(data.picked or {}) do
			if on == true and with_file_ids[id] then
				picked_count += 1
			end
		end
		local title_text = (overlay_form.ensure(state.form, "title").text or ""):gsub("^%s+", ""):gsub("%s+$", "")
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
			table.insert(children, button_group({
				ui.button("打开会话", {
					disabled = if tostring(note.sessionId or "") == "" then "尚未开始提炼" else false,
					actions = { click = "note_open=" .. note.id },
				}),
				ui.button("在编辑器中打开", { icon = "file", disabled = if note.path == "" then "尚无文件" else false, actions = { click = "note_doc" } }),
				ui.button("重新生成", { disabled = if note.status == "running" then "正在生成" else false, actions = { click = "note_regen_dialog" } }),
				ui.button("改标题", { actions = { click = "note_rename_dialog" } }),
				ui.button("标签", { actions = { click = "note_tags_dialog" } }),
				ui.button("问辅导老师", { actions = { click = "ask_tutor_note=" .. note.id } }),
				ui.button("打开辅导老师", { actions = { click = "open_tutor" } }),
			}))
			table.insert(foot_buttons, ui.button("删除", {
				variant = "danger",
				disabled = if note.status == "running" then "正在生成" else false,
				actions = { click = "note_delete_dialog" },
			}))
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
			table.insert(children, button_group({
				ui.button("编辑", { actions = { click = "anno_edit=" .. found.id } }),
			}))
			table.insert(foot_buttons, ui.button("删除", { variant = "danger", actions = { click = "anno_delete=" .. found.id } }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		end
	elseif kind == "answer_detail" then
		local answer = find_answer(state.snap, tostring(data.answerId or ""))
		size = "lg"
		if not answer then
			head = "答疑页面"
			table.insert(children, ui.text({ ui.span("答疑页面不存在或已被删除。", "error") }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		else
			head = tostring(answer.title or "答疑页面")
			table.insert(children, ui.kv({
				{ "路径", ui.span(tostring(answer.path or ""), "path") },
				{ "大小", format_bytes(tonumber(answer.bytes) or 0) },
				{ "创建时间", tostring(answer.createdLabel or "") },
				{ "更新时间", tostring(answer.updatedLabel or "") },
			}))
			table.insert(children, ui.text({ ui.span("页面批注使用页面自带 Remark/Reply 复制后粘贴回辅导会话；删除会同时删除 HTML 文件与其中的批注。", "muted") }))
			table.insert(foot_buttons, ui.button("打开页面", {
				size = "sm",
				variant = "primary",
				icon = "file",
				actions = { click = "open_answer=" .. answer.id },
			}))
			table.insert(foot_buttons, ui.button("删除", {
				size = "sm",
				variant = "danger",
				actions = { click = "answer_delete_dialog=" .. answer.id },
			}))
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
	elseif kind == "curriculum_detail" then
		local snap = state.snap
		local snap_curriculum = require("../domain/curriculum")
		local collection = if type(snap.collection) == "table"
			then snap.collection
			else { schemaVersion = 2, currentId = snap.current_curriculum_id or "", curricula = snap.curricula or {} }
		local entry = snap_curriculum.find_curriculum(collection, tostring(data.curriculumId or ""))
		size = "lg"
		if not entry then
			head = "课纲模块"
			table.insert(children, ui.text({ ui.span("课纲不存在或已被删除。", "warning") }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		else
			local is_current = tostring(entry.id or "") == tostring(collection.currentId or "")
			local done, total = snap_curriculum.progress(entry)
			local lessons_entry = snap_curriculum.all_lessons(entry)
			head = {
				ui.span(tostring(entry.name or ""), "strong"),
				if is_current then ui.span("  当前课纲", "muted") else ui.span("  历史课纲", "muted"),
			}
			local res_list = if type(entry.resources) == "table" then entry.resources else {}
			table.insert(children, ui.kv({
				{ "进度", string.format("%d/%d", done, total) },
				{ "路线说明", if tostring(entry.intent or "") ~= "" then tostring(entry.intent) else "（无）" },
				{ "覆盖资料", if #res_list > 0 then paths.utf8_truncate(table.concat(res_list, "、"), 300) else "（无）" },
			}))
			local top_actions: { any } = {
				ui.button("编辑课纲", { actions = { click = "curriculum_edit_dialog=" .. tostring(entry.id) } }),
			}
			if not is_current then
				table.insert(top_actions, ui.button("设为当前", {
					variant = "primary",
					actions = { click = "curriculum_select=" .. tostring(entry.id) },
				}))
			end
			table.insert(children, button_group(top_actions))
			local modules_children: { any } = {}
			if #lessons_entry == 0 then
				table.insert(modules_children, ui.text({ ui.span("这份课纲还没有课程。", "muted") }))
			else
				for index, module in ipairs(entry.modules or {}) do
					local items = {}
					for _, item in ipairs(module.lessons or {}) do
						table.insert(items, {
							id = item.id,
							label = { ui.span(string.format("%02d ", item.no or 0), "mono"), ui.span(tostring(item.title or "")) },
							detail = tostring(item.objective or ""),
							value = {
								ui.span(
									status_label(tostring(item.status or "planned")),
									status_tone(tostring(item.status or "planned"))
								),
							},
							icon = "file",
							action = "lesson=" .. tostring(item.id),
						})
					end
					local body: { any } = {}
					local goal = tostring(module.goal or "")
					if goal ~= "" then
						table.insert(body, ui.text({ ui.span(goal, "muted") }))
					end
					table.insert(body, list_node("cd_ls_" .. tostring(module.id or index), items, "没有课程"))
					table.insert(modules_children, ui.node("card", {
						key = "cd_part_" .. tostring(module.id or index),
						role = "tlw-part",
						head = {
							ui.span(string.format("模块 %02d  ", tonumber(module.no) or index), "muted"),
							ui.span(tostring(module.title or "模块"), "title"),
						},
						meta = string.format("%d 节", #items),
					}, { ui.node("col", { key = "cd_part_body", gap = "sm" }, body) }))
				end
			end
			table.insert(children, ui.node("col", { key = "curriculum_detail_modules", gap = "md" }, modules_children))
			table.insert(foot_buttons, ui.button("刷新状态", { icon = "refresh", actions = { click = "refresh" } }))
			table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
		end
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
		table.insert(foot_buttons, ui.button("刷新状态", { icon = "refresh", actions = { click = "refresh" } }))
		table.insert(foot_buttons, ui.button("关闭", { variant = "quiet", actions = { click = "close_overlay" } }))
	elseif kind == "course_open" then
		local lesson = find_lesson(state.snap, tostring(data.lessonId or ""))
		local lesson_id_s = tostring(data.lessonId or "")
		head = "打开课程"
		size = "sm"
		if lesson then
			table.insert(children, ui.text({
				ui.span(string.format("第 %s 课 · %s", tostring(lesson.no or 0), tostring(lesson.title or "")), "strong"),
			}))
		end
		table.insert(children, ui.text({
			ui.span("选择打开方式：Tern 面板在旁侧打开课程视图；默认浏览器使用系统浏览器打开课程文件。", "muted"),
		}))
		table.insert(foot_buttons, ui.button("取消", { variant = "quiet", actions = { click = "close_overlay" } }))
		table.insert(foot_buttons, ui.button("默认浏览器打开", { actions = { click = "open_course_browser=" .. lesson_id_s } }))
		table.insert(foot_buttons, ui.button("Tern 面板打开", {
			variant = "primary",
			actions = { click = "open_course_tern=" .. lesson_id_s },
		}))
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

local function select_row(label: string, key: string, value: any, options: { any }, hint: string): any
	return ui.row({
		ui.text({ ui.span(label, "muted") }),
		ui.node("select", { key = key, value = value, options = options, size = "sm" }),
		ui.text({ ui.span(hint, "muted") }),
	}, { gap = "sm", align = "center", wrap = true })
end

local function render_overview(state: any, cx: any): any
	local snap = state.snap
	local snap_curriculum = require("../domain/curriculum")
	local collection = if type(snap.collection) == "table"
		then snap.collection
		else { schemaVersion = 2, currentId = snap.current_curriculum_id or "", curricula = snap.curricula or {} }
	local current = snap_curriculum.current(collection)
	local all = snap_curriculum.all_lessons(snap.curriculum)
	local configured = snap.workspace.configured
	local pending = snap.pending_curriculum
	local has_curriculum = current ~= nil
	local has_lessons = #all > 0

	local setup_btn = ui.button("配置会话", {
		variant = if not configured then "primary" else nil,
		icon = "user",
		actions = { click = "open_setup" },
	})
	local setup_open_btn = ui.button("打开配置会话", { actions = { click = "open_setup_agent" } })
	local main_open_btn = ui.button("打开主会话", {
		variant = if configured and has_curriculum and has_lessons then "primary" else nil,
		actions = { click = "open_main" },
	})
	local main_session_id = tostring(snap.meta.mainSessionId or "")
	local main_rec = if main_session_id ~= "" and type(snap.sessions) == "table" and type(snap.sessions.sessions) == "table"
		then snap.sessions.sessions[main_session_id]
		else nil
	local main_has_reply = type(main_rec) == "table" and tostring(main_rec.lastAssistant or "") ~= ""
	local main_controls: { any } = { main_open_btn }
	if (tonumber(snap.meta.mainSeededAt) or 0) == 0 and not main_has_reply then
		table.insert(main_controls, ui.button("初始化主会话", { actions = { click = "main_seed" } }))
	end

	local pending_disabled: any = if pending then "先完成或取消待确认课纲" else false
	local new_disabled: any = if not configured then "先完成配置" else pending_disabled
	local curriculum_controls: { any } = {}
	if not has_curriculum or not has_lessons then
		table.insert(curriculum_controls, ui.button("新建课纲", {
			variant = if configured then "primary" else nil,
			icon = "plus",
			disabled = new_disabled,
			actions = { click = "curriculum_new_dialog" },
		}))
	else
		table.insert(curriculum_controls, ui.button("新建课纲", {
			icon = "plus",
			disabled = new_disabled,
			actions = { click = "curriculum_new_dialog" },
		}))
		table.insert(curriculum_controls, ui.button("调整当前课纲", {
			disabled = pending_disabled,
			actions = { click = "curriculum_adjust" },
		}))
		table.insert(curriculum_controls, ui.button("重写当前课纲", {
			disabled = pending_disabled,
			actions = { click = "curriculum_rewrite_dialog" },
		}))
		table.insert(curriculum_controls, ui.button("编辑当前课纲", {
			actions = { click = "curriculum_edit_dialog=" .. tostring(current.id or "") },
		}))
	end
	local utility_controls = ui.node("row", {
		key = "utility_controls",
		gap = "sm",
		wrap = true,
		align = "center",
		justify = "between",
	}, {
		button_group({
			ui.button("重新读取状态", { icon = "refresh", keys = { "r" }, actions = { click = "refresh" } }),
			ui.button("查看规则与目录", { actions = { click = "open_rules" } }),
		}),
		button_group({
			ui.button("清理产物", { variant = "quiet", icon = "trash", actions = { click = "clean_dialog" } }),
			ui.button("重置工作台", { variant = "quiet", actions = { click = "reset_dialog" } }),
		}),
	})
	local session_controls: { any } = { setup_btn, setup_open_btn }
	for _, button in ipairs(main_controls) do
		table.insert(session_controls, button)
	end
	local controls = ui.node("col", { key = "overview_controls", gap = "sm" }, {
		button_group(session_controls),
		button_group(curriculum_controls),
		utility_controls,
	})
	local pending_banner: any = nil
	if pending then
		pending_banner = ui.node("row", { key = "pending_curriculum", gap = "sm", align = "center", wrap = true }, {
			ui.text({
				ui.span(
					string.format("待主会话确认：%s《%s》", tostring(pending.mode or ""), tostring(pending.name or "")),
					"warning"
				),
			}),
			ui.button("取消待确认课纲", {
				size = "sm",
				variant = "danger",
				actions = { click = "curriculum_pending_cancel" },
			}),
		})
	end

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
	local teacher_row = select_row(
		"老师风格",
		"teacher",
		snap.teacher_state.selected,
		teacher_options,
		"切换后对新会话、重写、微调和新开追问生效；已有会话不热更新。"
	)

	local template_options = {}
	for _, preset in ipairs(lesson_template.presets_public()) do
		table.insert(template_options, { value = preset.id, label = preset.name, detail = preset.summary })
	end
	local template_row = select_row(
		"课程模板",
		"template",
		snap.template_state.selected,
		template_options,
		"切换后对新生成、重写、微调和新开追问的课程生效；已有课程不变。页面配色与明暗在生成页的 am 工具栏切换。"
	)

	local warnings = {}
	if snap.curriculum_error then
		table.insert(warnings, ui.text({ ui.span("课纲状态读取失败：" .. tostring(snap.curriculum_error) .. "（已保留旧课纲）", "warning") }))
	end
	if snap.curriculum_draft_error then
		local at = tonumber(snap.curriculum_draft_error.at) or 0
		local time_text = if at > 0 then os.date("%m-%d %H:%M", math.floor(at / 1000)) else ""
		table.insert(
			warnings,
			ui.text({ ui.span(snap_curriculum.format_draft_error(snap.curriculum_draft_error, time_text), "warning") })
		)
	end
	if snap.curriculum_issues and #snap.curriculum_issues > 0 then
		table.insert(warnings, ui.text({ ui.span("课纲问题：" .. table.concat(snap.curriculum_issues, "；"), "warning") }))
	end
	if snap.state_errors and #snap.state_errors > 0 then
		table.insert(warnings, ui.text({ ui.span("状态文件读取失败：" .. table.concat(snap.state_errors, "；") .. "（已使用默认值）", "warning") }))
	end

	local curriculum_children: { any } = {}
	if current then
		local done, total = snap_curriculum.progress(current)
		local res_list = if type(current.resources) == "table" then current.resources else {}
		local res_out = {}
		for i = 1, math.min(#res_list, 3) do
			table.insert(res_out, tostring(res_list[i]))
		end
		if #res_list > 3 then
			table.insert(res_out, "…")
		end
		local res_preview = if #res_list > 0 then table.concat(res_out, "、") else "（无）"
		table.insert(curriculum_children, ui.node("card", {
			key = "current_curriculum_card",
			head = { ui.span("当前课纲 · ", "muted"), ui.span(tostring(current.name or ""), "strong") },
			meta = string.format("进度 %d/%d", done, total),
		}, {
			ui.node("col", { key = "current_curriculum_body", gap = "sm" }, {
				ui.text({
					ui.span("路线说明", "strong"),
					ui.span("  " .. (if tostring(current.intent or "") ~= "" then tostring(current.intent) else "（无）"), "muted"),
				}),
				ui.text({
					ui.span("覆盖资料", "strong"),
					ui.span(string.format("  %d 项：%s", #res_list, res_preview), "muted"),
				}),
				button_group({
					ui.button("查看模块与课程", {
						variant = "primary",
						icon = "list",
						actions = { click = "curriculum_view=" .. tostring(current.id or "") },
					}),
				}),
			}),
		}))
	else
		table.insert(curriculum_children, ui.text({ ui.span("还没有课纲。完成配置后点「新建课纲」。", "muted") }))
	end
	table.insert(curriculum_children, ui.text({ ui.span("全部课纲", "strong") }))
	local all_rows: { any } = {}
	for _, entry in ipairs(snap.curricula or {}) do
		local is_current = current ~= nil and tostring(entry.id or "") == tostring(current.id or "")
		local done, total = snap_curriculum.progress(entry)
		local res_count = #(if type(entry.resources) == "table" then entry.resources else {})
		local updated_at = tonumber(entry.updatedAt) or 0
		local updated_text = if updated_at > 0 then os.date("%m-%d %H:%M", math.floor(updated_at / 1000)) else ""
		local intent_short = paths.utf8_truncate(tostring(entry.intent or ""), 120)
		local row_buttons: { any } = {}
		if not is_current then
			table.insert(row_buttons, ui.button("查看模块", {
				size = "sm",
				actions = { click = "curriculum_view=" .. tostring(entry.id) },
			}))
			table.insert(row_buttons, ui.button("设为当前", {
				size = "sm",
				actions = { click = "curriculum_select=" .. tostring(entry.id) },
			}))
		end
		table.insert(row_buttons, ui.button("编辑", {
			size = "sm",
			actions = { click = "curriculum_edit_dialog=" .. tostring(entry.id) },
		}))
		local delete_btn = ui.button("删除", {
			size = "sm",
			variant = "danger",
			actions = { click = "curriculum_delete_dialog=" .. tostring(entry.id) },
		})
		local row_head = ui.node("row", {
			key = "curr_row_head_" .. tostring(entry.id),
			gap = "sm",
			align = "center",
			justify = "between",
			wrap = true,
		}, {
			ui.text({
				ui.span(tostring(entry.name or "") .. (if is_current then "（当前）" else ""), "strong"),
				ui.span(string.format("  进度 %d/%d · 覆盖资料 %d 项 · 更新 %s", done, total, res_count, updated_text), "muted"),
			}),
			ui.node("row", { gap = "md", wrap = true, align = "center", justify = "between" }, {
				button_group(row_buttons),
				delete_btn,
			}),
		})
		table.insert(all_rows, ui.node("col", {
			key = "curr_row_" .. tostring(entry.id),
			gap = "xs",
		}, {
			row_head,
			ui.text({ ui.span(if intent_short ~= "" then intent_short else "（无路线说明）", "muted") }),
		}))
	end
	if #all_rows > 0 then
		for _, row in ipairs(all_rows) do
			table.insert(curriculum_children, row)
		end
	else
		table.insert(curriculum_children, ui.text({ ui.span("还没有历史课纲。", "muted") }))
	end
	local curriculum_card = ui.node("card", {
		key = "curriculum_list_card",
		head = "课纲",
		meta = string.format("共 %d 份", #(snap.curricula or {})),
	}, {
		ui.node("col", { key = "curriculum_list_body", gap = "sm" }, curriculum_children),
	})

	local top_children: { any } = { mission_text, controls }
	if pending_banner then
		table.insert(top_children, pending_banner)
	end
	table.insert(top_children, teacher_row)
	table.insert(top_children, template_row)
	local top = ui.node("card", { key = "overview_top", head = { ui.span("使命与操作", "strong") } }, {
		ui.node("col", { key = "overview_top_body", gap = "md" }, top_children),
	})
	local result_children = { top }
	for _, w in ipairs(warnings) do
		table.insert(result_children, w)
	end
	table.insert(result_children, curriculum_card)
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
	local function teacher_row(id: string, name: string, summary: string, kind: string)
		local custom = kind == "custom"
		local actions = {
			ui.button("查看提示词", { size = "sm", variant = "quiet", actions = { click = "teacher_view=" .. id } }),
		}
		if custom then
			table.insert(actions, ui.button("编辑", { size = "sm", actions = { click = "teacher_edit=" .. id } }))
			table.insert(actions, ui.button("删除", { size = "sm", variant = "quiet", actions = { click = "teacher_delete_dialog=" .. id } }))
		end
		table.insert(teacher_children, ui.node("row", {
			key = "t_" .. id,
			gap = "sm",
			align = "center",
			justify = "between",
			wrap = true,
		}, {
			ui.text({ ui.span(name, "strong"), ui.span("  " .. summary, "muted") }),
			button_group(actions),
		}))
	end
	for _, preset in ipairs(teacher.presets_public()) do
		teacher_row(preset.id, preset.name, preset.summary, "preset")
	end
	for _, item in ipairs(snap.teacher_state.custom or {}) do
		teacher_row(item.id, item.name, "自定义风格", "custom")
	end
	local teacher_count = #(snap.teacher_state.custom or {})
	local teacher_section = ui.node("card", { key = "teacher_section", head = "老师风格", meta = string.format("自定义 %d/12", teacher_count), ["end"] = nil }, {
		ui.node("col", { key = "teacher_rows", gap = "sm" }, teacher_children),
		button_group({
			ui.button("新建自定义风格", { size = "sm", icon = "plus", disabled = if teacher_count >= 12 then "自定义风格已达 12 个" else false, actions = { click = "teacher_new" } }),
		}),
		ui.text({ ui.span("老师风格只管讲法：切换后对新会话、重写和「新开追问」生效；已有会话不热更新。", "muted") }),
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
		table.insert(template_rows, ui.node("row", {
			key = "nt_" .. id,
			gap = "sm",
			align = "center",
			justify = "between",
			wrap = true,
		}, {
			ui.text({ ui.span(name, "strong"), ui.span("  " .. summary, "muted") }),
			button_group(actions),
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

	local deps_state: any = if type(snap.deps) == "table" then snap.deps else { items = {}, manifest_path = "", error = nil }
	local installing = tostring(state.dep_installing or "")
	local deps_rows = {}
	for _, item in ipairs(deps_state.items or {}) do
		if type(item) == "table" then
			local status_text = "已安装 " .. tostring(item.version) .. "（满足最低 " .. tostring(item.minVersion) .. "）"
			if item.state == "missing" then
				status_text = "未安装，最低 " .. tostring(item.minVersion)
			elseif item.state == "outdated" then
				status_text = "需升级：已装 " .. tostring(item.version) .. "，最低 " .. tostring(item.minVersion)
			end
			local busy = installing == tostring(item.id)
			if busy then
				status_text = "正在安装…"
			end
			local row_children: { any } = {
				ui.text({
					ui.span(tostring(item.name) .. "（" .. tostring(item.skill) .. "）", "strong"),
					ui.span("  " .. status_text, if item.ok then "muted" else "warning"),
				}),
			}
			if not item.ok then
				for _, cmd in ipairs(item.commands or {}) do
					table.insert(row_children, ui.text({ ui.span(tostring(cmd), "muted") }))
				end
				local verb = if item.state == "outdated" then "升级" else "安装"
				table.insert(row_children, button_group({
					ui.button(if busy then "安装中…" else "一键" .. verb, {
						size = "sm",
						variant = "primary",
						disabled = if installing ~= "" then "依赖安装进行中" else false,
						actions = { click = "dep_install=" .. tostring(item.id) },
					}),
					ui.button("复制安装命令", { size = "sm", actions = { click = "copy_dep=" .. tostring(item.id) } }),
				}))
				table.insert(row_children, ui.text({
					ui.span("一键" .. verb .. "需要本机可执行 omp，并从网络下载技能包。", "muted"),
				}))
			end
			table.insert(deps_rows, ui.node("col", { key = "dep_" .. tostring(item.id), gap = "xs" }, row_children))
		end
	end
	local deps_footer: { any } = {
		ui.text({ ui.span("清单文件：" .. tostring(deps_state.manifest_path or ""), "path muted") }),
	}
	if deps_state.error and deps_state.error ~= "" then
		table.insert(deps_footer, ui.text({
			ui.span("未读到插件清单，仍可按命令安装（" .. tostring(deps_state.error) .. "）", "warning"),
		}))
	end
	table.insert(deps_footer, button_group({
		ui.button("重新检查依赖", { size = "sm", icon = "refresh", actions = { click = "deps_refresh" } }),
	}))
	local deps_section = ui.node("card", {
		key = "deps_section",
		head = "依赖技能",
		meta = tostring(#(deps_state.items or {})),
	}, {
		ui.node("col", { key = "deps_rows", gap = "sm" }, deps_rows),
		ui.node("col", { key = "deps_foot", gap = "xs" }, deps_footer),
	})

	local rules_text = tostring(snap.rules_text or "")
	local paths_section = ui.node("card", { key = "paths_section", head = "目录与数据" }, {
		ui.kv({
			{ "学习目录", ui.span(snap.workspace.root, "path") },
			{ "工作区状态", ui.span(snap.workspace.data_dir, "path") },
			{ "老师数据", ui.span(paths.join(snap.workspace.data_dir, "teacher.json"), "path") },
			{ "规则文件", ui.span(snap.workspace.rules_path, "path") },
		}),
		ui.node("row", {
			gap = "sm",
			wrap = true,
			align = "center",
			justify = "between",
		}, {
			button_group({
				ui.button("查看教学规则", { size = "sm", actions = { click = "open_rules" } }),
				ui.button("清理产物", { size = "sm", icon = "trash", actions = { click = "clean_dialog" } }),
				ui.button("重置工作台", { size = "sm", actions = { click = "reset_dialog" } }),
			}),
			ui.button("从列表移除", { size = "sm", variant = "danger", actions = { click = "remove_ws_dialog=" .. snap.workspace.id } }),
		}),
		ui.text({ ui.span("规则文件长度 " .. tostring(#rules_text) .. " 字节。状态随学习目录迁移；清理/重置有二次确认，从列表移除保留目录与 .workbench。", "muted") }),
	})

	return ui.col({ teacher_section, template_section, deps_section, paths_section })
end

-- ------------------------------------------------------------------ answers

local function render_answers(state: any, _cx: any): any
	local snap = state.snap
	local items = {}
	for _, item in ipairs(snap.answers or {}) do
		table.insert(items, {
			id = item.id,
			label = tostring(item.title or ""),
			detail = tostring(item.path or "")
				.. " · "
				.. tostring(item.updatedLabel or "")
				.. " · "
				.. format_bytes(tonumber(item.bytes) or 0),
			icon = "file",
			action = "answer_open_detail=" .. item.id,
		})
	end
	local total = answers_domain.total_bytes(snap.answers_store)
	local body_children: { any } = {}
	if answers_domain.needs_cleanup_hint(snap.answers_store) then
		table.insert(body_children, ui.text({
			ui.span("答疑页面超过 50 个或 20 MB，建议在清理产物中清理", "warning"),
		}))
	end
	local dep_item: any = nil
	local deps_items = if type(snap.deps) == "table" and type(snap.deps.items) == "table" then snap.deps.items else {}
	for _, item in ipairs(deps_items) do
		if type(item) == "table" and item.id == "answer-me-with-html@answer-me-with-html" then
			dep_item = item
			break
		end
	end
	if dep_item and not dep_item.ok then
		local text = if dep_item.state == "missing"
			then "未安装依赖技能 answer-me-with-html"
			else "answer-me-with-html 版本过低（已装 "
				.. tostring(dep_item.version)
				.. "，最低 "
				.. tostring(dep_item.minVersion)
				.. "）"
		table.insert(body_children, ui.text({ ui.span(text, "warning") }))
		for _, cmd in ipairs(dep_item.commands or {}) do
			table.insert(body_children, ui.text({ ui.span(tostring(cmd), "muted") }))
		end
		local dep_id = "answer-me-with-html@answer-me-with-html"
		local installing = tostring(state.dep_installing or "")
		local busy = installing == dep_id
		local verb = if dep_item.state == "outdated" then "升级" else "安装"
		table.insert(body_children, button_group({
			ui.button(if busy then "安装中…" else "一键" .. verb, {
				size = "sm",
				variant = "primary",
				disabled = if installing ~= "" then "依赖安装进行中" else false,
				actions = { click = "dep_install=" .. dep_id },
			}),
			ui.button("复制安装命令", {
				size = "sm",
				actions = { click = "copy_dep=" .. dep_id },
			}),
		}))
	end
	local toolbar = ui.node("row", {
		key = "answers_toolbar",
		gap = "sm",
		wrap = true,
		align = "center",
		justify = "between",
	}, {
		button_group({
			ui.button("打开辅导老师", { variant = "primary", actions = { click = "open_tutor" } }),
			ui.button("注入辅导规则", { actions = { click = "inject_tutor_rules" } }),
			ui.button("刷新", { icon = "refresh", actions = { click = "refresh" } }),
		}),
		ui.button("清理产物", { variant = "quiet", icon = "trash", actions = { click = "clean_dialog" } }),
	})
	table.insert(body_children, toolbar)
	local tutor_session_id = tostring(snap.meta.tutorSessionId or "")
	local tutor_rec = if tutor_session_id ~= "" and type(snap.sessions) == "table" and type(snap.sessions.sessions) == "table"
		then snap.sessions.sessions[tutor_session_id]
		else nil
	local tutor_seeded = type(tutor_rec) == "table" and tostring(tutor_rec.lastAssistant or "") ~= ""
	if not tutor_seeded then
		table.insert(body_children, ui.text({
			ui.span("先注入辅导规则再打开辅导老师", "muted"),
		}))
	end
	table.insert(body_children, ui.text({
		ui.span("共 " .. tostring(#items) .. " 个页面 · " .. format_bytes(total), "muted"),
	}))
	table.insert(
		body_children,
		list_node("answers_list", items, "还没有答疑页面。打开辅导老师提问，HTML 页面会保存在 answers/。", 20)
	)
	local card = ui.node("card", {
		key = "answers_card",
		head = "答疑",
		meta = tostring(#items),
	}, {
		ui.node("col", { key = "answers_body", gap = "md" }, body_children),
	})
	return ui.col({ card })
end

local function render_workspace(state: any, cx: any): { any }
	local snap = state.snap
	local ws = snap.workspace
	local tab = state.tab
	if tab == "lessons" then
		tab = "overview"
	end
	if
		tab ~= "overview"
		and tab ~= "annotations"
		and tab ~= "notes"
		and tab ~= "answers"
		and tab ~= "settings"
	then
		tab = "overview"
	end

	local head = ui.row({
		ui.text({ ui.span(tostring(ws.name or ""), "title"), ui.span("  " .. paths.utf8_truncate(tostring(ws.root or ""), 64), "path muted") }),
		ui.row({
			ui.button("打开辅导老师", { actions = { click = "open_tutor" } }),
			ui.button("刷新", { icon = "refresh", keys = { "r" }, actions = { click = "refresh" } }),
			ui.button("切换工作区", { variant = "quiet", actions = { click = "switch_ws" } }),
		}, { gap = "sm", wrap = true }),
	}, { key = "head", justify = "between", align = "center", wrap = true })

	local done, total = require("../domain/curriculum").progress(snap.curriculum)
	local stats = ui.stats({
		{ label = "完成课程", value = tostring(done) .. "/" .. tostring(total) },
		{ label = "批注", value = tostring(snap.summary.annotations) },
		{ label = "笔记", value = tostring(snap.summary.notes) },
		{ label = "答疑", value = tostring(snap.summary.answers or 0) },
		{ label = "配置", value = if ws.configured then "已配置" else "待配置" },
	})

	local tabs = ui.node("tabs", {
		key = "tabs",
		active = tab,
		items = {
			{ id = "overview", label = "课纲", badge = tostring(snap.summary.total) },
			{ id = "annotations", label = "批注", badge = tostring(snap.summary.annotations) },
			{ id = "notes", label = "笔记", badge = tostring(snap.summary.notes) },
			{ id = "answers", label = "答疑", badge = tostring(snap.summary.answers or 0) },
			{ id = "settings", label = "设置" },
		},
	})

	local content: any
	if tab == "annotations" then
		content = render_annotations(state, cx)
	elseif tab == "notes" then
		content = render_notes(state, cx)
	elseif tab == "answers" then
		content = render_answers(state, cx)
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
