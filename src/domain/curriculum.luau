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

export type NormalizeResult = {
	value: {
		schemaVersion: number,
		topic: string,
		updatedAt: number,
		modules: { any },
	},
	issues: { string },
}

function M.normalize(raw: any, previous: any?, topic: string?): NormalizeResult
	local source: any = if type(raw) == "table" then raw else {}
	local modules_raw = as_array(
		if source.modules ~= nil then source.modules elseif source.curriculum ~= nil then source.curriculum else source.syllabus
	)
	local base: any = if source.restart == true then M.EMPTY else (if type(previous) == "table" then previous else M.EMPTY)
	local prev_lessons: { any } = {}
	for _, module in as_array(base.modules) do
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
						local prev_id_match = if type(lesson.id) == "string" and lesson.id ~= "" then prev_by_id[lesson.id] else nil
						local previous_match = prev_id_match or prev_by_title[title] or nil
						local id = text(lesson.id)
						if id == "" and previous_match then
							id = tostring(previous_match.id or "")
						end
						if id == "" then
							id = "l" .. tostring(no)
						end
						local prev = prev_by_id[id] or previous_match
						local status = if
							type(lesson.status) == "string"
							and (lesson.status == "planned" or lesson.status == "active" or lesson.status == "done")
						then
							lesson.status
						elseif prev and type(prev.status) == "string" then
							prev.status
						else
							"planned"
						local file = text(lesson.file)
						if file == "" and prev then
							file = text(prev.file)
						end
						local session_id = text(lesson.sessionId)
						if session_id == "" and prev then
							session_id = text(prev.sessionId)
						end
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

	local updated = tonumber(source.updatedAt) or 0
	return {
		value = {
			schemaVersion = 1,
			topic = if text(source.topic) ~= "" then text(source.topic) else (topic or ""),
			updatedAt = updated,
			modules = modules,
		},
		issues = issues,
	}
end

export type MergeResult = {
	value: any,
	issues: { string },
	error: string?,
	restarted: boolean,
}

function M.merge_import(raw: any, previous: any?, topic: string?): MergeResult
	if type(raw) ~= "table" then
		local base = if type(previous) == "table" then previous else M.EMPTY
		return { value = base, issues = {}, error = "invalid_json", restarted = false }
	end
	local restarted = raw.restart == true
	local base = if restarted then M.EMPTY else (if type(previous) == "table" then previous else M.EMPTY)
	local result = M.normalize(raw, base, topic)
	if #result.value.modules == 0 then
		return {
			value = if type(previous) == "table" then previous else M.EMPTY,
			issues = result.issues,
			error = "no_modules",
			restarted = false,
		}
	end
	return { value = result.value, issues = result.issues, error = nil, restarted = restarted }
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

function M.find_lesson(curriculum: any, lesson_id: string): any?
	for _, lesson in M.all_lessons(curriculum) do
		if type(lesson) == "table" and lesson.id == lesson_id then
			return lesson
		end
	end
	return nil
end

function M.lesson_file_name(lesson: any): string
	local no = string.format("%04d", tonumber(lesson.no) or 1)
	local slug = paths.slug_title(tostring(lesson.title or ""))
	return "lessons/" .. no .. "-" .. slug .. ".html"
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

local function to_cps(s: string): { number }
	local out: { number } = {}
	for _, cp in utf8.codes(s) do
		table.insert(out, cp)
	end
	return out
end

local function cp_slice(cps: { number }, from: number, to: number): string
	if from > to or from > #cps then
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
		while true do
			local pos = find_cp_seq(cps, neg, at)
			if not pos then
				break
			end
			for _, verb in REWRITE_VERBS do
				local vpos = find_cp_seq(cps, verb, pos + #to_cps(neg))
				if vpos and vpos - (pos + #to_cps(neg)) <= 4 then
					return false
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
