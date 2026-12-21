--!strict
-- Clean/reset targets and dry-run measurement. Pure: adapters walk the disk.

local policy = require("./policy")

local M = {}

local ROWS = {
	{
		key = "lessons",
		ids = { "lesson" },
		label = "lessons/",
		hint = "课程 HTML",
		default = true,
	},
	{
		key = "reference",
		ids = { "reference" },
		label = "reference/",
		hint = "速查文档",
		default = true,
	},
	{
		key = "records",
		ids = { "records" },
		label = "learning-records/",
		hint = "学习记录",
		default = true,
	},
	{
		key = "notes",
		ids = { "notes" },
		label = "notes/",
		hint = "提炼出的笔记",
		default = true,
	},
	{
		key = "answers",
		ids = { "answers" },
		label = "answers/",
		hint = "答疑 HTML 页面",
		default = true,
	},
	{
		key = "assets",
		ids = { "assets" },
		label = "assets/",
		hint = "共享样式 course.css",
		default = true,
	},
	{
		key = "docs",
		ids = { "mission", "resources", "glossary", "preferences", "curriculumDoc" },
		label = "MISSION / RESOURCES / GLOSSARY / NOTES / CURRICULUM",
		hint = "前置文档",
		default = false,
	},
	{
		key = "state",
		ids = nil,
		label = ".workbench/ 状态目录",
		hint = "删除课纲/会话/批注/笔记索引/答疑索引/老师风格/自定义模板，并移除列表登记；其余学习文件保留",
		default = false,
	},
}

function M.rows(): { any }
	local out: { any } = {}
	for _, row in ROWS do
		local paths: { string } = {}
		if row.ids then
			for _, id in row.ids do
				for _, path in policy.artifact_paths(id) do
					table.insert(paths, path)
				end
			end
		else
			table.insert(paths, "@state")
		end
		table.insert(out, {
			key = row.key,
			label = row.label,
			hint = row.hint,
			default = row.default,
			paths = paths,
		})
	end
	return out
end

local KNOWN: { [string]: boolean } = {}
for _, row in ROWS do
	KNOWN[row.key] = true
end

function M.clean_keys(value: any): { string }
	local out: { string } = {}
	if type(value) ~= "table" then
		return out
	end
	for _, key in ipairs(value) do
		if type(key) == "string" and KNOWN[key] then
			table.insert(out, key)
		end
	end
	return out
end

function M.reset_paths(): { string }
	return {
		"lessons",
		"learning-records",
		"reference",
		"MISSION.md",
		"RESOURCES.md",
		"GLOSSARY.md",
		"NOTES.md",
		"CURRICULUM.md",
		"@state/curricula.json",
		"@state/curricula.backup.json",
		"@state/curriculum.pending.json",
		"@state/curriculum.draft.json",
		"@state/curriculum.json",
		"@state/curriculum.backup.json",
		"@state/annotations.json",
		"@state/sessions.json",
		"@state/context",
	}
end

function M.keep_on_reset(): { string }
	return {
		"notes/",
		"answers/",
		"assets/course.css",
		"teacher.json",
		"notes.json",
	}
end

-- `listing` is an array of `{ rel, kind = "file"|"dir", entries = { { path, bytes } } }`
-- or already measured `{ rel, kind, files, bytes }`. Missing paths are simply
-- absent from the input and therefore absent from the result.
function M.measure(listing: any): { any }
	local out: { any } = {}
	if type(listing) ~= "table" then
		return out
	end
	for _, raw_item in ipairs(listing) do
		local item: any = raw_item
		if type(item) == "table" and type(item.rel) == "string" then
			if type(item.files) == "number" and type(item.bytes) == "number" then
				table.insert(out, {
					rel = item.rel,
					kind = tostring(item.kind or "file"),
					files = item.files,
					bytes = item.bytes,
				})
			elseif type(item.entries) == "table" then
				local files = 0
				local bytes = 0
				for _, raw_entry in ipairs(item.entries) do
					local entry: any = raw_entry
					if type(entry) == "table" then
						files += 1
						bytes += tonumber(entry.bytes) or 0
					end
				end
				table.insert(out, {
					rel = item.rel,
					kind = tostring(item.kind or "dir"),
					files = files,
					bytes = bytes,
				})
			elseif item.kind == "file" then
				table.insert(out, {
					rel = item.rel,
					kind = "file",
					files = 1,
					bytes = tonumber(item.bytes) or 0,
				})
			end
		end
	end
	return out
end

function M.rows_for(keys: { string }): { any }
	local wanted: { [string]: boolean } = {}
	for _, key in keys do
		wanted[key] = true
	end
	local out: { any } = {}
	for _, row in M.rows() do
		if wanted[row.key] then
			table.insert(out, row)
		end
	end
	return out
end

return M
