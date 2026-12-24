--!strict
-- Persistent store. Workspace state lives in <root>/.workbench/; plugin data
-- holds only the workspace registry and a legacy fallback. JSON I/O lives here.

local platform = require("./platform")
local state_io = require("../domain/state_io")
local paths = require("../domain/paths")
local curriculum = require("../domain/curriculum")
local annotations = require("../domain/annotations")
local notes = require("../domain/notes")
local answers = require("../domain/answers")
local teacher = require("../domain/teacher")
local lesson_template = require("../domain/lesson_template")
local note_templates = require("../domain/note_templates")
local workspace_meta = require("../domain/workspace_meta")
local ids = require("../domain/ids")
local policy = require("../domain/policy")

local M = {}

M.MAX_JSON_BYTES = 2 * 1024 * 1024
M.MAX_SNAPSHOT_BYTES = 8 * 1024 * 1024
-- 8 MiB raw content can expand up to 6x in JSON (escapes) plus 2 MiB metadata.
M.MAX_SNAPSHOT_JSON_BYTES = 50 * 1024 * 1024
M.MAX_WORKSPACES = 100
M.MAX_SESSIONS = 200
M.MAX_LAST_ASSISTANT = 1500

local DATA = platform.plugin_data()
local ROOTS: { [string]: string } = {}
local USE_LEGACY: { [string]: boolean } = {}

local IO: state_io.Io = {
	exists = platform.exists,
	mkdir = platform.mkdir,
	read_text = platform.read_text,
	write_text = platform.write_text,
	encode = platform.json_encode,
	decode = platform.json_decode,
}

function M.data_dir(): string
	return DATA
end

-- Workspace state lives inside the learning directory at .workbench/ so the
-- folder is portable between machines. The plugin data directory keeps only
-- the workspace registry and transient panel cache (kv).
function M.bind_workspace(ws_id: string, root: string): ()
	local clean = paths.clean_root(paths.to_posix(root or ""))
	if ws_id ~= "" and clean ~= "" then
		ROOTS[ws_id] = clean
	end
end

function M.legacy_workspace_dir(ws_id: string): string
	return DATA .. "/workspaces/" .. ws_id
end

function M.cache_dir(ws_id: string): string
	return DATA .. "/cache/" .. ws_id
end

function M.registry_path(): string
	return DATA .. "/registry.json"
end

function M.workspace_data_dir(ws_id: string): string
	if not USE_LEGACY[ws_id] then
		local root = ROOTS[ws_id]
		if not root then
			-- Recover the root from the registry for callers that have not
			-- opened/bound this workspace yet in this process.
			local registry = M.read_registry_checked()
			for _, item in ipairs(registry.workspaces or {}) do
				if item.id == ws_id then
					root = paths.clean_root(paths.to_posix(item.root))
					ROOTS[ws_id] = root
					break
				end
			end
		end
		if root and root ~= "" then
			return paths.join(root, policy.WORKBENCH_DIR)
		end
	end
	return M.legacy_workspace_dir(ws_id)
end

local function copy_tree(src: string, dst: string): (boolean, string?)
	if not platform.exists(src) then
		return true, nil
	end
	platform.mkdir(dst)
	local entries, truncated = platform.walk_entries(src, 4000, { views = true, snapshots = true })
	if truncated then
		return false, "walk_truncated"
	end
	for _, entry in ipairs(entries) do
		if entry.kind == "file" then
			local rel = paths.to_posix(entry.rel)
			-- workspace.json is copied last so an interrupted copy is never
			-- treated as complete.
			if rel == "workspace.json" then
				continue
			end
			local raw, rerr = platform.read_text(paths.join(src, rel), 16 * 1024 * 1024)
			if raw == nil then
				return false, rerr or ("read_failed:" .. rel)
			end
			local ok, werr = platform.write_text(paths.join(dst, rel), raw)
			if not ok then
				return false, werr or ("write_failed:" .. rel)
			end
		end
	end
	return true, nil
end

-- One-shot migration from the old plugin-data workspace directory into
-- <root>/.workbench/. Never delete an existing dest; a failed copy keeps
-- reading the legacy directory and only removes a dest created by this attempt.
function M.migrate_workspace(ws_id: string, root: string): boolean
	local clean = paths.clean_root(paths.to_posix(root or ""))
	if clean == "" then
		return false
	end
	M.bind_workspace(ws_id, clean)
	if USE_LEGACY[ws_id] then
		return false
	end
	local dest = paths.join(clean, policy.WORKBENCH_DIR)
	local legacy = M.legacy_workspace_dir(ws_id)
	local legacy_exists = platform.is_dir(legacy)
	if platform.exists(paths.join(dest, "workspace.json")) then
		return true
	end
	if not legacy_exists then
		return true
	end
	if platform.is_dir(dest) then
		-- An incomplete dest already exists; leave it untouched and keep reading legacy.
		USE_LEGACY[ws_id] = true
		return false
	end
	local ok = copy_tree(legacy, dest)
	if ok then
		local raw, rerr = platform.read_text(paths.join(legacy, "workspace.json"), 16 * 1024 * 1024)
		if raw == nil then
			ok = false
		else
			local wok = platform.write_text(paths.join(dest, "workspace.json"), raw)
			ok = wok
		end
	end
	if not ok or not platform.exists(paths.join(dest, "workspace.json")) then
		platform.remove(dest)
		USE_LEGACY[ws_id] = true
		return false
	end
	pcall(platform.remove, legacy)
	return true
