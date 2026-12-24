--!strict
-- Curriculum normalization and merge semantics ported from learn-workbench-miniapp.

local paths = require("./paths")

local M = {}

M.EMPTY = {
	schemaVersion = 1,
	topic = "",
	updatedAt = 0,
	modules = {} :: { any },
}

function M.empty_curriculum(topic: string?): any
	return { schemaVersion = 1, topic = topic or "", updatedAt = 0, modules = {} }
end

function M.empty_collection(topic: string?): any
	return { schemaVersion = 2, topic = topic or "", updatedAt = 0, currentId = "", curricula = {} }
end

M.DRAFT_SCHEMA_VERSION = 2
M.DRAFT_MODES = { "new", "adjust", "rewrite" }
M.RESTART_RULE = '`"restart": true` 只重置目标课纲（默认当前课纲）的课程文件、学习记录、批注与课程会话，让这份课纲从第 1 课重新开始；其他课纲、独立笔记与学习记录保留。没有这个字段，就只会按标题合并、保留旧进度。'

local DRAFT_ERROR_TEXT: { [string]: string } = {
	invalid_json = "JSON 格式无效或缺少 mode/targetId",
	target_mismatch = "草稿的 mode/targetId 与待确认课纲不一致",
	target_exists = "目标课纲已存在",
	target_missing = "目标课纲不存在",
	no_current = "没有当前课纲",
	missing_name = "缺少课纲名称 name",
	missing_intent = "缺少路线说明 intent",
	no_modules = "缺少有效模块或课程",
}

function M.draft_error_summary(code: string, pending: any): string
	local base = DRAFT_ERROR_TEXT[code] or ("草稿校验失败：" .. code)
	if type(pending) == "table" then
		local mode = tostring(pending.mode or "")
		local target = tostring(pending.targetId or "")
		if mode ~= "" or target ~= "" then
			return base .. "（待确认：" .. mode .. " " .. target .. "）"
		end
	end
	return base
end

function M.draft_error_record(code: string, pending: any, draft: any, now: number, detail: string): any
	local expected = if type(pending) == "table" then pending else nil
	local source = if type(draft) == "table" then draft else nil
	local function field(value: any, key: string): string
		if type(value) ~= "table" then
			return ""
		end
		return tostring(value[key] or "")
	end
	return {
		schemaVersion = 1,
		error = code,
		message = M.draft_error_summary(code, expected),
		detail = detail,
		mode = field(source, "mode"),
		targetId = field(source, "targetId"),
		expectedMode = field(expected, "mode"),
		expectedTargetId = field(expected, "targetId"),
		at = now,
	}
end

local function draft_scope_label(mode: any, target: any): string
	local mode_text = tostring(mode or "")
	local target_text = tostring(target or "")
	if mode_text == "" and target_text == "" then
		return ""
	end
	if mode_text ~= "" and target_text ~= "" then
		return mode_text .. " " .. target_text
	end
	return if mode_text ~= "" then mode_text else target_text
end

function M.format_draft_error(info: any, time_text: string): string
	local source = if type(info) == "table" then info else {}
	local code = tostring(source.error or "")
	local message = tostring(source.message or "")
	local parts: { string } = {}
	if message == "" then
		table.insert(parts, "课纲草稿校验失败：" .. code)
	elseif code ~= "" then
		table.insert(parts, "课纲草稿校验失败：" .. message .. "（" .. code .. "）")
	else
		table.insert(parts, "课纲草稿校验失败：" .. message)
	end
	local actual = draft_scope_label(source.mode, source.targetId)
	local expected = draft_scope_label(source.expectedMode, source.expectedTargetId)
	if actual ~= "" or expected ~= "" then
		table.insert(
			parts,
			"；当前 " .. (if actual ~= "" then actual else "（无）") .. "，期望 " .. (if expected ~= "" then expected else "（无）")
		)
	end
	local detail = tostring(source.detail or "")
	if detail ~= "" then
		table.insert(parts, "；原因 " .. detail)
	end
	if time_text ~= "" then
		table.insert(parts, "；" .. time_text)
	end
	return table.concat(parts)
