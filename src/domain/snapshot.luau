--!strict
-- Protected-snapshot restore planning. Pure: adapters read and write files.

local M = {}

M.MAX_FILE = 2 * 1024 * 1024
M.MAX_TOTAL = 8 * 1024 * 1024
local MAX_FILE = M.MAX_FILE
local MAX_TOTAL = M.MAX_TOTAL

export type Snapshot = {
	files: { [string]: string },
	missing: { [string]: boolean }?,
	dirs: { [string]: { string } }?,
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

return M
