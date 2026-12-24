--!strict
-- Text field model for block `key` handling. Cursors use UTF-16 code units,
-- matching Tern's input/editor `cursor` prop.

local M = {}

export type Field = {
	text: string,
	cursor: number,
	multi: boolean,
	placeholder: string?,
}

local function len16(s: string): number
	local n = 0
	for _, cp in utf8.codes(s) do
		n += if cp > 0xFFFF then 2 else 1
	end
	return n
end

function M.len16(s: string): number
	return len16(s)
end

-- Build byte offsets for each UTF-16 boundary of s.
local function boundaries(s: string): { number }
	local out = { 0 }
	local n = 0
	for _, cp in utf8.codes(s) do
		local bytes = #utf8.char(cp)
		local width = if cp > 0xFFFF then 2 else 1
		for step = 1, width do
			local at = n + step
			local byte_at = #out > 0 and out[#out] or 0
			-- Intermediate surrogate halves stay at the start of the codepoint.
			while #out <= at do
				table.insert(out, if step == width then byte_at + bytes else byte_at)
			end
		end
		n += width
	end
	return out
end

local function byte_of(s: string, units: number): number
	local b = boundaries(s)
	local idx = math.clamp(units, 0, #b - 1)
	return b[idx + 1]
end

function M.new(text: string?, multi: boolean?): Field
	local t = tostring(text or "")
	return { text = t, cursor = len16(t), multi = multi == true }
end

local function scan_boundaries(s: string, visit: (number, number) -> number?): number
	local u = 0
	for _, cp in utf8.codes(s) do
		local width = if cp > 0xFFFF then 2 else 1
		local stop = visit(u, u + width)
		if stop then
			return stop
		end
		u += width
	end
	return u
end

local function boundary_unit(s: string, units: number, edge: string): number
	local target = math.clamp(units, 0, len16(s))
	local found: number? = nil
	scan_boundaries(s, function(start, finish)
		if target > start and target < finish then
			found = if edge == "start" then start else finish
			return found
		end
		return nil
	end)
	if found ~= nil then
		return found
	end
	return target
end

local function prev_boundary(s: string, cursor: number): number
	local out = 0
	return scan_boundaries(s, function(start, finish)
		if start >= cursor then
			return out
		end
		if finish >= cursor then
			return start
		end
		out = finish
		return nil
	end)
end

local function next_boundary(s: string, cursor: number): number
	return scan_boundaries(s, function(_, finish)
		if finish > cursor then
			return finish
		end
		return nil
	end)
end

local function replace(field: Field, start: number, finish: number, insert: string): boolean
	local s = field.text
	local start_u = boundary_unit(s, start, "start")
	local finish_u = if finish == start then start_u else boundary_unit(s, finish, "finish")
	local a = byte_of(s, start_u)
	local b = byte_of(s, finish_u)
	field.text = string.sub(s, 1, a) .. insert .. string.sub(s, b + 1)
	field.cursor = math.min(start_u + len16(insert), len16(field.text))
	return true
end

function M.insert(field: Field, text: string): boolean
	if text == nil or text == "" then
		return false
	end
	return replace(field, field.cursor, field.cursor, text)
end

local function cursor_home(field: Field): number
	local before = string.sub(field.text, 1, byte_of(field.text, field.cursor))
	local last_nl = 0
	for i = 1, #before do
		if string.byte(before, i) == 10 then
			last_nl = i
		end
	end
	-- Count UTF-16 units in the line up to the newline.
	return len16(string.sub(field.text, 1, last_nl))
end

local function cursor_end(field: Field): number
	local start = byte_of(field.text, field.cursor)
	local nl = string.find(field.text, "\n", start + 1, true)
	local end_units = if nl then len16(string.sub(field.text, 1, nl - 1)) else len16(field.text)
	return end_units
end

function M.key(field: Field, key: any): boolean
	local name = key.name
	if name == "paste" then
		return M.insert(field, tostring(key.text or ""))
	end
	if name == "backspace" then
		if field.cursor <= 0 then
			return false
		end
		return replace(field, field.cursor - 1, field.cursor, "")
	elseif name == "delete" then
		if field.cursor >= len16(field.text) then
			return false
		end
		return replace(field, field.cursor, field.cursor + 1, "")
	elseif name == "left" then
		local target = prev_boundary(field.text, field.cursor)
		if target == field.cursor then
			return false
		end
		field.cursor = target
		return true
	elseif name == "right" then
		local target = next_boundary(field.text, field.cursor)
		if target == field.cursor then
			return false
		end
		field.cursor = target
		return true
	elseif name == "home" then
		local target = cursor_home(field)
		if target == field.cursor then
			return false
		end
		field.cursor = target
		return true
	elseif name == "end" then
		local target = cursor_end(field)
		if target == field.cursor then
			return false
		end
		field.cursor = target
		return true
	elseif name == "up" then
		local target = cursor_home(field)
		if target == field.cursor then
			return false
		end
		field.cursor = target
		return true
	elseif name == "down" then
		local target = cursor_end(field)
		if target == field.cursor then
			return false
		end
		field.cursor = target
		return true
	elseif name == "enter" then
		if not field.multi then
			return false
		end
		return M.insert(field, "\n")
	elseif name == "tab" then
		return false
	end
	if key.ctrl or key.meta or key.alt then
		return false
	end
	local text = key.text
	if type(text) == "string" and text ~= "" then
		return M.insert(field, text)
	end
	if name == "space" then
		return M.insert(field, " ")
	end
	return false
end

return M
