--!strict
-- JSON state files with .bak recovery and .corrupt preservation. Filesystem
-- and codec access go through the injected Io adapter.

local paths = require("./paths")

local M = {}

export type Io = {
	exists: (string) -> boolean,
	mkdir: (string) -> (),
	read_text: (string, number) -> (string?, string?),
	write_text: (string, string) -> (boolean, string?),
	encode: (any, boolean) -> string,
	decode: (string) -> any,
}

function M.try_read_json(io: Io, path: string, max_bytes: number): (any?, boolean, string?)
	if not io.exists(path) then
		return nil, true, nil
	end
	local raw, rerr = io.read_text(path, max_bytes)
	if raw == nil then
		return nil, false, rerr or "read_failed"
	end
	if string.match(raw, "^%s*$") then
		return nil, false, "invalid_json"
	end
	local ok, value = pcall(io.decode, raw)
	if not ok or value == nil then
		return nil, false, "invalid_json"
	end
	return value, false, nil
end

-- Returns value, err, missing, recovered. On a corrupt/missing target the .bak
-- copy is tried and recovered=true tells callers to warn and avoid overwrites.
function M.read_json_checked(io: Io, path: string, max_bytes: number): (any?, string?, boolean, boolean)
	local limit = max_bytes
	if not io.exists(path) then
		if io.exists(path .. ".bak") then
			local value, missing = M.try_read_json(io, path .. ".bak", limit)
			if value ~= nil then
				return value, nil, false, true
			end
			if not missing then
				return nil, "invalid_json", false, false
			end
		end
		return nil, nil, true, false
	end
	local value, missing, err = M.try_read_json(io, path, limit)
	if value ~= nil then
		return value, nil, false, false
	end
	if io.exists(path .. ".bak") then
		local bak = M.try_read_json(io, path .. ".bak", limit)
		if bak ~= nil then
			return bak, nil, false, true
		end
	end
	if err == "read_failed" then
		return nil, "read_failed", false, false
	end
	return nil, "invalid_json", missing, false
end

function M.write_json(io: Io, path: string, value: any, max_bytes: number): (boolean, string?)
	local limit = max_bytes
	local ok, encoded = pcall(io.encode, value, true)
	if not ok then
		return false, "encode_failed"
	end
	if #encoded > limit then
		return false, "too_large"
	end
	local clean_path = paths.to_posix(path)
	local dir = paths.dirname(clean_path)
	if dir ~= "" then
		io.mkdir(dir)
	end
	if io.exists(clean_path) then
		local old, _ = io.read_text(clean_path, limit)
		if old ~= nil then
			local parsed = M.try_read_json(io, clean_path, limit)
			if parsed ~= nil then
				io.write_text(clean_path .. ".bak", old)
			else
				-- Keep the last valid .bak; preserve the corrupt primary separately.
				io.write_text(clean_path .. ".corrupt", old)
			end
		end
	end
	return io.write_text(clean_path, encoded .. "\n")
end

return M
