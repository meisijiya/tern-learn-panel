--!strict
-- Host half: workbench block state, flows, action channel results, and
-- per-turn protected snapshot capture/restore with curriculum/lesson/note merge.

local tern = require("tern")
local ui = require("./src/adapters/ui")
local overlay_form = require("./src/ui/overlay_form")
local command_registry = require("./src/domain/command_registry")
local render = require("./src/ui/render")
local platform = require("./src/adapters/platform")
local store = require("./src/adapters/store")
local scaffold = require("./src/adapters/scaffold")
local features = require("./src/adapters/features")
local deps_adapter = require("./src/adapters/deps")
local paths = require("./src/domain/paths")
local policy = require("./src/domain/policy")
local curriculum = require("./src/domain/curriculum")
local teacher = require("./src/domain/teacher")
local lesson_template = require("./src/domain/lesson_template")
local note_templates = require("./src/domain/note_templates")
local notes_domain = require("./src/domain/notes")
local answers_domain = require("./src/domain/answers")
local annotations_domain = require("./src/domain/annotations")
local prompts = require("./src/domain/prompts")
local clean = require("./src/domain/clean")
local snapshot_mod = require("./src/domain/snapshot")
local view_html = require("./src/domain/view_html")
local links = require("./src/domain/links")
local ids = require("./src/domain/ids")
local rules_domain = require("./src/domain/rules")

local is_windows = platform.is_windows

-- --------------------------------------------------------- chrome widget --
-- The bottom widget bar is the user's to arrange (palette > Edit widgets...).
-- We offer one dedicated widget.
local widget_brief: any = { has = false, name = "", done = 0, total = 0, annotations = 0, notes = 0 }
local widget_ready = false

local function same_widget_brief(a: any, b: any): boolean
	return a.has == b.has
		and a.name == b.name
		and a.done == b.done
		and a.total == b.total
		and a.annotations == b.annotations
		and a.notes == b.notes
end

local function widget_view(): any
	local b = widget_brief
	local command = "plugin.tern-learn-workbench.open"
	if not b.has then
		return {
			text = "学习工作台",
			command = command,
			title = "打开学习工作台",
			card = {
				{ id = "empty", text = "还没有打开学习工作区", tone = "muted" },
				{ id = "hint", text = "点击打开面板，新建或导入学习目录", tone = "muted" },
			},
		}
	end
	local total = math.max(0, tonumber(b.total) or 0)
	local done = math.max(0, math.min(tonumber(b.done) or 0, total))
	local annotations = math.max(0, tonumber(b.annotations) or 0)
	local notes = math.max(0, tonumber(b.notes) or 0)
	local ratio = if total > 0 then done / total else 0
	local complete = total > 0 and done >= total
	local name = paths.utf8_truncate(tostring(b.name or "学习工作台"), 60)
	local text = if total > 0 then string.format("%s %d/%d", name, done, total) else name
	local progress_row: any = {
		id = "progress",
		label = "课纲",
		text = if total > 0 then string.format("%d/%d 课", done, total) else "未生成课纲",
		tone = if complete then "ok" else "accent",
		meter = if total > 0 then ratio else nil,
	}
	return {
		text = text,
		command = command,
		tone = if complete then "ok" else "accent",
		title = "打开学习工作台：" .. name,
		value = ratio,
		card = {
			progress_row,
			{ id = "annotations", label = "批注", text = tostring(annotations) },
			{ id = "notes", label = "笔记", text = tostring(notes) },
			{ id = "hint", text = "点击打开学习工作台", tone = "muted" },
		},
	}
end

local function publish_widget(snap: any?): ()
	local next_brief: any = { has = false, name = "", done = 0, total = 0, annotations = 0, notes = 0 }
	if snap and snap.workspace then
		local summary = snap.summary or {}
		next_brief = {
			has = true,
			name = tostring(snap.workspace.name or ""),
			done = tonumber(summary.done) or 0,
			total = tonumber(summary.total) or 0,
			annotations = tonumber(summary.annotations) or 0,
			notes = tonumber(summary.notes) or 0,
		}
	end
	if widget_ready and same_widget_brief(widget_brief, next_brief) then
		return
	end
	widget_ready = true
	widget_brief = next_brief
	pcall(function()
		tern.chrome.refresh()
	end)
end

if tern.chrome and tern.chrome.widget then
	pcall(function()
		tern.chrome.widget("workbench", {
			name = "学习工作台",
			description = "当前学习工作区的课纲进度、批注与笔记数量；点击打开工作台面板。",
			styles = { "text", "bar", "ring" },
			render = function(_pane: any): any
				return widget_view()
			end,
		})
	end)
end

local function toast(cx: any, level: string, text: string, sub: string?): ()
	if cx then
		pcall(function()
			cx:toast(level, text, sub)
		end)
	end
end

local function save_curricula(cx: any, ws_id: string, collection: any, message: string): boolean
	local ok, err = store.write_curricula(ws_id, collection)
	if not ok then
		toast(cx, "error", message, tostring(err or ""))
	end
	return ok
end

local function save_annotations(cx: any, ws_id: string, data: any, message: string): boolean
	local ok, err = store.write_annotations(ws_id, data)
	if not ok then
		toast(cx, "error", message, tostring(err or ""))
	end
	return ok
end

local function time_label(ms: number): string
	if not ms or ms <= 0 then
		return ""
	end
	return os.date("%m-%d %H:%M", math.floor(ms / 1000))
end

local function now_ms(): number
	return platform.wall_ms()
end

local function trim(s: any): string
	return string.match(tostring(s or ""), "^%s*(.-)%s*$") or ""
end

local function read_mission(text: string): any
	local raw = string.gsub(tostring(text or ""), "\r\n", "\n")
	local title = ""
	for line in string.gmatch(raw, "[^\n]+") do
		local m = string.match(trim(line), "^#%s*[Mm]ission%s*[:：]%s*(.*)$")
		if m then
			title = string.gsub(string.gsub(trim(m), "（待配置）", ""), "（待填写）", "")
			title = trim(title)
			break
		end
	end
	local why = ""
	local why_match = string.match(raw, "\n##%s*Why[ \t]*\n([^\n]-)\n")
	if why_match then
		why = why_match
	else
		local start_at = string.find(raw, "\n##%s*Why", 1)
		if start_at then
			local after = string.sub(raw, start_at)
			local body = string.match(after, "^[^\n]*\n(.-)\n##")
			why = body or string.match(after, "^[^\n]*\n(.*)$") or ""
		end
	end
	local why_clean = why
		:gsub("^#.*\n?", "")
		:gsub("<!%-%-.-%-%->", "")
		:gsub("\r", "")
	local ready = title ~= ""
		and trim(why_clean) ~= ""
		and string.find(raw, "待主会话与你确认", 1, true) == nil
		and string.find(raw, "待填写", 1, true) == nil
		and string.find(raw, "_待", 1, true) == nil
	local excerpt = trim(why_clean)
	if not ready then
		excerpt = ""
	end
	return { title = title, why = trim(why), ready = ready, excerpt = excerpt }
end

local function all_lessons(curr: any): { any }
	return curriculum.all_lessons(curr)
end