end

function M.state_path(ws_id: string, name: string): string
	return M.workspace_data_dir(ws_id) .. "/" .. name
end

local function arr<T>(t: T?): T
	return platform.json_array(t or ({} :: any))
end

-- ------------------------------------------------------------------- JSON --

function M.read_text(path: string, max_bytes: number?): (string?, string?)
	return platform.read_text(path, max_bytes)
end

function M.write_text(path: string, content: string): (boolean, string?)
	return platform.write_text(path, content)
end

local function try_read_json(path: string, max_bytes: number): (any?, boolean, string?)
	return state_io.try_read_json(IO, path, max_bytes)
end

function M.read_json_checked(path: string, max_bytes: number?): (any?, string?, boolean, boolean)
	return state_io.read_json_checked(IO, path, max_bytes or M.MAX_JSON_BYTES)
end

function M.read_json(path: string, fallback: any, max_bytes: number?): any
	local value = M.read_json_checked(path, max_bytes)
	if value ~= nil then
		return value
	end
	return fallback
end

function M.write_json(path: string, value: any, max_bytes: number?): (boolean, string?)
	return state_io.write_json(IO, path, value, max_bytes or M.MAX_JSON_BYTES)
end

export type UpdateResult = { ok: boolean, value: any?, error: string? }

local function tx_fail(error: string): UpdateResult
	return { ok = false, error = error }
end

local function tx_ok(value: any?): UpdateResult
	return { ok = true, value = value }
end

local function transact_checked(
	read: () -> (any, string?),
	write: (any) -> (boolean, string?),
	apply: (any) -> (any?, string?, boolean?)
): UpdateResult
	local data, read_err = read()
	if read_err then
		return tx_fail(read_err)
	end
	local value, apply_err, skip_write = apply(data)
	if apply_err then
		return tx_fail(apply_err)
	end
	if skip_write then
		return tx_ok(value)
	end
	local ok, write_err = write(data)
	if not ok then
		return tx_fail(write_err or "write_failed")
	end
	return tx_ok(value)
end

-- --------------------------------------------------------------- registry --

local function normalize_registry(raw: any): any
	local list: { any } = {}
	if type(raw) == "table" and type(raw.workspaces) == "table" then
		for _, item in ipairs(raw.workspaces) do
			if type(item) == "table" and type(item.root) == "string" and item.root ~= "" then
				local root = paths.clean_root(paths.to_posix(item.root))
				table.insert(list, {
					id = tostring(item.id or ids.workspace_id(platform.hash, root, platform.is_windows)),
					root = root,
					name = tostring(item.name or paths.basename(root)),
					createdAt = tonumber(item.createdAt) or 0,
					lastOpenedAt = tonumber(item.lastOpenedAt) or 0,
				})
			end
		end
	end
	table.sort(list, function(a: any, b: any): boolean
		return (a.lastOpenedAt or 0) > (b.lastOpenedAt or 0)
	end)
	while #list > M.MAX_WORKSPACES do
		table.remove(list)
	end
	return { schemaVersion = 1, workspaces = arr(list) }
end

function M.read_registry_checked(): (any, string?)
	local value, err = M.read_json_checked(M.registry_path())
	if value == nil then
		return { schemaVersion = 1, workspaces = arr({}) }, err
	end
	return normalize_registry(value), err
end

function M.write_registry(registry: any): boolean
	local ok = M.write_json(M.registry_path(), normalize_registry(registry))
	return ok
end

function M.list_workspaces(): { any }
	local registry = M.read_registry_checked()
	local out: { any } = {}
	for _, item in registry.workspaces do
		local root = paths.clean_root(paths.to_posix(item.root))
		local ok = platform.exists(root)
		table.insert(out, {
			id = item.id,
			root = root,
			name = if item.name and item.name ~= "" then item.name else paths.basename(root),
			createdAt = item.createdAt or 0,
			lastOpenedAt = item.lastOpenedAt or 0,
			missing = not ok,
		})
	end
	table.sort(out, function(a: any, b: any): boolean
		return (a.lastOpenedAt or 0) > (b.lastOpenedAt or 0)
	end)
	return out
end

function M.find_workspace(id: string): any?
	for _, item in M.list_workspaces() do
		if item.id == id then
			return item
		end
	end
	return nil
end

