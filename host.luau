--!strict
-- Host half: workbench block state, flows, action channel results, and
-- per-turn protected snapshot capture/restore with curriculum/lesson/note merge.

local tern = require("tern")
local ui = require("./src/adapters/ui")
local field = require("./src/ui/field")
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
local BLOCK_KIND = "tern-learn-workbench.workbench"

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

local function find_lesson_in(curr: any, id: string?): any?
	if not id or id == "" then
		return nil
	end
	return curriculum.find_lesson(curr, id)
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
	return type(lesson) == "table" and type(lesson.file) == "string" and lesson.file ~= "" and platform.exists(paths.join(root, lesson.file))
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
		store.write_notes(ws_id, reconciled)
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
			mainSessionId = meta.mainSessionId,
			mainSeededAt = meta.mainSeededAt,
			resetAt = meta.resetAt,
			setupSessionId = meta.setupSessionId,
			tutorSessionId = meta.tutorSessionId,
			configured = mission_info.ready,
			data_dir = store.workspace_data_dir(ws_id),
			rules_path = store.state_path(ws_id, "rules/teach.md"),
			views_dir = store.views_dir(ws_id),
			answers_dir = paths.join(root, "answers"),
		},
		collection = collection,
		curricula = collection.curricula,
		current_curriculum_id = collection.currentId,
		curriculum = curr,
		pending_curriculum = store.read_curriculum_pending(ws_id),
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
	local html = platform.read_text(paths.join(state.snap.workspace.root, lesson.file), 2 * 1024 * 1024)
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
	local raw = platform.read_text(paths.join(state.snap.workspace.root, note.path), 512 * 1024)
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

-- ----------------------------------------------------------- view copies --

local function view_file_name(lesson_id: string): string
	return ids.view_file(platform.hash, lesson_id)
end

local function build_lesson_view(snap: any, owner: any, lesson: any): (string?, string?, string?)
	local root = snap.workspace.root
	if not lesson or lesson.file == "" then
		return nil, nil, "missing_file"
	end
	local abs = paths.join(root, lesson.file)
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
		resetAt = if type(owner) == "table" and tonumber(owner.resetAt) then tonumber(owner.resetAt) else (snap.workspace.resetAt or 0),
		annotations = annos,
		routeBase = "tern-learn-workbench://",
		routeEnabled = features.ROUTE_BRIDGE,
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
	store.write_view(snap.workspace.id, name, built)
	return store.view_path(snap.workspace.id, name), name, nil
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
	state.fields = {}
	state.field_meta = {}
	state.focus = nil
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
	state.fields = {}
	state.field_meta = {}
	for key, spec in pairs(fields or {}) do
		local id = "layer.ov." .. key
		local f = field.new(tostring(spec.text or ""), spec.multi == true)
		f.placeholder = spec.placeholder
		state.fields[id] = f
	end
	state.focus = if focus_key then "layer.ov." .. focus_key else nil
	if cx then
		pcall(function()
			cx:frame({ { "focus", state.focus or tern.json.null } })
		end)
	end
end

local function field_text(state: any, key: string): string
	local f = state.fields["layer.ov." .. key]
	return trim(if f then f.text else "")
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
	local meta = store.read_workspace_meta(ws_id)
	local id = if kind == "main" then meta.mainSessionId else meta.setupSessionId
	if id == "" then
		id = store.next_session_id(ws_id, kind, kind)
		if kind == "main" then
			meta.mainSessionId = id
			meta.mainSeededAt = 0
		else
			meta.setupSessionId = id
		end
		store.write_workspace_meta(ws_id, meta)
	end
	local title = if kind == "main" then "主会话" else "配置会话"
	ensure_session_record(ws_id, id, kind, "", title)
	if kind == "main" then
		snap.meta.mainSessionId = meta.mainSessionId
		snap.workspace.mainSessionId = meta.mainSessionId
	else
		snap.meta.setupSessionId = meta.setupSessionId
		snap.workspace.setupSessionId = meta.setupSessionId
	end
	return id
end

local function ensure_tutor_session(state: any, snap: any): string
	local ws_id = snap.workspace.id
	local meta = store.read_workspace_meta(ws_id)
	local id = tostring(meta.tutorSessionId or "")
	if id == "" then
		id = store.next_session_id(ws_id, "tutor", "tutor")
		meta.tutorSessionId = id
		store.write_workspace_meta(ws_id, meta)
	end
	ensure_session_record(ws_id, id, "tutor", "", "辅导老师")
	snap.meta.tutorSessionId = id
	snap.workspace.tutorSessionId = id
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

local function ensure_lesson_session(state: any, snap: any, lesson: any): (string, boolean)
	local ws_id = snap.workspace.id
	local created = false
	local id = lesson.sessionId
	if not id or id == "" then
		id = store.next_session_id(ws_id, "lesson", tostring(lesson.id))
		lesson.sessionId = id
		created = true
		store.write_curricula(ws_id, snap.collection)
	end
	local title = string.format("第 %d 课 · %s", tonumber(lesson.no) or 0, tostring(lesson.title or ""))
	ensure_session_record(ws_id, id, "lesson", tostring(lesson.id), title)
	return id, created
end

-- Reuse the most recent lesson branch session that actually has a reply.
-- This deliberately ignores an empty session left behind by a failed renew,
-- and makes a migrated/cached workspace open the same omp session again.
local function cached_lesson_session(ws_id: string, lesson: any): (string?, any?)
	local sessions = store.read_sessions(ws_id).sessions or {}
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

local function set_lesson_session(snap: any, lesson: any, session_id: string): ()
	if tostring(lesson.sessionId or "") ~= session_id then
		lesson.sessionId = session_id
		store.write_curricula(snap.workspace.id, snap.collection)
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
	local meta = store.read_workspace_meta(ws_id)
	if meta.mainSeededAt ~= 0 then
		return
	end
	meta.mainSeededAt = now_ms()
	store.write_workspace_meta(ws_id, meta)
	snap.meta.mainSeededAt = meta.mainSeededAt
	snap.workspace.mainSeededAt = meta.mainSeededAt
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

local function record_dir_for(owner: any): string
	return "learning-records/" .. tostring(if type(owner) == "table" then owner.id or "" else "")
end