end

function M.draft_schema_text(mode: string?, target_id: string?, restart: boolean?): string
	local m = mode or table.concat(M.DRAFT_MODES, "|")
	local target = target_id or "<课纲 id>"
	local restart_field = if restart then ',"restart":true' else ""
	return string.format(
		'{"schemaVersion":%d,"mode":"%s","targetId":"%s"%s,"name":"...","intent":"...","resources":["工作区相对路径"],"modules":[{"title":"...","goal":"...","lessons":[{"title":"...","objective":"...","minutes":20}]}]}',
		M.DRAFT_SCHEMA_VERSION,
		m,
		target,
		restart_field
	)
end

local function as_array(value: any): { any }
	if type(value) == "table" then
		return value
	end
	return {}
end

local function text(value: any, fallback: string?): string
	if type(value) == "string" then
		return string.match(value, "^%s*(.-)%s*$") or ""
	end
	if type(value) == "number" then
		return tostring(value)
	end
	return fallback or ""
end

local function to_minutes(value: any): number
	local n = tonumber(value)
	if n == nil or n ~= n or n == math.huge or n == -math.huge then
		return 20
	end
	n = math.floor(n + 0.5)
	if n < 10 then
		return 10
	elseif n > 60 then
		return 60
	end
	return n
end

local function clone_used(source: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	if type(source) == "table" then
		for id, on in source do
			if on and type(id) == "string" then
				out[id] = true
			elseif on and type(id) == "number" then
				out[tostring(id)] = true
			end
		end
	end
	return out
end

local function unique_id(base: string, used: { [string]: boolean }): string
	local id = base
	if used[id] then
		local n = 2
		while used[id .. "-" .. tostring(n)] do
			n += 1
		end
		id = id .. "-" .. tostring(n)
	end
	used[id] = true
	return id
end

export type NormalizeOptions = {
	curriculumId: string?,
	usedLessonIds: { [string]: boolean }?,
}

export type NormalizeResult = {
	value: {
		schemaVersion: number,
		id: string,
		name: string,
		intent: string,
		resources: { string },
		createdAt: number,
		updatedAt: number,
		resetAt: number,
		topic: string,
		modules: { any },
	},
	issues: { string },
}

function M.normalize_resources(list: any): { string }
	local out: { string } = {}
	if type(list) ~= "table" then
		return out
	end
	local seen: { [string]: boolean } = {}
	for _, item in ipairs(list) do
		if #out >= 100 then
			break
		end
		if type(item) == "string" then
			local s = string.match(item, "^%s*(.-)%s*$") or ""
			s = string.gsub(s, "\\", "/")
			while string.sub(s, 1, 2) == "./" do
				s = string.sub(s, 3)
			end
			local norm = paths.normalize_rel(s)
			if norm ~= nil and norm ~= "" and not seen[norm] then
				seen[norm] = true
				table.insert(out, norm)
			end
		end
	end
	return out
end

function M.normalize(raw: any, previous: any?, topic: string?, opts: NormalizeOptions?): NormalizeResult
	local source: any = if type(raw) == "table" then raw else {}
	local meta_base: any = if type(previous) == "table" then previous else {}
	local modules_base: any = if source.restart == true then M.EMPTY else meta_base
	local curriculum_id = if opts and type(opts.curriculumId) == "string" then text(opts.curriculumId) else ""
	local used = clone_used(if opts then opts.usedLessonIds else nil)

	local modules_raw = as_array(
		if source.modules ~= nil then source.modules elseif source.curriculum ~= nil then source.curriculum else source.syllabus
	)
	local prev_lessons: { any } = {}
	for _, module in as_array(modules_base.modules) do
		for _, lesson in as_array(module.lessons) do
			table.insert(prev_lessons, lesson)
		end
	end
	local prev_by_id: { [string]: any } = {}
	local prev_by_title: { [string]: any } = {}
	for _, lesson in prev_lessons do
		if type(lesson) == "table" then
			if type(lesson.id) == "string" and lesson.id ~= "" then
				prev_by_id[lesson.id] = lesson
			end
			if type(lesson.title) == "string" and lesson.title ~= "" then
				prev_by_title[lesson.title] = lesson
			end
		end
	end
	local issues: { string } = {}
	local no = 0
	local modules: { any } = {}

	for module_index, module in ipairs(modules_raw) do
		if type(module) == "table" then
			local lessons_raw = as_array(if module.lessons ~= nil then module.lessons else module.items)
			local lessons: { any } = {}
			for _, lesson in ipairs(lessons_raw) do
				if type(lesson) == "table" then
					local title = text(if lesson.title ~= nil then lesson.title else lesson.name)
					if title == "" then
						table.insert(issues, "模块 " .. tostring(module_index) .. " 有一节课缺少 title")
					else
						no += 1
						local raw_id = text(lesson.id)
						local previous_match = (if raw_id ~= "" then prev_by_id[raw_id] else nil) or prev_by_title[title] or nil
						local base_id = raw_id
						if base_id == "" and previous_match then
							base_id = text(previous_match.id)
						end
						if base_id == "" then
							if curriculum_id ~= "" then
								base_id = curriculum_id .. "-l" .. tostring(no)
							else
								base_id = "l" .. tostring(no)
							end
						end
						local id = unique_id(base_id, used)
						local prev = prev_by_id[base_id] or previous_match
						if prev == nil and raw_id ~= "" and base_id ~= raw_id then
							prev = prev_by_id[id] or previous_match
						end
						local status = if prev and type(prev.status) == "string" then
							prev.status
						elseif
							type(lesson.status) == "string"
							and (lesson.status == "planned" or lesson.status == "active" or lesson.status == "done")
						then
							lesson.status
						else
							"planned"
						local file = if prev then text(prev.file) else text(lesson.file)
						if file ~= "" then
							local norm = paths.normalize_rel(file)
							if norm == nil or string.sub(norm, 1, 8) ~= "lessons/" or string.sub(norm, -5) ~= ".html" then
								file = ""
							else
								file = norm
							end
						end
						local session_id = if prev then text(prev.sessionId) else text(lesson.sessionId)
						table.insert(lessons, {
							id = id,
							no = no,
							title = title,
							objective = text(if lesson.objective ~= nil then lesson.objective else lesson.goal),
							minutes = to_minutes(if lesson.minutes ~= nil then lesson.minutes else lesson.estimateMinutes),
							status = status,
							file = file,
							sessionId = session_id,
							notes = text(lesson.notes),
						})
					end
				end
			end
			if #lessons > 0 then
				local m_id = text(module.id)
				if m_id == "" then
					m_id = "m" .. tostring(module_index)
				end
				local m_title = text(if module.title ~= nil then module.title else module.name)
				if m_title == "" then
					m_title = "模块 " .. tostring(module_index)
				end
				table.insert(modules, {
					id = m_id,
					title = m_title,
					goal = text(if module.goal ~= nil then module.goal else module.description),
					lessons = lessons,
				})
			end
		end
	end

	local function meta_string(key: string): string
		if type(source[key]) == "string" and text(source[key]) ~= "" then
			return text(source[key])
		end
		if type(meta_base[key]) == "string" then
			return tostring(meta_base[key])
		end
		return ""
	end

	local id = meta_string("id")
	if id == "" then
		id = curriculum_id
	end
	local resources: { string }
	if source.resources ~= nil then
		resources = M.normalize_resources(source.resources)
	elseif type(meta_base.resources) == "table" then
		resources = M.normalize_resources(meta_base.resources)
	else
		resources = {}
	end
	local created = tonumber(source.createdAt) or tonumber(meta_base.createdAt) or 0
	local updated = tonumber(source.updatedAt) or tonumber(meta_base.updatedAt) or 0
	local reset = tonumber(source.resetAt) or tonumber(meta_base.resetAt) or 0
	return {
		value = {
			schemaVersion = 1,
			id = id,
			name = meta_string("name"),
			intent = meta_string("intent"),
			resources = resources,
			createdAt = created,
			updatedAt = updated,
			resetAt = reset,
			topic = if text(source.topic) ~= "" then text(source.topic) else (if text(meta_base.topic) ~= "" then text(meta_base.topic) else (topic or "")),
			modules = modules,
		},
		issues = issues,
	}
end

local function valid_curriculum_id(value: string): boolean
	return value ~= "" and string.match(value, "^[%w_%-]+$") ~= nil
end

local function collection_lesson_ids(collection: any, exclude_id: string?): { [string]: boolean }
	local used: { [string]: boolean } = {}
	if type(collection) ~= "table" then
		return used
	end
	for _, curr in as_array(collection.curricula) do
		if type(curr) == "table" and tostring(curr.id or "") ~= (exclude_id or "") then
			for _, lesson in M.all_lessons(curr) do
				if type(lesson) == "table" and type(lesson.id) == "string" and lesson.id ~= "" then
					used[lesson.id] = true
				end
			end
		end
	end
	return used
end

export type CollectionResult = {
	value: any,
	issues: { string },
}

function M.normalize_collection(raw: any, topic: string?, now: number?): CollectionResult
	local source: any = if type(raw) == "table" then raw else {}
	local issues: { string } = {}
	local used: { [string]: boolean } = {}
	local list: { any } = {}
	local seen_ids: { [string]: boolean } = {}
	for _, entry in ipairs(as_array(source.curricula)) do
		if type(entry) == "table" then
			local cid = text(entry.id)
			if cid == "" or not valid_curriculum_id(cid) or seen_ids[cid] then
				local n = 1
				local max_seen = 0
				for id, _ in seen_ids do
					local num = string.match(id, "^c(%d+)$")
					if num then
						max_seen = math.max(max_seen, tonumber(num) or 0)
					end
				end
				cid = "c" .. tostring(math.max(max_seen, #list) + n)
				while seen_ids[cid] do
					n += 1
					cid = "c" .. tostring(math.max(max_seen, #list) + n)
				end
			end
			seen_ids[cid] = true
			local res = M.normalize(entry, nil, topic, { curriculumId = cid, usedLessonIds = used })
			for _, item in res.issues do
				table.insert(issues, item)
			end
			local value = res.value
			value.id = cid
			for _, lesson in M.all_lessons(value) do
				if type(lesson) == "table" and type(lesson.id) == "string" and lesson.id ~= "" then
					used[lesson.id] = true
				end
			end
			table.insert(list, value)
		end
	end
	local current_id = text(source.currentId)
	if current_id == "" or not seen_ids[current_id] then
		current_id = if #list > 0 then tostring(list[1].id) else ""
	end
	return {
		value = {
			schemaVersion = 2,
			topic = if text(source.topic) ~= "" then text(source.topic) else (topic or ""),
			updatedAt = tonumber(source.updatedAt) or now or 0,
			currentId = current_id,
			curricula = list,
		},
		issues = issues,
	}
end

function M.migrate_legacy(raw: any, topic: string?, now: number?, meta: any?): any
	local collection = M.empty_collection(topic)
	if type(raw) ~= "table" then
		return collection
	end
	local now_ms = tonumber(now) or tonumber(raw.updatedAt) or 0
	local info: any = if type(meta) == "table" then meta else {}
	local normalized = M.normalize(raw, raw, topic, { curriculumId = "c1" })
	local curr = {
		id = "c1",
		name = "第 1 期",
		intent = "",
		resources = {} :: { string },
		createdAt = tonumber(info.createdAt) or now_ms,
		updatedAt = tonumber(raw.updatedAt) or now_ms,
		resetAt = tonumber(info.resetAt) or 0,
		modules = normalized.value.modules,
	}
	collection.topic = if text(raw.topic) ~= "" then text(raw.topic) else (topic or "")
	collection.updatedAt = tonumber(raw.updatedAt) or now_ms
	collection.currentId = "c1"
	table.insert(collection.curricula, curr)
	return collection
end

function M.find_curriculum(collection: any, id: string?): any?
	if type(collection) ~= "table" or not id or id == "" then
		return nil
	end
	for _, curr in as_array(collection.curricula) do
		if type(curr) == "table" and tostring(curr.id or "") == id then
			return curr
		end
	end
	return nil
end

function M.current(collection: any): any?
	if type(collection) ~= "table" then
		return nil
	end
	local id = tostring(collection.currentId or "")
	if id == "" then
		return nil
	end
	return M.find_curriculum(collection, id)
end

function M.find_lesson_owner(collection: any, lesson_id: string?): (any?, any?)
	if type(collection) ~= "table" or not lesson_id or lesson_id == "" then
		return nil, nil
	end
	for _, curr in as_array(collection.curricula) do
		if type(curr) == "table" then
			local lesson = M.find_lesson(curr, lesson_id)
			if lesson then
				return curr, lesson
			end
		end
	end
	return nil, nil
end

function M.next_curriculum_id(collection: any): string
	local max = 0
	if type(collection) == "table" then
		for _, curr in as_array(collection.curricula) do
			if type(curr) == "table" then
				local num = string.match(tostring(curr.id or ""), "^c(%d+)$")
				if num then
					max = math.max(max, tonumber(num) or 0)
				end
			end
		end
	end
	return "c" .. tostring(max + 1)
end

function M.next_curriculum_name(collection: any): string
	local count = if type(collection) == "table" then #as_array(collection.curricula) else 0
	return "第 " .. tostring(count + 1) .. " 期"
end

function M.uncovered_resources(candidate_files: any, collection: any): { string }
	local out: { string } = {}
	if type(candidate_files) ~= "table" then
		return out
	end
	local resources: { string } = {}
	if type(collection) == "table" then
		for _, curr in as_array(collection.curricula) do
			if type(curr) == "table" then
				for _, item in as_array(curr.resources) do
					if type(item) == "string" and item ~= "" then
						table.insert(resources, item)
					end
				end
			end
		end
	end
	for _, raw in ipairs(candidate_files) do
		if type(raw) == "string" and raw ~= "" then
			local covered = false
			for _, resource in resources do
				if paths.is_within(raw, resource) then
					covered = true
					break
				end
			end
			if not covered then
				table.insert(out, raw)
			end
		end
	end
	return out
end

export type MergeDraftResult = {
	collection: any,
	targetId: string,
	curriculum: any?,
	created: boolean,
	restarted: boolean,
	issues: { string },
	error: string?,
}

export type ChangePlan = {
	mode: string,
	targetId: string,
	restart: boolean,
	issues: { string },
	error: string?,
	collection: any,
	entry: any?,
	created: boolean,
	topic: string,
	now: number,
}

local function draft_failure(collection: any, target_id: string?, error_code: string): MergeDraftResult
	return {
		collection = collection,
		targetId = target_id or "",
		curriculum = nil,
		created = false,
		restarted = false,
		issues = {},
		error = error_code,
	}
end

local function copy_collection(collection: any, curricula: { any }, updated_at: number): any
	return {
		schemaVersion = 2,
		topic = tostring(collection.topic or ""),
		updatedAt = updated_at,
		currentId = tostring(collection.currentId or ""),
		curricula = curricula,
	}
end

local function plan_failure(
	original: any,
	mode: string,
	target_id: string?,
	error_code: string,
	topic: string,
	now_ms: number
): ChangePlan
	return {
		mode = mode,
		targetId = target_id or "",
		restart = false,
		issues = {},
		error = error_code,
		collection = original,
		entry = nil,
		created = false,
		topic = topic,
		now = now_ms,
	}
end

function M.plan_change(collection: any, draft: any, pending: any, context: any): ChangePlan
	local original: any = if type(collection) == "table" then collection else M.empty_collection()
	local context_table: any = if type(context) == "table" then context else {}
	local topic = tostring(context_table.topic or "")
	local now_ms = tonumber(context_table.now) or 0
	local pending_table: any = if type(pending) == "table" then pending else nil
	if type(draft) ~= "table" then
		return plan_failure(original, "", "", "invalid_json", topic, now_ms)
	end
	local mode = tostring(draft.mode or "")
	local target_id = ""
	if pending_table then
		if mode ~= tostring(pending_table.mode or "") or tostring(draft.targetId or "") ~= tostring(pending_table.targetId or "") then
			return plan_failure(original, mode, tostring(draft.targetId or ""), "target_mismatch", topic, now_ms)
		end
		target_id = tostring(pending_table.targetId or "")
		if mode == "new" then
			if M.find_curriculum(original, target_id) then
				return plan_failure(original, mode, target_id, "target_exists", topic, now_ms)
			end
		elseif mode == "adjust" or mode == "rewrite" then
			if not M.find_curriculum(original, target_id) then
				return plan_failure(original, mode, target_id, "target_missing", topic, now_ms)
			end
		else
			return plan_failure(original, mode, target_id, "invalid_json", topic, now_ms)
		end
	else
		if mode ~= "new" and mode ~= "adjust" and mode ~= "rewrite" then
			return plan_failure(original, mode, "", "invalid_json", topic, now_ms)
		end
		if mode == "new" then
			local desired = text(draft.targetId)
			if valid_curriculum_id(desired) and not M.find_curriculum(original, desired) then
				target_id = desired
			else
				target_id = M.next_curriculum_id(original)
			end
		else
			local desired = text(draft.targetId)
			if desired ~= "" and M.find_curriculum(original, desired) then
				target_id = desired
			else
				local current_id = tostring(original.currentId or "")
				if current_id ~= "" and M.find_curriculum(original, current_id) then
					target_id = current_id
				else
					return plan_failure(original, mode, "", "no_current", topic, now_ms)
				end
			end
		end
	end

	if mode == "new" then
		local name = text(draft.name)
		if name == "" then
			return plan_failure(original, mode, target_id, "missing_name", topic, now_ms)
		end
		local intent = text(draft.intent)
		if intent == "" then
			return plan_failure(original, mode, target_id, "missing_intent", topic, now_ms)
		end
		local used = collection_lesson_ids(original, nil)
		local normalized = M.normalize(draft, nil, topic, { curriculumId = target_id, usedLessonIds = used })
		if #normalized.value.modules == 0 then
			return plan_failure(original, mode, target_id, "no_modules", topic, now_ms)
		end
		local entry = {
			id = target_id,
			name = name,
			intent = intent,
			resources = M.normalize_resources(draft.resources),
			createdAt = now_ms,
			updatedAt = now_ms,
			resetAt = 0,
			modules = normalized.value.modules,
		}
		return {
			mode = mode,
			targetId = target_id,
			restart = false,
			issues = normalized.issues,
			error = nil,
			collection = original,
			entry = entry,
			created = true,
			topic = topic,
			now = now_ms,
		}
	end

	local target = M.find_curriculum(original, target_id)
	if not target then
		return plan_failure(original, mode, target_id, "target_missing", topic, now_ms)
	end
	local restarted = (pending_table ~= nil and tostring(pending_table.mode or "") == "rewrite")
		or draft.restart == true
	local used = collection_lesson_ids(original, target_id)
	local base = if restarted then M.empty_curriculum(topic) else target
	local normalized = M.normalize(draft, base, topic, { curriculumId = target_id, usedLessonIds = used })
	if #normalized.value.modules == 0 then
		return plan_failure(original, mode, target_id, "no_modules", topic, now_ms)
	end
	local name = text(draft.name)
	if name == "" then
		name = tostring(target.name or "")
	end
	local intent = text(draft.intent)
	if intent == "" then
		intent = tostring(target.intent or "")
	end
	local resources: { string }
	if type(draft.resources) == "table" then
		resources = M.normalize_resources(draft.resources)
	else
		resources = M.normalize_resources(target.resources)
	end
	local entry = {
		id = target_id,
		name = name,
		intent = intent,
		resources = resources,
		createdAt = tonumber(target.createdAt) or 0,
		updatedAt = now_ms,
		resetAt = if restarted then now_ms else (tonumber(target.resetAt) or 0),
		modules = normalized.value.modules,
	}
	return {
		mode = mode,
		targetId = target_id,
		restart = restarted,
		issues = normalized.issues,
		error = nil,
		collection = original,
		entry = entry,
		created = false,
		topic = topic,
		now = now_ms,
	}
end

function M.merge_draft(plan: ChangePlan): MergeDraftResult
	local original: any = if type(plan.collection) == "table" then plan.collection else M.empty_collection()
	if plan.error then
		return draft_failure(original, plan.targetId, plan.error)
	end
	local now_ms = tonumber(plan.now) or 0
	local entry = plan.entry
	if plan.created then
		local curricula: { any } = {}
		for _, curr in as_array(original.curricula) do
			table.insert(curricula, curr)
		end
		table.insert(curricula, entry)
		local next_collection = copy_collection(original, curricula, now_ms)
		next_collection.currentId = plan.targetId
		return {
			collection = next_collection,
			targetId = plan.targetId,
			curriculum = entry,
			created = true,
			restarted = false,
			issues = plan.issues,
		}
	end
	local curricula: { any } = {}
	for _, curr in as_array(original.curricula) do
		if type(curr) == "table" and tostring(curr.id or "") == plan.targetId then
			table.insert(curricula, entry)
		else
			table.insert(curricula, curr)
		end
	end
	local next_collection = copy_collection(original, curricula, now_ms)
	return {
		collection = next_collection,
		targetId = plan.targetId,
		curriculum = entry,
		created = false,
		restarted = plan.restart,
		issues = plan.issues,
	}
end

function M.all_lessons(curriculum: any): { any }
	local out: { any } = {}
	if type(curriculum) ~= "table" then
		return out
	end
	for _, module in as_array(curriculum.modules) do
		for _, lesson in as_array(module.lessons) do
			table.insert(out, lesson)
		end
	end
	return out
end

function M.progress(curr: any): (number, number)
	local lessons = M.all_lessons(curr)
	local done = 0
	for _, lesson in ipairs(lessons) do
		if lesson.status == "done" then
			done += 1
		end
	end
	return done, #lessons
end

function M.all_collection_lessons(collection: any): { any }
	local out: { any } = {}
	if type(collection) ~= "table" then
		return out
	end
	for _, curr in as_array(collection.curricula) do
		for _, lesson in M.all_lessons(curr) do
			table.insert(out, lesson)
		end
	end
	return out
end

function M.find_lesson(curriculum: any, lesson_id: string): any?
	for _, lesson in M.all_lessons(curriculum) do
		if type(lesson) == "table" and lesson.id == lesson_id then
			return lesson
		end
	end
	return nil
end

function M.resolve_lesson_target(root: string, owner: any, lesson: any, exists: (string) -> boolean): string
	local file = if type(lesson) == "table" and type(lesson.file) == "string" then lesson.file else ""
	if file ~= "" then
		local norm = paths.normalize_rel(file)
		if norm ~= nil and string.sub(norm, 1, 8) == "lessons/" and string.sub(norm, -5) == ".html" and exists(paths.join(root, norm)) then
			return norm
		end
	end
	local owner_id = if type(owner) == "table" then tostring(owner.id or "") else ""
	return M.lesson_file_name(owner_id, lesson)
end

function M.lesson_file_name(curriculum_id: string, lesson: any): string
	local no = string.format("%04d", tonumber(lesson.no) or 1)
	local slug = paths.slug_title(tostring(lesson.title or ""))
	local prefix = tostring(curriculum_id or "")
	if prefix ~= "" then
		if not valid_curriculum_id(prefix) then
			prefix = ""
		else
			prefix = prefix .. "-"
		end
	end
	return "lessons/" .. prefix .. no .. "-" .. slug .. ".html"
end

local function fingerprint(value: any): string
	if type(value) ~= "table" then
		return "null"
	end
	local modules: { string } = {}
	for _, module in as_array(value.modules) do
		local m_title = if type(module) == "table" then text(module.title) else ""
		local lessons: { string } = {}
		if type(module) == "table" then
			for _, lesson in as_array(module.lessons) do
				if type(lesson) == "table" then
					table.insert(
						lessons,
						string.format("%q|%q|%d", text(lesson.title), text(lesson.goal or lesson.objective), tonumber(lesson.minutes) or 0)
					)
				end
			end
		end
		table.insert(modules, string.format("%q[%s]", m_title, table.concat(lessons, ",")))
	end
	return table.concat(modules, ";")
end

function M.changed(next: any, previous: any): boolean
	if type(next) ~= "table" then
		return false
	end
	if type(previous) ~= "table" then
		return true
	end
	return fingerprint(next) ~= fingerprint(previous)
end

local REWRITE_VERBS = { "重写", "重新写", "重做", "重新生成", "重新排", "整份换", "换一份" }
local NEGATIONS = { "不要", "别", "不用", "先不", "只", "别急" }
local NEGATION_PREFIX_BLOCK = {
	"特", "区", "分", "类", "个", "告", "级", "性", "差", "鉴", "辨", "识", "离", "派", "送", "惜", "永", "临", "道",
}
local NEGATION_SUFFIX_BLOCK = { "的", "人", "处", "样", "个", "国", "家", "太" }

local function in_list(list: { string }, value: string): boolean
	for _, item in list do
		if item == value then
			return true
		end
	end
	return false
end

local function to_cps(s: string): { number }
	local out: { number } = {}
	for _, cp in utf8.codes(s) do
		table.insert(out, cp)
	end
	return out
end

local function cp_slice(cps: { number }, from: number, to: number): string
	if from > to or from < 1 or from > #cps then
		return ""
	end
	local out = {}
	for i = from, math.min(to, #cps) do
		table.insert(out, utf8.char(cps[i]))
	end
	return table.concat(out)
end

local function find_cp_seq(cps: { number }, seq: string, start_at: number?): number?
	local needle = to_cps(seq)
	local start = start_at or 1
	for i = start, #cps - #needle + 1 do
		local ok = true
		for j = 1, #needle do
			if cps[i + j - 1] ~= needle[j] then
				ok = false
				break
			end
		end
		if ok then
			return i
		end
	end
	return nil
end

function M.wants_rewrite(input: string?): boolean
	local said = string.gsub(tostring(input or ""), "%s+", "")
	if said == "" then
		return false
	end
	local cps = to_cps(said)
	-- Negations before rewrite verbs within four characters.
	for _, neg in NEGATIONS do
		local at = 1
		local neg_len = #to_cps(neg)
		while true do
			local pos = find_cp_seq(cps, neg, at)
			if not pos then
				break
			end
			local usable = true
			if neg == "别" then
				local before = cp_slice(cps, pos - 1, pos - 1)
				local after = cp_slice(cps, pos + 1, pos + 1)
				if in_list(NEGATION_PREFIX_BLOCK, before) or in_list(NEGATION_SUFFIX_BLOCK, after) then
					usable = false
				end
			end
			if usable then
				for _, verb in REWRITE_VERBS do
					local vpos = find_cp_seq(cps, verb, pos + neg_len)
					if vpos and vpos - (pos + neg_len) <= 4 then
						return false
					end
				end
			end
			at = pos + 1
		end
	end
	for _, verb in REWRITE_VERBS do
		local at = 1
		while true do
			local pos = find_cp_seq(cps, verb, at)
			if not pos then
				break
			end
			local after = cp_slice(cps, pos + #to_cps(verb), pos + #to_cps(verb) + 6)
			local before = cp_slice(cps, math.max(1, pos - 6), pos - 1)
			if string.find(after, "课纲", 1, true) or string.find(before, "课纲", 1, true) then
				return true
			end
			at = pos + 1
		end
	end
	return false
end

return M