function M.register_workspace(root: string, name: string?, touch: boolean?): any
	local registry = M.read_registry_checked()
	local clean_root = paths.clean_root(paths.to_posix(root))
	local id = ids.workspace_id(platform.hash, clean_root, platform.is_windows)
	local now = platform.wall_ms()
	local found: any = nil
	for _, item in registry.workspaces do
		if item.id == id then
			found = item
			break
		end
	end
	if found then
		found.root = clean_root
		if name and name ~= "" then
			found.name = name
		end
		if touch ~= false then
			found.lastOpenedAt = now
		end
	else
		found = {
			id = id,
			root = clean_root,
			name = if name and name ~= "" then name else paths.basename(clean_root),
			createdAt = now,
			lastOpenedAt = now,
		}
		table.insert(registry.workspaces, found)
	end
	M.write_registry(registry)
	return found
end

function M.forget_workspace(id: string): boolean
	ROOTS[id] = nil
	USE_LEGACY[id] = nil
	local registry = M.read_registry_checked()
	local kept: { any } = {}
	for _, item in registry.workspaces do
		if item.id ~= id then
			table.insert(kept, item)
		end
	end
	registry.workspaces = arr(kept)
	M.write_registry(registry)
	return true
end

-- Remove one workspace's state directory, legacy plugin-data copy, cache, and
-- registry entry. Other files in the learning directory are untouched.
function M.remove_workspace(id: string): boolean
	platform.remove(M.workspace_data_dir(id))
	platform.remove(M.legacy_workspace_dir(id))
	platform.remove(M.cache_dir(id))
	return M.forget_workspace(id)
end

-- ----------------------------------------------------------- workspace meta --

function M.default_meta(id: string): any
	return workspace_meta.default_meta(id)
end

local function normalize_workspace_meta(ws_id: string, raw: any): any
	return workspace_meta.normalize(ws_id, raw)
end

function M.read_workspace_meta_checked(ws_id: string): (any, string?, boolean)
	local raw, err, _missing, recovered = M.read_json_checked(M.state_path(ws_id, "workspace.json"))
	if type(raw) ~= "table" then
		return M.default_meta(ws_id), err, recovered
	end
	return normalize_workspace_meta(ws_id, raw), err, recovered
end

function M.write_workspace_meta(ws_id: string, meta: any): (boolean, string?)
	local out = {
		schemaVersion = 1,
		id = ws_id,
		topic = tostring(meta.topic or ""),
		createdAt = tonumber(meta.createdAt) or 0,
		updatedAt = tonumber(meta.updatedAt) or platform.wall_ms(),
		resetAt = tonumber(meta.resetAt) or 0,
		setupSessionId = tostring(meta.setupSessionId or ""),
		mainSessionId = tostring(meta.mainSessionId or ""),
		mainSeededAt = tonumber(meta.mainSeededAt) or 0,
		tutorSessionId = tostring(meta.tutorSessionId or ""),
	}
	return M.write_json(M.state_path(ws_id, "workspace.json"), out)
end

function M.update_workspace_meta(ws_id: string, patch: any): UpdateResult
	local p: any = if type(patch) == "table" then patch else {}
	return transact_checked(
		function()
			local raw, err = M.read_json_checked(M.state_path(ws_id, "workspace.json"))
			if err then
				return nil, err
			end
			local meta = if type(raw) == "table" then normalize_workspace_meta(ws_id, raw) else M.default_meta(ws_id)
			return meta, nil
		end,
		function(meta)
			return M.write_workspace_meta(ws_id, meta)
		end,
		function(meta)
			local now = tonumber(p.now) or platform.wall_ms()
			return workspace_meta.apply_patch(meta, p, now, function(kind: string, key: string): string
				return M.next_session_id(ws_id, kind, key)
			end)
		end
	)
end

-- -------------------------------------------------------------- state files --

function M.empty_collection(topic: string?): any
	return curriculum.empty_collection(topic)
end

function M.ensure_state_files(ws_id: string): ()
	local dir = M.workspace_data_dir(ws_id)
	platform.mkdir(dir)
	if
		not platform.exists(M.state_path(ws_id, "curricula.json"))
		and not platform.exists(M.state_path(ws_id, "curriculum.json"))
	then
		M.write_json(M.state_path(ws_id, "curricula.json"), M.empty_collection(""))
	end
	if not platform.exists(M.state_path(ws_id, "annotations.json")) then
		M.write_json(M.state_path(ws_id, "annotations.json"), { schemaVersion = 1, items = arr({}) })
	end
	if not platform.exists(M.state_path(ws_id, "notes.json")) then
		M.write_json(M.state_path(ws_id, "notes.json"), { schemaVersion = 1, items = arr({}) })
	end
	if not platform.exists(M.state_path(ws_id, "answers.json")) then
		M.write_json(M.state_path(ws_id, "answers.json"), { schemaVersion = 1, items = arr({}) })
	end
	if not platform.exists(M.state_path(ws_id, "sessions.json")) then
		M.write_json(M.state_path(ws_id, "sessions.json"), { schemaVersion = 1, sessions = {} })
	end
	if not platform.exists(M.state_path(ws_id, "teacher.json")) then
		M.write_json(M.state_path(ws_id, "teacher.json"), teacher.normalize(nil))
	end
	if not platform.exists(M.state_path(ws_id, "template.json")) then
		M.write_json(M.state_path(ws_id, "template.json"), lesson_template.normalize(nil))
	end
	local legacy_theme = M.state_path(ws_id, "theme.json")
	if platform.exists(legacy_theme) then
		pcall(platform.remove, legacy_theme)
	end
	if not platform.exists(M.state_path(ws_id, "note_templates.json")) then
		M.write_json(M.state_path(ws_id, "note_templates.json"), note_templates.normalize(nil))
	end
