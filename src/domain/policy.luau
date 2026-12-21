--!strict
-- One source for workspace artifacts, who may write them, and what a turn
-- snapshots. State files live in <root>/.workbench/ and are addressed as
-- `@state/<name>`; all other paths are workspace-relative.

local M = {}

M.NARROW_COLS = 120

M.WORKBENCH_DIR = ".workbench"
M.COURSE_CSS_REL = "assets/course.css"
M.STATE_PREFIX = "@state/"
export type DirSpec = { dir: string, exts: { string }?, own: boolean? }
export type ArtifactSpec = {
	id: string,
	label: string,
	mention: string,
	files: { string }?,
	dirs: { DirSpec }?,
	writers: { string },
	neverProtect: boolean?,
}

local SESSION_KINDS: { string } = { "main", "setup", "lesson", "note", "tutor" }
M.SESSION_KINDS = SESSION_KINDS

local KIND_LABEL: { [string]: string } = {
	main = "主会话",
	setup = "配置会话",
	lesson = "课程分支会话",
	note = "提炼会话",
	tutor = "辅导老师",
}
M.KIND_LABEL = KIND_LABEL

local ARTIFACTS: { ArtifactSpec } = {
	{
		id = "mission",
		label = "使命",
		mention = "`MISSION.md`",
		files = { "MISSION.md" },
		writers = { "main", "setup" },
	},
	{
		id = "resources",
		label = "来源清单",
		mention = "`RESOURCES.md`",
		files = { "RESOURCES.md" },
		writers = { "main", "setup" },
	},
	{
		id = "glossary",
		label = "术语表",
		mention = "`GLOSSARY.md`",
		files = { "GLOSSARY.md" },
		writers = { "main", "setup" },
	},
	{
		id = "preferences",
		label = "教学偏好",
		mention = "`NOTES.md`",
		files = { "NOTES.md" },
		writers = { "main", "setup" },
	},
	{
		id = "curriculumDoc",
		label = "课纲文档",
		mention = "`CURRICULUM.md`",
		files = { "CURRICULUM.md" },
		writers = {},
	},
	{
		id = "curriculumState",
		label = "课纲集合",
		mention = "工作区 `.workbench/curricula.json`",
		files = { "@state/curricula.json" },
		writers = {},
	},
	{
		id = "curriculumDraft",
		label = "课纲草稿",
		mention = "工作区 `.workbench/curriculum.draft.json`",
		files = { "@state/curriculum.draft.json" },
		writers = { "main" },
	},
	{
		id = "contextPacket",
		label = "上下文包",
		mention = "工作区 `.workbench/context/`",
		dirs = { { dir = "@state/context", own = true } },
		writers = { "main" },
	},
	{
		id = "appState",
		label = "应用状态",
		mention = "工作区 `.workbench/` 中的会话、批注、笔记索引与设置",
		files = {
			"@state/workspace.json",
			"@state/sessions.json",
			"@state/annotations.json",
			"@state/notes.json",
			"@state/answers.json",
			"@state/curricula.json",
			"@state/curricula.backup.json",
			"@state/curriculum.pending.json",
			"@state/curriculum.json",
			"@state/curriculum.backup.json",
			"@state/teacher.json",
			"@state/note_templates.json",
			"@state/registry.json",
		},
		dirs = { { dir = "@state" } },
		writers = {},
	},
	{
		id = "lesson",
		label = "课程",
		mention = "`lessons/*.html`",
		dirs = { { dir = "lessons", exts = { ".html" }, own = true } },
		writers = { "lesson" },
	},
	{
		id = "reference",
		label = "速查文档",
		mention = "`reference/`",
		dirs = { { dir = "reference" } },
		writers = { "main", "lesson", "note" },
	},
	{
		id = "records",
		label = "学习记录",
		mention = "`learning-records/`",
		dirs = { { dir = "learning-records" } },
		writers = { "lesson" },
	},
	{
		id = "notes",
		label = "提炼笔记",
		mention = "`notes/`",
		dirs = { { dir = "notes" } },
		writers = { "note", "tutor" },
	},
	{
		id = "answers",
		label = "答疑页面",
		mention = "`answers/*.html`",
		dirs = { { dir = "answers", exts = { ".html" } } },
		writers = { "tutor" },
	},
	{
		id = "assets",
		label = "共享样式",
		mention = "`assets/`",
		dirs = { { dir = "assets" } },
		writers = { "main", "lesson" },
	},
	{
		id = "other",
		label = "其他文件",
		mention = "工作区里的其他文件",
		writers = { "main" },
		neverProtect = true,
	},
}

