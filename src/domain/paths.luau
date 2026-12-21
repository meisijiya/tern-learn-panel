--!strict
-- Pure lexical path helpers. Path comparisons are case-insensitive on Windows;
-- callers pass `is_windows`. No filesystem access and no realpath checks.

local M = {}

function M.to_posix(s: string): string
	return (string.gsub(tostring(s or ""), "\\", "/"))
end

function M.utf8_truncate(s: string, max_cps: number): string
	if max_cps <= 0 then
		return ""
	end
	local out = {}
	local n = 0
	for _, cp in utf8.codes(s) do
		if n >= max_cps then
			break
		end
		n += 1
		table.insert(out, utf8.char(cp))
	end
	return table.concat(out)
end

function M.slug_title(title: string, max_cps: number?): string
	local limit = max_cps or 50
	local text = tostring(title or "")
	local out = {}
	local n = 0
	local last_dash = true
	local function is_letter_num(cp: number): boolean
		if (cp >= 48 and cp <= 57) or (cp >= 65 and cp <= 90) or (cp >= 97 and cp <= 122) then
			return true
		end
		if cp < 0x80 then
			return false
		end
		-- CJK punctuation, fullwidth punctuation and general punctuation are separators.
		if
			(cp >= 0x2000 and cp <= 0x206F)
			or (cp >= 0x3000 and cp <= 0x303F)
			or (cp >= 0xFF00 and cp <= 0xFF0F)
			or (cp >= 0xFF1A and cp <= 0xFF20)
			or (cp >= 0xFF3B and cp <= 0xFF40)
			or (cp >= 0xFF5B and cp <= 0xFF65)
		then
			return false
		end
		return true
	end
	for _, cp in utf8.codes(text) do
		if is_letter_num(cp) then
			if n >= limit then
				break
			end
			if cp >= 65 and cp <= 90 then
				cp += 32
			end
			table.insert(out, utf8.char(cp))
			n += 1
			last_dash = false
		elseif not last_dash and n < limit then
			table.insert(out, "-")
			last_dash = true
		end
	end
	local slug = table.concat(out):gsub("^-+", ""):gsub("-+$", "")
	if slug == "" then
		return "lesson"
	end
	return slug
end

function M.normalize_rel(rel: string): (string?, string?)
	local s = M.to_posix(tostring(rel or ""))
	if string.find(s, "\0", 1, true) then
		return nil, "invalid_path"
	end
	if string.sub(s, 1, 1) == "/" then
		return nil, "path_outside_workspace"
	end
	if string.match(s, "^%a:") or string.sub(s, 1, 2) == "//" then
		return nil, "path_outside_workspace"
	end
	local parts: { string } = {}
	for part in string.gmatch(s, "[^/]+") do
		if part == ".." then
			return nil, "path_outside_workspace"
		end
		if part ~= "." and part ~= "" then
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/"), nil
end

function M.join(a: string, b: string): string
	local left = M.to_posix(a)
	local right = M.to_posix(b)
	if left == "" then
		return right
	end
	if right == "" then
		return left
	end
	if string.sub(left, -1) == "/" then
		return left .. right
	end
	return left .. "/" .. right
end

function M.dirname(rel: string): string
	local s = M.to_posix(rel):gsub("/+$", "")
	local idx = string.match(s, ".*()/")
	if not idx then
		return ""
	end
	return string.sub(s, 1, idx - 1)
end

function M.basename(rel: string): string
	local s = M.to_posix(rel):gsub("/+$", "")
	return string.match(s, "([^/]+)$") or s
end

function M.clean_root(root: string): string
	local s = M.to_posix(root)
	if #s > 1 then
		s = s:gsub("/+$", "")
	end
	return s
end

function M.resolve_inside(root: string, rel: string, _is_windows: boolean?): (string?, string?)
	local norm = M.normalize_rel(rel)
	if norm == nil then
		return nil, "path_outside_workspace"
	end
	local base = M.clean_root(root)
	if norm == "" then
		return base, nil
	end
	return M.join(base, norm), nil
end