end

local function read_json_with_backup(path: string, backup_path: string): (any?, string?, boolean)
	local raw, _, err = try_read_json(path, M.MAX_JSON_BYTES)
	if raw ~= nil then
		return raw, nil, false
	end
	local bak, _, _ = try_read_json(backup_path, M.MAX_JSON_BYTES)
	if bak ~= nil then
		return bak, nil, true
	end
	return nil, err, false
end

local function failed_collection(topic: string?, err: string?): any
	return {
		collection = M.empty_collection(topic),
		issues = {} :: { string },
		error = if err ~= nil and err ~= "" then err else "invalid_json",
		recovered = false,
	}
end

function M.read_curricula(ws_id: string, topic: string?): any
	local curricula_path = M.state_path(ws_id, "curricula.json")
	local legacy_path = M.state_path(ws_id, "curriculum.json")
	if platform.exists(curricula_path) then
		local raw, err, recovered = read_json_with_backup(curricula_path, M.state_path(ws_id, "curricula.backup.json"))
		if raw == nil then
			return failed_collection(topic, err)
		end
		local res = curriculum.normalize_collection(raw, topic, platform.wall_ms())
		return { collection = res.value, issues = res.issues, error = nil, recovered = recovered }
	end
	if platform.exists(legacy_path) then
		local raw, err = read_json_with_backup(legacy_path, M.state_path(ws_id, "curriculum.backup.json"))
		if raw == nil then
			return failed_collection(topic, err)
		end
		local meta = M.read_workspace_meta_checked(ws_id)
		local collection = curriculum.migrate_legacy(raw, topic, platform.wall_ms(), {
			createdAt = meta.createdAt,
			resetAt = meta.resetAt,
		})
		M.write_curricula(ws_id, collection)
		return { collection = collection, issues = {} :: { string }, error = nil, recovered = false }
	end
	return { collection = M.empty_collection(topic), issues = {} :: { string }, error = nil, recovered = false }
end

local function copy_lesson(lesson: any): any
	return {
		id = tostring(lesson.id or ""),
		no = tonumber(lesson.no) or 0,
		title = tostring(lesson.title or ""),
		objective = tostring(lesson.objective or ""),
		minutes = tonumber(lesson.minutes) or 20,
		status = tostring(lesson.status or "planned"),
		file = tostring(lesson.file or ""),
		sessionId = tostring(lesson.sessionId or ""),
		notes = tostring(lesson.notes or ""),
	}
end

local function copy_module(module: any): any
	local lessons_out = {}
	if type(module.lessons) == "table" then
		for _, lesson in ipairs(module.lessons) do
			if type(lesson) == "table" then
				table.insert(lessons_out, copy_lesson(lesson))
			end
		end
	end
	return {
		id = tostring(module.id or ""),
		title = tostring(module.title or ""),
		goal = tostring(module.goal or ""),
		lessons = arr(lessons_out),
	}
end

local function copy_curriculum(curr: any): any
	local resources_out = {}
	if type(curr.resources) == "table" then
		for _, item in ipairs(curr.resources) do
			table.insert(resources_out, tostring(item))
		end
	end
	local modules_out = {}
	if type(curr.modules) == "table" then
		for _, module in ipairs(curr.modules) do
			if type(module) == "table" then
				table.insert(modules_out, copy_module(module))
			end
		end
	end
	return {
		id = tostring(curr.id or ""),
		name = tostring(curr.name or ""),
		intent = tostring(curr.intent or ""),
		resources = arr(resources_out),
		createdAt = tonumber(curr.createdAt) or 0,
		updatedAt = tonumber(curr.updatedAt) or 0,
		resetAt = tonumber(curr.resetAt) or 0,
		modules = arr(modules_out),
	}
end

function M.write_curricula(ws_id: string, collection: any): (boolean, string?)
	local source: any = if type(collection) == "table" then collection else {}
	local curricula_out = {}
	if type(source.curricula) == "table" then
		for _, curr in ipairs(source.curricula) do
			if type(curr) == "table" then
				table.insert(curricula_out, copy_curriculum(curr))
			end
		end
	end
	local out = {
		schemaVersion = 2,
		topic = tostring(source.topic or ""),
		updatedAt = platform.wall_ms(),
		currentId = tostring(source.currentId or ""),
		curricula = arr(curricula_out),
	}
	return M.write_json(M.state_path(ws_id, "curricula.json"), out)