local function ensure_record_dir(snap: any, owner: any): ()
	platform.mkdir(paths.join(snap.workspace.root, record_dir_for(owner)))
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
		set_lesson_session(snap, lesson, session_id)
	else
		session_id = ensure_lesson_session(state, snap, lesson)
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
	local owner, lesson = find_lesson_any(snap, lesson_id)
	if not lesson or not owner then
		toast(cx, "warning", "课程不存在")
		return
	end
	local has_file = lesson_file_exists(root, lesson)
	local target = if has_file then lesson.file else curriculum.lesson_file_name(tostring(owner.id or ""), lesson)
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
			set_lesson_session(snap, lesson, session_id)
		else
			session_id = ensure_lesson_session(state, snap, lesson)
		end
		ensure_record_dir(snap, owner)
		prompt = styled(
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
		set_lesson_session(snap, lesson, session_id)
		ensure_record_dir(snap, owner)
		prompt = styled(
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
		set_lesson_session(snap, lesson, session_id)
		ensure_record_dir(snap, owner)
		prompt = styled(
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
		local cached_id = cached_lesson_session(ws_id, lesson)
		if cached_id then
			session_id = cached_id
		else
			session_id = new_lesson_session(ws_id, lesson, "adjust", "微调", now_ms())
		end
		set_lesson_session(snap, lesson, session_id)
		ensure_record_dir(snap, owner)
		prompt = styled(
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
	if main_turn_active(state, ws_id) then
		toast(cx, "warning", "主会话正在运行，等本轮结束后再提交")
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
	if main_turn_active(state, ws_id) then
		toast(cx, "warning", "主会话正在运行，等本轮结束后再调整")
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
	store.write_curricula(snap.workspace.id, collection)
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
	store.write_curricula(snap.workspace.id, collection)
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

local function remove_curriculum_lesson_annotations(ws_id: string, lesson_ids: { [string]: boolean }): boolean
	local current, ann_err = store.read_annotations_checked(ws_id)
	if ann_err then
		return false
	end
	local kept = {}
	for _, item in ipairs(current.items or {}) do
		if not lesson_ids[tostring(item.lessonId or "")] then
			table.insert(kept, item)
		end
	end
	store.write_annotations(ws_id, { schemaVersion = 1, items = kept })
	return true
end

local function remove_note_lesson_references(ws_id: string, lesson_ids: { [string]: boolean }): (boolean, string?)
	local notes_store, notes_err = store.read_notes_checked(ws_id)
	if notes_err then
		return false, notes_err
	end
	for _, item in ipairs(notes_store.items or {}) do
		local kept = {}
		for _, lid in ipairs(item.lessonIds or {}) do
			if not lesson_ids[tostring(lid)] then
				table.insert(kept, lid)
			end
		end
		item.lessonIds = kept
	end
	store.write_notes(ws_id, notes_store)
	return true, nil
end

local function remove_curriculum_data(ws_id: string, root: string, target: any, cx: any): { [string]: boolean }
	local lesson_ids: { [string]: boolean } = {}
	for _, lesson in ipairs(curriculum.all_lessons(target)) do
		lesson_ids[tostring(lesson.id or "")] = true
		delete_lesson_file(root, tostring(lesson.file or ""))
	end
	platform.remove(paths.join(root, "learning-records/" .. tostring(target.id or "")))
	remove_curriculum_lesson_annotations(ws_id, lesson_ids)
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
	local meta = store.read_workspace_meta(ws_id)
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
	store.write_curricula(ws_id, collection)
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
	local store_notes, notes_err = store.read_notes_checked(ws_id)
	if notes_err then
		toast(cx, "error", "笔记状态读取失败，未覆盖原文件", notes_err)
		return
	end
	local list = {}
	local replaced = false
	for _, old in ipairs(store_notes.items or {}) do
		if old.id == note_id then
			table.insert(list, item)
			replaced = true
		else
			table.insert(list, old)
		end
	end
	if not replaced then
		table.insert(list, item)
	end
	store.write_notes(ws_id, { schemaVersion = 1, items = list })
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
	store.write_annotations(snap.workspace.id, next)
	close_overlay(state, cx)
	if refresh_state(state, cx) then
		local owner, lesson = find_lesson_any(state.snap, tostring(data.lessonId or ""))
		if lesson and owner and lesson_file_exists(state.snap.workspace.root, lesson) then
			local name = view_file_name(lesson.id)
			if platform.exists(store.view_path(state.snap.workspace.id, name)) then
				local view_path = build_lesson_view(state.snap, owner, lesson)
				if view_path and state.browser_pane then
					send_action(state, cx, "reload_browser", { view_path = view_path })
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
	store.write_annotations(snap.workspace.id, next)
	if state.overlay and state.overlay.kind == "annotation_detail" then
		close_overlay(state, cx, false)
	end
	if refresh_state(state, cx) then
		local owner, lesson = find_lesson_any(state.snap, target_lesson_id)
		if lesson and owner and lesson_file_exists(state.snap.workspace.root, lesson) then
			local name = view_file_name(lesson.id)
			if platform.exists(store.view_path(state.snap.workspace.id, name)) then
				local view_path = build_lesson_view(state.snap, owner, lesson)
				if view_path and state.browser_pane then
					send_action(state, cx, "reload_browser", { view_path = view_path })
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
			topic = store.read_workspace_meta(ws_id).topic
		end
		local collection = store.read_curricula(ws_id, topic).collection
		local owner, lesson = curriculum.find_lesson_owner(collection, target_id)
		if lesson then
			return if lesson.file ~= "" then lesson.file else curriculum.lesson_file_name(tostring(if owner then owner.id or "" else ""), lesson)
		end
	elseif kind == "note" then
		local note = find_note_in(store.read_notes(ws_id), target_id)
		if note then
			return note.path
		end
	end
	return ""
end

local function capture_turn_snapshot(ws_id: string, root: string, kind: string, target: string): any
	local specs = policy.protected_specs(kind)
	local files: { [string]: string } = {}
	local missing: { [string]: boolean } = {}
	local dirs: { [string]: { string } } = {}
	local cap = snapshot_mod.MAX_FILE
	local max_total = snapshot_mod.MAX_TOTAL
	local total_bytes = 0
	local function keep_snapshot_file(rel: string, content: string?): boolean
		if content == nil or total_bytes + #content > max_total then
			return false
		end
		files[rel] = content
		total_bytes += #content
		return true
	end
	for _, rel in ipairs(specs.files) do
		local abs: string? = nil
		if string.sub(rel, 1, 7) == "@state/" then
			abs = store.resolve_state_rel(ws_id, rel)
		else
			abs = paths.join(root, rel)
		end
		if abs then
			if platform.exists(abs) then
				local content = platform.read_text(abs, cap)
				if not keep_snapshot_file(rel, content) then
					missing[rel] = false -- unreadable/oversize/over total: leave unmanaged
				end
			else
				missing[rel] = true
			end
		end
	end
	for _, entry in ipairs(specs.dirs) do
		local dir_rel = entry.dir
		if dir_rel == "@state" or string.sub(dir_rel, 1, 7) == "@state/" then
			-- State lives inside the workspace now: enumerate .workbench so new
			-- files created by a session are detected and removed on restore.
			if dir_rel == "@state/context" and kind == "main" then
				dirs[dir_rel] = {}
				continue
			end
			local state_dir = store.workspace_data_dir(ws_id)
			local base_abs = if dir_rel == "@state" then state_dir else paths.join(state_dir, string.sub(dir_rel, 8))
			local prefix = dir_rel .. "/"
			local list: { string } = {}
			if platform.is_dir(base_abs) then
				for _, file in ipairs(platform.walk_files(base_abs, { max = 500, skip_dirs = {} })) do
					local rel_in = paths.to_posix(file.rel)
					local writable = dir_rel == "@state" and policy.can_write(kind, "@state/" .. rel_in, nil)
					if not writable and not (dir_rel == "@state" and (string.sub(rel_in, 1, 10) == "snapshots/" or string.sub(rel_in, 1, 6) == "views/" or string.sub(rel_in, 1, 8) == "context/")) then
						local rel = prefix .. rel_in
						table.insert(list, rel)
						if files[rel] == nil then
							keep_snapshot_file(rel, platform.read_text(file.abs, cap))
						end
					end
				end
			end
			dirs[dir_rel] = list
			continue
		end
		local list: { string } = {}
		local dir_abs = paths.join(root, dir_rel)
		if platform.is_dir(dir_abs) then
			local walk = platform.walk_files(dir_abs, { max = 500, skip_dirs = {} })
			for _, file in ipairs(walk) do
				local keep = true
				if entry.exts then
					local lower = string.lower(file.rel)
					local ext_ok = false
					for _, ext in ipairs(entry.exts) do
						if string.sub(lower, -#ext) == string.lower(ext) then
							ext_ok = true
							break
						end
					end
					keep = ext_ok
				end
				if keep and entry.own and kind == "lesson" and target ~= "" and dir_rel == paths.dirname(target) and file.rel == paths.basename(target) then
					keep = false
				end
				if keep then
					local rel = dir_rel .. "/" .. file.rel
					table.insert(list, rel)
					if files[rel] == nil then
						keep_snapshot_file(rel, platform.read_text(file.abs, cap))
					end
				end
			end
		end
		dirs[dir_rel] = list
	end
	return { files = files, missing = missing, dirs = dirs }
end

local function resolve_snapshot_abs(ws_id: string, root: string, rel: string): string?
	if string.sub(rel, 1, 7) == "@state/" then
		return store.resolve_state_rel(ws_id, rel)
	end
	local abs, _ = paths.resolve_inside(root, rel, is_windows)
	return abs
end

local function current_scope(ws_id: string, root: string, kind: string, target: string, snap_data: any): any
	local files: { [string]: string } = {}
	local dirs: { [string]: { string } } = {}
	local cap = 2 * 1024 * 1024
	for rel, _ in pairs(snap_data.files or {}) do
		local abs = resolve_snapshot_abs(ws_id, root, rel)
		if abs and platform.exists(abs) then
			local content = platform.read_text(abs, cap)
			if content ~= nil then
				files[rel] = content
			end
		end
	end
	for rel, known in pairs(snap_data.missing or {}) do
		if known then
			local abs = resolve_snapshot_abs(ws_id, root, rel)
			if abs and platform.exists(abs) then
				local content = platform.read_text(abs, cap)
				if content ~= nil then
					files[rel] = content
				end
			end
		end
	end
	local specs = policy.protected_specs(kind)
	local entry_by_dir: { [string]: any } = {}
	for _, entry in ipairs(specs.dirs) do
		entry_by_dir[entry.dir] = entry
	end
	for dir_rel, _ in pairs(snap_data.dirs or {}) do
		local entry = entry_by_dir[dir_rel]
		local list: { string } = {}
		if dir_rel == "@state" or string.sub(dir_rel, 1, 7) == "@state/" then
			if not (dir_rel == "@state/context" and kind == "main") then
				local state_dir = store.workspace_data_dir(ws_id)
				local base_abs = if dir_rel == "@state" then state_dir else paths.join(state_dir, string.sub(dir_rel, 8))
				local prefix = dir_rel .. "/"
				if platform.is_dir(base_abs) then
					for _, file in ipairs(platform.walk_files(base_abs, { max = 500, skip_dirs = {} })) do
						local rel_in = paths.to_posix(file.rel)
						local writable = dir_rel == "@state" and policy.can_write(kind, "@state/" .. rel_in, nil)
					if not writable and not (dir_rel == "@state" and (string.sub(rel_in, 1, 10) == "snapshots/" or string.sub(rel_in, 1, 6) == "views/" or string.sub(rel_in, 1, 8) == "context/")) then
							local rel = prefix .. rel_in
							table.insert(list, rel)
							if files[rel] == nil then
								local content = platform.read_text(file.abs, cap)
								if content ~= nil then
									files[rel] = content
								end
							end
						end
					end
				end
			end
			dirs[dir_rel] = list
			continue
		end
		local dir_abs = paths.join(root, dir_rel)
		if platform.is_dir(dir_abs) then
			local walk = platform.walk_files(dir_abs, { max = 500, skip_dirs = {} })
			for _, file in ipairs(walk) do
				local keep = true
				if entry and entry.exts then
					local lower = string.lower(file.rel)
					local ext_ok = false
					for _, ext in ipairs(entry.exts) do
						if string.sub(lower, -#ext) == string.lower(ext) then
							ext_ok = true
							break
						end
					end
					keep = ext_ok
				end
				if keep and entry and entry.own and kind == "lesson" and target ~= "" and dir_rel == paths.dirname(target) and file.rel == paths.basename(target) then
					keep = false
				end
				if keep then
					local rel = dir_rel .. "/" .. file.rel
					table.insert(list, rel)
					if files[rel] == nil then
						local content = platform.read_text(file.abs, cap)
						if content ~= nil then
							files[rel] = content
						end
					end
				end
			end
		end
		dirs[dir_rel] = list
	end
	return { files = files, dirs = dirs }
end

local function restore_turn_snapshot(cx: any, ws_id: string, root: string, kind: string, target: string, snap_data: any): ()
	if not snap_data then
		return
	end
	local current = current_scope(ws_id, root, kind, target, snap_data)
	local plan = snapshot_mod.plan_restore(snap_data, current)
	if #plan.warnings > 0 then
		toast(cx, "warning", "快照恢复已跳过超限文件", table.concat(plan.warnings, "；"))
	end
	local failed = 0
	for rel, content in pairs(plan.writes or {}) do
		local abs = resolve_snapshot_abs(ws_id, root, rel)
		if abs then
			local ok = platform.write_text(abs, content)
			if not ok then
				failed += 1
			end
		else
			failed += 1
		end
	end
	for rel, _ in pairs(plan.deletes or {}) do
		local abs = resolve_snapshot_abs(ws_id, root, rel)
		if abs then
			platform.remove(abs)
		end
	end
	if failed > 0 then
		toast(cx, "warning", "受保护文件恢复失败", tostring(failed) .. " 个文件未能写回")
	end
end

local function merge_main_turn(state: any, cx: any, active: any, last_user: string): ()
	local ws_id = active.ws_id
	local snap = state.snap
	local root = if snap and snap.workspace.id == ws_id then snap.workspace.root else (store.find_workspace(ws_id) or {}).root
	if not root then
		return
	end
	local meta = store.read_workspace_meta(ws_id)
	local topic = if meta.topic ~= "" then meta.topic else paths.basename(root)
	local mission = read_mission(platform.read_text(paths.join(root, "MISSION.md"), 512 * 1024) or "")
	if mission.ready and mission.title ~= "" then
		store.register_workspace(root, mission.title, false)
	end
	local collection = store.read_curricula(ws_id, topic).collection
	local pending = store.read_curriculum_pending(ws_id)
	local draft, draft_err = store.read_curriculum_draft(ws_id)
	if draft == nil and draft_err == nil then
		return
	end
	local restart_target_id = if pending then tostring(pending.targetId or "") else tostring(collection.currentId or "")
	local restart_target = if restart_target_id ~= "" then curriculum.find_curriculum(collection, restart_target_id) else nil
	local force_restart = draft ~= nil
		and pending ~= nil
		and tostring(pending.mode or "") == "adjust"
		and restart_target ~= nil
		and curriculum.wants_rewrite(last_user)
		and curriculum.changed(draft, restart_target)
	local merged = curriculum.merge_draft(collection, draft, {
		topic = topic,
		pending = pending,
		now = now_ms(),
		forceRestart = force_restart,
	})
	if merged.error then
		toast(cx, "warning", "主会话没有写出有效课纲，保留旧课纲", tostring(merged.error))
		return
	end
	local old_target = if merged.targetId ~= "" then curriculum.find_curriculum(collection, merged.targetId) else nil
	if merged.restarted and old_target then
		remove_curriculum_data(ws_id, root, old_target, cx)
	end
	local next_collection = merged.collection
	for _, curr in ipairs(next_collection.curricula or {}) do
		for _, lesson in ipairs(all_lessons(curr)) do
			if lesson.file ~= "" and not platform.exists(paths.join(root, lesson.file)) then
				lesson.file = ""
				if lesson.status ~= "planned" then
					lesson.status = "planned"
				end
			end
		end
	end
	store.write_curricula(ws_id, next_collection)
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
	local meta = store.read_workspace_meta(ws_id)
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
	local abs = paths.join(root, target)
	if platform.exists(abs) then
		local content = platform.read_text(abs, 2 * 1024 * 1024) or ""
		local new_hash = platform.hash(content)
		local changed = active.fileHashBefore ~= new_hash
		if changed or lesson.file ~= target or lesson.sessionId ~= active.sessionId then
			lesson.file = target
			lesson.sessionId = active.sessionId
			if lesson.status == "planned" then
				lesson.status = "active"
			end
			store.write_curricula(ws_id, collection)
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
	local abs = paths.join(root, target)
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
				platform.write_text(abs, stripped)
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
	store.write_notes(ws_id, notes_store)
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
		store.write_notes(ws_id, { schemaVersion = 1, items = items })
	end
end

local function handle_turn_start(state: any, cx: any, pane: number): ()
	local track = tern.kv.get("agent.track." .. tostring(pane))
	if type(track) ~= "table" then
		return
	end
	if state.active_turns[pane] then
		return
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
	local snap_data = capture_turn_snapshot(ws_id, root, kind, target)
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
	if not active and result == nil then
		return
	end
	if not active then
		-- The window half may reload while an agent turn is running; recover
		-- the turn from the persisted track so file/state sync still runs.
		local track = tern.kv.get("agent.track." .. tostring(pane))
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
					snapshot = nil,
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
		if active.snapshot then
			restore_turn_snapshot(cx, ws_id, root, active.kind, active.target, active.snapshot)
		end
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
		rec.lastAssistant = paths.utf8_truncate(tostring(result and result.lastAssistant or ""), store.MAX_LAST_ASSISTANT)
		rec.updatedAt = now_ms()
		store.save_session(ws_id, rec)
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
	open_overlay(state, cx, "reset", { rows = measure_reset_rows(snap) }, {}, nil)
end

local function execute_clean(state: any, cx: any, keys: { string }): ()
	local snap = state.snap
	local ws_id = state.ws_id
	if not snap or not ws_id then
		return
	end
	local root = snap.workspace.root
	local rows = clean.rows_for(keys)
	local state_selected = false
	for _, row in ipairs(rows) do
		if row.key == "state" then
			state_selected = true
		end
		for _, rel in ipairs(row.paths or {}) do
			if rel == "@state" then
				store.remove_workspace(ws_id)
			elseif string.sub(rel, 1, 8) == "@state/" then
				platform.remove(store.state_path(ws_id, string.sub(rel, 8)))
			else
				local abs, _ = paths.resolve_inside(root, rel, is_windows)
				if abs then
					platform.remove(abs)
				end
			end
		end
	end
	if state_selected then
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
		state.fields = {}
		state.registry = store.list_workspaces()
		refresh_state(state, cx)
		toast(cx, "success", "已删除 .workbench 状态并移除工作区登记", "其余学习文件保留")
		return
	end
	local key_set: { [string]: boolean } = {}
	for _, key in ipairs(keys) do
		key_set[key] = true
	end
	if key_set["lessons"] then
		local meta = store.read_workspace_meta(ws_id)
		local topic = if meta.topic ~= "" then meta.topic else snap.workspace.name
		local collection = store.read_curricula(ws_id, topic).collection
		local changed = false
		for _, lesson in ipairs(curriculum.all_collection_lessons(collection)) do
			local missing = lesson.file == "" or not platform.exists(paths.join(root, lesson.file))
			if missing and (lesson.file ~= "" or lesson.status ~= "planned") then
				lesson.file = ""
				lesson.status = "planned"
				changed = true
			end
		end
		if changed then
			store.write_curricula(ws_id, collection)
			write_curricula_md(root, collection)
		end
	end
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已清理所选产物")
end

local function execute_reset(state: any, cx: any): ()
	local snap = state.snap
	local ws_id = state.ws_id
	if not snap or not ws_id then
		return
	end
	local root = snap.workspace.root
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
	local meta = store.read_workspace_meta(ws_id)
	meta.setupSessionId = ""
	meta.mainSessionId = ""
	meta.mainSeededAt = 0
	meta.resetAt = now_ms()
	store.write_workspace_meta(ws_id, meta)
	store.ensure_state_files(ws_id)
	local topic = if meta.topic ~= "" then meta.topic else snap.workspace.name
	store.write_curricula(ws_id, store.empty_collection(topic))
	store.write_annotations(ws_id, { schemaVersion = 1, items = {} })
	-- Reset clears session records, so in-flight notes can no longer finish.
	local notes_store, notes_err = store.read_notes_checked(ws_id)
	if notes_err then
		notes_store = nil
	end
	if type(notes_store) == "table" and type(notes_store.items) == "table" then
		for _, item in ipairs(notes_store.items) do
			if item.status == "running" then
				item.status = "failed"
				item.updatedAt = now_ms()
			end
		end
		store.write_notes(ws_id, notes_store)
	end
	store.clear_curriculum_pending(ws_id)
	store.clear_curriculum_draft(ws_id)
	store.clear_snapshots(ws_id)
	scaffold.ensure_scaffold(root, topic, ws_id)
	state.tab = "overview"
	state.lesson_id = nil
	state.note_id = nil
	state.browser_pane = nil
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "工作台已重置；notes/、answers/、assets/course.css、老师风格、笔记索引与辅导会话保留")
end

local function begin_clean(state: any, cx: any, keys: { string }): ()
	local clean_keys = clean.clean_keys(keys)
	if #clean_keys == 0 then
		toast(cx, "warning", "先勾选要清理的产物")
		return
	end
	state.after_stop = { kind = "clean", keys = clean_keys }
	close_overlay(state, cx, true, true)
	if not send_action(state, cx, "stop_workspace_agents", { ws_id = state.ws_id }) then
		state.after_stop = nil
		leave_manager_target(state, cx)
	end
end

local function begin_reset(state: any, cx: any): ()
	state.after_stop = { kind = "reset" }
	close_overlay(state, cx, true, true)
	if not send_action(state, cx, "stop_workspace_agents", { ws_id = state.ws_id }) then
		state.after_stop = nil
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
	local f = state.fields["layer.ov.path"]
	local path_text = trim(tostring(if f then f.text else ""))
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
	local f = state.fields["layer.ov.path"]
	if f then
		f.text = clean_path
		f.cursor = field.len16(clean_path)
	end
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
	local store_notes, notes_err = store.read_notes_checked(snap.workspace.id)
	if notes_err then
		toast(cx, "error", "笔记状态读取失败，未覆盖原文件", notes_err)
		return
	end
	for _, item in ipairs(store_notes.items or {}) do
		if item.id == note.id then
			item.title = title
			item.updatedAt = now_ms()
		end
	end
	store.write_notes(snap.workspace.id, store_notes)
	local abs = paths.join(snap.workspace.root, note.path)
	local raw = platform.read_text(abs, 512 * 1024)
	if raw then
		local nl = string.find(raw, "\n", 1, true)
		local first = if nl then string.sub(raw, 1, nl - 1) else raw
		if string.sub(first, 1, 2) == "# " then
			local rest = if nl then string.sub(raw, nl) else ""
			platform.write_text(abs, "# " .. title .. rest)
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
	local tags = notes_domain.normalize_tags(parts)
	local store_notes, notes_err = store.read_notes_checked(snap.workspace.id)
	if notes_err then
		toast(cx, "error", "笔记状态读取失败，未覆盖原文件", notes_err)
		return
	end
	for _, item in ipairs(store_notes.items or {}) do
		if item.id == note.id then
			item.tags = tags
			item.updatedAt = now_ms()
		end
	end
	store.write_notes(snap.workspace.id, store_notes)
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已更新标签")
end

local function delete_note(state: any, cx: any, note_id: string): ()
	local snap = state.snap
	if not snap then
		return
	end
	local target = nil
	local store_notes, notes_err = store.read_notes_checked(snap.workspace.id)
	if notes_err then
		toast(cx, "error", "笔记状态读取失败，未覆盖原文件", notes_err)
		return
	end
	local kept = {}
	for _, item in ipairs(store_notes.items or {}) do
		if item.id == note_id then
			target = item.path
		else
			table.insert(kept, item)
		end
	end
	store_notes.items = kept
	store.write_notes(snap.workspace.id, store_notes)
	if target and string.sub(target, 1, 6) == "notes/" then
		local abs, _ = paths.resolve_inside(snap.workspace.root, target, is_windows)
		if abs then
			platform.remove(abs)
		end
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
	local name = field_text(state, "name")
	local prompt_text = field_text(state, "prompt")
	if prompt_text == "" then
		toast(cx, "warning", "提示词不能为空")
		return
	end
	if utf8.len(prompt_text) and utf8.len(prompt_text) > 2000 then
		prompt_text = paths.utf8_truncate(prompt_text, 2000)
	end
	if name == "" then
		name = "自定义风格"
	end
	local current, read_err = store.read_teacher_checked(snap.workspace.id)
	if read_err then
		toast(cx, "error", "老师风格状态读取失败，未覆盖原文件", read_err)
		return
	end
	local custom = current.custom or {}
	local now = now_ms()
	if data.id and data.id ~= "" then
		local found = false
		for _, item in ipairs(custom) do
			if item.id == data.id then
				item.name = name
				item.prompt = prompt_text
				item.updatedAt = now
				found = true
				break
			end
		end
		if not found then
			toast(cx, "warning", "自定义风格不存在")
			return
		end
	else
		if #custom >= 12 then
			toast(cx, "warning", "自定义风格最多 12 个")
			return
		end
		table.insert(custom, {
			id = teacher.new_custom_id(now, math.random()),
			name = name,
			prompt = prompt_text,
			createdAt = now,
			updatedAt = now,
		})
	end
	current.custom = custom
	store.write_teacher(snap.workspace.id, current)
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已保存老师风格")
end

local function teacher_delete(state: any, cx: any, id: string): ()
	local snap = state.snap
	local current, read_err = store.read_teacher_checked(snap.workspace.id)
	if read_err then
		toast(cx, "error", "老师风格状态读取失败，未覆盖原文件", read_err)
		return
	end
	local kept = {}
	for _, item in ipairs(current.custom or {}) do
		if item.id ~= id then
			table.insert(kept, item)
		end
	end
	current.custom = kept
	store.write_teacher(snap.workspace.id, current)
	refresh_state(state, cx)
	toast(cx, "success", "已删除自定义风格")
end

local function note_template_save(state: any, cx: any): ()
	local snap = state.snap
	local data = state.overlay and state.overlay.data or {}
	local name = field_text(state, "name")
	local summary = field_text(state, "summary")
	local prompt_text = field_text(state, "prompt")
	if prompt_text == "" then
		toast(cx, "warning", "模板提示词不能为空")
		return
	end
	prompt_text = paths.utf8_truncate(prompt_text, note_templates.PROMPT_MAX)
	if name == "" then
		name = "自定义模板"
	end
	name = paths.utf8_truncate(name, note_templates.NAME_MAX)
	if summary == "" then
		summary = "自定义笔记模板"
	end
	summary = paths.utf8_truncate(summary, note_templates.SUMMARY_MAX)
	local current, read_err = store.read_note_templates_checked(snap.workspace.id)
	if read_err then
		toast(cx, "error", "笔记模板状态读取失败，未覆盖原文件", read_err)
		return
	end
	local custom = current.custom or {}
	local now = now_ms()
	if data.id and data.id ~= "" then
		local found = false
		for _, item in ipairs(custom) do
			if item.id == data.id then
				item.name = name
				item.summary = summary
				item.prompt = prompt_text
				item.updatedAt = now
				found = true
				break
			end
		end
		if not found then
			toast(cx, "warning", "自定义模板不存在")
			return
		end
	else
		if #custom >= note_templates.MAX_CUSTOM then
			toast(cx, "warning", "自定义笔记模板最多 12 个")
			return
		end
		table.insert(custom, {
			id = note_templates.new_custom_id(now, math.random()),
			name = name,
			summary = summary,
			prompt = prompt_text,
			createdAt = now,
			updatedAt = now,
		})
	end
	current.custom = custom
	store.write_note_templates(snap.workspace.id, current)
	close_overlay(state, cx)
	refresh_state(state, cx)
	toast(cx, "success", "已保存笔记模板")
end

local function note_template_delete(state: any, cx: any, id: string): ()
	local snap = state.snap
	local current, read_err = store.read_note_templates_checked(snap.workspace.id)
	if read_err then
		toast(cx, "error", "笔记模板状态读取失败，未覆盖原文件", read_err)
		return
	end
	local kept = {}
	for _, item in ipairs(current.custom or {}) do
		if item.id ~= id then
			table.insert(kept, item)
		end
	end
	current.custom = kept
	store.write_note_templates(snap.workspace.id, current)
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

local function handle_action(state: any, act: string, value: string, cx: any): ()
	local snap = state.snap
	if act == "close" or act == "close_overlay" then
		close_overlay(state, cx)
		return
	elseif act == "new_ws" then
		open_dir_overlay(state, cx, "new")
		return
	elseif act == "import_ws" then
		open_dir_overlay(state, cx, "import")
		return
	elseif act == "manager" then
		state.registry = store.list_workspaces()
		open_overlay(state, cx, "manager", {}, {}, nil)
		return
	elseif act == "open_ws" or act == "manager_open" then
		state.ws_id = value
		state.snap = nil
		state.lesson_id = nil
		state.note_id = nil
		state.tab = "overview"
		if refresh_state(state, cx) then
			store.clear_snapshots(value)
			close_overlay(state, cx)
		end
		return
	elseif act == "switch_ws" then
		state.ws_id = nil
		state.snap = nil
		state.lesson_id = nil
		state.note_id = nil
		state.browser_pane = nil
		state.tab = "overview"
		state.registry = store.list_workspaces()
		publish_widget(nil)
		close_overlay(state, cx)
		return
	elseif act == "refresh" then
		if handle_bus_refresh then
			handle_bus_refresh(state, cx)
		end
		if refresh_state(state, cx) then
			if state.snap and state.snap.curriculum_error then
				toast(cx, "warning", "课纲状态读取失败", state.snap.curriculum_error)
			end
			toast(cx, "info", "已读取最新状态")
		end
		return
	elseif act == "dir_read" then
		local path_text = field_text(state, "path")
		dir_navigate(state, cx, path_text)
		return
	elseif act == "dir_parent" then
		local path_text = field_text(state, "path")
		local parent = paths.parent(path_text)
		if parent then
			dir_navigate(state, cx, parent)
		else
			toast(cx, "info", "已经是最上层")
		end
		return
	elseif act == "dir_nav" then
		dir_navigate(state, cx, value)
		return
	elseif act == "do_create" or act == "do_import" then
		local path_text = field_text(state, "path")
		local result, err = if act == "do_create" then scaffold.create_workspace(path_text) else scaffold.import_workspace(path_text)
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
		return
	end

	local works_without_snap = act == "confirm_yes" or act == "remove_ws_dialog" or act == "remove_ws" or act == "manager_register" or act == "manager_clean" or act == "manager_reset"
	if not snap and not works_without_snap then
		return
	end

	if act == "open_setup" then
		local has_lessons = #all_lessons(snap.curriculum) > 0
		local has_setup = tostring(snap.workspace.setupSessionId or snap.meta.setupSessionId or "") ~= ""
		if snap.workspace.configured or has_setup or has_lessons then
			open_overlay(state, cx, "confirm", {
				title = "继续向配置会话注入提示词",
				body = "当前工作区已完成配置或已有课纲。继续向配置会话注入提示词可能修改 MISSION.md、RESOURCES.md、GLOSSARY.md、NOTES.md 等已有前置配置。确定继续吗？",
				confirm_label = "继续注入",
				action = "open_setup_force",
			}, {}, nil)
		else
			inject_setup_flow(state, cx)
		end
	elseif act == "open_setup_force" then
		close_overlay(state, cx)
		inject_setup_flow(state, cx)
	elseif act == "open_setup_agent" then
		open_setup_agent_flow(state, cx)
	elseif act == "open_main" then
		open_main_flow(state, cx)
	elseif act == "main_seed" then
		inject_main_seed_flow(state, cx)
	elseif act == "curriculum_new_dialog" then
		curriculum_open_new_dialog(state, cx)
	elseif act == "curriculum_rewrite_dialog" then
		curriculum_open_rewrite_dialog(state, cx)
	elseif act == "curriculum_res_toggle" then
		if state.overlay and state.overlay.kind == "curriculum_form" then
			local data = state.overlay.data
			local idx = tonumber(value)
			if idx then
				local selected = data.selected or {}
				data.selected = selected
				selected[idx] = not selected[idx]
			end
		end
	elseif act == "curriculum_submit" then
		curriculum_submit(state, cx)
	elseif act == "curriculum_adjust" then
		curriculum_adjust(state, cx)
	elseif act == "curriculum_edit_dialog" then
		curriculum_edit_dialog(state, cx, value)
	elseif act == "curriculum_edit_save" then
		curriculum_edit_save(state, cx, value)
	elseif act == "curriculum_select" then
		curriculum_select(state, cx, value)
	elseif act == "curriculum_pending_cancel" then
		curriculum_pending_cancel(state, cx)
	elseif act == "curriculum_view" then
		local collection = collection_view(state)
		local target = curriculum.find_curriculum(collection, value)
		if not target then
			toast(cx, "warning", "课纲不存在")
		else
			open_overlay(state, cx, "curriculum_detail", { curriculumId = tostring(target.id or "") }, {}, nil)
		end
	elseif act == "curriculum_delete_dialog" then
		local target = curriculum.find_curriculum(collection_view(state), value)
		if not target then
			toast(cx, "warning", "课纲不存在")
		else
			open_overlay(state, cx, "confirm", {
				title = "删除课纲",
				body = "将删除课纲《"
					.. tostring(target.name or "")
					.. "》的记录、课程文件、视图、课程会话与这些课程上的批注，并从相关笔记中移除已删课程引用；保留独立笔记与学习记录。此操作不可撤销。",
				confirm_label = "删除",
				danger = true,
				action = "curriculum_delete_execute",
				value = value,
			}, {}, nil)
		end
	elseif act == "curriculum_delete_execute" then
		if action_blocked(state, cx) then
			return
		end
		state.after_stop = { kind = "curriculum_delete", id = value, ws_id = state.ws_id }
		if not send_action(state, cx, "stop_workspace_agents", { ws_id = state.ws_id }) then
			state.after_stop = nil
		end
	elseif act == "open_rules" then
		local text = store.read_rules(snap.workspace.id)
		if text == "" then
			text = rules_domain.build(
				store.state_path(snap.workspace.id, "curriculum.draft.json"),
				store.state_path(snap.workspace.id, "curricula.json")
			)
		end
		open_overlay(state, cx, "rules", { text = text }, {}, nil)
	elseif act == "clean_dialog" then
		open_clean_overlay(state, cx)
	elseif act == "reset_dialog" then
		open_reset_overlay(state, cx)
	elseif act == "toggle_clean" then
		if state.overlay and state.overlay.kind == "clean" then
			local selected = state.overlay.data.selected
			selected[value] = not selected[value]
		end
	elseif act == "clean_confirm" then
		if state.overlay and state.overlay.kind == "clean" then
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
			open_overlay(state, cx, "confirm", {
				title = "确认清理产物",
				body = "将删除已勾选的产物：" .. table.concat(labels, "、") .. "。删除后不可恢复；未勾选的学习文件保留。",
				confirm_label = "确认清理",
				danger = true,
				action = "clean_execute",
				value = table.concat(keys, ","),
			}, {}, nil)
		end
	elseif act == "clean_execute" then
		local keys = {}
		for item in string.gmatch(tostring(value or ""), "([^,]+)") do
			table.insert(keys, item)
		end
		begin_clean(state, cx, keys)
	elseif act == "reset_confirm" then
		open_overlay(state, cx, "confirm", {
			title = "确认重置工作台",
			body = "将删除课纲状态与备份、课程文件、学习记录、批注和课程会话；notes/、answers/、assets/course.css、老师风格、笔记索引与辅导会话保留。此操作不可撤销。",
			confirm_label = "确认重置",
			danger = true,
			action = "reset_execute",
		}, {}, nil)
	elseif act == "reset_execute" then
		begin_reset(state, cx)
	elseif act == "confirm_yes" then
		if state.overlay and state.overlay.kind == "confirm" then
			local data = state.overlay.data
			local a = tostring(data.action or "")
			local v = tostring(data.value or "")
			local keep_manager = state.manager_target_ws ~= nil and (a == "clean_execute" or a == "reset_execute")
			close_overlay(state, cx, true, keep_manager)
			if a ~= "" then
				handle_action(state, a, v, cx)
			end
		end
	elseif act == "lesson" then
		state.lesson_id = value
		state.tab = "overview"
		refresh_lesson_links(state)
		local _, picked = find_lesson_any(snap, value)
		if picked then
			open_overlay(state, cx, "lesson_detail", { lessonId = picked.id }, {}, nil)
		end
	elseif act == "open_course" then
		if action_blocked(state, cx) then
			return
		end
		local owner, lesson = find_lesson_any(snap, value)
		if not lesson or not lesson_file_exists(snap.workspace.root, lesson) then
			toast(cx, "warning", "先生成这一课的课程文件")
			return
		end
		local view_path, _, err = build_lesson_view(snap, owner, lesson)
		if not view_path then
			toast(cx, "error", "生成课程视图失败", err)
			return
		end
		send_action(state, cx, "open_lesson", {
			root = snap.workspace.root,
			view_path = view_path,
			lesson_id = lesson.id,
		})
	elseif act == "lesson_open" then
		open_lesson_session_flow(state, cx, value)
	elseif act == "lesson_seed" then
		inject_lesson_flow(state, cx, value, "seed")
	elseif act == "lesson_adjust" then
		inject_lesson_flow(state, cx, value, "adjust")
	elseif act == "lesson_rewrite_dialog" then
		open_overlay(state, cx, "confirm", {
			title = "整节重写",
			body = "让这一课的老师整节重写当前的课程文件；会覆盖同一个文件，其他课不受影响。",
			confirm_label = "整节重写",
			danger = true,
			action = "lesson_rewrite",
			value = value,
		}, {}, nil)
	elseif act == "lesson_rewrite" then
		inject_lesson_flow(state, cx, value, "rewrite")
	elseif act == "lesson_renew" then
		inject_lesson_flow(state, cx, value, "renew")
	elseif act == "toggle_done" then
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
		store.write_curricula(snap.workspace.id, snap.collection)
		write_curricula_md(snap.workspace.root, snap.collection)
		refresh_state(state, cx)
	elseif act == "anno_new" then
		state.lesson_id = value
		open_annotate_overlay(state, cx, value, nil, "", "")
	elseif act == "anno_pick" then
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
	elseif act == "anno_edit" then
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
	elseif act == "anno_delete" then
		open_overlay(state, cx, "confirm", {
			title = "删除批注",
			body = "删除后无法恢复。已生成的笔记不受影响。",
			confirm_label = "删除",
			danger = true,
			action = "del_anno",
			value = value,
		}, {}, nil)
	elseif act == "del_anno" then
		delete_annotation(state, cx, value)
	elseif act == "anno_save" then
		save_annotation(state, cx)
	elseif act == "open_code_link" then
		local parts = split_value(value)
		local lesson_id = parts[1] or ""
		local idx = tonumber(parts[2] or "") or 0
		local _, lesson = find_lesson_any(snap, lesson_id)
		if not lesson or not lesson_file_exists(snap.workspace.root, lesson) then
			return
		end
		local html = platform.read_text(paths.join(snap.workspace.root, lesson.file), 2 * 1024 * 1024)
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
	elseif act == "note_new" then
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
		local title = "第 " .. table.concat((function()
			local nums = {}
			for _, lesson in ipairs(lessons) do
				table.insert(nums, tostring(lesson.no))
			end
			return nums
		end)(), "、") .. " 课笔记"
		open_overlay(state, cx, "note_pick", {
			picked = picked,
			template = note_templates.DEFAULT_NOTE_TEMPLATE,
		}, {
			title = { text = title, multi = false, placeholder = "笔记标题（必填）" },
			request = { text = "", multi = true, placeholder = "额外要求（可选）" },
		}, "title")
	elseif act == "note_toggle" then
		if state.overlay and state.overlay.kind == "note_pick" then
			local picked = state.overlay.data.picked
			picked[value] = not picked[value]
		end
	elseif act == "note_start" then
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
	elseif act == "open_note" then
		local note = find_note_in(snap.notes_store, value)
		if note then
			state.note_id = note.id
			state.tab = "notes"
			load_note_body(state)
			open_overlay(state, cx, "note_detail", { noteId = note.id }, {}, nil)
		end
	elseif act == "note_open" then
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
		if action_blocked(state, cx) then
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
	elseif act == "note_sort_toggle" then
		state.note_sort = if state.note_sort == "asc" then "desc" else "asc"
	elseif act == "anno_open" then
		local item = find_annotation_in(snap.annotations, value)
		if item then
			state.tab = "annotations"
			open_overlay(state, cx, "annotation_detail", { id = item.id }, {}, nil)
		end
	elseif act == "note_doc" then
		local note = find_note_in(snap.notes_store, state.note_id)
		if note and note.path ~= "" then
			send_action(state, cx, "open_doc", { root = snap.workspace.root, rel = note.path })
		end
	elseif act == "note_rename_dialog" then
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_overlay(state, cx, "note_rename", { noteId = note.id }, {
				title = { text = note.title or "", multi = false, placeholder = "笔记标题" },
			}, "title")
		end
	elseif act == "note_rename_save" then
		rename_note(state, cx)
	elseif act == "note_tags_dialog" then
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_overlay(state, cx, "note_tags", { noteId = note.id }, {
				tags = { text = table.concat(note.tags or {}, ", "), multi = false, placeholder = "标签，逗号分隔" },
			}, "tags")
		end
	elseif act == "note_tags_save" then
		save_note_tags(state, cx)
	elseif act == "note_regen" then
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
	elseif act == "note_regen_dialog" then
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_overlay(state, cx, "confirm", {
				title = "重新生成笔记",
				body = "将用模板重新提炼「" .. tostring(note.title or "笔记") .. "」并写入现有笔记文件，当前正文可能被覆盖。",
				confirm_label = "重新生成",
				danger = true,
				action = "note_regen",
			}, {}, nil)
		end
	elseif act == "note_delete_dialog" then
		local note = find_note_in(snap.notes_store, state.note_id)
		if note then
			open_overlay(state, cx, "confirm", {
				title = "删除笔记",
				body = "删除笔记索引条目，并删除 notes/ 下对应的文件。",
				confirm_label = "删除",
				danger = true,
				action = "del_note",
				value = note.id,
			}, {}, nil)
		end
	elseif act == "del_note" then
		delete_note(state, cx, value)
	elseif act == "open_tutor" then
		open_tutor_flow(state, cx)
	elseif act == "inject_tutor_rules" then
		inject_tutor_rules_flow(state, cx)
	elseif act == "ask_tutor_note" then
		local note = find_note_in(snap.notes_store, value)
		if not note then
			toast(cx, "warning", "笔记不存在")
			return
		end
		inject_tutor_handoff_flow(state, cx, prompts.tutor_note_context(prompt_ws(snap), note))
	elseif act == "answer_open_detail" then
		local answer = find_answer_in(snap.answers_store, value)
		if answer then
			state.tab = "answers"
			open_overlay(state, cx, "answer_detail", { answerId = answer.id }, {}, nil)
		end
	elseif act == "open_answer" then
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
	elseif act == "answer_delete_dialog" then
		local answer = find_answer_in(snap.answers_store, value)
		if answer then
			open_overlay(state, cx, "confirm", {
				title = "删除答疑页面",
				body = "将删除答疑页面文件 " .. tostring(answer.path) .. " 及其中的批注，无法恢复。",
				confirm_label = "删除",
				danger = true,
				action = "del_answer",
				value = answer.id,
			}, {}, nil)
		end
	elseif act == "del_answer" then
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
	elseif act == "copy_dep" then
		local items = if type(snap.deps) == "table" and type(snap.deps.items) == "table" then snap.deps.items else {}
		local found = nil
		for _, item in ipairs(items) do
			if type(item) == "table" and item.id == value then
				found = item
				break
			end
		end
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
	elseif act == "deps_refresh" then
		refresh_state(state, cx)
		toast(cx, "info", "已重新检查依赖技能")
	elseif act == "note_template_new" then
		local custom = (store.read_note_templates(snap.workspace.id).custom) or {}
		if #custom >= note_templates.MAX_CUSTOM then
			toast(cx, "warning", "自定义笔记模板最多 12 个")
			return
		end
		open_overlay(state, cx, "note_template_edit", { id = nil }, {
			name = { text = "", multi = false, placeholder = "名称（≤24 字）" },
			summary = { text = "", multi = false, placeholder = "摘要（≤120 字）" },
			prompt = { text = "", multi = true, placeholder = "模板结构与写作提示词（≤2000 字）" },
		}, "name")
	elseif act == "note_template_edit" then
		local found = nil
		for _, item in ipairs((store.read_note_templates(snap.workspace.id).custom) or {}) do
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
	elseif act == "note_template_view" then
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
	elseif act == "note_template_delete_dialog" then
		local name = value
		for _, item in ipairs((store.read_note_templates(snap.workspace.id).custom) or {}) do
			if item.id == value then
				name = item.name
				break
			end
		end
		open_overlay(state, cx, "confirm", {
			title = "删除自定义笔记模板",
			body = "将删除自定义笔记模板「" .. tostring(name) .. "」；已经生成的笔记不受影响。此操作不可撤销。",
			confirm_label = "删除",
			danger = true,
			action = "note_template_delete",
			value = value,
		}, {}, nil)
	elseif act == "note_template_delete" then
		note_template_delete(state, cx, value)
	elseif act == "note_template_save" then
		note_template_save(state, cx)
	elseif act == "teacher_new" then
		if #(snap.teacher_state.custom or {}) >= 12 then
			toast(cx, "warning", "自定义风格最多 12 个")
			return
		end
		open_overlay(state, cx, "teacher_edit", { id = nil }, {
			name = { text = "", multi = false, placeholder = "名称（≤24 字）" },
			prompt = { text = "", multi = true, placeholder = "风格提示词（≤2000 字）" },
		}, "name")
	elseif act == "teacher_edit" then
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
	elseif act == "teacher_view" then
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
	elseif act == "teacher_delete_dialog" then
		local name = value
		for _, item in ipairs(snap.teacher_state.custom or {}) do
			if item.id == value then
				name = item.name
				break
			end
		end
		open_overlay(state, cx, "confirm", {
			title = "删除自定义风格",
			body = "将删除自定义风格「" .. tostring(name) .. "」；已在其他会话里使用的提示词不受影响。此操作不可撤销。",
			confirm_label = "删除",
			danger = true,
			action = "teacher_delete",
			value = value,
		}, {}, nil)
	elseif act == "teacher_delete" then
		teacher_delete(state, cx, value)
	elseif act == "teacher_save" then
		teacher_save(state, cx)
	elseif act == "remove_ws_dialog" then
		local name = value
		for _, ws in ipairs(state.registry or {}) do
			if ws.id == value then
				name = ws.name or ws.root
				break
			end
		end
		open_overlay(state, cx, "confirm", {
			title = "移除工作区",
			body = "只移除「" .. tostring(name) .. "」在列表里的登记；学习目录（含 .workbench 状态）保留，可重新导入恢复。",
			confirm_label = "移除",
			danger = true,
			action = "remove_ws",
			value = value,
		}, {}, nil)
	elseif act == "remove_ws" then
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
	elseif act == "manager_register" then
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
			local meta = store.read_workspace_meta(target.id)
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
	elseif act == "manager_clean" or act == "manager_reset" then
		local previous_ws = state.ws_id
		state.manager_return_ws = previous_ws
		state.manager_target_ws = value
		state.ws_id = value
		if refresh_state(state, cx) then
			if act == "manager_clean" then
				open_clean_overlay(state, cx)
			else
				open_reset_overlay(state, cx)
			end
		else
			state.manager_return_ws = nil
			state.manager_target_ws = nil
			state.ws_id = previous_ws
			refresh_state(state, cx)
			toast(cx, "warning", "无法读取该工作区状态，未执行清理或重置")
		end
	else
		toast(cx, "info", "未识别的操作：" .. tostring(act))
	end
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
						local notes_store, notes_err = store.read_notes_checked(note_ws)
						if not notes_err then
							local changed = false
							for _, item in ipairs(notes_store.items or {}) do
								if item.id == note_id and item.status ~= "failed" then
									item.status = "failed"
									item.updatedAt = now_ms()
									changed = true
								end
							end
							if changed then
								store.write_notes(note_ws, notes_store)
							end
						end
					end
				end
			end
			if op == "open_lesson" then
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
				local after = state.after_stop
				state.after_stop = nil
				if after then
					if after.kind == "clean" then
						execute_clean(state, cx, after.keys)
					elseif after.kind == "reset" then
						execute_reset(state, cx)
					elseif after.kind == "curriculum_delete" then
						execute_curriculum_delete(state, cx, tostring(after.id or ""), tostring(after.ws_id or ""))
					end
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

local function overlay_primary(state: any): (string?, string?)
	local overlay = state.overlay
	if type(overlay) ~= "table" then
		return nil, nil
	end
	local kind = overlay.kind
	if kind == "new" or kind == "import" then
		-- only when a valid root exists
		local path_text = field_text(state, "path")
		local valid = scaffold.validate_root(path_text)
		if valid then
			return (if kind == "new" then "do_create" else "do_import"), ""
		end
		return nil, nil
	elseif kind == "annotate" then
		if field_text(state, "note") == "" then
			return nil, nil
		end
		return "anno_save", ""
	elseif kind == "clean" then
		return "clean_confirm", ""
	elseif kind == "reset" then
		return "reset_confirm", ""
	elseif kind == "note_pick" then
		return "note_start", ""
	elseif kind == "note_rename" then
		return "note_rename_save", ""
	elseif kind == "note_tags" then
		return "note_tags_save", ""
	elseif kind == "teacher_edit" then
		return "teacher_save", ""
	elseif kind == "note_template_edit" then
		return "note_template_save", ""
	elseif kind == "confirm" then
		return "confirm_yes", ""
	end
	return nil, nil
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
		fields = {},
		field_meta = {},
		focus = nil,
		pending_seq = nil,
		pending_op = nil,
		pending_args = nil,
		overlay_parent = nil,
		manager_return_ws = nil,
		manager_target_ws = nil,
		after_stop = nil,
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
			if state.focus then
				state.focus = nil
				pcall(function()
					cx:frame({ { "focus", tern.json.null } })
				end)
				return true
			end
			return false
		end
		if state.overlay then
			local f = state.focus and state.fields[state.focus]
			if f then
				local confirm_key = key.name == "enter" and (not f.multi or key.ctrl or key.meta or key.shift)
				if confirm_key and not key.shift then
					local act = overlay_primary(state)
					if act then
						handle_action(state, act, "", cx)
						return true
					end
					return false
				end
				if field.key(f, key) then
					if state.overlay and state.focus == "layer.ov.path" then
						validate_overlay_path(state)
					end
					if key.name == "enter" and (key.ctrl or key.meta) then
						local act = overlay_primary(state)
						if act then
							handle_action(state, act, "", cx)
						end
					end
					return true
				end
			end
			if key.name == "enter" and (key.ctrl or key.meta) then
				local act = overlay_primary(state)
				if act then
					handle_action(state, act, "", cx)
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
			if state.fields[ev.id] then
				state.focus = ev.id
				local f = state.fields[ev.id]
				f.cursor = field.len16(f.text)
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
				local next_teacher, read_err = store.read_teacher_checked(state.snap.workspace.id)
				if read_err then
					toast(cx, "error", "老师风格状态读取失败，未覆盖原文件", read_err)
					return
				end
				next_teacher.selected = normalize_selected(next_teacher, tostring(ev.value or ""))
				store.write_teacher(state.snap.workspace.id, next_teacher)
				refresh_state(state, cx)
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

function normalize_selected(teacher_state: any, selected: string): string
	if selected == "" then
		return teacher_state.selected
	end
	if teacher.preset_by_id(selected) then
		return selected
	end
	for _, item in ipairs(teacher_state.custom or {}) do
		if item.id == selected then
			return selected
		end
	end
	return teacher_state.selected
end

tern.block.define("workbench", block_def)
