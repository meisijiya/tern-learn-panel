--!strict
-- Pure helpers for routing browser lesson-view link markers.

local paths = require("./paths")

local M = {}

-- View copies live at `<workspace>/.workbench/views/lesson_<hash>.html`.
-- Recover the workspace root from the browser block URL so link routing
-- survives window restarts, plugin reloads, and transient view-root loss.
function M.workspace_root_from_view_url(url: string): string?
	local raw = tostring(url or "")
	local base = string.match(raw, "^([^#]*)") or raw
	base = string.match(base, "^([^?]*)") or base
	local rest = string.match(base, "^[fF][iI][lL][eE]:///(.*)$")
	if not rest then
		return nil
	end
	local decoded = paths.percent_decode(rest)
	if not string.match(decoded, "^%a:/") then
		decoded = "/" .. decoded
	end
	local root = string.match(decoded, "^(.*)/%.workbench/views/[^/]+$")
	if not root or root == "" then
		return nil
	end
	return root
end

function M.parse_query(query: string): { [string]: string }
	local out: { [string]: string } = {}
	if query == "" then
		return out
	end
	for pair in string.gmatch(query, "[^&]+") do
		local k, v = string.match(pair, "^([^=]*)=(.*)$")
		if not k then
			k, v = pair, ""
		end
		out[paths.percent_decode(k)] = paths.percent_decode(v or "")
	end
	return out
end

function M.parse_open_hash(hash: string): { rel: string, line: number? }?
	local marker = tostring(hash or "")
	if string.sub(marker, 1, 9) ~= "tlw-open=" then
		return nil
	end
	local query = M.parse_query(marker)
	local rel = query.rel or ""
	if rel == "" then
		return nil
	end
	local line_no = tonumber(query.line)
	if line_no and line_no < 1 then
		line_no = nil
	end
	return { rel = rel, line = line_no }
end

return M