end

function M.read_raw_curricula(ws_id: string): any?
	local raw, _, _ = try_read_json(M.state_path(ws_id, "curricula.json"), M.MAX_JSON_BYTES)
	if type(raw) ~= "table" then
		return nil
	end
	return raw
end

function M.read_curricula_backup(ws_id: string): any?
	local bak, _, _ = try_read_json(M.state_path(ws_id, "curricula.backup.json"), M.MAX_JSON_BYTES)
	if type(bak) ~= "table" then
		return nil
	end
	return bak
end

function M.backup_curricula(ws_id: string): any?
	local raw = M.read_raw_curricula(ws_id)
	if raw == nil then
		return nil
	end
	M.write_json(M.state_path(ws_id, "curricula.backup.json"), raw)
	return raw
end

function M.read_curriculum_pending(ws_id: string): any?
	local raw, missing, _ = try_read_json(M.state_path(ws_id, "curriculum.pending.json"), M.MAX_JSON_BYTES)
	if type(raw) ~= "table" or missing then
		return nil
	end
	local resources: { string } = {}
	if type(raw.resources) == "table" then
		for _, item in ipairs(raw.resources) do
			if type(item) == "string" then
				table.insert(resources, item)
			end
		end
	end
	return {
		targetId = tostring(raw.targetId or ""),
		mode = tostring(raw.mode or ""),
		name = tostring(raw.name or ""),
		intent = tostring(raw.intent or ""),
		resources = resources,
		request = tostring(raw.request or ""),
		createdAt = tonumber(raw.createdAt) or 0,
	}
end

function M.write_curriculum_pending(ws_id: string, pending: any): (boolean, string?)
	local source: any = if type(pending) == "table" then pending else {}
	local resources = {}
	if type(source.resources) == "table" then
		for _, item in ipairs(source.resources) do
			table.insert(resources, tostring(item))
		end
	end
	return M.write_json(M.state_path(ws_id, "curriculum.pending.json"), {
		targetId = tostring(source.targetId or ""),
		mode = tostring(source.mode or ""),
		name = tostring(source.name or ""),
		intent = tostring(source.intent or ""),
		resources = arr(resources),
		request = tostring(source.request or ""),
		createdAt = tonumber(source.createdAt) or 0,
	})
end

function M.clear_curriculum_pending(ws_id: string): ()
	platform.remove(M.state_path(ws_id, "curriculum.pending.json"))
end

function M.read_curriculum_draft(ws_id: string): (any?, string?)
	local path = M.state_path(ws_id, "curriculum.draft.json")
	if not platform.exists(path) then
		return nil, nil
	end
	local raw, _, err = try_read_json(path, M.MAX_JSON_BYTES)
	if raw == nil then
		return nil, err or "invalid_json"
	end
	return raw, nil
end

function M.clear_curriculum_draft(ws_id: string): ()
	platform.remove(M.state_path(ws_id, "curriculum.draft.json"))
	platform.remove(M.state_path(ws_id, "curriculum.draft.error.json"))
end

function M.read_curriculum_draft_error(ws_id: string): any?
	local raw, missing, _ = try_read_json(M.state_path(ws_id, "curriculum.draft.error.json"), M.MAX_JSON_BYTES)
	if type(raw) ~= "table" or missing then
		return nil
	end
	return raw
end

function M.write_curriculum_draft_error(ws_id: string, info: any): (boolean, string?)
	return M.write_json(M.state_path(ws_id, "curriculum.draft.error.json"), info)
end

function M.clear_curriculum_draft_error(ws_id: string): ()
	platform.remove(M.state_path(ws_id, "curriculum.draft.error.json"))
end

function M.read_annotations_checked(ws_id: string): (any, string?, boolean)
	local raw, err, missing, recovered = M.read_json_checked(M.state_path(ws_id, "annotations.json"))
	if raw == nil then
		return annotations.normalize({}), (if missing then nil else err or "invalid_json"), false
	end
	return annotations.normalize(raw), nil, recovered
end

function M.write_annotations(ws_id: string, data: any): (boolean, string?)
	local norm = annotations.normalize(data)
	local items_out = {}
	for _, item in norm.items do
		table.insert(items_out, item)
	end
	return M.write_json(M.state_path(ws_id, "annotations.json"), { schemaVersion = 1, items = arr(items_out) })
end

function M.read_notes_checked(ws_id: string): (any, string?, boolean)
	local raw, err, missing, recovered = M.read_json_checked(M.state_path(ws_id, "notes.json"))
	if raw == nil then
		return notes.normalize({}), (if missing then nil else err or "invalid_json"), false
	end
	return notes.normalize(raw), nil, recovered
end

function M.write_notes(ws_id: string, data: any): (boolean, string?)
	return M.write_json(M.state_path(ws_id, "notes.json"), notes.to_storage(data, arr))
end

