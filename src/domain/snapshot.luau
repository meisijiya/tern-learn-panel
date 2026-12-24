--!strict
-- Protected-snapshot capture, restore planning and execution. Filesystem and
-- storage access go through the injected Io adapter so this module stays pure.

local paths = require("./paths")
local policy = require("./policy")

local M = {}

M.MAX_FILE = 2 * 1024 * 1024
M.MAX_TOTAL = 8 * 1024 * 1024
local MAX_FILE = M.MAX_FILE
local MAX_TOTAL = M.MAX_TOTAL
local MAX_DIR_FILES = 500

type ProtectedDir = policy.ProtectedDir

export type Snapshot = {
	files: { [string]: string },
	missing: { [string]: boolean }?,
	dirs: { [string]: { string } }?,
	warnings: { string }?,
}

export type Current = {
	files: { [string]: string },
	dirs: { [string]: { string } }?,
}

export type Plan = {
	writes: { [string]: string },
	deletes: { [string]: boolean },
	warnings: { string },
}

export type Scope = { root: string, state_dir: string, kind: string, target: string }

export type Io = {
	exists: (string) -> boolean,
	is_dir: (string) -> boolean,
	walk_files: (string, { max: number?, skip_dirs: { string }? }?) -> { { rel: string, abs: string } },
	read_text: (string, number?) -> (string?, string?),
	write_text: (string, string) -> (boolean, string?),
	remove: (string) -> boolean,
}

export type RestoreResult = { warnings: { string }, failed: number }