-- Resolve a link target relative to a base directory inside the workspace,
-- collapsing `.` and `..` segments. Paths that leave the workspace return nil.
function M.resolve_relative(base_dir: string, target: string): string?
	local base = M.to_posix(base_dir or "")
	local rel = M.to_posix(target or "")
	if string.find(rel, "\0", 1, true) then
		return nil
	end
	if string.sub(rel, 1, 1) == "/" or string.sub(rel, 1, 2) == "//" or string.match(rel, "^%a:") then
		return nil
	end
	local parts: { string } = {}
	for part in string.gmatch(base, "[^/]+") do
		if part ~= "." and part ~= "" then
			table.insert(parts, part)
		end
	end
	for part in string.gmatch(rel, "[^/]+") do
		if part == "." or part == "" then
			continue
		elseif part == ".." then
			if #parts == 0 then
				return nil
			end
			table.remove(parts)
		else
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/")
end

function M.relative(from_dir: string, target_rel: string): string?
	local from = M.normalize_rel(from_dir)
	local target = M.normalize_rel(target_rel)
	if from == nil or target == nil then
		return nil
	end
	local from_parts: { string } = {}
	for part in string.gmatch(from, "[^/]+") do
		table.insert(from_parts, part)
	end
	local target_parts: { string } = {}
	for part in string.gmatch(target, "[^/]+") do
		table.insert(target_parts, part)
	end
	local common = 0
	while common < #from_parts and common < #target_parts do
		local a = from_parts[common + 1]
		local b = target_parts[common + 1]
		if a ~= b then
			break
		end
		common += 1
	end
	local out: { string } = {}
	for _ = common + 1, #from_parts do
		table.insert(out, "..")
	end
	for i = common + 1, #target_parts do
		table.insert(out, target_parts[i])
	end
	return table.concat(out, "/")
end

function M.percent_encode(s: string, keep_colon: boolean?): string
	local out = {}
	for i = 1, #s do
		local b = string.byte(s, i)
		local keep = (b >= 48 and b <= 57)
			or (b >= 65 and b <= 90)
			or (b >= 97 and b <= 122)
			or b == 45
			or b == 46
			or b == 95
			or b == 126
			or b == 47
			or (keep_colon and b == 58)
		if keep then
			table.insert(out, string.char(b))
		else
			table.insert(out, string.format("%%%02X", b))
		end
	end
	return table.concat(out)
end

function M.percent_decode(s: string): string
	return (string.gsub(s, "%%(%x%x)", function(hex: string)
		return string.char(tonumber(hex, 16) :: number)
	end))
end

function M.file_url(abs: string, is_windows: boolean): string
	local p = M.to_posix(abs)
	if is_windows then
		if string.match(p, "^%a:/") then
			return "file:///" .. M.percent_encode(p, true)
		end
		if string.match(p, "^%a:$") then
			return "file:///" .. p .. "/"
		end
	end
	if string.sub(p, 1, 1) ~= "/" then
		p = "/" .. p
	end
	return "file://" .. M.percent_encode(p, false)
end

function M.norm_compare(s: string, is_windows: boolean): string
	local p = M.clean_root(s)
	if is_windows then
		return string.lower(p)
	end
	return p
end

function M.equal_path(a: string, b: string, is_windows: boolean): boolean
	return M.norm_compare(a, is_windows) == M.norm_compare(b, is_windows)
end

local function workspace_rel_text(rel: string): string
	local posix = M.to_posix(rel):gsub("^%./", ""):gsub("^/+", "")
	return M.clean_root(posix)
end

function M.is_within(rel: string, root: string): boolean
	local base = workspace_rel_text(root)
	if base == "" then
		return false
	end
	local target = workspace_rel_text(rel)
	return target == base or string.sub(target, 1, #base + 1) == base .. "/"
end

function M.is_inside(root: string, abs: string, is_windows: boolean): boolean
	local r = M.norm_compare(root, is_windows)
	local c = M.norm_compare(abs, is_windows)
	return c == r or string.sub(c, 1, #r + 1) == r .. "/"
end

function M.parent(path: string): string?
	local p = M.clean_root(path)
	if p == "" then
		return nil
	end
	if string.match(p, "^%a:/$") then
		return nil
	end
	if p == "/" then
		return nil
	end
	local idx = string.match(p, ".*()/")
	if not idx then
		return nil
	end
	local parent = string.sub(p, 1, idx - 1)
	if parent == "" then
		return if string.sub(p, 1, 1) == "/" then "/" else nil
	end
	if string.match(parent, "^%a:$") then
		return parent .. "/"
	end
	return parent
end

return M
