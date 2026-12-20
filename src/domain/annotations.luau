--!strict
-- Lesson annotations: bounds, ids, CRUD helpers.

local paths = require("./paths")
local ids = require("./ids")

local M = {}

M.QUOTE_MAX = 600
M.NOTE_MAX = 4000
M.MAX_ITEMS = 1000

local function trim(s: string): string
	return string.match(s, "^%s*(.-)%s*$") or ""
end

function M.new_id(now: number, rand: number?): string
	local salt = ids.custom_salt(rand, 36 * 36 * 36)
	return "an_" .. ids.base36(now) .. "_" .. ids.base36(salt)
end

function M.normalize_item(item: any): any?
	if type(item) ~= "table" then
		return nil
	end
	local id = tostring(item.id or "")
	local lesson_id = tostring(item.lessonId or "")
	local note = paths.utf8_truncate(trim(tostring(item.note or "")), M.NOTE_MAX)
	if id == "" or lesson_id == "" or note == "" then
		return nil
	end
	return {
		id = id,
		lessonId = lesson_id,
		quote = paths.utf8_truncate(trim(tostring(item.quote or "")), M.QUOTE_MAX),
		note = note,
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
				if #items >= M.MAX_ITEMS then
					break
				end
			end
		end
	end
	return { schemaVersion = 1, items = items }
end

function M.add(annotations: any, lesson_id: string, quote: string, note: string, now: number, rand: number?): any?
	local current = M.normalize(annotations)
	if #current.items >= M.MAX_ITEMS then
		return nil
	end
	local clean_note = paths.utf8_truncate(trim(tostring(note or "")), M.NOTE_MAX)
	if trim(lesson_id or "") == "" or clean_note == "" then
		return nil
	end
	local item = {
		id = M.new_id(now, rand),
		lessonId = lesson_id,
		quote = paths.utf8_truncate(trim(tostring(quote or "")), M.QUOTE_MAX),
		note = clean_note,
		createdAt = now,
		updatedAt = now,
	}
	table.insert(current.items, item)
	return current
end

function M.update(annotations: any, id: string, quote: string?, note: string?, now: number): any?
	local current = M.normalize(annotations)
	local found = false
	for _, item in current.items do
		if item.id == id then
			if quote ~= nil then
				item.quote = paths.utf8_truncate(trim(tostring(quote)), M.QUOTE_MAX)
			end
			if note ~= nil then
				local clean = paths.utf8_truncate(trim(tostring(note)), M.NOTE_MAX)
				if clean == "" then
					return nil
				end
				item.note = clean
			end
			item.updatedAt = now
			found = true
			break
		end
	end
	if not found then
		return nil
	end
	return current
end

function M.remove(annotations: any, id: string): any?
	local current = M.normalize(annotations)
	local kept: { any } = {}
	local removed = false
	for _, item in current.items do
		if item.id == id then
			removed = true
		else
			table.insert(kept, item)
		end
	end
	if not removed then
		return nil
	end
	current.items = kept
	return current
end

function M.for_lesson(annotations: any, lesson_id: string): { any }
	local current = M.normalize(annotations)
	local out: { any } = {}
	for _, item in current.items do
		if item.lessonId == lesson_id then
			table.insert(out, item)
		end
	end
	return out
end

return M
