--!strict
-- Builds a self-contained lesson view copy for the browser block.

local paths = require("./paths")

local M = {}

M.CSP =
	"default-src 'none'; style-src 'unsafe-inline' file:; script-src 'unsafe-inline' file:; img-src file: data:; font-src file: data:; media-src file: data:; connect-src 'none'; form-action 'none'; object-src 'none'"
M.MAX_CSS_BYTES = 512 * 1024

local function json_string(s: string): string
	local out = { '"' }
	for i = 1, #s do
		local b = string.byte(s, i)
		if b == 34 then
			table.insert(out, '\\"')
		elseif b == 92 then
			table.insert(out, "\\\\")
		elseif b == 8 then
			table.insert(out, "\\b")
		elseif b == 12 then
			table.insert(out, "\\f")
		elseif b == 10 then
			table.insert(out, "\\n")
		elseif b == 13 then
			table.insert(out, "\\r")
		elseif b == 9 then
			table.insert(out, "\\t")
		elseif b < 32 then
			table.insert(out, string.format("\\u%04x", b))
		elseif b == 60 then
			table.insert(out, "\\u003c")
		else
			table.insert(out, string.char(b))
		end
	end
	table.insert(out, '"')
	return table.concat(out)
end

local function json_number(n: any): string
	local v = tonumber(n) or 0
	if v ~= v or v == math.huge or v == -math.huge then
		return "0"
	end
	if v == math.floor(v) then
		return string.format("%d", v)
	end
	return tostring(v)
end

local function json_string_map(map: any): string
	if type(map) ~= "table" then
		return "{}"
	end
	local keys: { string } = {}
	for key, value in pairs(map) do
		if type(key) == "string" and type(value) == "string" and key ~= "" and value ~= "" then
			table.insert(keys, key)
		end
	end
	table.sort(keys)
	local out: { string } = {}
	for _, key in ipairs(keys) do
		table.insert(out, json_string(key) .. ":" .. json_string(map[key]))
	end
	return "{" .. table.concat(out, ",") .. "}"
end

local function json_annotations(items: any): string
	local out: { string } = {}
	if type(items) == "table" then
		for _, raw_item in ipairs(items) do
			local item: any = raw_item
			if type(item) == "table" then
				table.insert(
					out,
					'{"id":'
						.. json_string(tostring(item.id or ""))
						.. ',"quote":'
						.. json_string(tostring(item.quote or ""))
						.. ',"note":'
						.. json_string(tostring(item.note or ""))
						.. "}"
				)
			end
		end
	end
	return "[" .. table.concat(out, ",") .. "]"
end

local function strip_csp_meta(html: string): string
	local lower = string.lower(html)
	local head_start, head_open_end = string.find(lower, "<head[^>]*>")
	if not head_start then
		return html
	end
	local head_close_start = string.find(lower, "</head>", head_open_end + 1, true)
	if not head_close_start then
		return html
	end
	local head_part = string.sub(html, head_start, head_close_start - 1)
	local cleaned = string.gsub(head_part, "<[mM][eE][tT][aA]%s+[^>]*>", function(tag: string): string
		local tag_lower = string.lower(tag)
		if string.find(tag_lower, "http-equiv", 1, true) and string.find(tag_lower, "content-security-policy", 1, true) then
			return ""
		end
		return tag
	end)
	return string.sub(html, 1, head_start - 1) .. cleaned .. string.sub(html, head_close_start)
end

local function inline_styles(html: string, opts: any): string
	local rel = tostring(opts.rel or opts.lessonRel or "")
	local lesson_dir = paths.dirname(rel)
	local read_asset: any = opts.read_asset
	if type(read_asset) ~= "function" then
		return html
	end
	return (string.gsub(html, "<[lL][iI][nN][kK]%s+[^>]*>", function(tag: string): string
		local lower = string.lower(tag)
		if not string.find(lower, "stylesheet", 1, true) or not string.find(lower, "rel", 1, true) then
			return tag
		end
		local href = string.match(tag, '[hH][rR][eE][fF]%s*=%s*"([^"]*)"')
			or string.match(tag, "[hH][rR][eE][fF]%s*=%s*'([^']*)'")
		if not href or href == "" then
			return tag
		end
		local href_lower = string.lower(href)
		if
			string.sub(href_lower, 1, 2) == "//"
			or string.match(href_lower, "^[a-z][a-z0-9+.-]*:")
			or string.sub(href_lower, 1, 1) == "/"
		then
			return tag
		end
		-- Drop a query or fragment from the local stylesheet path.
		local bare = string.match(href, "^[^?#]*") or href
		bare = paths.percent_decode(bare)
		local resolved = paths.resolve_relative(lesson_dir, bare)
		if not resolved then
			return tag
		end
		local fn: any = read_asset
		local css = fn(resolved)
		if type(css) ~= "string" or #css == 0 or #css > M.MAX_CSS_BYTES then
			return tag
		end
		return "<style>\n" .. css .. "\n</style>"
	end))
end

function M.build(lesson_html: string, opts: any): string
	local ws_id = tostring(opts.wsId or opts.ws_id or "")
	local lesson_id = tostring(opts.lessonId or opts.lesson_id or "")
	local rel = tostring(opts.rel or opts.lessonRel or "")
	local base_url = tostring(opts.baseUrl or opts.base_url or "")
	local reset_at = tonumber(opts.resetAt or opts.reset_at) or 0
	local annotations = opts.annotations or {}
	local route_base = tostring(opts.routeBase or opts.route_base or "tern-learn-workbench://")
	local route_enabled = opts.routeEnabled == true or opts.route_enabled == true
	local link_map = opts.linkMap or opts.link_map
	local bridge = tostring(opts.bridge or "")

	local payload = "{"
		.. '"wsId":' .. json_string(ws_id)
		.. ',"lessonId":' .. json_string(lesson_id)
		.. ',"rel":' .. json_string(rel)
		.. ',"resetAt":' .. json_number(reset_at)
		.. ',"annotations":' .. json_annotations(annotations)
		.. ',"routeBase":' .. json_string(route_base)
		.. ',"routeEnabled":' .. (if route_enabled then "true" else "false")
		.. ',"linkMap":' .. json_string_map(link_map)
		.. "}"

	local head = '<meta charset="utf-8"><base href="'
		.. base_url
		.. '"><meta http-equiv="Content-Security-Policy" content="'
		.. M.CSP
		.. '">'

	local styled = strip_csp_meta(inline_styles(lesson_html, opts))
	local head_start, head_end = string.find(string.lower(styled), "<head[^>]*>")
	local with_head: string
	if head_start and head_end then
		with_head = string.sub(styled, 1, head_end) .. head .. string.sub(styled, head_end + 1)
	else
		with_head = head .. styled
	end

	local bridge_escaped = string.gsub(bridge, "</[sS][cC][rR][iI][pP][tT]", function()
		return "<\\/script"
	end)
	local snippet = "<script>window.__LEARN__=" .. payload .. ";</script><script>" .. bridge_escaped .. "</script>"
	local body_start = string.find(string.lower(with_head), "</body>", 1, true)
	if body_start then
		return string.sub(with_head, 1, body_start - 1) .. snippet .. "\n" .. string.sub(with_head, body_start)
	end
	return with_head .. "\n" .. snippet
end

return M
