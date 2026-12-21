--!strict

local paths = require("./paths")

local M = {}

M.DIR = "answers"
M.MAX_ITEMS = 1000
M.TITLE_MAX = 80
M.WARN_PAGES = 50
M.WARN_BYTES = 20 * 1024 * 1024

local function trim(s: string): string
	return string.match(tostring(s or ""), "^%s*(.-)%s*$") or ""
end

function M.answer_id_for_path(sha: (string) -> string, rel: string): string
	local posix = paths.to_posix(rel)
	return "a_" .. string.sub(string.lower(sha(posix)), 1, 12)
end

local function decode_entities(s: string): string
	local out = s
	out = string.gsub(out, "&lt;", "<")
	out = string.gsub(out, "&gt;", ">")
	out = string.gsub(out, "&quot;", '"')
	out = string.gsub(out, "&#39;", "'")
	out = string.gsub(out, "&nbsp;", " ")
	out = string.gsub(out, "&amp;", "&")
	return out
end

function M.title_from_html(html: string, fallback: string): string
	local raw = tostring(html or "")
	local lower = string.lower(raw)
	local title = ""
	local open_at = string.find(lower, "<title>", 1, true)
	if open_at then
		local start_at = open_at + 7
		local close_at = string.find(lower, "</title>", start_at, true)
		if close_at then
			title = string.sub(raw, start_at, close_at - 1)
		end
	end
	title = string.gsub(title, "<[^>]*>", " ")
	title = decode_entities(title)
	title = trim(string.gsub(title, "%s+", " "))
	title = paths.utf8_truncate(title, M.TITLE_MAX)
	if title == "" then
		return fallback
	end
	return title
end

local function basename_no_ext(rel: string): string
	local base = paths.basename(rel)
	return (string.gsub(base, "%.html$", ""))
end

local function valid_rel(raw: any): string?
	if type(raw) ~= "string" then
		return nil
	end
	local rel = paths.normalize_rel(raw)
	if rel == nil then
		return nil
	end
	if string.sub(rel, 1, 8) ~= "answers/" then
		return nil
	end
	if string.sub(rel, -5) ~= ".html" then
		return nil
	end
	return rel
end

local function normalize_item(item: any): any?
	if type(item) ~= "table" or type(item.id) ~= "string" or item.id == "" then
		return nil
	end
	local rel = valid_rel(item.path)
	if rel == nil then
		return nil
	end
	return {
		id = item.id,
		title = paths.utf8_truncate(tostring(item.title or ""), M.TITLE_MAX),
		path = rel,
		hash = tostring(item.hash or ""),
		bytes = tonumber(item.bytes) or 0,
		createdAt = tonumber(item.createdAt) or 0,
		updatedAt = tonumber(item.updatedAt) or 0,
	}
end

function M.normalize(raw: any): any
	local source: any = if type(raw) == "table" then raw else {}
	local items: { any } = {}
	local seen: { [string]: boolean } = {}
	if type(source.items) == "table" then
		for _, item in ipairs(source.items) do
			local normalized = normalize_item(item)
			if normalized and not seen[normalized.path] then
				seen[normalized.path] = true
				table.insert(items, normalized)
				if #items >= M.MAX_ITEMS then
					break
				end
			end
		end
	end
	return { schemaVersion = 1, items = items }
end

function M.reconcile(index: any, files: { any }, sha: (string) -> string, now: number): any
	local current = M.normalize(index)
	local by_path: { [string]: any } = {}
	for _, item in ipairs(current.items) do
		by_path[item.path] = item
	end
	local disk: { [string]: any } = {}
	local order: { string } = {}
	for _, file in files do
		if type(file) == "table" then
			local rel = valid_rel(file.path)
			if rel and disk[rel] == nil then
				disk[rel] = file
				table.insert(order, rel)
			end
		end
	end
	local kept: { any } = {}
	local seen: { [string]: boolean } = {}
	for _, item in ipairs(current.items) do
		local file = disk[item.path]
		if file then
			seen[item.path] = true
			local html = if type(file.html) == "string" then file.html else nil
			local next_item = {
				id = item.id,
				title = item.title,
				path = item.path,
				hash = item.hash,
				bytes = item.bytes,
				createdAt = item.createdAt,
				updatedAt = item.updatedAt,
			}
			if html ~= nil then
				local next_hash = sha(html)
				if next_hash ~= item.hash then
					next_item.title = M.title_from_html(html, basename_no_ext(item.path))
					next_item.hash = next_hash
					next_item.bytes = #html
					next_item.updatedAt = now
				end
			end
			table.insert(kept, next_item)
		end
	end
	for _, rel in ipairs(order) do
		if not seen[rel] then
			local file = disk[rel]
			local html = if type(file.html) == "string" then file.html else nil
			local fallback = basename_no_ext(rel)
			local title = if html ~= nil then M.title_from_html(html, fallback) else fallback
			table.insert(kept, {
				id = M.answer_id_for_path(sha, rel),
				title = title,
				path = rel,
				hash = if html ~= nil then sha(html) else "",
				bytes = if html ~= nil then #html else 0,
				createdAt = now,
				updatedAt = now,
			})
		end
	end
	table.sort(kept, function(a: any, b: any): boolean
		local ta = tonumber(a.updatedAt) or 0
		local tb = tonumber(b.updatedAt) or 0
		if ta == tb then
			return tostring(a.id or "") < tostring(b.id or "")
		end
		return ta > tb
	end)
	while #kept > M.MAX_ITEMS do
		table.remove(kept)
	end
	return { schemaVersion = 1, items = kept }
end

function M.total_bytes(index: any): number
	local total = 0
	local source = if type(index) == "table" and type(index.items) == "table" then index.items else {}
	for _, item in ipairs(source) do
		if type(item) == "table" then
			total += tonumber(item.bytes) or 0
		end
	end
	return total
end

function M.needs_cleanup_hint(index: any): boolean
	local count = if type(index) == "table" and type(index.items) == "table" then #index.items else 0
	return count > M.WARN_PAGES or M.total_bytes(index) > M.WARN_BYTES
end

return M
