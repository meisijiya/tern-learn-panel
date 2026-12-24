--!strict
-- Note index and Markdown tag parsing.

local paths = require("./paths")

local M = {}

M.NOTE_TAG_LIMIT = 6
M.NOTE_TAG_CHARS = 24

local function trim(s: string): string
	return string.match(s, "^%s*(.-)%s*$") or ""
end

function M.normalize_tags(input: any): { string }
	local out: { string } = {}
	if type(input) ~= "table" then
		return out
	end
	for _, raw in ipairs(input) do
		local tag = trim(tostring(raw or ""))
		tag = string.gsub(tag, "^#+", "")
		tag = paths.utf8_truncate(trim(tag), M.NOTE_TAG_CHARS)
		if tag ~= "" then
			local exists = false
			for _, old in out do
				if old == tag then
					exists = true
					break
				end
			end
			if not exists then
				table.insert(out, tag)
			end
		end
		if #out >= M.NOTE_TAG_LIMIT then
			break
		end
	end
	return out
end

function M.note_id_for_path(sha: (string) -> string, rel: string): string
	local posix = paths.to_posix(rel)
	return "n_" .. string.sub(string.lower(sha(posix)), 1, 12)
end

function M.note_file_name(title: string, y: number, m: number, d: number, hh: number, mm: number): string
	local slug = paths.slug_title(title, 36)
	local name = string.format(
		"notes/%04d-%02d-%02d-%s-%02d%02d.md",
		y,
		m,
		d,
		slug,
		hh,
		mm
	)
	return name
end

-- Split a tag string on commas, fullwidth commas and dunhao.
local function split_tags(s: string): { string }
	local norm = string.gsub(s, "，", ",")
	norm = string.gsub(norm, "、", ",")
	local out: { string } = {}
	for part in string.gmatch(norm, "[^,]+") do
		table.insert(out, part)
	end
	return out
end

export type ParsedNote = {
	tags: { string },
	title: string,
	body: string,
	has_tag_line: boolean,
}

local function skip_leading_space(s: string): number
	local i = 1
	while i <= #s do
		local b = string.byte(s, i)
		if b == 32 or b == 9 or b == 10 or b == 13 then
			i += 1
		else
			break
		end
	end
	return i
end

