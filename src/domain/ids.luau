--!strict
-- Stable identifiers. Hashing is injected (`tern.sha256` in adapters, a stub
-- in tests) so this module stays pure.

local paths = require("./paths")

local M = {}

function M.base36(n: number): string
	local digits = "0123456789abcdefghijklmnopqrstuvwxyz"
	local x = math.floor(math.abs(n))
	if x == 0 then
		return "0"
	end
	local out = {}
	while x > 0 do
		local rem = x % 36
		table.insert(out, 1, string.sub(digits, rem + 1, rem + 1))
		x = math.floor(x / 36)
	end
	return table.concat(out)
end

-- Fractional callers use [0, 1); deterministic integer callers use the
-- integer itself. Both map into [0, modulo) without collapsing to zero.
function M.custom_salt(rand: number?, modulo: number): number
	local r = tonumber(rand) or 0
	if r >= 1 then
		return math.floor(r) % modulo
	end
	return math.floor(r * modulo) % modulo
end

local function hex_at(hex: string, pos: number, fallback: string): string
	local ch = string.sub(hex, pos, pos)
	if string.match(ch, "^%x$") then
		return ch
	end
	return fallback
end

function M.session_uuid(sha: (string) -> string, ws_id: string, kind: string, key: string, now: number): string
	local hex = string.lower(sha(ws_id .. ":" .. kind .. ":" .. key .. ":" .. tostring(now)))
	local h = string.sub(hex, 1, 32)
	local pos13 = "4"
	local variant_map = { "8", "9", "a", "b" }
	local raw = tonumber(hex_at(h, 17, "0"), 16) or 0
	local pos17 = variant_map[(raw % 4) + 1]
	local uuid = string.sub(h, 1, 12) .. pos13 .. string.sub(h, 14, 16) .. pos17 .. string.sub(h, 18, 32)
	return string.format(
		"%s-%s-%s-%s-%s",
		string.sub(uuid, 1, 8),
		string.sub(uuid, 9, 12),
		string.sub(uuid, 13, 16),
		string.sub(uuid, 17, 20),
		string.sub(uuid, 21, 32)
	)
end

function M.next_session_uuid(
	sha: (string) -> string,
	ws_id: string,
	kind: string,
	key: string,
	now: number,
	taken: { [string]: any }
): string
	local n = now
	for _ = 1, 1000 do
		local id = M.session_uuid(sha, ws_id, kind, key, n)
		if not taken[id] then
			return id
		end
		n += 1
	end
	return M.session_uuid(sha, ws_id, kind, key, now + 1000)
end

function M.workspace_id(sha: (string) -> string, root: string, is_windows: boolean): string
	local key = paths.clean_root(root)
	if is_windows then
		key = string.lower(key)
	end
	return "ws_" .. string.sub(string.lower(sha(key)), 1, 16)
end

function M.view_file(sha: (string) -> string, lesson_id: string): string
	return "lesson_" .. string.sub(string.lower(sha(lesson_id)), 1, 12) .. ".html"
end

return M
