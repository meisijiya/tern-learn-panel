--!strict

local tern = require("tern")
local platform = require("./platform")
local paths = require("../domain/paths")
local deps = require("../domain/deps")

local M = {}

M.MAX_MANIFEST_BYTES = 1024 * 1024

function M.installed_path(): string
	return paths.join(platform.home(), ".omp/plugins/installed_plugins.json")
end

function M.read_installed(): ({ [string]: any }, string?)
	local path = M.installed_path()
	if not platform.exists(path) then
		return {}, nil
	end
	local raw, rerr = platform.read_text(path, M.MAX_MANIFEST_BYTES)
	if raw == nil then
		return {}, "read_failed"
	end
	local ok, decoded = pcall(tern.json.decode, raw)
	if not ok or type(decoded) ~= "table" then
		return {}, "invalid_json"
	end
	local plugins = decoded.plugins
	if type(plugins) ~= "table" then
		return {}, "invalid_json"
	end
	local installed: { [string]: any } = {}
	for id, entries in pairs(plugins) do
		if type(entries) == "table" then
			local best_version = ""
			local found = false
			for _, entry in ipairs(entries) do
				if type(entry) == "table" and type(entry.installPath) == "string" and entry.installPath ~= "" then
					local version = tostring(entry.version or "")
					if not found or deps.compare_versions(version, best_version) > 0 then
						found = true
						best_version = version
					end
				end
			end
			if found then
				installed[tostring(id)] = { version = best_version }
			end
		end
	end
	return installed, nil
end

function M.check(): any
	local installed, err = M.read_installed()
	return {
		items = deps.evaluate(installed),
		error = err,
		manifest_path = M.installed_path(),
	}
end

return M