-- Reads an optional first `<!-- wb-tags: ... -->` comment line and `# 标题`,
-- and returns the remaining Markdown body for rendering.
function M.parse_note(text: string): ParsedNote
	local raw = tostring(text or "")
	raw = string.gsub(raw, "^\239\187\191", "")
	local tags: { string } = {}
	local has_tag_line = false
	local body = raw
	local p = skip_leading_space(raw)
	if string.sub(raw, p, p) == "`" then
		p += 1
	end
	if string.lower(string.sub(raw, p, p + 3)) == "<!--" then
		local close_at = string.find(raw, "-->", p + 4, true)
		if close_at then
			local comment = string.sub(raw, p + 4, close_at - 1)
			local tag_body = string.match(comment, "^%s*[Ww][Bb]%-[Tt][Aa][Gg][Ss]%s*:%s*(.-)%s*$")
			if tag_body then
				tags = M.normalize_tags(split_tags(tag_body))
				has_tag_line = true
				local after = string.sub(raw, close_at + 3)
				if string.sub(after, 1, 1) == "`" then
					after = string.sub(after, 2)
				end
				local nl = string.find(after, "\n", 1, true)
				if nl then
					body = string.sub(after, nl + 1)
				else
					body = ""
				end
			end
		end
	end
	local title = ""
	local start = skip_leading_space(body)
	local nl = string.find(body, "\n", start, true)
	local first_line = string.sub(body, start, if nl then nl - 1 else #body):gsub("\r$", "")
	if string.sub(first_line, 1, 2) == "# " then
		title = trim(string.sub(first_line, 3))
		if nl then
			body = string.sub(body, nl + 1)
		else
			body = ""
		end
	end
	body = trim(body)
	return { tags = tags, title = title, body = body, has_tag_line = has_tag_line }
end

local function normalize_status(status: any): string
	if status == "ready" or status == "failed" or status == "running" then
		return status
	end
	return "running"
end

function M.normalize_item(item: any): any?
	if type(item) ~= "table" or type(item.id) ~= "string" or item.id == "" then
		return nil
	end
	local lesson_ids: { string } = {}
	if type(item.lessonIds) == "table" then
		for _, id in ipairs(item.lessonIds) do
			if type(id) == "string" then
				table.insert(lesson_ids, id)
			end
		end
	end
	local raw_path = tostring(item.path or "")
	local path = ""
	if raw_path ~= "" then
		local norm = paths.normalize_rel(raw_path)
		if norm ~= nil and string.sub(norm, 1, 6) == "notes/" and string.sub(norm, -3) == ".md" then
			path = norm
		end
	end
	return {
		id = item.id,
		title = tostring(item.title or ""),
		path = path,
		lessonIds = lesson_ids,
		sessionId = tostring(item.sessionId or ""),
		status = normalize_status(item.status),
		templateId = tostring(item.templateId or ""),
		tags = M.normalize_tags(if type(item.tags) == "table" then item.tags else {}),
		request = paths.utf8_truncate(trim(tostring(item.request or "")), 8000),
		createdAt = tonumber(item.createdAt) or 0,
		updatedAt = tonumber(item.updatedAt) or 0,
	}
end

function M.normalize(raw: any): any
	local source: any = if type(raw) == "table" then raw else {}
	local items: { any } = {}
	if type(source.items) == "table" then
		for _, item in ipairs(source.items) do
			local normalized = M.normalize_item(item)
			if normalized then
				table.insert(items, normalized)
			end
		end
	end
	return { schemaVersion = 1, items = items }
end

-- Serialize the index for notes.json. Kept next to normalize so a new field
-- cannot be persisted without also being normalized.
function M.to_storage(index: any, array: ((any) -> any)?): any
	local norm = M.normalize(index)
	local a = array or function(x: any): any
		return x
	end
	local items_out = {}
	for _, item in norm.items do
		table.insert(items_out, {
			id = item.id,
			title = item.title,
			path = item.path,
			lessonIds = a(item.lessonIds or {}),
			sessionId = item.sessionId,
			status = item.status,
			templateId = item.templateId,
			request = item.request or "",
			tags = a(item.tags or {}),
			createdAt = item.createdAt,
			updatedAt = item.updatedAt,
		})
	end
	return { schemaVersion = 1, items = a(items_out) }
end

-- Drop entries whose files vanished (ready/failed only), keep running entries,
-- and adopt Markdown files under notes/ that the index does not know yet.
-- `files` is an array of `{ path, title? }`.
function M.reconcile(index: any, files: { any }, sha: (string) -> string, now: number): any
	local current = M.normalize(index)
	local known: { [string]: boolean } = {}
	local alive: { [string]: boolean } = {}
	for _, file in files do
		if type(file) == "table" and type(file.path) == "string" then
			alive[file.path] = true
		end
	end
	local kept: { any } = {}
	for _, item in current.items do
		if item.status == "running" or item.path == "" then
			table.insert(kept, item)
			if item.path ~= "" then
				known[item.path] = true
			end
		elseif alive[item.path] then
			table.insert(kept, item)
			known[item.path] = true
		end
	end
	for _, file in files do
		if type(file) == "table" and type(file.path) == "string" and not known[file.path] then
			local rel = file.path
			if string.sub(rel, 1, 6) == "notes/" then
				local title = tostring(file.title or "")
				if title == "" then
					title = paths.basename(rel):gsub("%.md$", "")
				end
				table.insert(kept, {
					id = M.note_id_for_path(sha, rel),
					title = title,
					path = rel,
					lessonIds = {},
					sessionId = "",
					status = "ready",
					templateId = "",
					tags = M.normalize_tags(if type(file.tags) == "table" then file.tags else {}),
					request = "",
					createdAt = now,
					updatedAt = now,
				})
				known[rel] = true
			end
		end
	end
	return { schemaVersion = 1, items = kept }
end

function M.apply_patch(data: any, patch: any, now: number): (any?, string?)
	local p: any = if type(patch) == "table" then patch else {}
	if type(data.items) ~= "table" then
		data.items = {}
	end
	local items: { any } = data.items
	local function find_item(id: any): any?
		for _, item in ipairs(items) do
			if item.id == id then
				return item
			end
		end
		return nil
	end
	local OPS: { [string]: () -> (any?, string?) } = {
		rename = function()
			local title = tostring(p.title or "")
			if string.match(title, "^%s*$") then
				return nil, "empty_title"
			end
			local item = find_item(p.id)
			if not item then
				return nil, "note_missing"
			end
			item.title = title
			item.updatedAt = now
			return item, nil
		end,
		set_tags = function()
			local item = find_item(p.id)
			if not item then
				return nil, "note_missing"
			end
			item.tags = M.normalize_tags(p.tags)
			item.updatedAt = now
			return item, nil
		end,
		delete = function()
			local kept: { any } = {}
			local removed = ""
			for _, item in ipairs(items) do
				if item.id == p.id then
					removed = tostring(item.path or "")
				else
					table.insert(kept, item)
				end
			end
			data.items = kept
			return removed, nil
		end,
		put = function()
			local item = p.item
			if type(item) ~= "table" then
				return nil, "invalid_item"
			end
			local kept: { any } = {}
			local replaced = false
			for _, old in ipairs(items) do
				if old.id == item.id then
					table.insert(kept, item)
					replaced = true
				else
					table.insert(kept, old)
				end
			end
			if not replaced then
				table.insert(kept, item)
			end
			data.items = kept
			return item, nil
		end,
		update = function()
			local item = find_item(p.id)
			if not item then
				return nil, "note_missing"
			end
			for _, key in { "status", "path", "title", "request", "sessionId", "templateId", "lessonIds" } do
				if p[key] ~= nil then
					item[key] = p[key]
				end
			end
			if p.tags ~= nil then
				item.tags = M.normalize_tags(p.tags)
			end
			item.updatedAt = now
			return item, nil
		end,
		fail_running = function()
			local changed = 0
			for _, item in ipairs(items) do
				if item.status == "running" then
					item.status = "failed"
					item.updatedAt = now
					changed += 1
				end
			end
			return changed, nil
		end,
		replace = function()
			local next_data = p.data
			if type(next_data) ~= "table" or type(next_data.items) ~= "table" then
				return nil, "invalid_item"
			end
			data.items = next_data.items
			return data, nil
		end,
		drop_lesson_refs = function()
			local target_ids: { [string]: boolean } = if type(p.lesson_ids) == "table" then p.lesson_ids else {}
			for _, item in ipairs(items) do
				local kept: { any } = {}
				for _, lid in ipairs(item.lessonIds or {}) do
					if not target_ids[tostring(lid)] then
						table.insert(kept, lid)
					end
				end
				item.lessonIds = kept
			end
			return data, nil
		end,
	}
	local handler = OPS[tostring(p.op or "")]
	if not handler then
		return nil, "invalid_op"
	end
	return handler()
end

return M