local function resolve_named_file(root: string, rel: string, prefix: string, suffix: string): string?
	local posix = paths.to_posix(rel or "")
	if string.sub(posix, 1, #prefix) ~= prefix or string.sub(posix, -#suffix) ~= suffix then
		return nil
	end
	return paths.resolve_inside(root, posix, is_windows)
end

local function resolve_lesson_file(root: string, rel: string): string?
	return resolve_named_file(root, rel, "lessons/", ".html")
end

local function lesson_has_embedded_draft(abs_path: string): boolean
	local html = platform.read_text(abs_path, 2 * 1024 * 1024) or ""
	return string.find(html, 'id="wb-lesson-source"', 1, true) ~= nil
		or string.find(html, "id='wb-lesson-source'", 1, true) ~= nil
end

local function note_abs(root: string, rel: string): string?
	return resolve_named_file(root, rel, "notes/", ".md")
end

local function find_note_in(notes_index: any, id: string?): any?
	if not id or id == "" then
		return nil
	end
	for _, item in ipairs(notes_index.items or {}) do
		if item.id == id then
			return item
		end
	end
	return nil
end

local function find_answer_in(answers_store: any, id: string?): any?
	if not id or id == "" then
		return nil
	end
	for _, item in ipairs(if type(answers_store) == "table" then answers_store.items or {} else {}) do
		if item.id == id then
			return item
		end
	end
	return nil
end

local function find_annotation_in(annotations: any, id: string?): any?
	if not id or id == "" then
		return nil
	end
	for _, item in ipairs(annotations or {}) do
		if item.id == id then
			return item
		end
	end
	return nil
end

local function lesson_file_exists(root: string, lesson: any): boolean
	if type(lesson) ~= "table" or type(lesson.file) ~= "string" or lesson.file == "" then
		return false
	end
	local abs = resolve_lesson_file(root, lesson.file)
	return abs ~= nil and platform.exists(abs)
end

local function walk_system_files(root: string, rel_dir: string, max_files: number): { { rel: string, abs: string } }
	local out: { { rel: string, abs: string } } = {}
	local base = paths.join(root, rel_dir)
	if not platform.is_dir(base) then
		return out
	end
	for _, file in ipairs(platform.walk_files(base, { max = max_files })) do
		table.insert(out, { rel = rel_dir .. "/" .. paths.to_posix(file.rel), abs = file.abs })
	end
	return out
end

local function answer_files_from_walk(walk: { any }, known_answers: any?): { any }
	local out: { any } = {}
	for _, file in ipairs(walk) do
		local rel = paths.to_posix(file.rel)
		if string.sub(rel, 1, 8) == "answers/" and string.sub(rel, -5) == ".html" then
			if known_answers and known_answers[rel] then
				table.insert(out, { path = rel })
			else
				local raw = platform.read_text(file.abs, 2 * 1024 * 1024)
				if raw ~= nil then
					table.insert(out, { path = rel, html = raw })
				else
					table.insert(out, { path = rel })
				end
			end
		end
	end
	return out
end

local function collection_of(source: any): any
	if type(source) ~= "table" then
		return curriculum.empty_collection()
	end
	if type(source.curricula) == "table" then
		return source
	end
	if type(source.collection) == "table" then
		return source.collection
	end
	return curriculum.empty_collection()
end

local function find_lesson_any(source: any, lesson_id: string?): (any?, any?)
	if not lesson_id or lesson_id == "" then
		return nil, nil
	end
	local collection = collection_of(source)
	local owner, lesson = curriculum.find_lesson_owner(collection, lesson_id)
	if owner then
		return owner, lesson
	end
	if type(source) == "table" and type(source.modules) == "table" then
		local found = curriculum.find_lesson(source, lesson_id)
		if found then
			return source, found
		end
	end
	return nil, nil
end

local function write_curricula_md(root: string, collection: any): ()
	local lines = { "# 课纲", "" }
	local list = if type(collection) == "table" and type(collection.curricula) == "table" then collection.curricula else {}
	local current_id = if type(collection) == "table" then tostring(collection.currentId or "") else ""
	if #list == 0 then
		table.insert(lines, "还没有课纲。在学习工作台的「概览」里点「新建课纲」，主会话会按你的学习路线写出模块与课程。")
	else
		for _, curr in ipairs(list) do
			local is_current = current_id ~= "" and tostring(curr.id or "") == current_id
			table.insert(lines, "## " .. tostring(curr.name or "") .. (if is_current then "（当前）" else "（历史）"))
			table.insert(
				lines,
				"- 路线说明：" .. (if tostring(curr.intent or "") ~= "" then tostring(curr.intent) else "（无）")
			)
			local resources = if type(curr.resources) == "table" and #curr.resources > 0
				then table.concat(curr.resources, "、")
				else "（无）"
			table.insert(lines, "- 覆盖资料：" .. resources)
			local lessons = all_lessons(curr)
			local done = 0
			for _, lesson in ipairs(lessons) do
				if lesson.status == "done" then
					done += 1
				end
			end
			table.insert(lines, string.format("- 进度：%d/%d", done, #lessons))
			table.insert(lines, "")
			for index, module in ipairs(curr.modules or {}) do
				table.insert(lines, string.format("### 模块 %02d %s", index, tostring(module.title or "")))
				if module.goal and module.goal ~= "" then
					table.insert(lines, "")
					table.insert(lines, tostring(module.goal))
				end
				table.insert(lines, "")
				for _, lesson in ipairs(module.lessons or {}) do
					local mark = if lesson.status == "done" then "（已完成）" elseif lesson.status == "active" then "（进行中）" else ""
					table.insert(
						lines,
						string.format("- 第 %02d 课 %s%s", tonumber(lesson.no) or 0, tostring(lesson.title or ""), mark)
					)
					if lesson.objective and lesson.objective ~= "" then
						table.insert(lines, "  - 目标：" .. tostring(lesson.objective))
					end
					if lesson.minutes then
						table.insert(lines, "  - 时长：" .. tostring(lesson.minutes) .. " 分钟")
					end
				end
				table.insert(lines, "")
			end
		end
	end
	platform.write_text(paths.join(root, "CURRICULUM.md"), table.concat(lines, "\n") .. "\n")
end

local function reconcile_curriculum_files(ws_id: string, root: string, collection: any, sessions_store: any): boolean
	local lesson_sessions: { [string]: boolean } = {}
	for _, rec in pairs((if type(sessions_store) == "table" and type(sessions_store.sessions) == "table" then sessions_store.sessions else {})) do
		if type(rec) == "table" and tostring(rec.kind or "") == "lesson" then
			local target_id = tostring(rec.targetId or "")
			if target_id ~= "" then
				lesson_sessions[target_id] = true
			end
		end
	end
	local changed = false
	for _, curr in ipairs(collection.curricula or {}) do
		for _, lesson in ipairs(all_lessons(curr)) do
			if tostring(lesson.file or "") == "" and lesson_sessions[tostring(lesson.id or "")] then
				local expected = curriculum.lesson_file_name(tostring(curr.id or ""), lesson)
				if platform.exists(paths.join(root, expected)) then
					lesson.file = expected
					if lesson.status == "planned" then
						lesson.status = "active"
					end
					changed = true
				end
			end
		end
	end
	if changed then
		store.write_curricula(ws_id, collection)
		write_curricula_md(root, collection)
	end
	return changed
end

-- --------------------------------------------------------------- snapshot --

local function load_snapshot(ws_id: string): (any, string?)
	local entry = store.find_workspace(ws_id)
	if not entry then
		return nil, "workspace_missing"
	end
	local root = entry.root
	store.bind_workspace(ws_id, root)
	store.migrate_workspace(ws_id, root)
	local writer_path = platform.writer_tool_path()
	local desired_rules = rules_domain.build(
		store.state_path(ws_id, "curriculum.draft.json"),
		store.state_path(ws_id, "curricula.json"),
		writer_path
	)
	if store.read_rules(ws_id) ~= desired_rules then
		store.write_rules(ws_id, desired_rules)
	end
	local legacy_rules = store.state_path(ws_id, "rules/teach.md")
	if store.read_rules(ws_id) == desired_rules and platform.exists(legacy_rules) then
		platform.remove(legacy_rules)
	end
	local state_errors: { string } = {}
	local function note_state_error(file: string, err: string?, recovered: boolean?)
		if err and err ~= "" then
			table.insert(state_errors, file .. "（" .. tostring(err) .. "）")
		elseif recovered then
			table.insert(state_errors, file .. "（已从备份恢复）")
		end
	end
	local meta, meta_err, meta_recovered = store.read_workspace_meta_checked(ws_id)
	note_state_error("workspace.json", meta_err, meta_recovered)
	local topic = if meta.topic ~= "" then meta.topic else entry.name

	local sessions_store, sessions_err, sessions_recovered = store.read_sessions_checked(ws_id)
	note_state_error("sessions.json", sessions_err, sessions_recovered)
	local curr_res = store.read_curricula(ws_id, topic)
	local collection = curr_res.collection
	local curr_err = curr_res.error
	local curr_issues = curr_res.issues or {}
	if curr_res.recovered and not curr_err then
		table.insert(state_errors, "curricula.json（已从备份恢复）")
	end
	if curr_err then
		local backup = store.read_curricula_backup(ws_id)
		if type(backup) == "table" then
			local res = curriculum.normalize_collection(backup, topic)
			collection = res.value
			curr_issues = res.issues
		end
	elseif not sessions_err and not curr_res.recovered then
		reconcile_curriculum_files(ws_id, root, collection, sessions_store)
	end
	local curr = curriculum.current(collection) or curriculum.empty_curriculum(topic)

	local ann_store, ann_err, ann_recovered = store.read_annotations_checked(ws_id)
	note_state_error("annotations.json", ann_err, ann_recovered)
	local notes_store, notes_err, notes_recovered = store.read_notes_checked(ws_id)
	note_state_error("notes.json", notes_err, notes_recovered)

	local resource_walk, resources_truncated = platform.walk_files(root, {
		max = 1000,
		skip_dirs = {
			".git",
			"node_modules",
			".workbench",
			"lessons",
			"reference",
			"learning-records",
			"notes",
			"answers",
			"assets",
		},
	})
	local notes_walk = walk_system_files(root, "notes", 2000)
	local answers_walk = walk_system_files(root, "answers", 2000)
	local records_walk = walk_system_files(root, "learning-records", 5000)
	local lesson_walk = walk_system_files(root, "lessons", 5000)
	local reference_walk = walk_system_files(root, "reference", 2000)
	local known_notes: { [string]: any } = {}
	for _, indexed in ipairs(notes_store.items or {}) do
		if indexed.path and indexed.path ~= "" then
			known_notes[indexed.path] = indexed
		end
	end
	local note_files = {}
	for _, file in ipairs(notes_walk) do
		if string.sub(file.rel, 1, 6) == "notes/" and string.sub(file.rel, -3) == ".md" then
			local indexed = known_notes[file.rel]
			if indexed then
				-- Keep the index current from metadata; the note body is read
				-- only when the note is selected for detail viewing.
				table.insert(note_files, {
					path = file.rel,
					title = tostring(indexed.title or paths.basename(file.rel)),
					tags = indexed.tags or {},
				})
			else
				local raw = platform.read_text(file.abs, 512 * 1024) or ""
				local parsed = notes_domain.parse_note(raw)
				local fallback = string.gsub(paths.basename(file.rel), "%.md$", "")
				table.insert(note_files, {
					path = file.rel,
					title = if parsed.title ~= "" then parsed.title else fallback,
					tags = parsed.tags,
				})
			end
		end
	end
	local reconciled = notes_domain.reconcile(notes_store, note_files, platform.hash, now_ms())
	if not notes_err and not notes_recovered and tern.json.encode(reconciled) ~= tern.json.encode(notes_store) then
		store.update_notes(ws_id, { op = "replace", data = reconciled })
	end
	notes_store = reconciled

	local answers_store, answers_err, answers_recovered = store.read_answers_checked(ws_id)
	note_state_error("answers.json", answers_err, answers_recovered)
	local known_answers: { [string]: any } = {}
	for _, indexed in ipairs(answers_store.items or {}) do
		if indexed.path and indexed.path ~= "" then
			known_answers[indexed.path] = indexed
		end
	end
	local answer_files = answer_files_from_walk(answers_walk, known_answers)
	local reconciled_answers = answers_domain.reconcile(answers_store, answer_files, platform.hash, now_ms())
	if
		not answers_err
		and not answers_recovered
		and tern.json.encode(reconciled_answers) ~= tern.json.encode(answers_store)
	then
		store.write_answers(ws_id, reconciled_answers)
	end
	answers_store = reconciled_answers

	local teacher_state, teacher_err, teacher_recovered = store.read_teacher_checked(ws_id)
	note_state_error("teacher.json", teacher_err, teacher_recovered)
	local template_state, template_err, template_recovered = store.read_template_checked(ws_id)
	note_state_error("template.json", template_err, template_recovered)
	local note_templates_state, templates_err, templates_recovered = store.read_note_templates_checked(ws_id)
	note_state_error("note_templates.json", templates_err, templates_recovered)
	local mission = platform.read_text(paths.join(root, "MISSION.md"), 512 * 1024) or ""
	local resources = platform.read_text(paths.join(root, "RESOURCES.md"), 512 * 1024) or ""
	local mission_info = read_mission(mission)

	local records = {}
	for _, file in ipairs(records_walk) do
		local rel = paths.to_posix(file.rel)
		if string.sub(rel, 1, 17) == "learning-records/" and string.sub(rel, -3) == ".md" then
			local inner = string.sub(rel, 18)
			local record_curriculum_id = ""
			if string.find(inner, "/", 1, true) then
				record_curriculum_id = string.match(inner, "^([^/]+)/") or ""
			end
			local raw = platform.read_text(file.abs, 256 * 1024) or ""
			local title = paths.basename(rel):gsub("%.md$", "")
			local body_lines = {}
			for line in string.gmatch(raw, "[^\n]+") do
				local l = string.gsub(line, "\r$", "")
				if string.sub(l, 1, 2) == "# " then
					if title == paths.basename(file.rel):gsub("%.md$", "") then
						title = trim(string.sub(l, 3))
					end
				elseif string.sub(l, 1, 1) ~= "#" and trim(l) ~= "" then
					table.insert(body_lines, trim(l))
				end
			end
			table.insert(records, {
				title = title,
				excerpt = paths.utf8_truncate(table.concat(body_lines, " "), 600),
				curriculumId = record_curriculum_id,
			})
		end
	end
	table.sort(records, function(a: any, b: any): boolean
		return a.title < b.title
	end)

	local lesson_files = {}
	for _, file in ipairs(lesson_walk) do
		if string.sub(file.rel, -5) == ".html" then
			table.insert(lesson_files, file.rel)
		end
	end
	local reference_files = {}
	for _, file in ipairs(reference_walk) do
		if string.sub(file.rel, -5) == ".html" then
			table.insert(reference_files, file.rel)
		end
	end

	local resource_files: { string } = {}
	local excluded_root_files: { [string]: boolean } = {
		["MISSION.md"] = true,
		["RESOURCES.md"] = true,
		["GLOSSARY.md"] = true,
		["NOTES.md"] = true,
		["CURRICULUM.md"] = true,
	}
	for _, file in ipairs(resource_walk) do
		local rel = paths.to_posix(file.rel)
		if not string.find(rel, "/", 1, true) and excluded_root_files[rel] then
			continue
		end
		table.insert(resource_files, rel)
	end
	table.sort(resource_files)
	local uncovered_resources = curriculum.uncovered_resources(resource_files, collection)

	local lesson_file_set: { [string]: boolean } = {}
	for _, rel in ipairs(lesson_files) do
		lesson_file_set[rel] = true
	end

	local display_name = if meta.topic ~= ""
		then meta.topic
		elseif mission_info.title ~= "" then mission_info.title
		else paths.basename(root)
	-- Prefer the registered name when MISSION has no title yet.
	if mission_info.title == "" and entry.name and entry.name ~= "" then
		display_name = entry.name
	end

	for _, note in ipairs(notes_store.items or {}) do
		note.createdLabel = time_label(tonumber(note.createdAt) or 0)
		note.updatedLabel = time_label(tonumber(note.updatedAt or note.createdAt) or 0)
	end
	for _, item in ipairs(ann_store.items or {}) do
		item.createdLabel = time_label(tonumber(item.createdAt) or 0)
		item.updatedLabel = time_label(tonumber(item.updatedAt or item.createdAt) or 0)
	end
	for _, item in ipairs(answers_store.items or {}) do
		item.createdLabel = time_label(tonumber(item.createdAt) or 0)
		item.updatedLabel = time_label(tonumber(item.updatedAt or item.createdAt) or 0)
	end
	local done, total = curriculum.progress(curr)

	local snap = {
		meta = meta,
		workspace = {
			id = ws_id,
			name = display_name,
			root = root,
			createdAt = entry.createdAt or 0,
			configured = mission_info.ready,
			data_dir = store.workspace_data_dir(ws_id),
			rules_path = store.state_path(ws_id, "rules/contract.md"),
			writer_path = writer_path,
			views_dir = store.views_dir(ws_id),
			answers_dir = paths.join(root, "answers"),
		},
		collection = collection,
		curricula = collection.curricula,
		current_curriculum_id = collection.currentId,
		curriculum = curr,
		pending_curriculum = store.read_curriculum_pending(ws_id),
		curriculum_draft_error = store.read_curriculum_draft_error(ws_id),
		curriculum_error = curr_err,
		curriculum_issues = curr_issues,
		resource_files = resource_files,
		resource_files_truncated = resources_truncated,
		uncovered_resources = uncovered_resources,
		state_errors = state_errors,
		annotations_store = ann_store,
		annotations = ann_store.items,
		notes_store = notes_store,
		notes = notes_store.items,
		answers_store = answers_store,
		answers = answers_store.items,
		sessions = sessions_store,
		teacher_state = teacher_state,
		teacher_active = teacher.resolve(teacher_state),
		template_state = template_state,
		template_active = lesson_template.resolve(template_state),
		note_templates_state = note_templates_state,
		mission = mission,
		mission_info = mission_info,
		resources = resources,
		records = records,
		lesson_files = lesson_files,
		lesson_file_set = lesson_file_set,
		rules_text = store.read_rules(ws_id),
		reference_files = reference_files,
		deps = deps_adapter.check(),
		summary = {
			done = done,
			total = total,
			annotations = #ann_store.items,
			notes = #notes_store.items,
			answers = #(answers_store.items or {}),
		},
	}
	return snap, nil
end

local function refresh_lesson_links(state: any): ()
	state.lesson_links = {}
	if not state.snap or not state.lesson_id then
		return
	end
	local _, lesson = find_lesson_any(state.snap, state.lesson_id)
	if not lesson or tostring(lesson.file or "") == "" then
		return
	end
	if not (state.snap.lesson_file_set and state.snap.lesson_file_set[lesson.file]) then
		return
	end
	local abs = resolve_lesson_file(state.snap.workspace.root, lesson.file)
	if not abs then
		return
	end
	local html = platform.read_text(abs, 2 * 1024 * 1024)
	if html then
		state.lesson_links = links.parse(html, lesson.file)
	end
end

local function load_note_body(state: any): ()
	state.note_body = nil
	if not state.snap or not state.note_id then
		return
	end
	local note = find_note_in(state.snap.notes_store, state.note_id)
	if not note then
		return
	end
	local abs = note_abs(state.snap.workspace.root, note.path)
	local raw = if abs then platform.read_text(abs, 512 * 1024) else nil
	local body = ""
	local title = tostring(note.title or "")
	if raw then
		local parsed = notes_domain.parse_note(raw)
		title = parsed.title
		body = parsed.body
	end
	state.note_body = { id = note.id, title = title, body = body }
end

local function refresh_state(state: any, cx: any): boolean
	if not state.ws_id then
		state.snap = nil
		state.registry = store.list_workspaces()
		publish_widget(nil)
		return true
	end
	local snap, err = load_snapshot(state.ws_id)
	if not snap then
		state.ws_id = nil
		state.snap = nil
		state.registry = store.list_workspaces()
		publish_widget(nil)
		toast(cx, "warning", "工作区不可用", err)
		return false
	end
	state.snap = snap
	state.registry = store.list_workspaces()
	if snap.state_errors and #snap.state_errors > 0 then
		toast(cx, "warning", "部分状态文件读取失败，已使用默认值", table.concat(snap.state_errors, "；"))
	end
	if state.lesson_id and not find_lesson_any(snap, state.lesson_id) then
		state.lesson_id = nil
	end
	if state.note_id and not find_note_in(snap.notes_store, state.note_id) then
		state.note_id = nil
	end
	refresh_lesson_links(state)
	if state.overlay and state.overlay.kind == "note_detail" then
		load_note_body(state)
	end
	publish_widget(snap)
	tern.kv.set("panel.ws." .. tostring(cx.pane), { wsId = snap.workspace.id, root = snap.workspace.root })
	return true
end

-- --------------------------------------------------------------- prompts --

local function prompt_ws(snap: any): any
	return {
		name = snap.workspace.name,
		root = snap.workspace.root,
		data_dir = snap.workspace.data_dir,
		writer_path = snap.workspace.writer_path,
		template = snap.template_active,
	}
end

local function main_session_for_packet(snap: any): any?
	local main_id = snap.meta.mainSessionId
	if main_id == "" then
		return nil
	end
	local rec = snap.sessions.sessions[main_id]
	if type(rec) == "table" and rec.lastAssistant and rec.lastAssistant ~= "" then
		return { messages = { { role = "assistant", text = rec.lastAssistant } } }
	end
	return nil
end

local function context_packet(snap: any, lesson: any, owner: any?): string
	return prompts.build_context_packet({
		workspace = { name = snap.workspace.name, root = snap.workspace.root, mission = snap.mission },
		curriculum = owner or snap.curriculum,
		curricula = snap.curricula,
		current_curriculum_id = if owner then tostring(owner.id or "") else snap.current_curriculum_id,
		lesson = lesson,
		records = snap.records,
		main_session = main_session_for_packet(snap),
	})
end

local function styled(snap: any, prompt: string): string
	if prompt == "" then
		return ""
	end
	local prefix = teacher.teacher_prefix(snap.teacher_active)
	return prefix .. prompt
end

local function lesson_styled(snap: any, prompt: string): string
	if prompt == "" then
		return ""
	end
	return styled(snap, prompt)
end

-- ----------------------------------------------------------- view copies --

local function view_file_name(lesson_id: string): string
	return ids.view_file(platform.hash, lesson_id)
end

local function existing_lessons(snap: any): { { curr: any, lesson: any } }
	local out: { { curr: any, lesson: any } } = {}
	for _, curr in ipairs(snap.curricula or {}) do
		for _, lesson in ipairs(all_lessons(curr)) do
			if lesson_file_exists(snap.workspace.root, lesson) then
				table.insert(out, { curr = curr, lesson = lesson })
			end
		end
	end
	return out
end

local function lesson_file_rel(lesson: any): string
	if type(lesson) == "table" and type(lesson.file) == "string" then
		return paths.to_posix(lesson.file)
	end
	return ""
end

local function view_link_map(snap: any): { [string]: string }
	local ws_id = snap.workspace.id
	local out: { [string]: string } = {}
	for _, entry in ipairs(existing_lessons(snap)) do
		local id = tostring(entry.lesson.id or "")
		local file = lesson_file_rel(entry.lesson)
		if id ~= "" and file ~= "" then
			out[file] = paths.file_url(store.view_path(ws_id, view_file_name(id)), is_windows)
		end
	end
	return out
end

local function build_lesson_view(
	snap: any,
	owner: any,
	lesson: any,
	link_targets: { [string]: string }
): (string?, string?, string?)
	local root = snap.workspace.root
	if not lesson or lesson.file == "" then
		return nil, nil, "missing_file"
	end
	local abs = resolve_lesson_file(root, lesson.file)
	if not abs then
		return nil, nil, "invalid_file"
	end
	local html, err = platform.read_text(abs, 2 * 1024 * 1024)
	if not html then
		return nil, nil, err or "read_failed"
	end
	local annos = {}
	for _, item in ipairs(snap.annotations or {}) do
		if item.lessonId == lesson.id then
			table.insert(annos, item)
		end
	end
	local bridge = store.read_plugin_asset("assets/lesson-bridge.js", 512 * 1024)
	local built = view_html.build(html, {
		wsId = snap.workspace.id,
		lessonId = lesson.id,
		rel = lesson.file,
		baseUrl = paths.file_url(abs, is_windows),
		resetAt = if type(owner) == "table" and tonumber(owner.resetAt) then tonumber(owner.resetAt) else (snap.meta.resetAt or 0),
		annotations = annos,
		routeBase = "tern-learn-workbench://",
		routeEnabled = features.ROUTE_BRIDGE,
		linkMap = link_targets,
		bridge = bridge,
		read_asset = function(rel: string): string?
			local a = paths.resolve_inside(root, rel, is_windows)
			if not a then
				return nil
			end
			local content = platform.read_text(a, 512 * 1024)
			if content and #content <= 512 * 1024 then
				return content
			end
			return nil
		end,
	})
	local name = view_file_name(lesson.id)
	local ok, werr = store.write_view(snap.workspace.id, name, built)
	if not ok then
		return nil, nil, werr or "write_failed"
	end
	return store.view_path(snap.workspace.id, name), name, nil
end

local function build_linked_views(snap: any, link_targets: { [string]: string }, skip_id: string): ()
	local built: { { curr: any, lesson: any } } = {}
	local failed_files: { [string]: boolean } = {}
	for _, entry in ipairs(existing_lessons(snap)) do
		if tostring(entry.lesson.id or "") ~= skip_id then
			if build_lesson_view(snap, entry.curr, entry.lesson, link_targets) then
				table.insert(built, entry)
			else
				failed_files[lesson_file_rel(entry.lesson)] = true
			end
		end
	end
	if next(failed_files) == nil then
		return
	end
	for file in pairs(failed_files) do
		link_targets[file] = nil
	end
	for _, entry in ipairs(built) do
		build_lesson_view(snap, entry.curr, entry.lesson, link_targets)
	end
end

-- --------------------------------------------------------- action channel --

local function send_action(state: any, cx: any, op: string, args: any): boolean
	if state.pending_seq then
		toast(cx, "info", "上一个窗口操作还在执行，请稍候")
		return false
	end
	local pane = cx.pane
	local seq = (tonumber(tern.kv.get("bus.seq." .. tostring(pane))) or 0) + 1
	tern.kv.set("bus.seq." .. tostring(pane), seq)
	tern.kv.set("bus.req." .. tostring(pane), { seq = seq, pane = pane, op = op, args = args })
	state.pending_seq = seq
	state.pending_op = op
	state.pending_args = args
	pcall(function()
		cx:render()
	end)
	return true
end

local function send_open(state: any, cx: any, args: any): boolean
	local clean = {
		root = args.root,
		session_id = args.session_id,
		ws_id = args.ws_id,
		kind = args.kind,
		target_id = args.target_id,
		title = args.title,
	}
	return send_action(state, cx, "open_agent", clean)
end

local function send_inject(state: any, cx: any, args: any): boolean
	return send_action(state, cx, "inject_agent", args)
end

local function action_blocked(state: any, cx: any): boolean
	if state.pending_seq then
		toast(cx, "info", "上一个窗口操作还在执行，请稍候")
		return true
	end
	return false
end

local function ws_turn_active(state: any, ws_id: string): boolean
	for _, active in pairs(state.active_turns or {}) do
		if type(active) == "table" and tostring(active.ws_id or "") == ws_id then
			return true
		end
	end
	return false
end

local function turn_busy_blocked(state: any, cx: any, ws_id: string): boolean
	if ws_turn_active(state, ws_id) then
		toast(cx, "warning", "本工作区已有会话在运行，等本轮结束后再操作")
		return true
	end
	return false
end

local function leave_manager_target(state: any, cx: any): ()
		if not state.manager_target_ws then
		return
	end
	local target = state.manager_target_ws
	local previous = state.manager_return_ws
	state.manager_target_ws = nil
	state.manager_return_ws = nil
	if state.ws_id == target then
		state.ws_id = previous
		state.snap = nil
		state.lesson_id = nil
		state.note_id = nil
		state.browser_pane = nil
		state.tab = "overview"
		refresh_state(state, cx)
	end
end

local function close_overlay(state: any, cx: any, restore: boolean?, keep_manager: boolean?): ()
	local parent = state.overlay_parent
	if restore == false then
		parent = nil
	end
	state.overlay = nil
	state.overlay_parent = nil
	state.form = overlay_form.empty()
	if cx then
		pcall(function()
			cx:frame({ { "focus", tern.json.null } })
		end)
	end
	if parent then
		local valid = false
		if parent.kind == "manager" then
			valid = true
		elseif state.snap then
			if parent.kind == "lesson_detail" then
				local lesson_id = tostring((parent.data or {}).lessonId or "")
				local _, found = find_lesson_any(state.snap, lesson_id)
				valid = lesson_id ~= "" and found ~= nil
			elseif parent.kind == "note_detail" then
				local note_id = tostring((parent.data or {}).noteId or "")
				valid = find_note_in(state.snap.notes_store, note_id) ~= nil
			elseif parent.kind == "annotation_detail" then
				local anno_id = tostring((parent.data or {}).id or "")
				valid = find_annotation_in(state.snap.annotations, anno_id) ~= nil
			elseif parent.kind == "curriculum_detail" then
				local curriculum_id = tostring((parent.data or {}).curriculumId or "")
				local collection = if type(state.snap.collection) == "table"
					then state.snap.collection
					else { schemaVersion = 2, curricula = state.snap.curricula or {} }
				valid = curriculum_id ~= "" and curriculum.find_curriculum(collection, curriculum_id) ~= nil
			end
		end
		if valid then
			state.overlay = parent
		end
	end
	if not keep_manager then
		leave_manager_target(state, cx)
	end
end

local function open_overlay(state: any, cx: any, kind: string, data: any, fields: any?, focus_key: string?): ()
	local previous = state.overlay
	local parent = state.overlay_parent
	local function is_detail(k: string): boolean
		return k == "lesson_detail" or k == "note_detail" or k == "annotation_detail"
	end
	local previous_kind = if previous then tostring(previous.kind or "") else ""
	if previous_kind == "manager" then
		if kind == "clean" or kind == "reset" or kind == "confirm" then
			parent = previous
		else
			parent = nil
		end
	elseif previous_kind == "curriculum_detail" then
		if kind == "lesson_detail" or kind == "curriculum_edit" or kind == "confirm" or kind == "annotate" then
			parent = previous
		else
			parent = nil
		end
	elseif previous and is_detail(previous_kind) and not is_detail(kind) then
		parent = previous
	elseif is_detail(kind) then
		parent = nil
	end
	state.overlay_parent = parent
	state.overlay = { kind = kind, data = data or {} }
	state.form = overlay_form.new(if type(fields) == "table" then fields else {}, focus_key)
	if cx then
		pcall(function()
			cx:frame({ { "focus", state.form.focus or tern.json.null } })
		end)
	end
end

local function field_text(state: any, key: string): string
	return trim(overlay_form.text(state.form, key))
end

local function open_annotate_overlay(state: any, cx: any, lesson_id: string, id: string?, quote: string?, note: string?): ()
	open_overlay(state, cx, "annotate", { lessonId = lesson_id, id = id, quote = quote }, {
		quote = { text = quote or "", multi = true, placeholder = "引用（可选）" },
		note = { text = note or "", multi = true, placeholder = "批注内容" },
	}, "note")
end

-- ----------------------------------------------------------- workspace I/O --

local function ensure_session_record(ws_id: string, session_id: string, kind: string, target_id: string, title: string): ()
	if store.get_session(ws_id, session_id) == nil then
		store.save_session(ws_id, {
			id = session_id,
			kind = kind,
			targetId = target_id,
			title = title,
			updatedAt = now_ms(),
			lastAssistant = "",
		})
	end
end

local function ensure_meta_session(state: any, snap: any, kind: "main" | "setup"): string
	local ws_id = snap.workspace.id
	local outcome = store.update_workspace_meta(ws_id, { op = "ensure_session", kind = kind })
	if outcome.ok and type(outcome.value) == "table" then
		snap.meta = outcome.value
	end
	local field = if kind == "main" then "mainSessionId" else "setupSessionId"
	local id = tostring(snap.meta[field] or "")
	if id == "" then
		id = store.next_session_id(ws_id, kind, kind)
		snap.meta[field] = id
		if kind == "main" then
			snap.meta.mainSeededAt = 0
		end
	end
	local title = if kind == "main" then "主会话" else "配置会话"
	ensure_session_record(ws_id, id, kind, "", title)
	return id
end

local function ensure_tutor_session(state: any, snap: any): string
	local ws_id = snap.workspace.id
	local outcome = store.update_workspace_meta(ws_id, { op = "ensure_tutor" })
	if outcome.ok and type(outcome.value) == "table" then
		snap.meta = outcome.value
	end
	local id = tostring(snap.meta.tutorSessionId or "")
	if id == "" then
		id = store.next_session_id(ws_id, "tutor", "tutor")
		snap.meta.tutorSessionId = id
	end
	ensure_session_record(ws_id, id, "tutor", "", "辅导老师")
	return id
end

local function tutor_brief_for(snap: any): string
	return prompts.tutor_brief({
		workspace = { name = snap.workspace.name, root = snap.workspace.root, mission = snap.mission },
		curriculum = snap.curriculum,
		curricula = snap.curricula,
		current_curriculum_id = snap.current_curriculum_id,
		notes = snap.notes,
		records = snap.records,
	})
end

local function tutor_dep_ok(snap: any): boolean
	local items = if type(snap.deps) == "table" and type(snap.deps.items) == "table" then snap.deps.items else {}
	for _, item in ipairs(items) do
		if type(item) == "table" and item.id == "answer-me-with-html@answer-me-with-html" then
			return item.ok == true
		end
	end
	return false
end

local function open_tutor_flow(state: any, cx: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	if not tutor_dep_ok(snap) then
		toast(cx, "warning", "未安装或版本过低的 answer-me-with-html 可能无法生成 HTML 页面；可在设置查看安装命令")
	end
	local session_id = ensure_tutor_session(state, snap)
	send_open(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		ws_id = snap.workspace.id,
		kind = "tutor",
		target_id = "",
		title = "辅导老师",
	})
end

local function inject_tutor_rules_flow(state: any, cx: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	if turn_busy_blocked(state, cx, snap.workspace.id) then
		return
	end
	if not tutor_dep_ok(snap) then
		toast(cx, "warning", "未安装或版本过低的 answer-me-with-html 可能无法生成 HTML 页面；可在设置查看安装命令")
	end
	local session_id = ensure_tutor_session(state, snap)
	local prompt = styled(
		snap,
		prompts.tutor_seed_prompt(prompt_ws(snap), snap.workspace.rules_path, tutor_brief_for(snap), nil)
	)
	send_inject(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		prompt = prompt,
		ws_id = snap.workspace.id,
		kind = "tutor",
		target_id = "",
		title = "辅导老师",
	})
end

local function inject_tutor_handoff_flow(state: any, cx: any, handoff: string): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local ws_id = snap.workspace.id
	if turn_busy_blocked(state, cx, ws_id) then
		return
	end
	if not tutor_dep_ok(snap) then
		toast(cx, "warning", "未安装或版本过低的 answer-me-with-html 可能无法生成 HTML 页面；可在设置查看安装命令")
	end
	local session_id = ensure_tutor_session(state, snap)
	local rec = store.get_session(ws_id, session_id)
	local seeded = rec ~= nil and tostring(rec.lastAssistant or "") ~= ""
	local rules_path = snap.workspace.rules_path
	local ws = prompt_ws(snap)
	local prompt = if seeded
		then styled(snap, prompts.tutor_handoff_prompt(ws, rules_path, handoff))
		else styled(snap, prompts.tutor_seed_prompt(ws, rules_path, tutor_brief_for(snap), handoff))
	send_inject(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		prompt = prompt,
		ws_id = ws_id,
		kind = "tutor",
		target_id = "",
		title = "辅导老师",
	})
end

local function ensure_lesson_session(state: any, snap: any, lesson: any, cx: any): (string, boolean)
	local ws_id = snap.workspace.id
	local created = false
	local id = lesson.sessionId
	if not id or id == "" then
		id = store.next_session_id(ws_id, "lesson", tostring(lesson.id))
		lesson.sessionId = id
		created = true
		save_curricula(cx, ws_id, snap.collection, "课纲状态写入失败")
	end
	local title = string.format("第 %d 课 · %s", tonumber(lesson.no) or 0, tostring(lesson.title or ""))
	ensure_session_record(ws_id, id, "lesson", tostring(lesson.id), title)
	return id, created
end

-- Reuse the most recent lesson branch session that actually has a reply.
-- This deliberately ignores an empty session left behind by a failed renew,
-- and makes a migrated/cached workspace open the same omp session again.
local function cached_lesson_session(ws_id: string, lesson: any): (string?, any?)
	local sessions = store.read_sessions_checked(ws_id).sessions or {}
	local preferred = tostring(lesson.sessionId or "")
	local function rec_for(id: string): any?
		local rec = sessions[id]
		return if type(rec) == "table" then rec else nil
	end
	local function eligible(rec: any?): boolean
		return type(rec) == "table"
			and (tostring(rec.lastAssistant or "") ~= "" or (tonumber(rec.startedAt) or 0) > 0)
	end
	local pref = if preferred ~= "" then rec_for(preferred) else nil
	local best_id: string? = nil
	local best_rec: any? = nil
	local best_at = -1
	local fallback_id: string? = nil
	local fallback_rec: any? = nil
	local fallback_at = -1
	for id, raw in pairs(sessions) do
		if type(raw) == "table" and raw.kind == "lesson" and tostring(raw.targetId or "") == tostring(lesson.id or "") then
			local at = math.max(tonumber(raw.updatedAt) or 0, tonumber(raw.startedAt) or 0)
			local sid = tostring(id)
			if fallback_at < 0 or at > fallback_at then
				fallback_at = at
				fallback_id = sid
				fallback_rec = raw
			end
			if eligible(raw) and (at > best_at or (at == best_at and sid == preferred)) then
				best_at = at
				best_id = sid
				best_rec = raw
			end
		end
	end
	if best_id then
		return best_id, best_rec
	end
	if pref then
		return preferred, pref
	end
	if fallback_id then
		return fallback_id, fallback_rec
	end
	return nil, nil
end

local function set_lesson_session(snap: any, lesson: any, session_id: string, cx: any): ()
	if tostring(lesson.sessionId or "") ~= session_id then
		lesson.sessionId = session_id
		save_curricula(cx, snap.workspace.id, snap.collection, "课纲状态写入失败")
	end
end

local function new_lesson_session(ws_id: string, lesson: any, suffix: string, title_tail: string, now: number): string
	local id = store.next_session_id(ws_id, "lesson", tostring(lesson.id) .. ":" .. suffix .. ":" .. tostring(now))
	store.save_session(ws_id, {
		id = id,
		kind = "lesson",
		targetId = tostring(lesson.id),
		title = string.format("第 %d 课 · %s", tonumber(lesson.no) or 0, title_tail),
		updatedAt = now,
		lastAssistant = "",
	})
	return id
end

local function backup_before_main(ws_id: string): ()
	store.backup_curricula(ws_id)
end

local function collection_view(state: any): any
	local snap = state.snap
	if type(snap.collection) == "table" then
		return snap.collection
	end
	return curriculum.empty_collection("")
end

local function stamp_main_seeded(state: any, snap: any, ws_id: string): ()
	local outcome = store.update_workspace_meta(ws_id, { op = "stamp_main_seeded", now = now_ms() })
	if outcome.ok and type(outcome.value) == "table" then
		snap.meta = outcome.value
	end
end

local function main_turn_active(state: any, ws_id: string): boolean
	for _, active in pairs(state.active_turns or {}) do
		if type(active) == "table" and tostring(active.ws_id or "") == ws_id and tostring(active.kind or "") == "main" then
			return true
		end
	end
	return false
end

local function utf8_len_of(s: string): number
	return utf8.len(s) or #s
end

local function curriculum_ready(state: any, cx: any): boolean
	if state.snap and state.snap.workspace and state.snap.workspace.configured then
		return true
	end
	toast(cx, "warning", "先完成配置，再新建、调整或重写课纲")
	return false
end

local function open_main_flow(state: any, cx: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local session_id = ensure_meta_session(state, snap, "main")
	send_open(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		ws_id = snap.workspace.id,
		kind = "main",
		target_id = "",
		title = "主会话",
	})
end

local function inject_main_seed_flow(state: any, cx: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local ws_id = snap.workspace.id
	if turn_busy_blocked(state, cx, ws_id) then
		return
	end
	local session_id = ensure_meta_session(state, snap, "main")
	local prompt = styled(
		snap,
		prompts.main_seed_prompt(prompt_ws(snap), snap.workspace.rules_path, snap.workspace.configured)
	)
	stamp_main_seeded(state, snap, ws_id)
	send_inject(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		prompt = prompt,
		ws_id = ws_id,
		kind = "main",
		target_id = "",
		title = "主会话",
	})
end

local function inject_setup_flow(state: any, cx: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	if turn_busy_blocked(state, cx, snap.workspace.id) then
		return
	end
	local session_id = ensure_meta_session(state, snap, "setup")
	local prompt = styled(snap, prompts.setup_prompt(prompt_ws(snap), snap.workspace.rules_path))
	send_inject(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		prompt = prompt,
		ws_id = snap.workspace.id,
		kind = "setup",
		target_id = "",
		title = "配置会话",
	})
end

local function open_setup_agent_flow(state: any, cx: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local session_id = ensure_meta_session(state, snap, "setup")
	send_open(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		ws_id = snap.workspace.id,
		kind = "setup",
		target_id = "",
		title = "配置会话",
	})
end

local function safe_record_id(id: string): string?
	if id == "" or not string.match(id, "^[%w_%-]+$") then
		return nil
	end
	return id
end

local function record_dir_for(owner: any): string
	local id = safe_record_id(tostring(if type(owner) == "table" then owner.id or "" else ""))
	if not id then
		return ""
	end
	return "learning-records/" .. id
end

local function ensure_record_dir(snap: any, owner: any): ()
	local rel = record_dir_for(owner)
	if rel == "" then
		return
	end
	platform.mkdir(paths.join(snap.workspace.root, rel))
end

local function open_lesson_session_flow(state: any, cx: any, lesson_id: string): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local ws_id = snap.workspace.id
	local owner, lesson = find_lesson_any(snap, lesson_id)
	if not lesson or not owner then
		toast(cx, "warning", "课程不存在")
		return
	end
	local cached_id = cached_lesson_session(ws_id, lesson)
	local session_id: string
	if cached_id then
		session_id = cached_id
		set_lesson_session(snap, lesson, session_id, cx)
	else
		session_id = ensure_lesson_session(state, snap, lesson, cx)
	end
	local title = string.format("第 %d 课 · %s", tonumber(lesson.no) or 0, tostring(lesson.title or ""))
	ensure_session_record(ws_id, session_id, "lesson", tostring(lesson.id), title)
	send_open(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		ws_id = ws_id,
		kind = "lesson",
		target_id = tostring(lesson.id),
		title = title,
	})
end

local function inject_lesson_flow(state: any, cx: any, lesson_id: string, mode: string): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local ws_id = snap.workspace.id
	local root = snap.workspace.root
	if turn_busy_blocked(state, cx, ws_id) then
		return
	end
	local owner, lesson = find_lesson_any(snap, lesson_id)
	if not lesson or not owner then
		toast(cx, "warning", "课程不存在")
		return
	end
	local target = curriculum.resolve_lesson_target(root, owner, lesson, function(path: string): boolean
		return platform.exists(path)
	end)
	local has_file = platform.exists(paths.join(root, target))
	local record_dir = record_dir_for(owner)
	local session_id: string
	local prompt = ""
	if mode == "seed" then
		if has_file then
			toast(cx, "info", "这一课已经有课程文件，可用「微调」或「打开会话」")
			return
		end
		local cached_id = cached_lesson_session(ws_id, lesson)
		if cached_id then
			session_id = cached_id
			set_lesson_session(snap, lesson, session_id, cx)
		else
			session_id = ensure_lesson_session(state, snap, lesson, cx)
		end
		ensure_record_dir(snap, owner)
		prompt = lesson_styled(
			snap,
			prompts.lesson_seed_prompt(
				prompt_ws(snap),
				snap.workspace.rules_path,
				lesson,
				target,
				context_packet(snap, lesson, owner),
				record_dir
			)
		)
	elseif mode == "renew" then
		if not has_file then
			toast(cx, "warning", "先生成这一课，再新开追问")
			return
		end
		local _, previous = cached_lesson_session(ws_id, lesson)
		local last_reply = if previous and previous.lastAssistant then previous.lastAssistant else ""
		session_id = new_lesson_session(ws_id, lesson, "renew", "新开追问", now_ms())
		set_lesson_session(snap, lesson, session_id, cx)
		ensure_record_dir(snap, owner)
		prompt = lesson_styled(
			snap,
			prompts.renew_prompt(
				prompt_ws(snap),
				snap.workspace.rules_path,
				lesson,
				target,
				last_reply,
				context_packet(snap, lesson, owner),
				record_dir
			)
		)
	elseif mode == "rewrite" then
		if not has_file then
			toast(cx, "warning", "先生成这一课，再整节重写")
			return
		end
		session_id = new_lesson_session(ws_id, lesson, "rewrite", "整节重写", now_ms())
		set_lesson_session(snap, lesson, session_id, cx)
		ensure_record_dir(snap, owner)
		prompt = lesson_styled(
			snap,
			prompts.lesson_rewrite_prompt(
				prompt_ws(snap),
				snap.workspace.rules_path,
				lesson,
				target,
				context_packet(snap, lesson, owner),
				record_dir
			)
		)
	elseif mode == "adjust" then
		if not has_file then
			toast(cx, "warning", "先生成这一课，再微调")
			return
		end
		if not lesson_has_embedded_draft(paths.join(root, target)) then
			toast(cx, "warning", "旧格式课程不支持微调，请整节重写")
			return
		end
		local cached_id = cached_lesson_session(ws_id, lesson)
		if cached_id then
			session_id = cached_id
		else
			session_id = new_lesson_session(ws_id, lesson, "adjust", "微调", now_ms())
		end
		set_lesson_session(snap, lesson, session_id, cx)
		ensure_record_dir(snap, owner)
		prompt = lesson_styled(
			snap,
			prompts.lesson_adjust_prompt(
				prompt_ws(snap),
				snap.workspace.rules_path,
				lesson,
				target,
				context_packet(snap, lesson, owner),
				record_dir
			)
		)
	else
		toast(cx, "warning", "未知的课程操作")
		return
	end
	send_inject(state, cx, {
		root = root,
		session_id = session_id,
		prompt = prompt,
		ws_id = ws_id,
		kind = "lesson",
		target_id = tostring(lesson.id),
		title = string.format("第 %d 课 · %s", tonumber(lesson.no) or 0, tostring(lesson.title or "")),
	})
end

local function parse_resource_lines(text: string): { string }
	local out: { string } = {}
	local raw = string.gsub(tostring(text or ""), "\r", "\n")
	for item in string.gmatch(raw, "[^,\n]+") do
		local trimmed = trim(item)
		if trimmed ~= "" then
			table.insert(out, trimmed)
		end
	end
	return out
end

local function curriculum_open_new_dialog(state: any, cx: any): ()
	if not curriculum_ready(state, cx) then
		return
	end
	local snap = state.snap
	if snap.pending_curriculum then
		toast(cx, "warning", "先完成或取消待确认课纲")
		return
	end
	local collection = collection_view(state)
	local current = curriculum.current(collection)
	open_overlay(state, cx, "curriculum_form", {
		mode = "new",
		candidates = snap.uncovered_resources or {},
		selected = {},
		base_resources = {},
		target_id = curriculum.next_curriculum_id(collection),
	}, {
		name = { text = curriculum.next_curriculum_name(collection), multi = false, placeholder = "课纲名称（≤40 字）" },
		intent = { text = if current then tostring(current.intent or "") else "", multi = true, placeholder = "可选：留空则由主会话提问对齐" },
		request = { text = "", multi = true, placeholder = "额外要求（可选）" },
	}, "name")
end

local function curriculum_open_rewrite_dialog(state: any, cx: any): ()
	local snap = state.snap
	local collection = collection_view(state)
	local current = curriculum.current(collection)
	if not current then
		toast(cx, "warning", "还没有当前课纲")
		return
	end
	if #curriculum.all_lessons(current) == 0 then
		toast(cx, "warning", "当前课纲还没有课程，无法重写")
		return
	end
	if snap.pending_curriculum then
		toast(cx, "warning", "先完成或取消待确认课纲")
		return
	end
	local candidates = curriculum.uncovered_resources(snap.resource_files or {}, { curricula = { current } })
	open_overlay(state, cx, "curriculum_form", {
		mode = "rewrite",
		candidates = candidates,
		selected = {},
		base_resources = current.resources or {},
		target_id = current.id,
	}, {
		name = { text = tostring(current.name or ""), multi = false, placeholder = "课纲名称（≤40 字）" },
		intent = { text = tostring(current.intent or ""), multi = true, placeholder = "可选：留空则由主会话提问对齐" },
		request = { text = "", multi = true, placeholder = "额外要求（可选）" },
	}, "name")
end

local function curriculum_submit(state: any, cx: any): ()
	local snap = state.snap
	local overlay = state.overlay
	if not overlay or overlay.kind ~= "curriculum_form" then
		return
	end
	if action_blocked(state, cx) then
		return
	end
	local ws_id = snap.workspace.id
	if snap.pending_curriculum then
		toast(cx, "warning", "先完成或取消待确认课纲")
		return
	end
	if turn_busy_blocked(state, cx, ws_id) then
		return
	end
	local name = field_text(state, "name")
	local intent = field_text(state, "intent")
	local request = field_text(state, "request")
	if name == "" then
		toast(cx, "warning", "课纲名称不能为空")
		return
	end
	if utf8_len_of(name) > 40 then
		toast(cx, "warning", "课纲名称不能超过 40 字")
		return
	end
	if utf8_len_of(intent) > 2000 then
		toast(cx, "warning", "本轮学习路线与安排不能超过 2000 字")
		return
	end
	if utf8_len_of(request) > 2000 then
		toast(cx, "warning", "额外要求不能超过 2000 字")
		return
	end
	local data = overlay.data or {}
	local mode = tostring(data.mode or "new")
	local collection = collection_view(state)
	local target_id = ""
	if mode == "new" then
		target_id = curriculum.next_curriculum_id(collection)
	else
		local current = curriculum.current(collection)
		if not current then
			toast(cx, "warning", "当前课纲不存在")
			return
		end
		target_id = tostring(current.id or "")
	end
	local merged_resources: { string } = {}
	for _, item in ipairs(data.base_resources or {}) do
		table.insert(merged_resources, tostring(item))
	end
	local candidates = data.candidates or {}
	local selected_idx = data.selected or {}
	for i, cand in ipairs(candidates) do
		if selected_idx[i] == true or selected_idx[tostring(i)] == true then
			table.insert(merged_resources, tostring(cand))
		end
	end
	local resources = curriculum.normalize_resources(merged_resources)
	store.write_curriculum_pending(ws_id, {
		targetId = target_id,
		mode = mode,
		name = name,
		intent = intent,
		resources = resources,
		request = request,
		createdAt = now_ms(),
	})
	backup_before_main(ws_id)
	store.clear_curriculum_draft(ws_id)
	close_overlay(state, cx)
	local session_id = ensure_meta_session(state, snap, "main")
	local draft_path = store.state_path(ws_id, "curriculum.draft.json")
	local uncovered = if mode == "rewrite" then candidates else (snap.uncovered_resources or {})
	local prompt = if mode == "new"
		then prompts.curriculum_new_prompt(prompt_ws(snap), snap.workspace.rules_path, {
			draft_path = draft_path,
			target_id = target_id,
			name = name,
			intent = intent,
			resources_selected = resources,
			request = request,
			collection = collection,
			candidate_resources = snap.resource_files or {},
			candidate_truncated = snap.resource_files_truncated == true,
			uncovered_resources = uncovered,
		})
		else prompts.curriculum_rewrite_prompt(prompt_ws(snap), snap.workspace.rules_path, {
			draft_path = draft_path,
			current_id = target_id,
			target_id = target_id,
			name = name,
			intent = intent,
			resources = data.base_resources or {},
			resources_selected = resources,
			request = request,
			collection = collection,
			candidate_resources = snap.resource_files or {},
			candidate_truncated = snap.resource_files_truncated == true,
			uncovered_resources = uncovered,
		})
	stamp_main_seeded(state, snap, ws_id)
	refresh_state(state, cx)
	if
		send_inject(state, cx, {
			root = snap.workspace.root,
			session_id = session_id,
			prompt = styled(snap, prompt),
			ws_id = ws_id,
			kind = "main",
			target_id = "",
			title = "主会话",
		})
	then
		toast(cx, "info", "已注入主会话，点「打开主会话」查看对齐与确认")
	else
		store.clear_curriculum_pending(ws_id)
		store.clear_curriculum_draft(ws_id)
		refresh_state(state, cx)
		toast(cx, "warning", "提示词注入失败，请重新提交")
	end
end

local function curriculum_adjust(state: any, cx: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local collection = collection_view(state)
	local current = curriculum.current(collection)
	if not current then
		toast(cx, "warning", "还没有当前课纲")
		return
	end
	if #curriculum.all_lessons(current) == 0 then
		toast(cx, "warning", "当前课纲还没有课程")
		return
	end
	if snap.pending_curriculum then
		toast(cx, "warning", "先完成或取消待确认课纲")
		return
	end
	local ws_id = snap.workspace.id
	if turn_busy_blocked(state, cx, ws_id) then
		return
	end
	local resources = curriculum.normalize_resources(current.resources)
	store.write_curriculum_pending(ws_id, {
		targetId = tostring(current.id),
		mode = "adjust",
		name = tostring(current.name or ""),
		intent = tostring(current.intent or ""),
		resources = resources,
		request = "",
		createdAt = now_ms(),
	})
	backup_before_main(ws_id)
	store.clear_curriculum_draft(ws_id)
	local session_id = ensure_meta_session(state, snap, "main")
	local prompt = prompts.curriculum_prompt(prompt_ws(snap), snap.workspace.rules_path, {
		draft_path = store.state_path(ws_id, "curriculum.draft.json"),
		target_id = tostring(current.id),
		name = tostring(current.name or ""),
		intent = tostring(current.intent or ""),
		resources = resources,
		request = "",
		collection = collection,
	})
	stamp_main_seeded(state, snap, ws_id)
	refresh_state(state, cx)
	if
		send_inject(state, cx, {
			root = snap.workspace.root,
			session_id = session_id,
			prompt = styled(snap, prompt),
			ws_id = ws_id,
			kind = "main",
			target_id = "",
			title = "主会话",
		})
	then
		toast(cx, "info", "已注入主会话，点「打开主会话」查看对齐与确认")
	end
end

local function curriculum_edit_dialog(state: any, cx: any, id: string): ()
	local curr = curriculum.find_curriculum(collection_view(state), id)
	if not curr then
		toast(cx, "warning", "课纲不存在")
		return
	end
	open_overlay(state, cx, "curriculum_edit", { id = id }, {
		name = { text = tostring(curr.name or ""), multi = false, placeholder = "课纲名称（≤40 字）" },
		intent = { text = tostring(curr.intent or ""), multi = true, placeholder = "本轮学习路线与安排" },
		resources = { text = table.concat(curr.resources or {}, "\n"), multi = true, placeholder = "一行一个相对路径" },
	}, "name")
end

local function curriculum_edit_save(state: any, cx: any, id: string): ()
	local snap = state.snap
	local collection = collection_view(state)
	local curr = curriculum.find_curriculum(collection, id)
	if not curr then
		toast(cx, "warning", "课纲不存在")
		return
	end
	local name = field_text(state, "name")
	local intent = field_text(state, "intent")
	if name == "" then
		toast(cx, "warning", "课纲名称不能为空")
		return
	end
	if utf8_len_of(name) > 40 then
		toast(cx, "warning", "课纲名称不能超过 40 字")
		return
	end
	if utf8_len_of(intent) > 2000 then
		toast(cx, "warning", "本轮学习路线与安排不能超过 2000 字")
		return
	end
	local resources = curriculum.normalize_resources(parse_resource_lines(field_text(state, "resources")))
	curr.name = name
	curr.intent = intent
	curr.resources = resources
	curr.updatedAt = now_ms()
	if not save_curricula(cx, snap.workspace.id, collection, "课纲保存失败") then
		return
	end
	write_curricula_md(snap.workspace.root, collection)
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "课纲已保存")
end

local function curriculum_select(state: any, cx: any, id: string): ()
	local snap = state.snap
	local collection = collection_view(state)
	local target = curriculum.find_curriculum(collection, id)
	if not target then
		toast(cx, "warning", "课纲不存在")
		return
	end
	collection.currentId = tostring(target.id)
	collection.updatedAt = now_ms()
	if not save_curricula(cx, snap.workspace.id, collection, "切换课纲失败") then
		return
	end
	write_curricula_md(snap.workspace.root, collection)
	refresh_state(state, cx)
	toast(cx, "success", "已切换当前课纲", tostring(target.name or ""))
end

local function curriculum_pending_cancel(state: any, cx: any): ()
	local snap = state.snap
	if main_turn_active(state, snap.workspace.id) then
		toast(cx, "warning", "主会话正在运行，等本轮结束后再取消")
		return
	end
	store.clear_curriculum_pending(snap.workspace.id)
	store.clear_curriculum_draft(snap.workspace.id)
	refresh_state(state, cx)
	toast(cx, "success", "已取消待确认课纲请求")
end

local function delete_lesson_file(root: string, rel: string): ()
	if type(rel) ~= "string" or rel == "" then
		return
	end
	local posix = paths.to_posix(rel)
	if string.sub(posix, 1, 8) ~= "lessons/" then
		return
	end
	local abs = paths.resolve_inside(root, posix, is_windows)
	if abs then
		platform.remove(abs)
	end
end

local function remove_curriculum_lesson_annotations(ws_id: string, lesson_ids: { [string]: boolean }): (boolean, string?)
	local current, ann_err = store.read_annotations_checked(ws_id)
	if ann_err then
		return false, ann_err
	end
	local kept = {}
	for _, item in ipairs(current.items or {}) do
		if not lesson_ids[tostring(item.lessonId or "")] then
			table.insert(kept, item)
		end
	end
	return store.write_annotations(ws_id, { schemaVersion = 1, items = kept })
end

local function remove_note_lesson_references(ws_id: string, lesson_ids: { [string]: boolean }): (boolean, string?)
	local outcome = store.update_notes(ws_id, { op = "drop_lesson_refs", lesson_ids = lesson_ids })
	if not outcome.ok then
		return false, tostring(outcome.error or "")
	end
	return true, nil
end

local function remove_curriculum_data(ws_id: string, root: string, target: any, cx: any): { [string]: boolean }
	local lesson_ids: { [string]: boolean } = {}
	for _, lesson in ipairs(curriculum.all_lessons(target)) do
		lesson_ids[tostring(lesson.id or "")] = true
		delete_lesson_file(root, tostring(lesson.file or ""))
		platform.remove(store.view_path(ws_id, view_file_name(tostring(lesson.id or ""))))
	end
	local target_id = safe_record_id(tostring(target.id or ""))
	if target_id then
		platform.remove(paths.join(root, "learning-records/" .. target_id))
	end
	local _, ann_clean_err = remove_curriculum_lesson_annotations(ws_id, lesson_ids)
	if ann_clean_err then
		toast(cx, "warning", "批注清理失败，已删除课程引用可能保留", tostring(ann_clean_err))
	end
	local _, notes_err = remove_note_lesson_references(ws_id, lesson_ids)
	if notes_err then
		toast(cx, "warning", "笔记索引读取失败，未移除已删课程引用", tostring(notes_err))
	end
	store.drop_lesson_sessions_for(ws_id, lesson_ids)
	return lesson_ids
end

local function execute_curriculum_delete(state: any, cx: any, id: string, ws_id: string): ()
	local entry = store.find_workspace(ws_id)
	local root = if entry then entry.root else nil
	if not root then
		return
	end
	local meta = store.read_workspace_meta_checked(ws_id)
	local topic = if meta.topic ~= "" then meta.topic else paths.basename(root)
	local collection = store.read_curricula(ws_id, topic).collection
	local target = curriculum.find_curriculum(collection, id)
	if not target then
		if state.ws_id == ws_id then
			refresh_state(state, cx)
		end
		return
	end
	local lesson_ids = remove_curriculum_data(ws_id, root, target, cx)
	local pending = store.read_curriculum_pending(ws_id)
	if pending and tostring(pending.targetId or "") == id then
		store.clear_curriculum_pending(ws_id)
		store.clear_curriculum_draft(ws_id)
	end
	local remaining: { any } = {}
	for _, curr in ipairs(collection.curricula or {}) do
		if tostring(curr.id or "") ~= id then
			table.insert(remaining, curr)
		end
	end
	collection.curricula = remaining
	if tostring(collection.currentId or "") == id then
		local best_id = ""
		local best_at = -1
		for _, curr in ipairs(remaining) do
			local at = tonumber(curr.updatedAt) or 0
			if at >= best_at then
				best_at = at
				best_id = tostring(curr.id or "")
			end
		end
		collection.currentId = best_id
	end
	save_curricula(cx, ws_id, collection, "课纲状态写入失败")
	write_curricula_md(root, collection)
	if state.ws_id == ws_id then
		if state.lesson_id and lesson_ids[state.lesson_id] then
			state.lesson_id = nil
		end
		if state.overlay and state.overlay.kind == "curriculum_detail"
			and tostring((state.overlay.data or {}).curriculumId or "") == id
		then
			close_overlay(state, cx, false)
		end
		store.prune(ws_id, collection)
		refresh_state(state, cx)
	end
	toast(cx, "success", "课纲已删除，独立笔记与学习记录已保留")
end

local function unique_note_path(snap: any, title: string): string
	local base_time = os.time()
	local taken = {}
	for _, item in ipairs(snap.notes or {}) do
		taken[item.path] = true
	end
	for offset = 0, 1440 do
		local t = os.date("*t", base_time + offset * 60)
		local rel = notes_domain.note_file_name(title, t.year, t.month, t.day, t.hour, t.min)
		if not taken[rel] and not platform.exists(paths.join(snap.workspace.root, rel)) then
			return rel
		end
	end
	local t = os.date("*t", base_time)
	return notes_domain.note_file_name(title, t.year, t.month, t.day, t.hour, t.min)
end

local function start_note_job(state: any, cx: any, opts: any): ()
	if action_blocked(state, cx) then
		return
	end
	local snap = state.snap
	local ws_id = snap.workspace.id
	if turn_busy_blocked(state, cx, ws_id) then
		return
	end
	local title = trim(opts.title)
	if title == "" then
		toast(cx, "warning", "笔记标题不能为空")
		return
	end
	local lesson_ids = opts.lessonIds or {}
	local lessons = {}
	for _, lid in ipairs(lesson_ids) do
		local _, lesson = find_lesson_any(snap, lid)
		if lesson and lesson_file_exists(snap.workspace.root, lesson) then
			table.insert(lessons, lesson)
		end
	end
	if #lessons == 0 then
		toast(cx, "warning", "至少选择一门已生成的课程")
		return
	end
	local existing = opts.noteId and find_note_in(snap.notes_store, opts.noteId) or nil
	local request_text = trim(tostring(opts.request or ""))
	if existing and request_text == "" then
		request_text = tostring(existing.request or "")
	end
	local template_id = if existing then existing.templateId else tostring(opts.templateId or note_templates.DEFAULT_NOTE_TEMPLATE)
	local template = note_templates.by_id(template_id, snap.note_templates_state)
	local target = if existing then existing.path else unique_note_path(snap, title)
	local note_id = if existing then existing.id else notes_domain.note_id_for_path(platform.hash, target)
	local requested_scope = existing and existing.lessonIds or lesson_ids
	local scoped_lessons = {}
	if existing then
		for _, lid in ipairs(requested_scope or {}) do
			local _, lesson = find_lesson_any(snap, lid)
			if lesson and lesson_file_exists(snap.workspace.root, lesson) then
				table.insert(scoped_lessons, lesson)
			end
		end
	else
		scoped_lessons = lessons
	end
	if #scoped_lessons == 0 then
		toast(cx, "warning", "这个笔记范围里没有已生成的课程")
		return
	end
	local scoped_ids = {}
	local id_set = {}
	for _, lesson in ipairs(scoped_lessons) do
		table.insert(scoped_ids, lesson.id)
		id_set[lesson.id] = true
	end
	local scoped_annos = {}
	for _, item in ipairs(snap.annotations or {}) do
		if id_set[item.lessonId] then
			table.insert(scoped_annos, item)
		end
	end
	local session_id = store.next_session_id(ws_id, "note", note_id .. ":" .. tostring(now_ms()))
	local item = existing or {
		id = note_id,
		title = title,
		path = target,
		lessonIds = scoped_ids,
		sessionId = session_id,
		status = "running",
		templateId = template_id,
		tags = {},
		createdAt = now_ms(),
		updatedAt = now_ms(),
	}
	item.title = title
	item.path = target
	item.lessonIds = scoped_ids
	item.sessionId = session_id
	item.status = "running"
	item.templateId = template_id
	item.request = request_text
	item.updatedAt = now_ms()
	if not existing then
		item.createdAt = now_ms()
		item.tags = {}
	end
	local outcome = store.update_notes(ws_id, { op = "put", item = item })
	if not outcome.ok then
		toast(cx, "error", "笔记状态读取失败，未覆盖原文件", tostring(outcome.error or ""))
		return
	end
	local prompt = prompts.note_prompt(
		prompt_ws(snap),
		snap.workspace.rules_path,
		title,
		target,
		scoped_lessons,
		scoped_annos,
		template,
		request_text
	)
	state.note_id = note_id
	state.tab = "notes"
	close_overlay(state, cx)
	if not refresh_state(state, cx) then
		return
	end
	toast(cx, "info", "已开一个独立会话提炼笔记")
	send_inject(state, cx, {
		root = snap.workspace.root,
		session_id = session_id,
		prompt = prompt,
		ws_id = ws_id,
		kind = "note",
		target_id = note_id,
		title = "笔记 · " .. title,
	})
end

-- ------------------------------------------------------------ annotations --

local function save_annotation(state: any, cx: any): ()
	local snap = state.snap
	local overlay = state.overlay
	if not overlay or overlay.kind ~= "annotate" then
		return
	end
	local data = overlay.data or {}
	local quote = field_text(state, "quote")
	local note = field_text(state, "note")
	if note == "" then
		toast(cx, "warning", "写点什么再保存")
		return
	end
	local current, ann_err = store.read_annotations_checked(snap.workspace.id)
	if ann_err then
		toast(cx, "error", "批注状态读取失败，未覆盖原文件", ann_err)
		return
	end
	local next
	if data.id and data.id ~= "" then
		next = annotations_domain.update(current, data.id, quote, note, now_ms())
	else
		next = annotations_domain.add(current, tostring(data.lessonId or ""), quote, note, now_ms(), math.random())
	end
	if not next then
		toast(cx, "warning", "无法保存批注（内容为空或数量已达上限）")
		return
	end
	if not save_annotations(cx, snap.workspace.id, next, "批注保存失败") then
		return
	end
	close_overlay(state, cx)
	if refresh_state(state, cx) then
		local owner, lesson = find_lesson_any(state.snap, tostring(data.lessonId or ""))
		if lesson and owner and lesson_file_exists(state.snap.workspace.root, lesson) then
			local name = view_file_name(lesson.id)
			if platform.exists(store.view_path(state.snap.workspace.id, name)) then
				local view_path = build_lesson_view(state.snap, owner, lesson, view_link_map(state.snap))
				if view_path and state.browser_pane then
					send_action(state, cx, "reload_browser", { view_path = view_path, root = state.snap.workspace.root })
				end
			end
		end
	end
	toast(cx, "success", "已保存批注")
end

local function delete_annotation(state: any, cx: any, id: string): ()
	local snap = state.snap
	if not snap then
		return
	end
	local target_lesson_id: string? = nil
	for _, item in ipairs(snap.annotations or {}) do
		if item.id == id then
			target_lesson_id = item.lessonId
			break
		end
	end
	local current, ann_err = store.read_annotations_checked(snap.workspace.id)
	if ann_err then
		toast(cx, "error", "批注状态读取失败，未覆盖原文件", ann_err)
		return
	end
	local next = annotations_domain.remove(current, id)
	if not next then
		toast(cx, "warning", "批注不存在")
		return
	end
	if not save_annotations(cx, snap.workspace.id, next, "批注删除失败") then
		return
	end
	if state.overlay and state.overlay.kind == "annotation_detail" then
		close_overlay(state, cx, false)
	end
	if refresh_state(state, cx) then
		local owner, lesson = find_lesson_any(state.snap, target_lesson_id)
		if lesson and owner and lesson_file_exists(state.snap.workspace.root, lesson) then
			local name = view_file_name(lesson.id)
			if platform.exists(store.view_path(state.snap.workspace.id, name)) then
				local view_path = build_lesson_view(state.snap, owner, lesson, view_link_map(state.snap))
				if view_path and state.browser_pane then
					send_action(state, cx, "reload_browser", { view_path = view_path, root = state.snap.workspace.root })
				end
			end
		end
	end
	toast(cx, "success", "已删除批注")
end

-- ------------------------------------------------------------- turn hooks --

local function resolve_turn_target(ws_id: string, kind: string, target_id: string): string
	if kind == "lesson" then
		local topic = ""
		local entry = store.find_workspace(ws_id)
		if entry then
			topic = store.read_workspace_meta_checked(ws_id).topic
		end
		local collection = store.read_curricula(ws_id, topic).collection
		local owner, lesson = curriculum.find_lesson_owner(collection, target_id)
		if lesson then
			local root = if entry then entry.root else ""
			return curriculum.resolve_lesson_target(root, owner, lesson, function(path: string): boolean
				return platform.exists(path)
			end)
		end
	elseif kind == "note" then
		local note = find_note_in(store.read_notes_checked(ws_id), target_id)
		if note then
			return note.path
		end
	end
	return ""
end

local function snapshot_scope(ws_id: string, root: string, kind: string, target: string): any
	return {
		root = root,
		state_dir = store.workspace_data_dir(ws_id),
		kind = kind,
		target = target,
	}
end

local function restore_turn_snapshot(cx: any, ws_id: string, root: string, active: any): ()
	if active.snapshot == nil then
		return
	end
	local result = snapshot_mod.restore(active.snapshot, snapshot_scope(ws_id, root, active.kind, active.target), platform)
	if #result.warnings > 0 then
		toast(cx, "warning", "快照恢复已跳过超限文件", table.concat(result.warnings, "；"))
	end
	if result.failed > 0 then
		toast(cx, "warning", "受保护文件恢复失败", tostring(result.failed) .. " 个文件未能写回")
	end
end

local function merge_main_turn(state: any, cx: any, active: any, last_user: string): ()
	local ws_id = active.ws_id
	local snap = state.snap
	local root = if snap and snap.workspace.id == ws_id then snap.workspace.root else (store.find_workspace(ws_id) or {}).root
	if not root then
		return
	end
	local meta = store.read_workspace_meta_checked(ws_id)
	local topic = if meta.topic ~= "" then meta.topic else paths.basename(root)
	local mission = read_mission(platform.read_text(paths.join(root, "MISSION.md"), 512 * 1024) or "")
	if mission.ready and mission.title ~= "" then
		store.register_workspace(root, mission.title, false)
	end
	local collection = store.read_curricula(ws_id, topic).collection
	local pending = store.read_curriculum_pending(ws_id)
	local draft, draft_err = store.read_curriculum_draft(ws_id)
	if draft == nil and draft_err == nil then
		store.clear_curriculum_draft_error(ws_id)
		return
	end
	local plan = curriculum.plan_change(collection, draft, pending, {
		topic = topic,
		now = now_ms(),
		last_user = last_user,
	})
	local merged = curriculum.merge_draft(plan)
	if merged.error then
		store.write_curriculum_draft_error(
			ws_id,
			curriculum.draft_error_record(merged.error, pending, draft, now_ms(), draft_err or "")
		)
		local detail = curriculum.draft_error_summary(merged.error, pending)
		if draft_err and draft_err ~= "" and draft_err ~= merged.error then
			detail = detail .. "：" .. tostring(draft_err)
		end
		toast(cx, "warning", "主会话没有写出有效课纲，保留旧课纲", detail)
		return
	end
	local old_target = if merged.targetId ~= "" then curriculum.find_curriculum(collection, merged.targetId) else nil
	local next_collection = merged.collection
	for _, curr in ipairs(next_collection.curricula or {}) do
		for _, lesson in ipairs(all_lessons(curr)) do
			if lesson.file ~= "" and not lesson_file_exists(root, lesson) then
				lesson.file = ""
				if lesson.status ~= "planned" then
					lesson.status = "planned"
				end
			end
		end
	end
	local write_ok, write_err = store.write_curricula(ws_id, next_collection)
	if not write_ok then
		store.write_curriculum_draft_error(
			ws_id,
			curriculum.draft_error_record("write_failed", pending, draft, now_ms(), write_err or "")
		)
		toast(cx, "error", "课纲写入失败，已保留待确认草稿与旧课纲", tostring(write_err or ""))
		return
	end
	if merged.restarted and old_target then
		remove_curriculum_data(ws_id, root, old_target, cx)
	end
	write_curricula_md(root, next_collection)
	store.clear_curriculum_draft(ws_id)
	store.clear_curriculum_pending(ws_id)
	if merged.created then
		toast(cx, "info", "新课纲已生成并设为当前")
	end
	if merged.restarted then
		toast(cx, "info", "当前课纲已重写：该课纲的旧课程、学习记录、批注与课程会话已重置")
	end
	if #(merged.issues or {}) > 0 then
		toast(cx, "warning", "课纲有警告", table.concat(merged.issues, "；"))
	end
end

local function merge_setup_turn(state: any, cx: any, active: any): ()
	local root = if state.snap and state.snap.workspace.id == active.ws_id then state.snap.workspace.root else (store.find_workspace(active.ws_id) or {}).root
	if not root then
		return
	end
	local mission = read_mission(platform.read_text(paths.join(root, "MISSION.md"), 512 * 1024) or "")
	if mission.ready and mission.title ~= "" then
		store.register_workspace(root, mission.title, false)
	end
end

local function merge_lesson_turn(state: any, cx: any, active: any): ()
	local ws_id = active.ws_id
	local root = if state.snap and state.snap.workspace.id == ws_id then state.snap.workspace.root else (store.find_workspace(ws_id) or {}).root
	if not root then
		return
	end
	local meta = store.read_workspace_meta_checked(ws_id)
	local topic = if meta.topic ~= "" then meta.topic else paths.basename(root)
	local collection = store.read_curricula(ws_id, topic).collection
	local _, lesson = curriculum.find_lesson_owner(collection, active.targetId)
	if not lesson then
		return
	end
	local target = active.target
	if target == nil or target == "" then
		target = resolve_turn_target(ws_id, "lesson", active.targetId)
	end
	if target == nil or target == "" then
		return
	end
	local abs = resolve_lesson_file(root, target)
	if abs and platform.exists(abs) then
		local content = platform.read_text(abs, 2 * 1024 * 1024) or ""
		local new_hash = platform.hash(content)
		local changed = active.fileHashBefore ~= new_hash
		if changed or lesson.file ~= target or lesson.sessionId ~= active.sessionId then
			lesson.file = target
			lesson.sessionId = active.sessionId
			if lesson.status == "planned" then
				lesson.status = "active"
			end
			if not save_curricula(cx, ws_id, collection, "课纲状态写入失败") then
				return
			end
			write_curricula_md(root, collection)
		end
	elseif active.fileHashBefore == nil and (lesson.file == nil or lesson.file == "") then
		toast(cx, "warning", "本轮没有写成本课文件（期望 " .. tostring(target) .. "）")
	end
end

local function strip_tag_line(raw: string): string
	local text = tostring(raw or "")
	local bom = string.sub(text, 1, 3) == "\239\187\191"
	local p = if bom then 4 else 1
	while p <= #text and string.find(string.sub(text, p, p), "%s") do
		p += 1
	end
	local after_tick = false
	if string.sub(text, p, p) == "`" then
		p += 1
		after_tick = true
	end
	if string.lower(string.sub(text, p, p + 3)) ~= "<!--" then
		return text
	end
	local close_at = string.find(text, "-->", p + 4, true)
	if not close_at then
		return text
	end
	local comment = string.sub(text, p + 4, close_at - 1)
	if not string.match(comment, "^%s*[Ww][Bb]%-[Tt][Aa][Gg][Ss]%s*:") then
		return text
	end
	local cursor = close_at + 3
	if after_tick and string.sub(text, cursor, cursor) == "`" then
		cursor += 1
	end
	while cursor <= #text do
		local b = string.byte(text, cursor)
		if b == 32 or b == 9 or b == 13 then
			cursor += 1
		elseif b == 10 then
			cursor += 1
			break
		else
			break
		end
	end
	return string.sub(text, cursor)
end

local function merge_note_turn(state: any, cx: any, active: any): ()
	local ws_id = active.ws_id
	local root = if state.snap and state.snap.workspace.id == ws_id then state.snap.workspace.root else (store.find_workspace(ws_id) or {}).root
	if not root then
		return
	end
	local target = active.target
	if not target or target == "" then
		return
	end
	local abs = note_abs(root, target)
	if not abs then
		store.update_notes(ws_id, { op = "update", id = active.targetId, status = "failed", now = now_ms() })
		return
	end
	local notes_store, notes_err = store.read_notes_checked(ws_id)
	if notes_err then
		return
	end
	local item = nil
	for _, entry in ipairs(notes_store.items or {}) do
		if entry.id == active.targetId then
			item = entry
			break
		end
	end
	if not item then
		return
	end
	if platform.exists(abs) then
		local raw = platform.read_text(abs, 2 * 1024 * 1024) or ""
		local parsed = notes_domain.parse_note(raw)
		if parsed.has_tag_line then
			local stripped = strip_tag_line(raw)
			if stripped ~= raw then
				local wok, werr = platform.write_text(abs, stripped)
				if not wok then
					toast(cx, "error", "笔记文件写入失败", tostring(werr or ""))
				end
			end
		end
		item.status = "ready"
		item.path = target
		item.tags = parsed.tags
		item.updatedAt = now_ms()
	else
		item.status = "failed"
		item.updatedAt = now_ms()
	end
	store.update_notes(ws_id, {
		op = "update",
		id = active.targetId,
		status = item.status,
		path = item.path,
		tags = item.tags,
		now = item.updatedAt,
	})
end

local function merge_tutor_turn(state: any, cx: any, active: any): ()
	local ws_id = active.ws_id
	local root = if state.snap and state.snap.workspace.id == ws_id
		then state.snap.workspace.root
		else (store.find_workspace(ws_id) or {}).root
	if not root then
		return
	end
	local now = now_ms()
	local answer_walk = walk_system_files(root, "answers", 2000)
	local notes_walk = walk_system_files(root, "notes", 2000)

	local current_answers, answers_err = store.read_answers_checked(ws_id)
	if answers_err then
		toast(cx, "error", "答疑索引读取失败，未合并答疑页面", answers_err)
	else
		local answer_files = answer_files_from_walk(answer_walk, nil)
		local reconciled = answers_domain.reconcile(current_answers, answer_files, platform.hash, now)
		store.write_answers(ws_id, reconciled)
	end

	local notes_store, notes_err = store.read_notes_checked(ws_id)
	if notes_err then
		toast(cx, "error", "笔记状态读取失败，未合并笔记", notes_err)
		return
	end
	local parsed_files: { any } = {}
	for _, file in ipairs(notes_walk) do
		local rel = paths.to_posix(file.rel)
		if string.sub(rel, 1, 6) == "notes/" and string.sub(rel, -3) == ".md" then
			local raw = platform.read_text(file.abs, 512 * 1024) or ""
			local parsed = notes_domain.parse_note(raw)
			if parsed.has_tag_line then
				local stripped = strip_tag_line(raw)
				if stripped ~= raw then
					platform.write_text(file.abs, stripped)
				end
			end
			table.insert(parsed_files, { rel = rel, parsed = parsed })
		end
	end
	if #parsed_files == 0 then
		return
	end
	local parsed_by_path: { [string]: any } = {}
	for _, entry in ipairs(parsed_files) do
		parsed_by_path[entry.rel] = entry.parsed
	end
	local known_paths: { [string]: boolean } = {}
	local changed = false
	local items: { any } = {}
	for _, entry in ipairs(notes_store.items or {}) do
		known_paths[entry.path] = true
		local parsed = parsed_by_path[entry.path]
		if parsed then
			local next_title = if parsed.title ~= "" then parsed.title else entry.title
			local next_tags = if parsed.has_tag_line then parsed.tags else entry.tags
			local title_changed = next_title ~= entry.title
			local tags_changed = tern.json.encode(next_tags) ~= tern.json.encode(entry.tags or {})
			if title_changed or tags_changed or entry.status ~= "ready" then
				entry.title = next_title
				entry.tags = next_tags
				entry.status = "ready"
				entry.updatedAt = now
				changed = true
			end
		end
		table.insert(items, entry)
	end
	for _, entry in ipairs(parsed_files) do
		if not known_paths[entry.rel] then
			local parsed = entry.parsed
			local fallback = string.gsub(paths.basename(entry.rel), "%.md$", "")
			table.insert(items, {
				id = notes_domain.note_id_for_path(platform.hash, entry.rel),
				title = if parsed.title ~= "" then parsed.title else fallback,
				path = entry.rel,
				lessonIds = {},
				sessionId = active.sessionId,
				status = "ready",
				templateId = "",
				tags = parsed.tags,
				request = "",
				createdAt = now,
				updatedAt = now,
			})
			changed = true
		end
	end
	if changed then
		store.update_notes(ws_id, { op = "replace", data = { schemaVersion = 1, items = items } })
	end
end

local function handle_turn_start(state: any, cx: any, pane: number): ()
	local track = tern.kv.get("agent.track." .. tostring(pane))
	if type(track) ~= "table" then
		return
	end
	local existing_active = state.active_turns[pane]
	if existing_active and tostring(existing_active.sessionId or "") == tostring(track.sessionId or "") then
		return
	end
	if existing_active then
		store.remove_snapshot(existing_active.ws_id, pane)
	end
	local ws_id = tostring(track.wsId or "")
	if ws_id == "" then
		return
	end
	local entry = store.find_workspace(ws_id)
	if not entry then
		return
	end
	local root = entry.root
	local kind = tostring(track.kind or "")
	local target_id = tostring(track.targetId or "")
	local target = resolve_turn_target(ws_id, kind, target_id)
	if kind == "main" then
		backup_before_main(ws_id)
	end
	local snap_data = snapshot_mod.capture(snapshot_scope(ws_id, root, kind, target), platform)
	if type(snap_data.warnings) == "table" and #snap_data.warnings > 0 then
		toast(cx, "warning", "部分受保护文件未纳入回合快照", table.concat(snap_data.warnings, "；"))
	end
	local file_hash_before: string? = nil
	if target ~= "" then
		local abs = paths.join(root, target)
		if platform.exists(abs) then
			local content = platform.read_text(abs, 2 * 1024 * 1024)
			if content ~= nil then
				file_hash_before = platform.hash(content)
			end
		end
	end
	state.active_turns[pane] = {
		ws_id = ws_id,
		kind = kind,
		targetId = target_id,
		sessionId = tostring(track.sessionId or ""),
		target = target,
		title = tostring(track.title or ""),
		fileHashBefore = file_hash_before,
		snapshot = snap_data,
	}
	local saved, save_err = store.save_snapshot(ws_id, pane, snap_data)
	if not saved then
		toast(cx, "warning", "回合快照未能保存到磁盘", save_err)
	end
	pcall(function()
		cx:render()
	end)
end

local function handle_turn_end(state: any, cx: any, pane: number): ()
	local active = state.active_turns[pane]
	local result_key = "agent.result." .. tostring(pane)
	local result = tern.kv.get(result_key)
	local track = tern.kv.get("agent.track." .. tostring(pane))
	if
		active
		and type(track) == "table"
		and tostring(track.sessionId or "") ~= ""
		and tostring(track.sessionId or "") ~= tostring(active.sessionId or "")
	then
		store.remove_snapshot(active.ws_id, pane)
		state.active_turns[pane] = nil
		active = nil
	end
	if not active and result == nil then
		return
	end
	if not active then
		-- The window half may reload while an agent turn is running; recover
		-- the turn from the persisted track so file/state sync still runs.
		if type(track) == "table" then
			local track_ws = tostring(track.wsId or "")
			local track_kind = tostring(track.kind or "")
			local track_target = tostring(track.targetId or "")
			if track_ws ~= "" and store.find_workspace(track_ws) then
				active = {
					ws_id = track_ws,
					kind = track_kind,
					targetId = track_target,
					sessionId = tostring(track.sessionId or ""),
					target = resolve_turn_target(track_ws, track_kind, track_target),
					title = tostring(track.title or ""),
					fileHashBefore = nil,
					snapshot = store.read_snapshot(track_ws, pane),
				}
			end
		end
	end
	if not active then
		if result ~= nil then
			tern.kv.set(result_key, nil)
		end
		return
	end
	local ws_id = active.ws_id
	local entry = store.find_workspace(ws_id)
	local root = if entry then entry.root else nil
	if root then
		restore_turn_snapshot(cx, ws_id, root, active)
		if active.kind == "setup" then
			merge_setup_turn(state, cx, active)
		elseif active.kind == "main" then
			merge_main_turn(state, cx, active, tostring(result and result.lastUser or ""))
		elseif active.kind == "lesson" then
			merge_lesson_turn(state, cx, active)
		elseif active.kind == "note" then
			merge_note_turn(state, cx, active)
		elseif active.kind == "tutor" then
			merge_tutor_turn(state, cx, active)
		end
	end
	-- Save the last assistant reply for packet continuity (bounded to 1500 chars).
	if active.sessionId ~= "" then
		local existing = store.get_session(ws_id, active.sessionId)
		local rec = existing or {
			id = active.sessionId,
			kind = active.kind,
			targetId = active.targetId,
			title = active.title or "",
			updatedAt = now_ms(),
			lastAssistant = "",
		}
		local reply = paths.utf8_truncate(tostring(result and result.lastAssistant or ""), store.MAX_LAST_ASSISTANT)
		if reply ~= "" then
			rec.lastAssistant = reply
			rec.updatedAt = now_ms()
			store.save_session(ws_id, rec)
		end
	end
	store.remove_snapshot(ws_id, pane)
	state.active_turns[pane] = nil
	-- Ack only after the merge succeeds so window poll can retry a lost event.
	if result ~= nil then
		tern.kv.set(result_key, nil)
	end
	if state.ws_id == ws_id then
		refresh_state(state, cx)
	end
	pcall(function()
		cx:render()
	end)
end

-- ------------------------------------------------------------- clean/reset --

local function measure_path_list(ws_id: string, root: string, rels: { string }): { any }
	local listing = {}
	for _, rel in ipairs(rels) do
		local abs: string? = nil
		if rel == "@state" then
			abs = store.workspace_data_dir(ws_id)
		elseif string.sub(rel, 1, 7) == "@state/" then
			abs = store.state_path(ws_id, string.sub(rel, 8))
		else
			abs = paths.resolve_inside(root, rel, is_windows)
		end
		if abs and platform.exists(abs) then
			if platform.is_dir(abs) then
				local entries = platform.walk_entries(abs, 10000)
				local files = {}
				for _, e in ipairs(entries) do
					if e.kind == "file" then
						table.insert(files, { path = e.rel, bytes = e.bytes })
					end
				end
				table.insert(listing, { rel = rel, kind = "dir", entries = files })
			else
				local content = platform.read_text(abs, 2 * 1024 * 1024) or ""
				table.insert(listing, { rel = rel, kind = "file", bytes = #content })
			end
		end
	end
	return clean.measure(listing)
end

local function measure_clean_rows(snap: any): { any }
	local ws_id = snap.workspace.id
	local root = snap.workspace.root
	local out = {}
	for _, row in ipairs(clean.rows()) do
		local measured = measure_path_list(ws_id, root, row.paths)
		local files = 0
		local bytes = 0
		for _, m in ipairs(measured) do
			files += m.files or 0
			bytes += m.bytes or 0
		end
		table.insert(out, {
			key = row.key,
			label = row.label,
			hint = row.hint,
			paths = row.paths,
			default = row.default,
			measure = { files = files, bytes = bytes, exists = #measured > 0 },
		})
	end
	return out
end

local function measure_reset_rows(snap: any): { any }
	local ws_id = snap.workspace.id
	local root = snap.workspace.root
	local out = {}
	for _, rel in ipairs(clean.reset_paths()) do
		local measured = measure_path_list(ws_id, root, { rel })
		for _, m in ipairs(measured) do
			table.insert(out, {
				rel = rel,
				kind = m.kind,
				files = m.files,
				bytes = m.bytes,
			})
		end
	end
	return out
end

local function open_clean_overlay(state: any, cx: any): ()
	local snap = state.snap
	if not snap then
		return
	end
	local rows = measure_clean_rows(snap)
	local selected: { [string]: boolean } = {}
	for _, row in ipairs(rows) do
		selected[row.key] = row.default == true and (row.measure and row.measure.exists or false)
	end
	open_overlay(state, cx, "clean", { rows = rows, selected = selected }, {}, nil)
end

local function open_reset_overlay(state: any, cx: any): ()
	local snap = state.snap
	if not snap then
		return
	end
	open_overlay(state, cx, "reset", {
		rows = measure_reset_rows(snap),
		keep = table.concat(clean.keep_on_reset(), "、"),
	}, {}, nil)
end

local function execute_clean(state: any, cx: any, keys: { string }, target: any): ()
	local ws_id = tostring(target.ws_id or "")
	local root = tostring(target.root or "")
	local name = tostring(target.name or "")
	if ws_id == "" or root == "" then
		return
	end
	local rows = clean.rows_for(keys)
	local state_selected = false
	for _, row in ipairs(rows) do
		if row.remove_workspace then
			store.remove_workspace(ws_id)
			state_selected = true
		else
			for _, rel in ipairs(row.paths or {}) do
				local abs, _ = paths.resolve_inside(root, rel, is_windows)
				if abs then
					platform.remove(abs)
				end
			end
		end
	end
	if state_selected then
		if state.ws_id == ws_id then
			local previous = nil
			if state.manager_target_ws then
				previous = state.manager_return_ws
				state.manager_target_ws = nil
				state.manager_return_ws = nil
			end
			state.ws_id = previous
			state.snap = nil
			state.lesson_id = nil
			state.note_id = nil
			state.browser_pane = nil
			state.tab = "overview"
			state.overlay = nil
			state.form = overlay_form.empty()
			state.registry = store.list_workspaces()
			refresh_state(state, cx)
		else
			state.registry = store.list_workspaces()
		end
		toast(cx, "success", "已删除 .workbench 状态并移除工作区登记", "其余学习文件保留")
		return
	end
	local key_set: { [string]: boolean } = {}
	for _, key in ipairs(keys) do
		key_set[key] = true
	end
	if key_set["lessons"] then
		local meta = store.read_workspace_meta_checked(ws_id)
		local topic = if meta.topic ~= "" then meta.topic else name
		local collection = store.read_curricula(ws_id, topic).collection
		local changed = false
		for _, lesson in ipairs(curriculum.all_collection_lessons(collection)) do
			local missing = lesson.file == "" or not lesson_file_exists(root, lesson)
			if missing and (lesson.file ~= "" or lesson.status ~= "planned") then
				lesson.file = ""
				lesson.status = "planned"
				changed = true
			end
		end
		if changed then
			save_curricula(cx, ws_id, collection, "清理后课纲状态写入失败")
			write_curricula_md(root, collection)
		end
	end
	if state.ws_id == ws_id then
		close_overlay(state, cx)
		refresh_state(state, cx)
	end
	toast(cx, "success", "已清理所选产物")
end

local function execute_reset(state: any, cx: any, target: any): ()
	local ws_id = tostring(target.ws_id or "")
	local root = tostring(target.root or "")
	local name = tostring(target.name or "")
	if ws_id == "" or root == "" then
		return
	end
	for _, rel in ipairs(clean.reset_paths()) do
		local abs: string? = nil
		if string.sub(rel, 1, 7) == "@state/" then
			abs = store.state_path(ws_id, string.sub(rel, 8))
		else
			abs = paths.resolve_inside(root, rel, is_windows)
		end
		if abs then
			platform.remove(abs)
		end
	end
	local meta_outcome = store.update_workspace_meta(ws_id, { op = "reset", now = now_ms() })
	local meta = if meta_outcome.ok and type(meta_outcome.value) == "table"
		then meta_outcome.value
		else store.read_workspace_meta_checked(ws_id)
	store.ensure_state_files(ws_id)
	local topic = if meta.topic ~= "" then meta.topic else name
	local ok_curricula, err_curricula = store.write_curricula(ws_id, store.empty_collection(topic))
	local ok_annotations, err_annotations = store.write_annotations(ws_id, { schemaVersion = 1, items = {} })
	-- Reset clears session records, so in-flight notes can no longer finish.
	local notes_outcome = store.update_notes(ws_id, { op = "fail_running", now = now_ms() })
	store.clear_curriculum_pending(ws_id)
	store.clear_curriculum_draft(ws_id)
	store.clear_snapshots(ws_id)
	scaffold.ensure_scaffold(root, topic, ws_id)
	if state.ws_id == ws_id then
		state.tab = "overview"
		state.lesson_id = nil
		state.note_id = nil
		state.browser_pane = nil
		close_overlay(state, cx)
		refresh_state(state, cx)
	end
	if not ok_curricula or not ok_annotations or not notes_outcome.ok then
		toast(
			cx,
			"error",
			"工作台已清理文件，但部分状态写入失败",
			tostring(err_curricula or err_annotations or notes_outcome.error or "")
		)
		return
	end
	toast(cx, "success", "工作台已重置；保留 " .. table.concat(clean.keep_on_reset(), "、"))
end

local function begin_clean(state: any, cx: any, keys: { string }): ()
	local clean_keys = clean.clean_keys(keys)
	if #clean_keys == 0 then
		toast(cx, "warning", "先勾选要清理的产物")
		return
	end
	local snap = state.snap
	if not snap then
		return
	end
	local target = { ws_id = snap.workspace.id, root = snap.workspace.root, name = snap.workspace.name }
	state.continuation = function()
		execute_clean(state, cx, clean_keys, target)
	end
	close_overlay(state, cx, true, true)
	if not send_action(state, cx, "stop_workspace_agents", { ws_id = target.ws_id }) then
		state.continuation = nil
		leave_manager_target(state, cx)
	end
end

local function begin_reset(state: any, cx: any): ()
	local snap = state.snap
	if not snap then
		return
	end
	local target = { ws_id = snap.workspace.id, root = snap.workspace.root, name = snap.workspace.name }
	state.continuation = function()
		execute_reset(state, cx, target)
	end
	close_overlay(state, cx, true, true)
	if not send_action(state, cx, "stop_workspace_agents", { ws_id = target.ws_id }) then
		state.continuation = nil
		leave_manager_target(state, cx)
	end
end

-- -------------------------------------------------------------- directory --

local function list_subdirs(path_text: string): { any }
	local clean_path = paths.clean_root(paths.to_posix(path_text))
	local entries = {}
	if platform.is_dir(clean_path) then
		for _, name in ipairs(platform.list(clean_path)) do
			if name ~= "" then
				local abs = if string.sub(clean_path, -1) == "/" then clean_path .. name else clean_path .. "/" .. name
				if platform.is_dir(abs) then
					table.insert(entries, { name = name, path = abs })
				end
			end
		end
	end
	return entries
end

local function validate_overlay_path(state: any): ()
	if not state.overlay then
		return
	end
	local kind = tostring(state.overlay.kind or "")
	if kind ~= "new" and kind ~= "import" then
		return
	end
	local path_text = field_text(state, "path")
	local valid: string? = nil
	local err: string? = nil
	if path_text == "" then
		err = "请输入目录路径"
	else
		valid, err = scaffold.validate_root(path_text)
	end
	state.overlay.data.path_valid = valid
	state.overlay.data.path_error = err
end

local function open_dir_overlay(state: any, cx: any, mode: string): ()
	local home = platform.home()
	local entries = list_subdirs(home)
	local data = { mode = mode, path = home, entries = entries, roots = platform.platform_roots() }
	open_overlay(state, cx, mode, data, { path = { text = home, multi = false, placeholder = "学习目录绝对路径" } }, "path")
	validate_overlay_path(state)
end

local function dir_navigate(state: any, cx: any, path_text: string): ()
	if not state.overlay then
		return
	end
	local clean_path = paths.clean_root(paths.to_posix(trim(path_text)))
	state.overlay.data.path = clean_path
	state.overlay.data.entries = list_subdirs(clean_path)
	overlay_form.set_text(state.form, "path", clean_path)
	validate_overlay_path(state)
end

-- --------------------------------------------------------------- notes ops --

local function rename_note(state: any, cx: any): ()
	local snap = state.snap
	local note = find_note_in(snap.notes_store, state.note_id)
	if not note then
		return
	end
	local title = field_text(state, "title")
	if title == "" then
		toast(cx, "warning", "标题不能为空")
		return
	end
	local abs = note_abs(snap.workspace.root, note.path)
	if not abs then
		toast(cx, "error", "笔记路径无效，未修改")
		return
	end
	local outcome = store.update_notes(snap.workspace.id, {
		op = "rename",
		id = note.id,
		title = title,
		now = now_ms(),
	})
	if not outcome.ok then
		if outcome.error ~= "note_missing" then
			toast(cx, "error", "笔记状态读取失败，未覆盖原文件", tostring(outcome.error or ""))
		end
		return
	end
	local raw = platform.read_text(abs, 512 * 1024)
	if raw then
		local nl = string.find(raw, "\n", 1, true)
		local first = if nl then string.sub(raw, 1, nl - 1) else raw
		if string.sub(first, 1, 2) == "# " then
			local rest = if nl then string.sub(raw, nl) else ""
			local wok, werr = platform.write_text(abs, "# " .. title .. rest)
			if not wok then
				toast(cx, "error", "笔记文件写入失败", tostring(werr or ""))
			end
		end
	end
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已改标题")
end

local function save_note_tags(state: any, cx: any): ()
	local snap = state.snap
	local note = find_note_in(snap.notes_store, state.note_id)
	if not note then
		return
	end
	local raw = field_text(state, "tags")
	local parts = {}
	local norm = string.gsub(raw, "，", ",")
	norm = string.gsub(norm, "、", ",")
	for part in string.gmatch(norm, "[^,]+") do
		table.insert(parts, trim(part))
	end
	local outcome = store.update_notes(snap.workspace.id, {
		op = "set_tags",
		id = note.id,
		tags = parts,
		now = now_ms(),
	})
	if not outcome.ok then
		if outcome.error ~= "note_missing" then
			toast(cx, "error", "笔记状态读取失败，未覆盖原文件", tostring(outcome.error or ""))
		end
		return
	end
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已更新标签")
end

local function delete_note(state: any, cx: any, note_id: string): ()
	local snap = state.snap
	if not snap then
		return
	end
	local note = find_note_in(snap.notes_store, note_id)
	local target = if note then tostring(note.path or "") else ""
	if target ~= "" then
		local abs = note_abs(snap.workspace.root, target)
		if abs and platform.exists(abs) and not platform.remove(abs) then
			toast(cx, "error", "笔记文件删除失败，未修改索引")
			return
		end
	end
	local outcome = store.update_notes(snap.workspace.id, { op = "delete", id = note_id })
	if not outcome.ok then
		toast(cx, "error", "笔记状态读取失败，未覆盖原文件", tostring(outcome.error or ""))
		return
	end
	if state.note_id == note_id then
		state.note_id = nil
	end
	if state.overlay and state.overlay.kind == "note_detail" then
		close_overlay(state, cx, false)
	end
	refresh_state(state, cx)
	toast(cx, "success", "已删除笔记")
end

-- ------------------------------------------------------------- teacher ops --

local function teacher_save(state: any, cx: any): ()
	local snap = state.snap
	local data = state.overlay and state.overlay.data or {}
	local outcome = store.update_teacher(snap.workspace.id, {
		op = "save",
		id = tostring(data.id or ""),
		name = field_text(state, "name"),
		prompt = field_text(state, "prompt"),
		now = now_ms(),
		rand = math.random(),
	})
	if not outcome.ok then
		local err = tostring(outcome.error or "")
		if err == "empty_prompt" then
			toast(cx, "warning", "提示词不能为空")
		elseif err == "style_missing" then
			toast(cx, "warning", "自定义风格不存在")
		elseif err == "too_many" then
			toast(cx, "warning", "自定义风格最多 12 个")
		else
			toast(cx, "error", "老师风格状态读取失败，未覆盖原文件", err)
		end
		return
	end
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已保存老师风格")
end

local function teacher_delete(state: any, cx: any, id: string): ()
	local snap = state.snap
	local outcome = store.update_teacher(snap.workspace.id, { op = "delete", id = id })
	if not outcome.ok then
		toast(cx, "error", "老师风格状态读取失败，未覆盖原文件", tostring(outcome.error or ""))
		return
	end
	refresh_state(state, cx)
	toast(cx, "success", "已删除自定义风格")
end

local function note_template_save(state: any, cx: any): ()
	local snap = state.snap
	local data = state.overlay and state.overlay.data or {}
	local outcome = store.update_templates(snap.workspace.id, {
		op = "save",
		id = tostring(data.id or ""),
		name = field_text(state, "name"),
		summary = field_text(state, "summary"),
		prompt = field_text(state, "prompt"),
		now = now_ms(),
		rand = math.random(),
	})
	if not outcome.ok then
		local err = tostring(outcome.error or "")
		if err == "empty_prompt" then
			toast(cx, "warning", "模板提示词不能为空")
		elseif err == "template_missing" then
			toast(cx, "warning", "自定义模板不存在")
		elseif err == "too_many" then
			toast(cx, "warning", "自定义笔记模板最多 12 个")
		else
			toast(cx, "error", "笔记模板状态读取失败，未覆盖原文件", err)
		end
		return
	end
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已保存笔记模板")
end

local function note_template_delete(state: any, cx: any, id: string): ()
	local snap = state.snap
	local outcome = store.update_templates(snap.workspace.id, { op = "delete", id = id })
	if not outcome.ok then
		toast(cx, "error", "笔记模板状态读取失败，未覆盖原文件", tostring(outcome.error or ""))
		return
	end
	refresh_state(state, cx)
	toast(cx, "success", "已删除自定义笔记模板")
end

-- ----------------------------------------------------------- action handler --

local function split_value(value: string): { string }
	local out = {}
	for part in string.gmatch(tostring(value or ""), "[^|]+") do
		table.insert(out, part)
	end
	return out
end

local handle_bus_refresh: any = nil

local COMMANDS = command_registry.new()

local function register_command(act: string, spec: any): ()
	command_registry.register(COMMANDS, act, spec)
end

local function open_confirm(state: any, cx: any, spec: any): ()
	open_overlay(state, cx, "confirm", command_registry.confirm_payload(spec), {}, nil)
end

local function command_context(state: any, cx: any, act: string, value: string, descriptor: any): any
	return {
		state = state,
		cx = cx,
		snap = state.snap,
		act = act,
		value = value,
		command = descriptor,
		toast = function(level: string, text: string, sub: string?)
			toast(cx, level, text, sub)
		end,
		refresh = function(): boolean
			return refresh_state(state, cx)
		end,
		confirm = function(spec: any)
			open_confirm(state, cx, spec)
		end,
	}
end

local function execute_command(state: any, cx: any, act: string, value: string, descriptor: any): ()
	local blocked = command_registry.precondition(descriptor, state.snap ~= nil, function()
		return action_blocked(state, cx)
	end)
	if blocked then
		return
	end
	descriptor.run(command_context(state, cx, act, value, descriptor))
end

local function run_command(state: any, act: string, value: string, cx: any): ()
	local descriptor = command_registry.get(COMMANDS, act)
	if not descriptor then
		toast(cx, "info", "未识别的操作：" .. tostring(act))
		return
	end
	execute_command(state, cx, act, value, descriptor)
end

register_command("close", {
	needs_snapshot = false,
	run = function(ctx: any)
		close_overlay(ctx.state, ctx.cx)
	end,
})
register_command("close_overlay", {
	needs_snapshot = false,
	run = function(ctx: any)
		close_overlay(ctx.state, ctx.cx)
	end,
})
register_command("new_ws", {
	needs_snapshot = false,
	run = function(ctx: any)
		open_dir_overlay(ctx.state, ctx.cx, "new")
	end,
})
register_command("import_ws", {
	needs_snapshot = false,
	run = function(ctx: any)
		open_dir_overlay(ctx.state, ctx.cx, "import")
	end,
})
register_command("manager", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		state.registry = store.list_workspaces()
		open_overlay(state, cx, "manager", {}, {}, nil)
	end,
})
register_command("open_ws", {
	needs_snapshot = false,
	needs_idle = true,
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		state.ws_id = value
		state.snap = nil
		state.lesson_id = nil
		state.note_id = nil
		state.tab = "overview"
		if refresh_state(state, cx) then
			store.clear_snapshots(value)
			close_overlay(state, cx)
		end
	end,
})
register_command("manager_open", {
	needs_snapshot = false,
	needs_idle = true,
	run = function(ctx: any)
		run_command(ctx.state, "open_ws", ctx.value, ctx.cx)
	end,
})
register_command("switch_ws", {
	needs_snapshot = false,
	needs_idle = true,
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		state.ws_id = nil
		state.snap = nil
		state.lesson_id = nil
		state.note_id = nil
		state.browser_pane = nil
		state.tab = "overview"
		state.registry = store.list_workspaces()
		publish_widget(nil)
		close_overlay(state, cx)
	end,
})
register_command("refresh", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		if handle_bus_refresh then
			handle_bus_refresh(state, cx)
		end
		if refresh_state(state, cx) then
			if state.snap and state.snap.curriculum_error then
				toast(cx, "warning", "课纲状态读取失败", state.snap.curriculum_error)
			end
			toast(cx, "info", "已读取最新状态")
		end
	end,
})
register_command("dir_read", {
	needs_snapshot = false,
	run = function(ctx: any)
		dir_navigate(ctx.state, ctx.cx, field_text(ctx.state, "path"))
	end,
})
register_command("dir_parent", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		local path_text = field_text(state, "path")
		local parent = paths.parent(path_text)
		if parent then
			dir_navigate(state, cx, parent)
		else
			toast(cx, "info", "已经是最上层")
		end
	end,
})
register_command("dir_nav", {
	needs_snapshot = false,
	run = function(ctx: any)
		dir_navigate(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("do_create", {
	needs_snapshot = false,
	primary_of = "new",
	primary_check = function(state: any): boolean
		return scaffold.validate_root(field_text(state, "path")) ~= nil
	end,
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		local path_text = field_text(state, "path")
		local result, err = scaffold.create_workspace(path_text)
		if not result then
			local msg = if err == "home_not_allowed" then "不能把主目录当作学习目录"
				elseif err == "drive_root_not_allowed" then "不能把磁盘根目录当作学习目录"
				elseif err == "parent_not_found" then "目录不存在"
				else tostring(err)
			toast(cx, "warning", "无法打开学习目录", msg)
			return
		end
		state.ws_id = result.id
		state.lesson_id = nil
		state.note_id = nil
		state.tab = "overview"
		state.browser_pane = nil
		close_overlay(state, cx)
		refresh_state(state, cx)
		toast(cx, "success", if result.existing then "已打开已有工作区" else "学习工作台已创建", result.root)
	end,
})
register_command("do_import", {
	needs_snapshot = false,
	primary_of = "import",
	primary_check = function(state: any): boolean
		return scaffold.validate_root(field_text(state, "path")) ~= nil
	end,
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		local path_text = field_text(state, "path")
		local result, err = scaffold.import_workspace(path_text)
		if not result then
			local msg = if err == "home_not_allowed" then "不能把主目录当作学习目录"
				elseif err == "drive_root_not_allowed" then "不能把磁盘根目录当作学习目录"
				elseif err == "parent_not_found" then "目录不存在"
				else tostring(err)
			toast(cx, "warning", "无法打开学习目录", msg)
			return
		end
		state.ws_id = result.id
		state.lesson_id = nil
		state.note_id = nil
		state.tab = "overview"
		state.browser_pane = nil
		close_overlay(state, cx)
		refresh_state(state, cx)
		toast(cx, "success", if result.existing then "已打开已有工作区" else "学习工作台已创建", result.root)
	end,
})
register_command("remove_ws_dialog", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		local name = value
		for _, ws in ipairs(state.registry or {}) do
			if ws.id == value then
				name = ws.name or ws.root
				break
			end
		end
		open_confirm(state, cx, {
			title = "移除工作区",
			body = "只移除「" .. tostring(name) .. "」在列表里的登记；学习目录（含 .workbench 状态）保留，可重新导入恢复。",
			confirm_label = "移除",
			danger = true,
			act = "remove_ws",
			value = value,
		})
	end,
})
register_command("remove_ws", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		store.forget_workspace(value)
		state.registry = store.list_workspaces()
		if state.ws_id == value then
			state.ws_id = nil
			state.snap = nil
			state.lesson_id = nil
			state.note_id = nil
			state.browser_pane = nil
			state.tab = "overview"
		end
		close_overlay(state, cx)
		open_overlay(state, cx, "manager", {}, {}, nil)
		publish_widget(state.snap)
		toast(cx, "success", "已移除工作区（学习目录保留）")
	end,
})
register_command("manager_register", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		local target = nil
		for _, ws in ipairs(state.registry or {}) do
			if ws.id == value then
				target = ws
				break
			end
		end
		if target and platform.is_dir(target.root) then
			store.bind_workspace(target.id, target.root)
			store.migrate_workspace(target.id, target.root)
			local meta = store.read_workspace_meta_checked(target.id)
			local topic = trim(tostring(meta.topic or ""))
			local name = if topic ~= "" then topic else target.name
			store.register_workspace(target.root, name, true)
			state.registry = store.list_workspaces()
			toast(cx, "success", "已刷新登记", name)
		else
			toast(cx, "warning", "目录不存在，无法刷新登记")
		end
		if state.overlay and state.overlay.kind == "manager" then
			open_overlay(state, cx, "manager", {}, {}, nil)
		end
	end,
})
register_command("manager_clean", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		local previous_ws = state.ws_id
		state.manager_return_ws = previous_ws
		state.manager_target_ws = value
		state.ws_id = value
		if refresh_state(state, cx) then
			open_clean_overlay(state, cx)
		else
			state.manager_return_ws = nil
			state.manager_target_ws = nil
			state.ws_id = previous_ws
			refresh_state(state, cx)
			toast(cx, "warning", "无法读取该工作区状态，未执行清理或重置")
		end
	end,
})
register_command("manager_reset", {
	needs_snapshot = false,
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		local previous_ws = state.ws_id
		state.manager_return_ws = previous_ws
		state.manager_target_ws = value
		state.ws_id = value
		if refresh_state(state, cx) then
			open_reset_overlay(state, cx)
		else
			state.manager_return_ws = nil
			state.manager_target_ws = nil
			state.ws_id = previous_ws
			refresh_state(state, cx)
			toast(cx, "warning", "无法读取该工作区状态，未执行清理或重置")
		end
	end,
})
register_command("confirm_yes", {
	needs_snapshot = false,
	primary_of = "confirm",
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		if not state.overlay or state.overlay.kind ~= "confirm" then
			return
		end
		local descriptor, target_act, pending_value = command_registry.confirm_target(COMMANDS, state.overlay)
		local keep_manager = state.manager_target_ws ~= nil and descriptor ~= nil and descriptor.keep_manager == true
		close_overlay(state, cx, true, keep_manager)
		if descriptor then
			execute_command(state, cx, target_act, pending_value, descriptor)
		elseif target_act ~= "" then
			run_command(state, target_act, pending_value, cx)
		end
	end,
})
register_command("open_setup", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local has_lessons = #all_lessons(snap.curriculum) > 0
		local has_setup = tostring(snap.meta.setupSessionId or "") ~= ""
		if snap.workspace.configured or has_setup or has_lessons then
			open_confirm(state, cx, {
				title = "继续向配置会话注入提示词",
				body = "当前工作区已完成配置或已有课纲。继续向配置会话注入提示词可能修改 MISSION.md、RESOURCES.md、GLOSSARY.md、NOTES.md 等已有前置配置。确定继续吗？",
				confirm_label = "继续注入",
				act = "open_setup_force",
			})
		else
			inject_setup_flow(state, cx)
		end
	end,
})
register_command("open_setup_force", {
	run = function(ctx: any)
		close_overlay(ctx.state, ctx.cx)
		inject_setup_flow(ctx.state, ctx.cx)
	end,
})
register_command("open_setup_agent", {
	run = function(ctx: any)
		open_setup_agent_flow(ctx.state, ctx.cx)
	end,
})
register_command("open_main", {
	run = function(ctx: any)
		open_main_flow(ctx.state, ctx.cx)
	end,
})
register_command("main_seed", {
	run = function(ctx: any)
		inject_main_seed_flow(ctx.state, ctx.cx)
	end,
})
register_command("curriculum_new_dialog", {
	run = function(ctx: any)
		curriculum_open_new_dialog(ctx.state, ctx.cx)
	end,
})
register_command("curriculum_rewrite_dialog", {
	run = function(ctx: any)
		curriculum_open_rewrite_dialog(ctx.state, ctx.cx)
	end,
})
register_command("curriculum_res_toggle", {
	run = function(ctx: any)
		local state, value = ctx.state, ctx.value
		if state.overlay and state.overlay.kind == "curriculum_form" then
			local data = state.overlay.data
			local idx = tonumber(value)
			if idx then
				local selected = data.selected or {}
				data.selected = selected
				selected[idx] = not selected[idx]
			end
		end
	end,
})
register_command("curriculum_submit", {
	run = function(ctx: any)
		curriculum_submit(ctx.state, ctx.cx)
	end,
})
register_command("curriculum_adjust", {
	run = function(ctx: any)
		curriculum_adjust(ctx.state, ctx.cx)
	end,
})
register_command("curriculum_edit_dialog", {
	run = function(ctx: any)
		curriculum_edit_dialog(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("curriculum_edit_save", {
	run = function(ctx: any)
		curriculum_edit_save(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("curriculum_select", {
	run = function(ctx: any)
		curriculum_select(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("curriculum_pending_cancel", {
	run = function(ctx: any)
		curriculum_pending_cancel(ctx.state, ctx.cx)
	end,
})
register_command("curriculum_view", {
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		local target = curriculum.find_curriculum(collection_view(state), value)
		if not target then
			toast(cx, "warning", "课纲不存在")
		else
			open_overlay(state, cx, "curriculum_detail", { curriculumId = tostring(target.id or "") }, {}, nil)
		end
	end,
})
register_command("curriculum_delete_dialog", {
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		local target = curriculum.find_curriculum(collection_view(state), value)
		if not target then
			toast(cx, "warning", "课纲不存在")
			return
		end
		open_confirm(state, cx, {
			title = "删除课纲",
			body = "将删除课纲《"
				.. tostring(target.name or "")
				.. "》的记录、课程文件、视图、课程会话与这些课程上的批注，并从相关笔记中移除已删课程引用；保留独立笔记与学习记录。此操作不可撤销。",
			confirm_label = "删除",
			danger = true,
			act = "curriculum_delete_execute",
			value = value,
		})
	end,
})
register_command("curriculum_delete_execute", {
	needs_idle = true,
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		local id = ctx.value
		local ws_id = state.ws_id
		state.continuation = function()
			execute_curriculum_delete(state, cx, id, ws_id)
		end
		if not send_action(state, cx, "stop_workspace_agents", { ws_id = ws_id }) then
			state.continuation = nil
		end
	end,
})
register_command("open_rules", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local text = store.read_rules(snap.workspace.id)
		if text == "" then
			text = rules_domain.build(
				store.state_path(snap.workspace.id, "curriculum.draft.json"),
				store.state_path(snap.workspace.id, "curricula.json"),
				platform.writer_tool_path()
			)
		end
		open_overlay(state, cx, "rules", { text = text }, {}, nil)
	end,
})
register_command("clean_dialog", {
	run = function(ctx: any)
		open_clean_overlay(ctx.state, ctx.cx)
	end,
})
register_command("reset_dialog", {
	run = function(ctx: any)
		open_reset_overlay(ctx.state, ctx.cx)
	end,
})
register_command("toggle_clean", {
	run = function(ctx: any)
		local state, value = ctx.state, ctx.value
		if state.overlay and state.overlay.kind == "clean" then
			local selected = state.overlay.data.selected
			selected[value] = not selected[value]
		end
	end,
})
register_command("clean_confirm", {
	primary_of = "clean",
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		if not state.overlay or state.overlay.kind ~= "clean" then
			return
		end
		local keys = {}
		for key, on in pairs(state.overlay.data.selected or {}) do
			if on then
				table.insert(keys, key)
			end
		end
		if #keys == 0 then
			toast(cx, "warning", "先勾选要清理的产物")
			return
		end
		table.sort(keys)
		local row_by_key = {}
		for _, row in ipairs(clean.rows_for(keys)) do
			row_by_key[row.key] = row
		end
		local labels = {}
		for _, key in ipairs(keys) do
			local row = row_by_key[key]
			if row then
				table.insert(labels, tostring(row.label) .. "（" .. tostring(row.hint or "") .. "）")
			else
				table.insert(labels, key)
			end
		end
		open_confirm(state, cx, {
			title = "确认清理产物",
			body = "将删除已勾选的产物：" .. table.concat(labels, "、") .. "。删除后不可恢复；未勾选的学习文件保留。",
			confirm_label = "确认清理",
			danger = true,
			act = "clean_execute",
			value = table.concat(keys, ","),
		})
	end,
})
register_command("clean_execute", {
	keep_manager = true,
	run = function(ctx: any)
		local keys = {}
		for item in string.gmatch(tostring(ctx.value or ""), "([^,]+)") do
			table.insert(keys, item)
		end
		begin_clean(ctx.state, ctx.cx, keys)
	end,
})
register_command("reset_confirm", {
	primary_of = "reset",
	run = function(ctx: any)
		open_confirm(ctx.state, ctx.cx, {
			title = "确认重置工作台",
			body = "将删除课纲状态与备份、课程文件、学习记录、批注和课程会话；保留 "
				.. table.concat(clean.keep_on_reset(), "、")
				.. "。此操作不可撤销。",
			confirm_label = "确认重置",
			danger = true,
			act = "reset_execute",
		})
	end,
})
register_command("reset_execute", {
	keep_manager = true,
	run = function(ctx: any)
		begin_reset(ctx.state, ctx.cx)
	end,
})
register_command("lesson", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		state.lesson_id = value
		state.tab = "overview"
		refresh_lesson_links(state)
		local _, picked = find_lesson_any(snap, value)
		if picked then
			open_overlay(state, cx, "lesson_detail", { lessonId = picked.id }, {}, nil)
		end
	end,
})
local function lesson_for_course_open(snap: any, value: string): (any?, any?)
	local owner, lesson = find_lesson_any(snap, value)
	if not lesson or not lesson_file_exists(snap.workspace.root, lesson) then
		return nil, nil
	end
	return owner, lesson
end

local function launch_course_in_tern(state: any, cx: any, value: string): ()
	local snap = state.snap
	local owner, lesson = lesson_for_course_open(snap, value)
	if not lesson then
		toast(cx, "warning", "先生成这一课的课程文件")
		return
	end
	local link_targets = view_link_map(snap)
	build_linked_views(snap, link_targets, tostring(lesson.id or ""))
	local view_path, _, err = build_lesson_view(snap, owner, lesson, link_targets)
	if not view_path then
		toast(cx, "error", "生成课程视图失败", err)
		return
	end
	close_overlay(state, cx)
	send_action(state, cx, "open_lesson", {
		root = snap.workspace.root,
		view_path = view_path,
		lesson_id = lesson.id,
	})
end

local function launch_course_in_browser(state: any, cx: any, value: string): ()
	local snap = state.snap
	local _, lesson = lesson_for_course_open(snap, value)
	if not lesson then
		toast(cx, "warning", "先生成这一课的课程文件")
		return
	end
	local abs = resolve_lesson_file(snap.workspace.root, lesson.file)
	if not abs then
		toast(cx, "error", "生成课程视图失败", "invalid_file")
		return
	end
	close_overlay(state, cx)
	send_action(state, cx, "open_lesson_external", {
		root = snap.workspace.root,
		view_path = abs,
		lesson_id = lesson.id,
	})
end

register_command("open_course", {
	needs_idle = true,
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local _, lesson = lesson_for_course_open(snap, value)
		if not lesson then
			toast(cx, "warning", "先生成这一课的课程文件")
			return
		end
		open_overlay(state, cx, "course_open", { lessonId = lesson.id }, {}, nil)
	end,
})
register_command("open_course_tern", {
	needs_idle = true,
	run = function(ctx: any)
		launch_course_in_tern(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("open_course_browser", {
	needs_idle = true,
	run = function(ctx: any)
		launch_course_in_browser(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("lesson_open", {
	run = function(ctx: any)
		open_lesson_session_flow(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("lesson_seed", {
	run = function(ctx: any)
		inject_lesson_flow(ctx.state, ctx.cx, ctx.value, "seed")
	end,
})
register_command("lesson_adjust", {
	run = function(ctx: any)
		inject_lesson_flow(ctx.state, ctx.cx, ctx.value, "adjust")
	end,
})
register_command("lesson_rewrite_dialog", {
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		open_confirm(state, cx, {
			title = "整节重写",
			body = "让这一课的老师整节重写当前的课程文件；会覆盖同一个文件，其他课不受影响。",
			confirm_label = "整节重写",
			danger = true,
			act = "lesson_rewrite",
			value = value,
		})
	end,
})
register_command("lesson_rewrite", {
	run = function(ctx: any)
		inject_lesson_flow(ctx.state, ctx.cx, ctx.value, "rewrite")
	end,
})
register_command("lesson_renew", {
	run = function(ctx: any)
		inject_lesson_flow(ctx.state, ctx.cx, ctx.value, "renew")
	end,
})
register_command("toggle_done", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local _, lesson = find_lesson_any(snap, value)
		if not lesson then
			return
		end
		if lesson.status == "active" then
			lesson.status = "done"
		elseif lesson.status == "done" then
			lesson.status = "active"
		else
			toast(cx, "info", "先开始这一课，再标记状态")
			return
		end
		local ok, werr = store.write_curricula(snap.workspace.id, snap.collection)
		if not ok then
			refresh_state(state, cx)
			toast(cx, "error", "状态保存失败", tostring(werr or ""))
			return
		end
		write_curricula_md(snap.workspace.root, snap.collection)
		refresh_state(state, cx)
	end,
})
register_command("anno_new", {
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		state.lesson_id = value
		open_annotate_overlay(state, cx, value, nil, "", "")
	end,
})
register_command("anno_pick", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		state.lesson_id = value
		local _, lesson = find_lesson_any(snap, value)
		if not lesson or not lesson_file_exists(snap.workspace.root, lesson) then
			toast(cx, "warning", "先生成并打开这一课")
			return
		end
		local view_path = store.view_path(snap.workspace.id, view_file_name(lesson.id))
		if not platform.exists(view_path) then
			toast(cx, "warning", "先打开课程，再选择段落")
			return
		end
		send_action(state, cx, "pick_annotation", { view_path = view_path, lesson_id = lesson.id })
	end,
})
register_command("anno_edit", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local found = nil
		for _, item in ipairs(snap.annotations or {}) do
			if item.id == value then
				found = item
				break
			end
		end
		if not found then
			return
		end
		open_annotate_overlay(state, cx, found.lessonId, found.id, tostring(found.quote or ""), tostring(found.note or ""))
	end,
})
register_command("anno_delete", {
	run = function(ctx: any)
		open_confirm(ctx.state, ctx.cx, {
			title = "删除批注",
			body = "删除后无法恢复。已生成的笔记不受影响。",
			confirm_label = "删除",
			danger = true,
			act = "del_anno",
			value = ctx.value,
		})
	end,
})
register_command("del_anno", {
	run = function(ctx: any)
		delete_annotation(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("anno_save", {
	primary_of = "annotate",
	primary_check = function(state: any): boolean
		return field_text(state, "note") ~= ""
	end,
	run = function(ctx: any)
		save_annotation(ctx.state, ctx.cx)
	end,
})
register_command("open_code_link", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local parts = split_value(value)
		local lesson_id = parts[1] or ""
		local idx = tonumber(parts[2] or "") or 0
		local _, lesson = find_lesson_any(snap, lesson_id)
		if not lesson or not lesson_file_exists(snap.workspace.root, lesson) then
			return
		end
		local abs = resolve_lesson_file(snap.workspace.root, lesson.file)
		if not abs then
			return
		end
		local html = platform.read_text(abs, 2 * 1024 * 1024)
		if not html then
			return
		end
		local found = links.parse(html, lesson.file)
		local link = found[idx]
		if link then
			send_action(state, cx, "open_doc", {
				root = snap.workspace.root,
				rel = link.rel,
				line = link.line,
				end_line = link.endLine,
			})
		end
	end,
})
register_command("note_new", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local lessons = {}
		for _, lesson in ipairs(all_lessons(snap.curriculum)) do
			if lesson_file_exists(snap.workspace.root, lesson) then
				table.insert(lessons, lesson)
			end
		end
		if #lessons == 0 then
			toast(cx, "warning", "还没有生成任何课程文件")
			return
		end
		local picked = {}
		for _, lesson in ipairs(lessons) do
			picked[lesson.id] = true
		end
		local nums = {}
		for _, lesson in ipairs(lessons) do
			table.insert(nums, tostring(lesson.no))
		end
		local title = "第 " .. table.concat(nums, "、") .. " 课笔记"
		open_overlay(state, cx, "note_pick", {
			picked = picked,
			template = note_templates.DEFAULT_NOTE_TEMPLATE,
		}, {
			title = { text = title, multi = false, placeholder = "笔记标题（必填）" },
			request = { text = "", multi = true, placeholder = "额外要求（可选）" },
		}, "title")
	end,
})
register_command("note_toggle", {
	run = function(ctx: any)
		local state, value = ctx.state, ctx.value
		if state.overlay and state.overlay.kind == "note_pick" then
			local picked = state.overlay.data.picked
			picked[value] = not picked[value]
		end
	end,
})
register_command("note_start", {
	primary_of = "note_pick",
	run = function(ctx: any)
		local state, cx = ctx.state, ctx.cx
		if not state.overlay or state.overlay.kind ~= "note_pick" then
			return
		end
		local data = state.overlay.data
		local lesson_ids = {}
		for id, on in pairs(data.picked or {}) do
			if on then
				table.insert(lesson_ids, id)
			end
		end
		start_note_job(state, cx, {
			lessonIds = lesson_ids,
			title = field_text(state, "title"),
			templateId = data.template,
			request = field_text(state, "request"),
		})
	end,
})
register_command("open_note", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local note = find_note_in(snap.notes_store, value)
		if note then
			state.note_id = note.id
			state.tab = "notes"
			load_note_body(state)
			open_overlay(state, cx, "note_detail", { noteId = note.id }, {}, nil)
		end
	end,
})
register_command("note_open", {
	needs_idle = true,
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local note = find_note_in(snap.notes_store, value)
		if not note then
			toast(cx, "warning", "笔记不存在")
			return
		end
		local sid = tostring(note.sessionId or "")
		if sid == "" then
			toast(cx, "warning", "尚未开始提炼")
			return
		end
		local ws_id = snap.workspace.id
		ensure_session_record(ws_id, sid, "note", tostring(note.id), "笔记 · " .. tostring(note.title or ""))
		send_open(state, cx, {
			root = snap.workspace.root,
			session_id = sid,
			ws_id = ws_id,
			kind = "note",
			target_id = tostring(note.id),
			title = "笔记 · " .. tostring(note.title or ""),
		})
	end,
})
register_command("note_sort_toggle", {
	run = function(ctx: any)
		local state = ctx.state
		state.note_sort = if state.note_sort == "asc" then "desc" else "asc"
	end,
})
register_command("anno_open", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local item = find_annotation_in(snap.annotations, value)
		if item then
			state.tab = "annotations"
			open_overlay(state, cx, "annotation_detail", { id = item.id }, {}, nil)
		end
	end,
})
register_command("note_doc", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local note = find_note_in(snap.notes_store, state.note_id)
		if note and note_abs(snap.workspace.root, note.path) then
			send_action(state, cx, "open_doc", { root = snap.workspace.root, rel = note.path })
		end
	end,
})
register_command("note_rename_dialog", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_overlay(state, cx, "note_rename", { noteId = note.id }, {
				title = { text = note.title or "", multi = false, placeholder = "笔记标题" },
			}, "title")
		end
	end,
})
register_command("note_rename_save", {
	primary_of = "note_rename",
	run = function(ctx: any)
		rename_note(ctx.state, ctx.cx)
	end,
})
register_command("note_tags_dialog", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_overlay(state, cx, "note_tags", { noteId = note.id }, {
				tags = { text = table.concat(note.tags or {}, ", "), multi = false, placeholder = "标签，逗号分隔" },
			}, "tags")
		end
	end,
})
register_command("note_tags_save", {
	primary_of = "note_tags",
	run = function(ctx: any)
		save_note_tags(ctx.state, ctx.cx)
	end,
})
register_command("note_regen", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			start_note_job(state, cx, {
				noteId = note.id,
				title = note.title,
				lessonIds = note.lessonIds,
				templateId = note.templateId,
				request = note.request or "",
			})
		end
	end,
})
register_command("note_regen_dialog", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_confirm(state, cx, {
				title = "重新生成笔记",
				body = "将用模板重新提炼「" .. tostring(note.title or "笔记") .. "」并写入现有笔记文件，当前正文可能被覆盖。",
				confirm_label = "重新生成",
				danger = true,
				act = "note_regen",
			})
		end
	end,
})
register_command("note_delete_dialog", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_confirm(state, cx, {
				title = "删除笔记",
				body = "删除笔记索引条目，并删除 notes/ 下对应的文件。",
				confirm_label = "删除",
				danger = true,
				act = "del_note",
				value = note.id,
			})
		end
	end,
})
register_command("del_note", {
	run = function(ctx: any)
		delete_note(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("open_tutor", {
	run = function(ctx: any)
		open_tutor_flow(ctx.state, ctx.cx)
	end,
})
register_command("inject_tutor_rules", {
	run = function(ctx: any)
		inject_tutor_rules_flow(ctx.state, ctx.cx)
	end,
})
register_command("ask_tutor_note", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local note = find_note_in(snap.notes_store, value)
		if not note then
			toast(cx, "warning", "笔记不存在")
			return
		end
		inject_tutor_handoff_flow(state, cx, prompts.tutor_note_context(prompt_ws(snap), note))
	end,
})
register_command("answer_open_detail", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local answer = find_answer_in(snap.answers_store, value)
		if answer then
			state.tab = "answers"
			open_overlay(state, cx, "answer_detail", { answerId = answer.id }, {}, nil)
		end
	end,
})
register_command("open_answer", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local answer = find_answer_in(snap.answers_store, value)
		if not answer then
			toast(cx, "warning", "答疑页面不存在")
			return
		end
		local abs = paths.join(snap.workspace.root, answer.path)
		if platform.exists(abs) then
			send_action(state, cx, "open_lesson", { root = snap.workspace.root, view_path = abs })
		else
			toast(cx, "warning", "答疑页面文件不存在")
			refresh_state(state, cx)
		end
	end,
})
register_command("answer_delete_dialog", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local answer = find_answer_in(snap.answers_store, value)
		if answer then
			open_confirm(state, cx, {
				title = "删除答疑页面",
				body = "将删除答疑页面文件 " .. tostring(answer.path) .. " 及其中的批注，无法恢复。",
				confirm_label = "删除",
				danger = true,
				act = "del_answer",
				value = answer.id,
			})
		end
	end,
})
register_command("del_answer", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local answer = find_answer_in(snap.answers_store, value)
		if not answer then
			toast(cx, "warning", "答疑页面不存在")
			return
		end
		local abs = paths.join(snap.workspace.root, answer.path)
		platform.remove(abs)
		local current, err = store.read_answers_checked(snap.workspace.id)
		if err then
			toast(cx, "error", "答疑索引读取失败，未更新索引", err)
		else
			local kept = {}
			for _, item in ipairs(current.items or {}) do
				if item.id ~= value then
					table.insert(kept, item)
				end
			end
			store.write_answers(snap.workspace.id, { schemaVersion = 1, items = kept })
		end
		if state.overlay and state.overlay.kind == "answer_detail" then
			close_overlay(state, cx, false)
		end
		refresh_state(state, cx)
		toast(cx, "success", "已删除答疑页面")
	end,
})
local function find_dep_item(snap: any, id: string): any?
	local items = if type(snap.deps) == "table" and type(snap.deps.items) == "table" then snap.deps.items else {}
	for _, item in ipairs(items) do
		if type(item) == "table" and tostring(item.id) == id then
			return item
		end
	end
	return nil
end

register_command("dep_install", {
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		if tostring(state.dep_installing or "") ~= "" then
			toast(cx, "info", "依赖安装正在进行，请稍候")
			return
		end
		local item = find_dep_item(ctx.snap, value)
		if not item then
			return
		end
		if item.ok then
			toast(cx, "info", "依赖已满足")
			return
		end
		local plan = if type(item.argv) == "table" then item.argv else {}
		if #plan == 0 then
			toast(cx, "error", "没有可执行的安装命令")
			return
		end
		local verb = if item.state == "outdated" then "升级" else "安装"
		open_confirm(state, cx, {
			title = verb .. "依赖技能 " .. tostring(item.name or ""),
			body = "将运行："
				.. table.concat(item.commands or {}, "；")
				.. "。需要本机可执行 omp，并从网络下载技能包。确定继续吗？",
			confirm_label = "确认" .. verb,
			act = "dep_install_run",
			value = tostring(item.id),
		})
	end,
})
register_command("dep_install_run", {
	run = function(ctx: any)
		local state, cx, value = ctx.state, ctx.cx, ctx.value
		if tostring(state.dep_installing or "") ~= "" then
			toast(cx, "info", "依赖安装正在进行，请稍候")
			return
		end
		local item = find_dep_item(ctx.snap, value)
		local plan = if item and type(item.argv) == "table" then item.argv else {}
		if #plan == 0 then
			toast(cx, "error", "没有可执行的安装命令")
			return
		end
		local dep_id = tostring(item.id)
		local name = tostring(item.name or dep_id)
		local verb = if item.state == "outdated" then "升级" else "安装"
		state.dep_installing = dep_id
		toast(cx, "info", "正在" .. verb .. " " .. name, "完成后自动刷新依赖状态")
		local function finish(ok: boolean, detail: string?)
			state.dep_installing = nil
			refresh_state(state, cx)
			pcall(function()
				cx:render()
			end)
			if ok then
				toast(cx, "success", "依赖技能 " .. name .. " 已" .. verb, "已打开的辅导会话需重新打开以加载新技能")
			else
				toast(cx, "error", "依赖技能" .. verb .. "失败", detail)
			end
		end
		local function next_step(index: number)
			if index > #plan then
				finish(true)
				return
			end
			local started, start_err = pcall(function()
				tern.process.run(plan[index], { timeout_ms = 180000 }, function(result: any)
					local status = if type(result) == "table" then tonumber(result.status or 0) else 1
					if status ~= 0 then
						-- 市场已添加时 marketplace add 会失败，继续执行安装
						if index == 1 and #plan > 1 then
							next_step(index + 1)
							return
						end
						local detail = ""
						if type(result) == "table" then
							if result.timed_out then
								detail = "命令超时"
							else
								detail = tostring(result.stderr or "")
								if detail == "" then
									detail = tostring(result.stdout or "")
								end
							end
						end
						if detail == "" then
							detail = "退出码 " .. tostring(status)
						end
						finish(false, string.sub(string.gsub(detail, "%s+", " "), 1, 300))
						return
					end
					next_step(index + 1)
				end)
			end)
			if not started then
				finish(false, tostring(start_err))
			end
		end
		next_step(1)
	end,
})
register_command("copy_dep", {
	run = function(ctx: any)
		local cx, snap, value = ctx.cx, ctx.snap, ctx.value
		local found = find_dep_item(snap, value)
		if not found then
			return
		end
		local text = table.concat(found.commands or {}, "\n")
		if text == "" then
			toast(cx, "info", "依赖已满足")
		else
			pcall(function()
				cx:copy(text)
			end)
			toast(cx, "success", "已复制安装命令")
		end
	end,
})
register_command("deps_refresh", {
	run = function(ctx: any)
		refresh_state(ctx.state, ctx.cx)
		toast(ctx.cx, "info", "已重新检查依赖技能")
	end,
})
register_command("note_template_new", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		local custom = snap.note_templates_state.custom or {}
		if #custom >= note_templates.MAX_CUSTOM then
			toast(cx, "warning", "自定义笔记模板最多 12 个")
			return
		end
		open_overlay(state, cx, "note_template_edit", { id = nil }, {
			name = { text = "", multi = false, placeholder = "名称（≤24 字）" },
			summary = { text = "", multi = false, placeholder = "摘要（≤120 字）" },
			prompt = { text = "", multi = true, placeholder = "模板结构与写作提示词（≤2000 字）" },
		}, "name")
	end,
})
register_command("note_template_edit", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local found = nil
		for _, item in ipairs(snap.note_templates_state.custom or {}) do
			if item.id == value then
				found = item
				break
			end
		end
		if found then
			open_overlay(state, cx, "note_template_edit", { id = found.id }, {
				name = { text = found.name or "", multi = false, placeholder = "名称（≤24 字）" },
				summary = { text = found.summary or "", multi = false, placeholder = "摘要（≤120 字）" },
				prompt = { text = found.prompt or "", multi = true, placeholder = "模板结构与写作提示词（≤2000 字）" },
			}, "name")
		end
	end,
})
register_command("note_template_view", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local active = nil
		for _, item in ipairs(note_templates.public(snap.note_templates_state)) do
			if item.id == value then
				active = item
				break
			end
		end
		if active then
			open_overlay(state, cx, "note_template_view", { name = active.name, summary = active.summary, prompt = active.prompt }, {}, nil)
		end
	end,
})
register_command("note_template_delete_dialog", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local name = value
		for _, item in ipairs(snap.note_templates_state.custom or {}) do
			if item.id == value then
				name = item.name
				break
			end
		end
		open_confirm(state, cx, {
			title = "删除自定义笔记模板",
			body = "将删除自定义笔记模板「" .. tostring(name) .. "」；已经生成的笔记不受影响。此操作不可撤销。",
			confirm_label = "删除",
			danger = true,
			act = "note_template_delete",
			value = value,
		})
	end,
})
register_command("note_template_delete", {
	run = function(ctx: any)
		note_template_delete(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("note_template_save", {
	primary_of = "note_template_edit",
	run = function(ctx: any)
		note_template_save(ctx.state, ctx.cx)
	end,
})
register_command("teacher_new", {
	run = function(ctx: any)
		local state, cx, snap = ctx.state, ctx.cx, ctx.snap
		if #(snap.teacher_state.custom or {}) >= 12 then
			toast(cx, "warning", "自定义风格最多 12 个")
			return
		end
		open_overlay(state, cx, "teacher_edit", { id = nil }, {
			name = { text = "", multi = false, placeholder = "名称（≤24 字）" },
			prompt = { text = "", multi = true, placeholder = "风格提示词（≤2000 字）" },
		}, "name")
	end,
})
register_command("teacher_edit", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local found = nil
		for _, item in ipairs(snap.teacher_state.custom or {}) do
			if item.id == value then
				found = item
				break
			end
		end
		if found then
			open_overlay(state, cx, "teacher_edit", { id = found.id }, {
				name = { text = found.name or "", multi = false, placeholder = "名称（≤24 字）" },
				prompt = { text = found.prompt or "", multi = true, placeholder = "风格提示词（≤2000 字）" },
			}, "name")
		end
	end,
})
register_command("teacher_view", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local active = nil
		for _, preset in ipairs(teacher.presets_public()) do
			if preset.id == value then
				active = preset
				break
			end
		end
		if not active then
			for _, item in ipairs(snap.teacher_state.custom or {}) do
				if item.id == value then
					active = { name = item.name, summary = "自定义风格", prompt = item.prompt }
					break
				end
			end
		end
		if active then
			open_overlay(state, cx, "teacher_view", { name = active.name, summary = active.summary, prompt = active.prompt }, {}, nil)
		end
	end,
})
register_command("teacher_delete_dialog", {
	run = function(ctx: any)
		local state, cx, snap, value = ctx.state, ctx.cx, ctx.snap, ctx.value
		local name = value
		for _, item in ipairs(snap.teacher_state.custom or {}) do
			if item.id == value then
				name = item.name
				break
			end
		end
		open_confirm(state, cx, {
			title = "删除自定义风格",
			body = "将删除自定义风格「" .. tostring(name) .. "」；已在其他会话里使用的提示词不受影响。此操作不可撤销。",
			confirm_label = "删除",
			danger = true,
			act = "teacher_delete",
			value = value,
		})
	end,
})
register_command("teacher_delete", {
	run = function(ctx: any)
		teacher_delete(ctx.state, ctx.cx, ctx.value)
	end,
})
register_command("teacher_save", {
	primary_of = "teacher_edit",
	run = function(ctx: any)
		teacher_save(ctx.state, ctx.cx)
	end,
})

local function handle_action(state: any, act: string, value: string, cx: any): ()
	run_command(state, act, value, cx)
end

-- --------------------------------------------------------- bus/turn events --

handle_bus_refresh = function(state: any, cx: any): ()
	local pane = cx.pane
	local res = tern.kv.get("bus.res." .. tostring(pane))
	if type(res) == "table" then
		tern.kv.set("bus.res." .. tostring(pane), nil)
		if state.pending_seq and res.seq == state.pending_seq then
			local op = state.pending_op
			local pending_args = state.pending_args or {}
			state.pending_seq = nil
			state.pending_op = nil
			state.pending_args = nil
			local value = res.value or {}
			if not res.ok then
				toast(cx, "error", "窗口操作失败", tostring(res.error or "unknown_error"))
			end
			if (op == "open_agent" or op == "inject_agent") and res.ok then
				local sid = tostring(pending_args.session_id or "")
				local agent_ws = tostring(pending_args.ws_id or "")
				if sid ~= "" and agent_ws ~= "" then
					local rec = store.get_session(agent_ws, sid)
					if rec then
						rec.startedAt = now_ms()
						rec.updatedAt = rec.startedAt
						store.save_session(agent_ws, rec)
					end
				end
			end
			if op == "inject_agent" then
				if res.ok then
					toast(cx, "info", "提示词已注入，会话在后台运行；点「打开会话」查看")
				elseif tostring(pending_args.kind or "") == "note" then
					local note_id = tostring(pending_args.target_id or "")
					local note_ws = tostring(pending_args.ws_id or "")
					if note_id ~= "" and note_ws ~= "" then
						store.update_notes(note_ws, { op = "update", id = note_id, status = "failed", now = now_ms() })
					end
				end
			end
			if op == "open_lesson_external" then
				if res.ok then
					toast(cx, "info", "已在默认浏览器打开")
				end
			elseif op == "open_lesson" then
				if res.ok and value.pane then
					state.browser_pane = value.pane
				end
			elseif op == "pick_annotation" then
				if res.ok then
					if not value.cancelled then
						if value.error then
							toast(cx, "warning", tostring(value.error))
						else
							local lesson_id = state.lesson_id or ""
							open_annotate_overlay(state, cx, lesson_id, nil, tostring(value.quote or ""), "")
						end
					end
				end
			elseif op == "open_doc" then
				if res.ok and value.fallback then
					toast(cx, "info", "已在旁侧文件块打开；当前 Tern 不支持定位行号")
				end
			elseif op == "stop_workspace_agents" then
				local stop_ws = tostring(pending_args.ws_id or "")
				for active_pane, active in pairs(state.active_turns or {}) do
					if
						type(active) == "table"
						and (stop_ws == "" or tostring(active.ws_id or "") == stop_ws)
					then
						state.active_turns[active_pane] = nil
						if stop_ws ~= "" then
							store.remove_snapshot(stop_ws, active_pane)
						end
					end
				end
				local continuation = state.continuation
				state.continuation = nil
				if type(continuation) == "function" then
					continuation()
				end
			end
		end
	end
	local pending = tern.kv.get("bus.pending." .. tostring(pane))
	if type(pending) == "table" then
		tern.kv.set("bus.pending." .. tostring(pane), nil)
		if pending.type == "annotate" and state.snap then
			local lesson_id = tostring(pending.lessonId or "")
			local _, found_lesson = find_lesson_any(state.snap, lesson_id)
			if found_lesson then
				state.lesson_id = lesson_id
				state.tab = "overview"
			end
			open_annotate_overlay(state, cx, lesson_id, nil, tostring(pending.quote or ""), "")
		end
	end
	pcall(function()
		cx:render()
	end)
end

local function overlay_primary(state: any): string?
	return command_registry.overlay_primary(COMMANDS, state)
end

-- ---------------------------------------------------------------- lifecycle --

local function init_state(cx: any, args: { string }, saved: any): any
	local state: any = {
		ws_id = nil,
		tab = "overview",
		lesson_id = nil,
		note_id = nil,
		note_sort = "desc",
		lesson_links = {},
		note_body = nil,
		browser_pane = nil,
		overlay = nil,
		form = overlay_form.empty(),
		pending_seq = nil,
		pending_op = nil,
		pending_args = nil,
		overlay_parent = nil,
		manager_return_ws = nil,
		manager_target_ws = nil,
		continuation = nil,
		active_turns = {},
		snap = nil,
		registry = {},
	}
	if type(saved) == "table" then
		state.ws_id = if type(saved.ws_id) == "string" and saved.ws_id ~= "" then saved.ws_id else nil
		state.tab = if type(saved.tab) == "string" then saved.tab else "overview"
		state.lesson_id = if type(saved.lesson_id) == "string" and saved.lesson_id ~= "" then saved.lesson_id else nil
		state.note_id = if type(saved.note_id) == "string" and saved.note_id ~= "" then saved.note_id else nil
		state.note_sort = if saved.note_sort == "asc" then "asc" else "desc"
		state.browser_pane = tonumber(saved.browser_pane) or nil
	end
	if args and args[1] and args[1] ~= "" then
		state.ws_id = args[1]
	end
	state.registry = store.list_workspaces()
	if state.ws_id then
		if refresh_state(state, cx) then
			local ws_id = state.ws_id
			store.clear_snapshots(ws_id)
			local live: { [number]: boolean } = {}
			local ok, panes = pcall(tern.pane.list)
			if ok and type(panes) == "table" then
				for _, p in ipairs(panes) do
					if p.pane then
						live[p.pane] = true
					end
				end
			end
			store.prune(ws_id, state.snap and state.snap.collection or {}, live)
		end
	end
	return state
end

local function update_selected_state(
	state: any,
	cx: any,
	update: (string, any) -> any,
	selected: string,
	fail_message: string
): ()
	local outcome = update(state.snap.workspace.id, { op = "select", selected = selected })
	if not outcome.ok then
		toast(cx, "error", fail_message, tostring(outcome.error or ""))
		return
	end
	refresh_state(state, cx)
end

local block_def: any = {
	font = "sans",
	init = function(cx: any, args: { string }, saved: any)
		local state = init_state(cx, args, saved)
		if state.snap and state.snap.curriculum_error then
			toast(cx, "warning", "课纲状态读取失败，已保留旧课纲", state.snap.curriculum_error)
			store.clear_snapshots(state.ws_id)
		end
		publish_widget(state.snap)
		return state
	end,
	resize = function(state: any, cols: number, _rows: number, cx: any)
		-- Widening the pane must not leave the narrow-only lesson sheet covering
		-- the side-by-side layout. Drop it and any pending return parent.
		if (tonumber(cols) or 0) >= policy.NARROW_COLS then
			local from_lesson = state.overlay_parent ~= nil and state.overlay_parent.kind == "lesson_detail"
			state.overlay_parent = nil
			if state.overlay and (state.overlay.kind == "lesson_detail" or from_lesson) then
				close_overlay(state, cx, false)
			end
		end
	end,
	view = function(state: any, cx: any)
		return render.render(state, cx)
	end,
	title = function(state: any): string?
		if state.snap and state.snap.workspace then
			return state.snap.workspace.name
		end
		return "学习工作台"
	end,
	key = function(state: any, key: any, cx: any): boolean?
		if key.name == "escape" then
			if state.overlay then
				close_overlay(state, cx)
				return true
			end
			if state.form.focus then
				overlay_form.clear_focus(state.form)
				pcall(function()
					cx:frame({ { "focus", tern.json.null } })
				end)
				return true
			end
			return false
		end
		if state.overlay then
			local form = state.form
			local f = if form.focus then form.fields[form.focus] else nil
			if f then
				local confirm_key = key.name == "enter" and (not f.multi or key.ctrl or key.meta or key.shift)
				if confirm_key and not key.shift then
					local act = overlay_primary(state)
					if act then
						run_command(state, act, "", cx)
						return true
					end
					return false
				end
				if overlay_form.handle_key(form, key) then
					if state.overlay and form.focus == overlay_form.id("path") then
						validate_overlay_path(state)
					end
					if key.name == "enter" and (key.ctrl or key.meta) then
						local act = overlay_primary(state)
						if act then
							run_command(state, act, "", cx)
						end
					end
					return true
				end
			end
			if key.name == "enter" and (key.ctrl or key.meta) then
				local act = overlay_primary(state)
				if act then
					run_command(state, act, "", cx)
					return true
				end
			end
			return false
		end
		if state.snap and not key.ctrl and not key.meta and not key.alt then
			if key.name == "r" then
				if handle_bus_refresh then
					handle_bus_refresh(state, cx)
				end
				if refresh_state(state, cx) then
					toast(cx, "info", "已读取最新状态")
				end
				return true
			elseif key.name == "[" or key.name == "]" then
				local tabs = { "overview", "annotations", "notes", "answers", "settings" }
				local idx = 1
				for i, tab in ipairs(tabs) do
					if tab == state.tab then
						idx = i
						break
					end
				end
				idx += (if key.name == "[" then -1 else 1)
				if idx < 1 then
					idx = #tabs
				elseif idx > #tabs then
					idx = 1
				end
				state.tab = tabs[idx]
				return true
			end
		end
		return false
	end,
	event = function(state: any, ev: any, cx: any)
		if not ev or type(ev) ~= "table" then
			return
		end
		if ev.ev == "focus" then
			if overlay_form.focus_by_id(state.form, ev.id) then
				pcall(function()
					cx:frame({ { "focus", ev.id } })
				end)
			end
			return
		elseif ev.ev == "select" then
			local eid = tostring(ev.id or "")
			local item = tostring(ev.item or "")
			if ev.id == "main.tabs" or string.match(eid, "%.tabs$") then
				if
					item == "overview"
					or item == "lessons"
					or item == "annotations"
					or item == "notes"
					or item == "answers"
					or item == "settings"
				then
					state.tab = item
				end
			elseif string.match(eid, "%.ls_") or string.match(eid, "%.[^%.]*%.ls_") then
				handle_action(state, "lesson", item, cx)
			elseif string.match(eid, "%.recent") then
				handle_action(state, "open_ws", item, cx)
			elseif string.match(eid, "%.dirs") then
				handle_action(state, "dir_nav", item, cx)
			elseif string.match(eid, "%.clean_rows") then
				handle_action(state, "toggle_clean", item, cx)
			elseif string.match(eid, "%.note_lessons") then
				handle_action(state, "note_toggle", item, cx)
			elseif string.match(eid, "%.notes_list") then
				handle_action(state, "open_note", item, cx)
			elseif string.match(eid, "%.code_links") then
				handle_action(state, "open_code_link", tostring(state.lesson_id or "") .. "|" .. item, cx)
			end
			return
		elseif ev.ev == "change" then
			if ev.id == "layer.ov.template" and state.overlay and state.overlay.kind == "note_pick" then
				state.overlay.data.template = tostring(ev.value or "essence")
				return
			end
			if string.match(tostring(ev.id or ""), "%.teacher$") and state.snap then
				update_selected_state(
					state,
					cx,
					store.update_teacher,
					tostring(ev.value or ""),
					"老师风格状态读取失败，未覆盖原文件"
				)
				return
			end
			if string.match(tostring(ev.id or ""), "%.template$") and state.snap then
				update_selected_state(
					state,
					cx,
					store.update_template,
					tostring(ev.value or ""),
					"课程模板切换失败，已保持原状态"
				)
				return
			end
			return
		elseif ev.ev == "action" then
			if ev.id == "bus" and ev.act == "refresh" then
				handle_bus_refresh(state, cx)
				return
			elseif ev.id == "track" then
				local pane = tonumber(ev.value)
				if pane then
					if ev.act == "turn_start" then
						handle_turn_start(state, cx, pane)
					elseif ev.act == "turn_end" then
						handle_turn_end(state, cx, pane)
					end
				end
				return
			end
			handle_action(state, tostring(ev.act or ""), tostring(ev.value or ""), cx)
			return
		end
	end,
	save = function(state: any)
		return {
			ws_id = state.ws_id,
			tab = state.tab,
			lesson_id = state.lesson_id,
			note_id = state.note_id,
			note_sort = state.note_sort,
			browser_pane = state.browser_pane,
		}
	end,
}

tern.block.define("workbench", block_def)