local function resolve_rel(scope: Scope, rel: string): string?
	if rel == "@state" then
		return paths.clean_root(scope.state_dir)
	end
	local prefix = policy.STATE_PREFIX
	if string.sub(rel, 1, #prefix) == prefix then
		return (paths.resolve_inside(scope.state_dir, string.sub(rel, #prefix + 1), false))
	end
	return (paths.resolve_inside(scope.root, rel, false))
end

-- Lists the protected files of one directory rule as workspace-relative
-- snapshot keys. Own-directory exclusions come from normalized policy entries.
local function list_dir(scope: Scope, io: Io, entry: ProtectedDir): { { rel: string, abs: string } }
	local out: { { rel: string, abs: string } } = {}
	local dir_abs = resolve_rel(scope, entry.dir)
	if not dir_abs or not io.exists(dir_abs) or not io.is_dir(dir_abs) then
		return out
	end
	local excluded: { [string]: boolean } = {}
	if entry.exclude then
		for _, item in entry.exclude do
			excluded[paths.to_posix(item)] = true
		end
	end
	for _, file in ipairs(io.walk_files(dir_abs, { max = MAX_DIR_FILES, skip_dirs = {} })) do
		local rel_in = paths.to_posix(file.rel)
		local rel = entry.dir .. "/" .. rel_in
		if excluded[rel] then
			continue
		end
		local keep = true
		if entry.exts then
			local lower = string.lower(rel_in)
			keep = false
			for _, ext in entry.exts do
				if string.sub(lower, -#ext) == string.lower(ext) then
					keep = true
					break
				end
			end
		end
		if keep then
			table.insert(out, { rel = rel, abs = file.abs })
		end
	end
	return out
end

-- Files that were changed or deleted since the snapshot are written back from
-- the snapshot; files that appeared inside a protected directory, and known
-- protected paths that did not exist before the turn, are deleted. Paths
-- outside the snapshot's managed scope are left alone.
function M.plan_restore(snapshot: Snapshot, current: Current): Plan
	local writes: { [string]: string } = {}
	local deletes: { [string]: boolean } = {}
	local warnings: { string } = {}

	local snap_files = if type(snapshot.files) == "table" then snapshot.files else {}
	local cur_files = if type(current.files) == "table" then current.files else {}
	local total = 0

	for rel, original in snap_files do
		if type(original) == "string" then
			local size = #original
			if size > MAX_FILE then
				table.insert(warnings, rel .. " 超过单文件 2 MiB 上限，跳过恢复")
			elseif total + size > MAX_TOTAL then
				table.insert(warnings, rel .. " 超过快照总量 8 MiB 上限，跳过恢复")
			else
				total += size
				if cur_files[rel] ~= original then
					writes[rel] = original
				end
			end
		end
	end

	local snap_dirs = if type(snapshot.dirs) == "table" then snapshot.dirs else {}
	local cur_dirs = if type(current.dirs) == "table" then current.dirs else {}
	for dir, old_list in snap_dirs do
		local old_set: { [string]: boolean } = {}
		if type(old_list) == "table" then
			for _, rel in old_list do
				old_set[rel] = true
			end
		end
		local cur_list = cur_dirs[dir]
		if type(cur_list) == "table" then
			for _, rel in cur_list do
				if not old_set[rel] and snap_files[rel] == nil then
					deletes[rel] = true
				end
			end
		end
	end

	local missing = if type(snapshot.missing) == "table" then snapshot.missing else {}
	for rel, known in missing do
		if known and cur_files[rel] ~= nil then
			deletes[rel] = true
		end
	end

	return { writes = writes, deletes = deletes, warnings = warnings }
end

function M.capture(scope: Scope, io: Io): Snapshot
	local specs = policy.protected_specs(scope.kind, scope.target)
	local files: { [string]: string } = {}
	local missing: { [string]: boolean } = {}
	local dirs: { [string]: { string } } = {}
	local warnings: { string } = {}
	local total_bytes = 0
	local function keep(rel: string, content: string?): boolean
		if content == nil then
			table.insert(warnings, rel .. " 无法读取或超过单文件 2 MiB 上限，未纳入保护")
			return false
		end
		if #content > MAX_FILE then
			table.insert(warnings, rel .. " 超过单文件 2 MiB 上限，未纳入保护")
			return false
		end
		if total_bytes + #content > MAX_TOTAL then
			table.insert(warnings, rel .. " 超过快照总量 8 MiB 上限，未纳入保护")
			return false
		end
		files[rel] = content
		total_bytes += #content
		return true
	end
	for _, rel in ipairs(specs.files) do
		local abs = resolve_rel(scope, rel)
		if abs then
			if io.exists(abs) then
				keep(rel, io.read_text(abs, MAX_FILE))
			else
				missing[rel] = true
			end
		end
	end
	for _, entry in ipairs(specs.dirs) do
		local list: { string } = {}
		for _, file in ipairs(list_dir(scope, io, entry)) do
			table.insert(list, file.rel)
			if files[file.rel] == nil then
				keep(file.rel, io.read_text(file.abs, MAX_FILE))
			end
		end
		dirs[entry.dir] = list
	end
	return { files = files, missing = missing, dirs = dirs, warnings = warnings }
end

local function collect_current(saved: Snapshot, scope: Scope, io: Io): Current
	local files: { [string]: string } = {}
	local dirs: { [string]: { string } } = {}
	local function read_into(rel: string)
		if files[rel] ~= nil then
			return
		end
		local abs = resolve_rel(scope, rel)
		if not abs or not io.exists(abs) then
			return
		end
		local content = io.read_text(abs, MAX_FILE)
		if content ~= nil then
			files[rel] = content
		end
	end
	local saved_files = if type(saved.files) == "table" then saved.files else {}
	for rel, _ in pairs(saved_files) do
		read_into(rel)
	end
	local saved_missing = if type(saved.missing) == "table" then saved.missing else {}
	for rel, known in pairs(saved_missing) do
		if known then
			read_into(rel)
		end
	end
	local entry_by_dir: { [string]: ProtectedDir } = {}
	for _, entry in ipairs(policy.protected_specs(scope.kind, scope.target).dirs) do
		entry_by_dir[entry.dir] = entry
	end
	local saved_dirs = if type(saved.dirs) == "table" then saved.dirs else {}
	for dir_rel, _ in pairs(saved_dirs) do
		local list: { string } = {}
		local entry: ProtectedDir = entry_by_dir[dir_rel] or { dir = dir_rel }
		for _, file in ipairs(list_dir(scope, io, entry)) do
			table.insert(list, file.rel)
			read_into(file.rel)
		end
		dirs[dir_rel] = list
	end
	return { files = files, dirs = dirs }
end

function M.restore(saved: Snapshot, scope: Scope, io: Io): RestoreResult
	local plan = M.plan_restore(saved, collect_current(saved, scope, io))
	local failed = 0
	for rel, content in pairs(plan.writes) do
		local abs = resolve_rel(scope, rel)
		if not abs or not io.write_text(abs, content) then
			failed += 1
		end
	end
	for rel, _ in pairs(plan.deletes) do
		local abs = resolve_rel(scope, rel)
		if abs and io.exists(abs) and not io.remove(abs) then
			failed += 1
		end
	end
	return { warnings = plan.warnings, failed = failed }
end

return M
