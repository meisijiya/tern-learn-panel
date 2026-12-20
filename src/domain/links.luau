--!strict
-- Scan lesson HTML anchors into workspace-relative code links.

local paths = require("./paths")

local M = {}

function M.parse(html: string, lesson_rel: string): { any }
	local out: { any } = {}
	local text = tostring(html or "")
	local lower = string.lower(text)
	local lesson_dir = paths.dirname(tostring(lesson_rel or ""))
	local pos = 1
	while #out < 50 do
		local s = string.find(lower, "<a", pos, true)
		if not s then
			break
		end
		local next_byte = string.sub(lower, s + 2, s + 2)
		if next_byte ~= " " and next_byte ~= "\t" and next_byte ~= "\n" and next_byte ~= "\r" and next_byte ~= ">" then
			pos = s + 2
			continue
		end
		local tag_end = string.find(text, ">", s + 2, true)
		if not tag_end then
			break
		end
		local open_lower = string.sub(lower, s, tag_end)
		local hs, he = string.find(open_lower, "href%s*=%s*[\"']")
		if hs and he then
			local quote = string.sub(text, s + he - 1, s + he - 1)
			local val_end = string.find(text, quote, s + he, true)
			if val_end then
				local href = string.sub(text, s + he, val_end - 1)
				local lower_href = string.lower(string.match(href, "^%s*(.-)%s*$") or "")
				local skip = href == ""
					or string.sub(lower_href, 1, 1) == "#"
					or string.sub(lower_href, 1, 2) == "//"
					or string.match(lower_href, "^https?:")
					or string.match(lower_href, "^mailto:")
					or string.match(lower_href, "^data:")
					or string.match(lower_href, "^javascript:")
				if not skip then
					local frag: string? = string.match(href, "#(.*)$")
					local hash_at = string.find(href, "#", 1, true)
					local before_frag: string = if frag and hash_at then string.sub(href, 1, hash_at - 1) else href
					before_frag = string.match(before_frag, "^([^?]*)") or before_frag
					local line: number? = nil
					local end_line: number? = nil
					local function parse_range(spec: string): (number?, number?)
						local a, b = string.match(string.lower(spec), "^l?(%d+)%-l?(%d+)$")
						if not a then
							a = string.match(string.lower(spec), "^l?(%d+)$")
						end
						local start_no = tonumber(a or "")
						if not start_no or start_no < 1 then
							return nil, nil
						end
						local end_no = tonumber(b or "")
						if end_no and end_no < start_no then
							end_no = nil
						end
						return start_no, end_no
					end
					if frag then
						line, end_line = parse_range(frag)
					end
					if not line then
						local a, b = string.match(before_frag, ":(%d+)%-(%d+)$")
						if a then
							line = tonumber(a)
							end_line = tonumber(b)
							before_frag = string.match(before_frag, "^(.*):%d+%-%d+$") or before_frag
						else
							local colon_line = string.match(before_frag, ":(%d+)$")
							if colon_line then
								line = tonumber(colon_line)
								before_frag = string.sub(before_frag, 1, #before_frag - #colon_line - 1)
							end
						end
					end
					if line and end_line and end_line < line then
						end_line = nil
					end
					local rel_raw = paths.percent_decode(before_frag)
					local resolved = paths.resolve_relative(lesson_dir, rel_raw)
					if resolved and resolved ~= "" then
						local close_s = string.find(lower, "</a", val_end + 1, true)
						local inner = if close_s and close_s > tag_end then string.sub(text, tag_end + 1, close_s - 1) else ""
						inner = string.gsub(inner, "<[^>]*>", "")
						inner = string.match(string.gsub(inner, "%s+", " "), "^%s*(.-)%s*$") or ""
						local label = if inner ~= "" then inner else href
						local label_len = utf8.len(label)
						if label_len and label_len > 80 then
							label = paths.utf8_truncate(label, 80) .. "…"
						end
						table.insert(out, { label = label, rel = resolved, line = line, endLine = end_line })
					end
				end
				pos = val_end + 1
				continue
			end
		end
		pos = tag_end + 1
	end
	return out
end

return M
