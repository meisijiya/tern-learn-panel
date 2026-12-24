--!strict
-- Thin platform helpers: the only adapter layer that touches tern globals for
-- machine facts. Domain modules remain pure.

local tern = require("tern")
local paths = require("../domain/paths")
local state_writer = require("../domain/state_writer")

local M = {}

M.tern = tern
M.is_windows = tern.runtime.os == "windows"

function M.hash(s: string): string
	return tern.sha256(s)
end

function M.plugin_data(): string
	return paths.clean_root(paths.to_posix(tern.plugin.data))
end

function M.plugin_dir(): string
	return paths.clean_root(paths.to_posix(tern.plugin.dir))
end

function M.writer_tool_path(): string
	return state_writer.path(M.plugin_dir())
end

function M.json_encode(value: any, pretty: boolean): string
	if pretty then
		return tern.json.encode(value, true)
	end
	return tern.json.encode(value)
end

function M.json_decode(raw: string): any
	local value = tern.json.decode(raw)
	if value == tern.json.null then
		return nil
	end
	return value
end

function M.json_array(value: any): any
	return tern.json.array(value)
end

function M.kv_get(key: string): any
	return tern.kv.get(key)
end

function M.kv_set(key: string, value: any): ()
	tern.kv.set(key, value)
end

function M.wall_ms(): number
	return os.time() * 1000
end

function M.today(): { year: number, month: number, day: number, hour: number, min: number }
	local t = os.date("*t", os.time())
	return { year = t.year, month = t.month, day = t.day, hour = t.hour, min = t.min }
end

function M.home(): string
	local h = tern.getenv("HOME")
	if not h or h == "" then
		h = tern.getenv("USERPROFILE")
	end
	if not h or h == "" then
		h = tern.getenv("HOMEDRIVE") and (tern.getenv("HOMEDRIVE") .. tern.getenv("HOMEPATH") or "") or nil
	end
	if not h or h == "" then
		h = if M.is_windows then "C:/Users" else "/"
	end
	return paths.clean_root(paths.to_posix(h))
end

function M.platform_roots(): { string }
	local out: { string } = {}
	if M.is_windows then
		for code = 65, 90 do
			local drive = string.char(code) .. ":/"
			if tern.fs.exists(drive) then
				table.insert(out, drive)
			end
		end
	else
		table.insert(out, "/")
	end
	return out
end

function M.is_dir(path: string): boolean
	local ok = pcall(tern.fs.list, path)
	return ok
end

function M.exists(path: string): boolean
	return tern.fs.exists(path)
end

function M.mkdir(path: string): ()
	pcall(tern.fs.mkdir, path)
end

function M.remove(path: string): boolean
	if not tern.fs.exists(path) then
		return false
	end
	local ok = pcall(tern.fs.remove, path)
	return ok
end

function M.read_text(path: string, max_bytes: number?): (string?, string?)
	local ok, res = pcall(function()
		if max_bytes then
			return tern.fs.read(path, max_bytes)
		end
		return tern.fs.read(path)
	end)
	if ok then
		return res, nil
	end
	return nil, tostring(res)
end

function M.write_text(path: string, content: string): (boolean, string?)
	local ok, err = pcall(function()
		local dir = paths.dirname(paths.to_posix(path))
		if dir ~= "" then
			tern.fs.mkdir(dir)
		end
		tern.fs.write(path, content)
	end)
	if ok then
		return true, nil
	end
	return false, tostring(err)
end

function M.list(path: string): { string }
	local ok, res = pcall(tern.fs.list, path)
	if ok and type(res) == "table" then
		return res
	end
	return {}
end

-- Recursively list files under root. Skips hidden directories and node_modules.
function M.walk_files(root: string, opts: any?): ({ { rel: string, abs: string } }, boolean)
	local out: { { rel: string, abs: string } } = {}
	local truncated = false
	local max_files = if type(opts) == "table" and type(opts.max) == "number" then opts.max else 1000
	local skip_dirs = if type(opts) == "table" and type(opts.skip_dirs) == "table" then opts.skip_dirs else { ".git", "node_modules", ".workbench" }
	local function skip(name: string): boolean
		if string.sub(name, 1, 1) == "." then
			return true
		end
		for _, d in skip_dirs do
			if name == d then
				return true
			end
		end
		return false
	end
	local function walk(dir: string, prefix: string)
		if #out >= max_files then
			truncated = true
			return
		end
		for _, name in M.list(dir) do
			if skip(name) then
				continue
			end
			local abs = dir .. "/" .. name
			local rel = if prefix == "" then name else prefix .. "/" .. name
			if M.is_dir(abs) then
				walk(abs, rel)
				if truncated then
					return
				end
			else
				if #out >= max_files then
					truncated = true
					return
				end
				table.insert(out, { rel = rel, abs = abs })
			end
		end
	end
	if M.is_dir(root) then
		walk(paths.clean_root(root), "")
	end
	return out, truncated
end

function M.walk_entries(
	root: string,
	max_files: number?,
	skip_top: { [string]: boolean }?
): ({ { rel: string, kind: string, bytes: number } }, boolean)
	local out: { { rel: string, kind: string, bytes: number } } = {}
	local truncated = false
	local limit = max_files or 4000
	local function walk(dir: string, prefix: string)
		if #out >= limit then
			truncated = true
			return
		end
		for _, name in M.list(dir) do
			if #out >= limit then
				truncated = true
				return
			end
			if string.sub(name, 1, 1) == "." then
				continue
			end
			if prefix == "" and skip_top and skip_top[name] then
				continue
			end
			local abs = dir .. "/" .. name
			local rel = if prefix == "" then name else prefix .. "/" .. name
			if M.is_dir(abs) then
				walk(abs, rel)
			else
				local content, _ = M.read_text(abs, 1024 * 1024)
				table.insert(out, { rel = rel, kind = "file", bytes = if content then #content else 0 })
			end
		end
	end
	if M.is_dir(root) then
		walk(paths.clean_root(root), "")
	end
	return out, truncated
end

return M