M.ARTIFACTS = ARTIFACTS
local OTHER: ArtifactSpec = ARTIFACTS[#ARTIFACTS] :: ArtifactSpec

local function to_posix_rel(rel: string): string
	return (tostring(rel or ""):gsub("\\", "/"):gsub("^%./", ""):gsub("^/+", ""))
end

-- Workspace state lives in <root>/.workbench/ but every policy rule addresses it
-- as `@state/...`. Normalize literal workspace paths so protection/deny rules
-- also cover what a session sees as `.workbench/sessions.json`.
local function to_artifact_rel(rel: string): string
	local posix = to_posix_rel(rel)
	if posix == M.WORKBENCH_DIR then
		return "@state"
	end
	local prefix = M.WORKBENCH_DIR .. "/"
	if string.sub(posix, 1, #prefix) == prefix then
		return "@state/" .. string.sub(posix, #prefix + 1)
	end
	return posix
end

local function matches(spec: ArtifactSpec, posix: string): boolean
	if spec.files then
		for _, file in spec.files do
			if file == posix then
				return true
			end
		end
	end
	if spec.dirs then
		for _, entry in spec.dirs do
			local dir = to_posix_rel(entry.dir)
			if posix == dir or string.sub(posix, 1, #dir + 1) == dir .. "/" then
				return true
			end
		end
	end
	return false
end

function M.under_any(rel: string, paths: { string }): boolean
	local posix = to_artifact_rel(rel)
	for _, item in paths do
		local root = to_artifact_rel(item)
		if root ~= "" and (posix == root or string.sub(posix, 1, #root + 1) == root .. "/") then
			return true
		end
	end
	return false
end

function M.classify(rel: string): ArtifactSpec
	local posix = to_artifact_rel(rel)
	for _, spec in M.ARTIFACTS do
		if matches(spec, posix) then
			return spec
		end
	end
	return OTHER
end

function M.artifact_paths(id: string): { string }
	local out: { string } = {}
	for _, spec in M.ARTIFACTS do
		if spec.id == id then
			if spec.files then
				for _, file in spec.files do
					table.insert(out, file)
				end
			end
			if spec.dirs then
				for _, entry in spec.dirs do
					table.insert(out, entry.dir)
				end
			end
			return out
		end
	end
	return out
end

function M.can_write(kind: string, rel: string, session: { targetFile: string? }?): boolean
	local posix = to_posix_rel(rel)
	local spec = M.classify(to_artifact_rel(rel))
	local can = false
	for _, writer in spec.writers do
		if writer == kind then
			can = true
			break
		end
	end
	if not can then
		return false
	end
	if spec.id == "lesson" and kind == "lesson" then
		local target = if session and session.targetFile then to_posix_rel(session.targetFile) else ""
		return posix == target
	end
	return true
end

function M.deny_message(kind: string, rel: string, session: { targetFile: string? }?): string
	local posix = to_posix_rel(rel)
	local spec = M.classify(posix)
	local who = M.KIND_LABEL[kind] or "这个会话"
	if spec.id == "lesson" and kind == "lesson" then
		local target = if session and session.targetFile then session.targetFile else "本课文件"
		return "已阻止修改其他课程（" .. posix .. "）：课程会话只能写自己的 " .. target .. "。"
	end
	local owners: { string } = {}
	for _, writer in spec.writers do
		table.insert(owners, M.KIND_LABEL[writer] or writer)
	end
	if #owners > 0 then
		return "已阻止" .. who .. "写 " .. posix .. "：" .. spec.label .. "只能由" .. table.concat(owners, " 或 ") .. "维护。"
	end
	return "已阻止" .. who .. "写 " .. posix .. "：" .. spec.label .. "由应用维护，会话不写。"
end

export type ProtectedSpecs = {
	files: { string },
	dirs: { DirSpec },
}

function M.protected_specs(kind: string): ProtectedSpecs
	local files: { string } = {}
	local dirs: { DirSpec } = {}
	for _, spec in M.ARTIFACTS do
		if spec.neverProtect then
			continue
		end
		-- App state (sessions/workspace/teacher/annotations/rules) is host-managed
		-- and written during a turn (startedAt, merge, user edits). Restoring a
		-- whole-turn copy would erase those writes; snapshots protect curriculum
		-- and course content instead.
		if spec.id == "appState" then
			continue
		end
		local owns_one = false
		if spec.dirs then
			for _, entry in spec.dirs do
				if entry.own then
					owns_one = true
					break
				end
			end
		end
		local writable = false
		for _, writer in spec.writers do
			if writer == kind then
				writable = true
				break
			end
		end
		if writable and not owns_one then
			continue
		end
		if spec.files then
			for _, file in spec.files do
				table.insert(files, file)
			end
		end
		if spec.dirs then
			for _, entry in spec.dirs do
				table.insert(dirs, {
					dir = entry.dir,
					exts = entry.exts,
					own = entry.own,
				})
			end
		end
	end
	return { files = files, dirs = dirs }
end

function M.mention_for(kind: string, spec: ArtifactSpec): string
	if spec.id == "lesson" and kind == "lesson" then
		return "`lessons/<本课文件>`"
	end
	return spec.mention
end

function M.boundary_lines(): string
	local lines: { string } = {}
	for _, kind in M.SESSION_KINDS do
		local can: { string } = {}
		local cannot: { string } = {}
		for _, spec in M.ARTIFACTS do
			local writable = false
			for _, writer in spec.writers do
				if writer == kind then
					writable = true
					break
				end
			end
			if writable then
				table.insert(can, M.mention_for(kind, spec))
			else
				table.insert(cannot, spec.mention)
			end
		end
		local can_text = if #can > 0 then table.concat(can, "、") else "无"
		table.insert(
			lines,
			"- **" .. (M.KIND_LABEL[kind] or kind) .. "**：可写 " .. can_text .. "；不可写 " .. table.concat(cannot, "、") .. "。"
		)
	end
	return table.concat(lines, "\n")
end

function M.scope_lines(kind: string): string
	local can: { string } = {}
	local cannot: { string } = {}
	for _, spec in M.ARTIFACTS do
		local writable = false
		for _, writer in spec.writers do
			if writer == kind then
				writable = true
				break
			end
		end
		if writable then
			table.insert(can, M.mention_for(kind, spec))
		else
			table.insert(cannot, spec.mention)
		end
	end
	local can_text = if #can > 0 then table.concat(can, "、") else "无"
	return "可以写：" .. can_text .. "。\n禁止改动：" .. table.concat(cannot, "、") .. "。"
end

return M