function M.update_notes(ws_id: string, patch: any): UpdateResult
	local p: any = if type(patch) == "table" then patch else {}
	return transact_checked(
		function()
			local data, err = M.read_notes_checked(ws_id)
			return data, err
		end,
		function(data)
			return M.write_notes(ws_id, data)
		end,
		function(data)
			local now = tonumber(p.now) or platform.wall_ms()
			return notes.apply_patch(data, p, now)
		end
	)
end

function M.read_answers_checked(ws_id: string): (any, string?, boolean)
	local raw, err, missing, recovered = M.read_json_checked(M.state_path(ws_id, "answers.json"))
	if raw == nil then
		return answers.normalize({}), (if missing then nil else err or "invalid_json"), false
	end
	return answers.normalize(raw), nil, recovered
end

function M.write_answers(ws_id: string, data: any): (boolean, string?)
	local norm = answers.normalize(data)
	local items_out = {}
	for _, item in norm.items do
		table.insert(items_out, {
			id = item.id,
			title = item.title,
			path = item.path,
			hash = item.hash,
			bytes = item.bytes,
			createdAt = item.createdAt,
			updatedAt = item.updatedAt,
		})
	end
	return M.write_json(M.state_path(ws_id, "answers.json"), { schemaVersion = 1, items = arr(items_out) })
end

function M.read_sessions_checked(ws_id: string): (any, string?, boolean)
	local raw, err, missing, recovered = M.read_json_checked(M.state_path(ws_id, "sessions.json"))
	local sessions: { [string]: any } = {}
	if type(raw) == "table" and type(raw.sessions) == "table" then
		for id, session in raw.sessions do
			if type(session) == "table" then
				sessions[tostring(id)] = {
					id = tostring(session.id or id),
					kind = tostring(session.kind or ""),
					targetId = tostring(session.targetId or ""),
					title = tostring(session.title or ""),
					updatedAt = tonumber(session.updatedAt) or 0,
					startedAt = tonumber(session.startedAt) or 0,
					lastAssistant = paths.utf8_truncate(tostring(session.lastAssistant or ""), M.MAX_LAST_ASSISTANT),
				}
			end
		end
	end
	return { schemaVersion = 1, sessions = sessions }, (if raw == nil and not missing then err or "invalid_json" else nil), recovered
end

function M.write_sessions(ws_id: string, store_data: any): (boolean, string?)
	local list: { any } = {}
	if type(store_data) == "table" and type(store_data.sessions) == "table" then
		for _, session in store_data.sessions do
			if type(session) == "table" and type(session.id) == "string" and session.id ~= "" then
				table.insert(list, session)
			end
		end
	end
	table.sort(list, function(a: any, b: any): boolean
		return (tonumber(a.updatedAt) or 0) > (tonumber(b.updatedAt) or 0)
	end)
	while #list > M.MAX_SESSIONS do
		table.remove(list)
	end
	local map: { [string]: any } = {}
	for _, session in list do
		local assistant = tostring(session.lastAssistant or "")
		if utf8.len(assistant) and utf8.len(assistant) > M.MAX_LAST_ASSISTANT then
			assistant = paths.utf8_truncate(assistant, M.MAX_LAST_ASSISTANT)
		end
		map[session.id] = {
			id = session.id,
			kind = tostring(session.kind or ""),
			targetId = tostring(session.targetId or ""),
			title = tostring(session.title or ""),
			updatedAt = tonumber(session.updatedAt) or 0,
			startedAt = tonumber(session.startedAt) or 0,
			lastAssistant = assistant,
		}
	end
	return M.write_json(M.state_path(ws_id, "sessions.json"), { schemaVersion = 1, sessions = map })
end

function M.save_session(ws_id: string, session: any): (boolean, string?)
	local data, err = M.read_sessions_checked(ws_id)
	if err then
		return false, err
	end
	local id = tostring(session.id or "")
	local existing = data.sessions[id]
	data.sessions[id] = {
		id = id,
		kind = tostring(session.kind or ""),
		targetId = tostring(session.targetId or ""),
		title = tostring(session.title or ""),
		updatedAt = tonumber(session.updatedAt) or platform.wall_ms(),
		startedAt = tonumber(session.startedAt) or (if type(existing) == "table" then tonumber(existing.startedAt) or 0 else 0),
		lastAssistant = paths.utf8_truncate(tostring(session.lastAssistant or ""), M.MAX_LAST_ASSISTANT),
	}
	return M.write_sessions(ws_id, data)
end

function M.get_session(ws_id: string, session_id: string): any?
	local data = M.read_sessions_checked(ws_id)
	return data.sessions[session_id]
end

function M.drop_lesson_sessions_for(ws_id: string, lesson_ids: { [string]: boolean }): number
	local data, err = M.read_sessions_checked(ws_id)
	if err then
		return 0
	end
	local dropped = 0
	local kept: { [string]: any } = {}
	local targets = if type(lesson_ids) == "table" then lesson_ids else {}
	for id, session in data.sessions do
		if session.kind == "lesson" and targets[tostring(session.targetId or "")] then
			dropped += 1
		else
			kept[id] = session
		end
	end
	if dropped > 0 then
		data.sessions = kept
		M.write_sessions(ws_id, data)
	end
	return dropped
