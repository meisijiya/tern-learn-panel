--!strict
-- Workspace scaffolding. Only missing files are created; existing user content
-- stays. Persistent state lives in <root>/.workbench/ so it moves with the folder.

local tern = require("tern")
local platform = require("./platform")
local store = require("./store")
local paths = require("../domain/paths")
local ids = require("../domain/ids")
local rules = require("../domain/rules")

local M = {}

M.COURSE_CSS_MARKER = "/* 学习工作台组件库 v1 */"
M.REFERENCE_TEMPLATE = "reference/视觉组件速查.html"

local function mission_template(topic: string): string
	return "# Mission: " .. topic .. [[

## Why
_待主会话与你确认：一句话说清为什么学、想做成什么。_

## Success looks like
- _待填写：一个具体、可观察的结果_

## Constraints
- _待填写：时间、预算、已有基础、学习偏好_

## Out of scope
- _待填写：这次明确不追的相邻主题_
]]
end

local function resources_template(topic: string): string
	return "# " .. topic .. [[ Resources

## Knowledge

- _待主会话补充：可信来源，每条一句话说明用途_

## Wisdom (Communities)

- _待补充：可以验证技能的真实社区_

## Gaps
- _还没有找到好来源的方向_
]]
end

local function glossary_template(topic: string): string
	return "# " .. topic .. [[ Glossary

只在你能正确使用一个术语之后，它才应该出现在这里。

## Terms

]]
end

M.NOTES_TEMPLATE = [[# 教学笔记

这里记录教学偏好、临时想法、以及主会话需要注意的事。

- 界面语言：中文
]]

M.CURRICULUM_TEMPLATE = [[# 课纲

还没有课纲。在学习工作台的「概览」里点「新建课纲」，主会话会按你的学习路线写出模块与课程。
]]

function M.validate_root(raw_root: string): (string?, string?)
	local root = paths.clean_root(paths.to_posix(raw_root or ""))
	if root == "" or not tern.fs.exists(root) or not platform.is_dir(root) then
		return nil, "parent_not_found"
	end
	if paths.equal_path(root, platform.home(), platform.is_windows) then
		return nil, "home_not_allowed"
	end
	if platform.is_windows then
		if string.match(root, "^%a:/?$") then
			return nil, "drive_root_not_allowed"
		end
	elseif root == "/" then
		return nil, "drive_root_not_allowed"
	end
	return root, nil
end

local function refresh_course_css(root: string): boolean
	local plugin_css = store.read_plugin_asset("assets/course.css", 512 * 1024)
	if plugin_css == "" then
		return false
	end
	local path = paths.join(root, "assets/course.css")
	local current, _ = platform.read_text(path, 1024 * 1024)
	if current == nil or string.match(current, "^%s*$") then
		return (M.write_text(path, plugin_css))
	end
	local marker_at = string.find(plugin_css, M.COURSE_CSS_MARKER, 1, true)
	if not marker_at then
		return false
	end
	local managed = string.sub(plugin_css, marker_at)
	local current_at = string.find(current, M.COURSE_CSS_MARKER, 1, true)
	local next_content: string
	if current_at then
		local head = string.sub(current, 1, current_at - 1)
		next_content = head .. managed
	else
		next_content = (string.gsub(current, "%s+$", "")) .. "\n\n" .. managed
	end
	if next_content == current then
		return false
	end
	return (M.write_text(path, next_content))
end

-- Create missing directories and starter files. Returns the created paths.
function M.ensure_scaffold(root: string, topic: string, ws_id: string): { string }
	local clean_root = paths.clean_root(root)
	local created: { string } = {}
	local dirs = { "lessons", "reference", "learning-records", "notes", "answers", "assets" }
	for _, dir in dirs do
		pcall(tern.fs.mkdir, paths.join(clean_root, dir))
	end
	local files = {
		{ "MISSION.md", mission_template(topic) },
		{ "RESOURCES.md", resources_template(topic) },
		{ "GLOSSARY.md", glossary_template(topic) },
		{ "NOTES.md", M.NOTES_TEMPLATE },
		{ "CURRICULUM.md", M.CURRICULUM_TEMPLATE },
	}
	for _, entry in files do
		local abs = paths.join(clean_root, entry[1])
		if not tern.fs.exists(abs) then
			if M.write_text(abs, entry[2]) then
				table.insert(created, entry[1])
			end
		end
	end
	if refresh_course_css(clean_root) then
		table.insert(created, "assets/course.css")
	end
	local ref_abs = paths.join(clean_root, M.REFERENCE_TEMPLATE)
	if not tern.fs.exists(ref_abs) then
		local ref_template = store.read_plugin_asset("assets/reference-visual-cheatsheet.html", 256 * 1024)
		if ref_template ~= "" and M.write_text(ref_abs, ref_template) then
			table.insert(created, M.REFERENCE_TEMPLATE)
		end
	end
	if ws_id and ws_id ~= "" then
		local draft_path = store.state_path(ws_id, "curriculum.draft.json")
		local collection_path = store.state_path(ws_id, "curricula.json")
		local writer_path = platform.writer_tool_path()
		store.write_rules(ws_id, rules.build(draft_path, collection_path, writer_path))
	end
	return created
end

function M.write_text(path: string, content: string): boolean
	local ok, _ = platform.write_text(path, content)
	return ok
end

local function open_workspace(raw_root: string): (any?, string?)
	local root, err = M.validate_root(raw_root)
	if root == nil then
		return nil, err
	end
	local ws_id = ids.workspace_id(platform.hash, root, platform.is_windows)
	store.bind_workspace(ws_id, root)
	store.migrate_workspace(ws_id, root)
	local meta_file = store.state_path(ws_id, "workspace.json")
	local had_meta = tern.fs.exists(meta_file)
	local existing = store.read_workspace_meta_checked(ws_id)
	local topic = if existing and existing.topic and existing.topic ~= "" then existing.topic else paths.basename(root)
	M.ensure_scaffold(root, topic, ws_id)
	store.ensure_state_files(ws_id)
	local now = platform.wall_ms()
	local meta = {
		schemaVersion = 1,
		id = ws_id,
		topic = if existing then existing.topic else "",
		createdAt = if existing and existing.createdAt ~= 0 then existing.createdAt else now,
		updatedAt = now,
		resetAt = if existing then existing.resetAt else 0,
		setupSessionId = if existing then existing.setupSessionId else "",
		mainSessionId = if existing then existing.mainSessionId else "",
		mainSeededAt = if existing then existing.mainSeededAt else 0,
		tutorSessionId = if existing then existing.tutorSessionId else "",
	}
	store.write_workspace_meta(ws_id, meta)
	local registered = store.register_workspace(root, if meta.topic ~= "" then meta.topic else paths.basename(root), true)
	return {
		id = ws_id,
		root = root,
		topic = topic,
		workspace = registered,
		existing = had_meta,
	}
end

function M.create_workspace(root: string): (any?, string?)
	return open_workspace(root)
end

function M.import_workspace(root: string): (any?, string?)
	return open_workspace(root)
end

return M
