--!strict
-- Clean/reset targets and dry-run measurement. Pure: adapters walk the disk.

local policy = require("./policy")

local M = {}

local function artifact_clean_paths(spec: policy.ArtifactSpec): { string }
	if spec.measureRoot then
		return { spec.measureRoot }
	end
	return policy.artifact_paths(spec.id)
end

function M.rows(): { any }
	local order: { string } = {}
	local ranks: { [string]: number } = {}
	local by_key: { [string]: any } = {}
	for _, spec in policy.ARTIFACTS do
		local key = spec.cleanRow
		if key then
			local row = by_key[key]
			if not row then
				row = {
					key = key,
					label = spec.cleanLabel or key,
					hint = spec.cleanHint or "",
					default = spec.default == true,
					remove_workspace = spec.cleanRemoveWorkspace == true,
					paths = {},
				}
				by_key[key] = row
				ranks[key] = tonumber(spec.cleanOrder) or 1000
				table.insert(order, key)
			end
			if spec.cleanRemoveWorkspace then
				row.remove_workspace = true
			end
			for _, path in artifact_clean_paths(spec) do
				table.insert(row.paths, path)
			end
		end
	end
	table.sort(order, function(a: string, b: string): boolean
		return ranks[a] < ranks[b]
	end)
	local out: { any } = {}
	for _, key in order do
		table.insert(out, by_key[key])
	end
	return out
end

function M.clean_keys(value: any): { string }
	local out: { string } = {}
	if type(value) ~= "table" then
		return out
	end
	local known: { [string]: boolean } = {}
	for _, row in M.rows() do
		known[row.key] = true
	end
	for _, key in ipairs(value) do
		if type(key) == "string" and known[key] then
			table.insert(out, key)
		end
	end
	return out
end

local function append_paths(out: { string }, list: { string }?)
	if list then
		for _, path in list do
			table.insert(out, path)
		end
	end
end

function M.reset_paths(): { string }
	local out: { string } = {}
	for _, spec in policy.ARTIFACTS do
		if spec.resetMode == "delete" then
			append_paths(out, policy.artifact_paths(spec.id))
		end
		append_paths(out, spec.resetDelete)
	end
	return out
end

function M.keep_on_reset(): { string }
	local out: { string } = {}
	for _, spec in policy.ARTIFACTS do
		if spec.resetMode == "keep" then
			if spec.keepOnReset then
				append_paths(out, spec.keepOnReset)
			else
				append_paths(out, spec.files)
				if spec.dirs then
					for _, entry in spec.dirs do
						table.insert(out, entry.dir .. "/")
					end
				end
			end
		else
			append_paths(out, spec.keepOnReset)
		end
	end
	return out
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