end

function M.next_session_id(ws_id: string, kind: string, key: string): string
	local data = M.read_sessions_checked(ws_id)
	return ids.next_session_uuid(platform.hash, ws_id, kind, key, platform.wall_ms(), data.sessions)
end

function M.read_teacher_checked(ws_id: string): (any, string?, boolean)
	local raw, err, missing, recovered = M.read_json_checked(M.state_path(ws_id, "teacher.json"))
	if raw == nil then
		return teacher.normalize(nil), (if missing then nil else err or "invalid_json"), false
	end
	return teacher.normalize(raw), nil, recovered
end

function M.write_teacher(ws_id: string, data: any): (boolean, string?)
	return M.write_json(M.state_path(ws_id, "teacher.json"), teacher.normalize(data))
end

function M.update_teacher(ws_id: string, patch: any): UpdateResult
	local p: any = if type(patch) == "table" then patch else {}
	return transact_checked(
		function()
			local data, err = M.read_teacher_checked(ws_id)
			return data, err
		end,
		function(data)
			return M.write_teacher(ws_id, data)
		end,
		function(data)
			local now = tonumber(p.now) or platform.wall_ms()
			return teacher.apply_patch(data, p, now)
		end
	)
end

function M.read_template_checked(ws_id: string): (any, string?, boolean)
	local raw, err, missing, recovered = M.read_json_checked(M.state_path(ws_id, "template.json"))
	if raw == nil then
		return lesson_template.normalize(nil), (if missing then nil else err or "invalid_json"), false
	end
	return lesson_template.normalize(raw), nil, recovered
end

function M.write_template(ws_id: string, data: any): (boolean, string?)
	return M.write_json(M.state_path(ws_id, "template.json"), lesson_template.normalize(data))
end

function M.update_template(ws_id: string, patch: any): UpdateResult
	local p: any = if type(patch) == "table" then patch else {}
	return transact_checked(
		function()
			local data, err = M.read_template_checked(ws_id)
			return data, err
		end,
		function(data)
			return M.write_template(ws_id, data)
		end,
		function(data)
			local next_state, err = lesson_template.apply_patch(data, p)
			if err then
				return nil, err
			end
			data.schemaVersion = next_state.schemaVersion
			data.selected = next_state.selected
			return next_state
		end
	)
end

function M.read_note_templates_checked(ws_id: string): (any, string?, boolean)
	local raw, err, missing, recovered = M.read_json_checked(M.state_path(ws_id, "note_templates.json"))
	if raw == nil then
		return note_templates.normalize(nil), (if missing then nil else err or "invalid_json"), false
	end
	return note_templates.normalize(raw), nil, recovered
end

function M.write_note_templates(ws_id: string, data: any): (boolean, string?)
	return M.write_json(M.state_path(ws_id, "note_templates.json"), note_templates.normalize(data))
end

function M.update_templates(ws_id: string, patch: any): UpdateResult
	local p: any = if type(patch) == "table" then patch else {}
	return transact_checked(
		function()
			local data, err = M.read_note_templates_checked(ws_id)
			return data, err
		end,
		function(data)
			return M.write_note_templates(ws_id, data)
		end,
		function(data)
			local now = tonumber(p.now) or platform.wall_ms()
			return note_templates.apply_patch(data, p, now)
		end
	)
end

function M.read_rules(ws_id: string): string
	local raw = M.read_text(M.state_path(ws_id, "rules/contract.md"), 256 * 1024)
	return raw or ""
end

function M.write_rules(ws_id: string, text: string): (boolean, string?)
	return M.write_text(M.state_path(ws_id, "rules/contract.md"), text)
end

-- ------------------------------------------------------- views & snapshots --

function M.views_dir(ws_id: string): string
	return M.state_path(ws_id, "views")
end

function M.snapshots_dir(ws_id: string): string
	return M.cache_dir(ws_id) .. "/snapshots"
end

function M.write_view(ws_id: string, file_name: string, html: string): (boolean, string?)
	local dir = M.views_dir(ws_id)
	platform.mkdir(dir)
	return M.write_text(dir .. "/" .. file_name, html)
end

function M.view_path(ws_id: string, file_name: string): string
	return M.views_dir(ws_id) .. "/" .. file_name
end

function M.save_snapshot(ws_id: string, pane: number, snapshot: any): (boolean, string?)
	local dir = M.snapshots_dir(ws_id)
	platform.mkdir(dir)
	local files = {}
	if type(snapshot.files) == "table" then
		for rel, content in snapshot.files do
			files[rel] = content
		end
	end
	local missing = {}
	if type(snapshot.missing) == "table" then
		for rel, flag in snapshot.missing do
			missing[rel] = flag == true
		end
	end
	local dirs = {}
	if type(snapshot.dirs) == "table" then
		for dir_rel, list in snapshot.dirs do
			if type(list) == "table" then
				dirs[dir_rel] = arr(list)
			end
		end
	end
	return M.write_json(dir .. "/" .. tostring(pane) .. ".json", {
		files = files,
		missing = missing,
		dirs = dirs,
	}, M.MAX_SNAPSHOT_JSON_BYTES)
