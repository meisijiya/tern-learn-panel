--!strict
-- One source for workspace artifacts, who may write them, and what a turn
-- snapshots. State files live in <root>/.workbench/ and are addressed as
-- `@state/<name>`; all other paths are workspace-relative.

local paths = require("./paths")

local M = {}

M.NARROW_COLS = 120

M.WORKBENCH_DIR = ".workbench"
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
	cleanRow: string?,
	cleanLabel: string?,
	cleanHint: string?,
	cleanOrder: number?,
	default: boolean?,
	cleanRemoveWorkspace: boolean?,
	resetMode: string?,
	resetDelete: { string }?,
	keepOnReset: { string }?,
	measureRoot: string?,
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
		cleanRow = "docs",
		cleanLabel = "MISSION / RESOURCES / GLOSSARY / NOTES / CURRICULUM",
		cleanHint = "前置文档",
		cleanOrder = 7,
		default = false,
		resetMode = "delete",
	},
	{
		id = "resources",
		label = "来源清单",
		mention = "`RESOURCES.md`",
		files = { "RESOURCES.md" },
		writers = { "main", "setup" },
		cleanRow = "docs",
		resetMode = "delete",
	},
	{
		id = "glossary",
		label = "术语表",
		mention = "`GLOSSARY.md`",
		files = { "GLOSSARY.md" },
		writers = { "main", "setup" },
		cleanRow = "docs",
		resetMode = "delete",
	},
	{
		id = "preferences",
		label = "教学偏好",
		mention = "`NOTES.md`",
		files = { "NOTES.md" },
		writers = { "main", "setup" },
		cleanRow = "docs",
		resetMode = "delete",
	},
	{
		id = "curriculumDoc",
		label = "课纲文档",
		mention = "`CURRICULUM.md`",
		files = { "CURRICULUM.md" },
		writers = {},
		cleanRow = "docs",
		resetMode = "delete",
	},
	{
		id = "curriculumState",
		label = "课纲集合",
		mention = "工作区 `.workbench/curricula.json`",
		files = { "@state/curricula.json" },
		writers = {},
		resetMode = "delete",
	},
	{
		id = "curriculumDraft",
		label = "课纲草稿",
		mention = "工作区 `.workbench/curriculum.draft.json`",
		files = { "@state/curriculum.draft.json" },
		writers = { "main" },
		resetMode = "delete",
	},
	{
		id = "curriculumDraftError",
		label = "课纲草稿错误",
		mention = "工作区 `.workbench/curriculum.draft.error.json`",
		files = { "@state/curriculum.draft.error.json" },
		writers = {},
		resetMode = "delete",
	},
	{
		id = "contextPacket",
		label = "上下文包",
		mention = "工作区 `.workbench/context/`",
		dirs = { { dir = "@state/context" } },
		writers = { "main" },
		resetMode = "delete",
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
			"@state/template.json",
			"@state/note_templates.json",
			"@state/registry.json",
		},
		dirs = { { dir = "@state" } },
		writers = {},
		cleanRow = "state",
		cleanLabel = ".workbench/ 状态目录",
		cleanHint = "删除课纲/会话/批注/笔记索引/答疑索引/老师风格/课程模板/自定义模板，并移除列表登记；其余学习文件保留",
		cleanOrder = 8,
		default = false,
		cleanRemoveWorkspace = true,
		measureRoot = "@state",
		resetDelete = {
			"@state/curricula.backup.json",
			"@state/curriculum.pending.json",
			"@state/curriculum.json",
			"@state/curriculum.backup.json",
			"@state/annotations.json",
			"@state/sessions.json",
			"@state/views",
		},
		keepOnReset = {
			"@state/workspace.json",
			"@state/notes.json",
			"@state/answers.json",
			"@state/teacher.json",
			"@state/template.json",
			"@state/note_templates.json",
		},
	},
	{
		id = "lesson",
		label = "课程",
		mention = "`lessons/*.html`",
		dirs = { { dir = "lessons", exts = { ".html" }, own = true } },
		writers = { "lesson" },
		cleanRow = "lessons",
		cleanLabel = "lessons/",
		cleanHint = "课程 HTML",
		cleanOrder = 1,
		default = true,
		resetMode = "delete",
	},
	{
		id = "reference",
		label = "速查文档",
		mention = "`reference/`",
		dirs = { { dir = "reference" } },
		writers = { "main", "lesson", "note" },
		cleanRow = "reference",
		cleanLabel = "reference/",
		cleanHint = "速查文档",
		cleanOrder = 2,
		default = true,
		resetMode = "delete",
	},
	{
		id = "records",
		label = "学习记录",
		mention = "`learning-records/`",
		dirs = { { dir = "learning-records" } },
		writers = { "lesson" },
		cleanRow = "records",
		cleanLabel = "learning-records/",
		cleanHint = "学习记录",
		cleanOrder = 3,
		default = true,
		resetMode = "delete",
	},
	{
		id = "notes",
		label = "提炼笔记",
		mention = "`notes/`",
		dirs = { { dir = "notes" } },
		writers = { "note", "tutor" },
		cleanRow = "notes",
		cleanLabel = "notes/",
		cleanHint = "提炼出的笔记",
		cleanOrder = 4,
		default = true,
		resetMode = "keep",
	},
	{
		id = "answers",
		label = "答疑页面",
		mention = "`answers/*.html`",
		dirs = { { dir = "answers", exts = { ".html" } } },
		writers = { "tutor" },
		cleanRow = "answers",
		cleanLabel = "answers/",
		cleanHint = "答疑 HTML 页面",
		cleanOrder = 5,
		default = true,
		resetMode = "keep",
	},
	{
		id = "assets",
		label = "共享资源",
		mention = "`assets/`",
		dirs = { { dir = "assets" } },
		writers = { "main", "lesson" },
		cleanRow = "assets",
		cleanLabel = "assets/",
		cleanHint = "工作区共享资源",
		cleanOrder = 6,
		default = true,
		resetMode = "keep",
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
			if paths.is_within(to_posix_rel(posix), to_posix_rel(entry.dir)) then
				return true
			end
		end
	end
	return false
end

function M.under_any(rel: string, targets: { string }): boolean
	local posix = to_artifact_rel(rel)
	for _, item in targets do
		local root = to_artifact_rel(item)
		if root ~= "" and paths.is_within(posix, root) then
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

export type ProtectedDir = { dir: string, exts: { string }?, exclude: { string }? }
export type ProtectedSpecs = { files: { string }, dirs: { ProtectedDir } }

function M.protected_specs(kind: string, target: string?): ProtectedSpecs
	local files: { string } = {}
	local dirs: { ProtectedDir } = {}
	local normalized_target = ""
	if target then
		normalized_target = tostring(target):gsub("\\", "/")
	end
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
				local exclude: { string }? = nil
				if entry.own and spec.id == "lesson" and kind == "lesson" and normalized_target ~= "" then
					local target_rel: string = normalized_target
					exclude = { target_rel }
				end
				table.insert(dirs, {
					dir = entry.dir,
					exts = entry.exts,
					exclude = exclude,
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

local TEMP_INPUT_NOTE =
	"可通过状态写入脚本在工作区 `.workbench/` 创建并删除临时输入、草稿与构建产物文件（如 `*.input.*`、`lesson-*.draft.md`、`lesson-*.built.html`、`lesson-*.am.*`）；这些不是状态文件，脚本成功后删除。"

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
	table.insert(lines, "- **临时输入文件**：" .. TEMP_INPUT_NOTE)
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
	return "可以写："
		.. can_text
		.. "。\n禁止改动："
		.. table.concat(cannot, "、")
		.. "。\n临时输入："
		.. TEMP_INPUT_NOTE
end

return M