end

function M.read_snapshot(ws_id: string, pane: number): any?
	local value = M.read_json(M.snapshots_dir(ws_id) .. "/" .. tostring(pane) .. ".json", nil, M.MAX_SNAPSHOT_JSON_BYTES)
	if type(value) ~= "table" then
		return nil
	end
	local files: { [string]: string } = {}
	if type(value.files) == "table" then
		for rel, content in value.files do
			if type(content) == "string" then
				files[tostring(rel)] = content
			end
		end
	end
	local missing: { [string]: boolean } = {}
	if type(value.missing) == "table" then
		for rel, flag in value.missing do
			if flag == true then
				missing[tostring(rel)] = true
			end
		end
	end
	local dirs: { [string]: { string } } = {}
	if type(value.dirs) == "table" then
		for dir_rel, list in value.dirs do
			if type(list) == "table" then
				local copy: { string } = {}
				for _, rel in ipairs(list) do
					table.insert(copy, tostring(rel))
				end
				dirs[tostring(dir_rel)] = copy
			end
		end
	end
	return { files = files, missing = missing, dirs = dirs }
end

function M.remove_snapshot(ws_id: string, pane: number): boolean
	return platform.remove(M.snapshots_dir(ws_id) .. "/" .. tostring(pane) .. ".json")
end

local function tracked_live_panes(ws_id: string): { [number]: boolean }
	local out: { [number]: boolean } = {}
	local tracked = platform.kv_get("track.panes")
	if type(tracked) == "table" then
		for _, raw in ipairs(tracked) do
			local pane = tonumber(raw)
			if pane then
				local track = platform.kv_get("agent.track." .. tostring(pane))
				if type(track) == "table" and tostring(track.wsId or "") == ws_id then
					out[pane] = true
				end
			end
		end
	end
	return out
end

function M.clear_snapshots(ws_id: string): ()
	local dir = M.snapshots_dir(ws_id)
	local keep = tracked_live_panes(ws_id)
	if next(keep) == nil then
		platform.remove(dir)
		return
	end
	for _, name in platform.list(dir) do
		local pane = tonumber(string.match(name, "^(%d+)%.json$"))
		if not pane or not keep[pane] then
			platform.remove(dir .. "/" .. name)
		end
	end
end

-- ------------------------------------------------------------------ prune --

function M.prune_kv(live_panes: { [number]: boolean }): ()
	local tracked = platform.kv_get("track.panes")
	if type(tracked) ~= "table" then
		return
	end
	local kept = {}
	for _, pane in ipairs(tracked) do
		local id = tonumber(pane)
		if id and live_panes[id] then
			table.insert(kept, id)
		elseif id then
			local p = tostring(id)
			platform.kv_set("bus.req." .. p, nil)
			platform.kv_set("bus.res." .. p, nil)
			platform.kv_set("bus.seq." .. p, nil)
			platform.kv_set("bus.pending." .. p, nil)
			platform.kv_set("agent.track." .. p, nil)
			platform.kv_set("agent.result." .. p, nil)
		end
	end
	platform.kv_set("track.panes", arr(kept))
end

function M.prune(ws_id: string, collection: any, live_panes: { [number]: boolean }?): ()
	local registry = M.read_registry_checked()
	local known: { [string]: boolean } = {}
	for _, item in registry.workspaces do
		known[item.id] = true
	end
	-- Orphan workspace data directories and regenerable caches.
	for _, name in platform.list(DATA .. "/workspaces") do
		if not known[name] then
			platform.remove(DATA .. "/workspaces/" .. name)
		end
	end
	for _, name in platform.list(DATA .. "/cache") do
		if not known[name] then
			platform.remove(DATA .. "/cache/" .. name)
		end
	end
	-- Leftover snapshots from earlier runs.
	if ws_id and ws_id ~= "" then
		M.clear_snapshots(ws_id)
		-- Views whose lesson no longer exists in any curriculum.
		local allowed: { [string]: boolean } = {}
		for _, lesson in curriculum.all_collection_lessons(collection or {}) do
			if type(lesson) == "table" and type(lesson.id) == "string" then
				allowed[ids.view_file(platform.hash, lesson.id)] = true
			end
		end
		local views = M.views_dir(ws_id)
		for _, name in platform.list(views) do
			if string.match(name, "%.html$") and not allowed[name] then
				platform.remove(views .. "/" .. name)
			end
		end
	end
	if live_panes then
		M.prune_kv(live_panes)
	end
end

-- Plugin asset helper: relative to this plugin's package directory.
function M.read_plugin_asset(rel: string, max_bytes: number?): string
	local raw = platform.read_text(rel, max_bytes)
	return raw or ""
end

return M
