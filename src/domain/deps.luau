--!strict

local M = {}

M.REQUIRED = {
	{
		id = "answer-me-with-html@answer-me-with-html",
		name = "answer-me-with-html",
		skill = "answer-me-with-html",
		minVersion = "0.6.4",
		marketplace = "QingYunA/answer-me-with-html",
		install = "omp plugin install answer-me-with-html@answer-me-with-html",
		upgrade = "omp plugin upgrade answer-me-with-html@answer-me-with-html",
		install_argv = {
			{ "omp", "plugin", "marketplace", "add", "QingYunA/answer-me-with-html" },
			{ "omp", "plugin", "install", "answer-me-with-html@answer-me-with-html" },
		},
		upgrade_argv = {
			{ "omp", "plugin", "upgrade", "answer-me-with-html@answer-me-with-html" },
		},
	},
}

local function version_parts(v: string): { number }
	local out: { number } = {}
	for part in string.gmatch(tostring(v or ""), "[^%.]+") do
		local n = string.match(part, "^%s*(%d+)") or "0"
		table.insert(out, tonumber(n) or 0)
	end
	return out
end

function M.compare_versions(a: string, b: string): number
	local pa = version_parts(a)
	local pb = version_parts(b)
	local count = math.max(#pa, #pb, 1)
	for i = 1, count do
		local x = pa[i] or 0
		local y = pb[i] or 0
		if x < y then
			return -1
		elseif x > y then
			return 1
		end
	end
	return 0
end

function M.evaluate(installed: { [string]: any }): { any }
	local out: { any } = {}
	for _, item in ipairs(M.REQUIRED) do
		local entry = if type(installed) == "table" then installed[item.id] else nil
		local version = if type(entry) == "table" and entry.version ~= nil then tostring(entry.version) else ""
		local state = "ok"
		local commands: { string } = {}
		local argv: { { string } } = {}
		if version == "" then
			state = "missing"
			commands = { "omp plugin marketplace add " .. item.marketplace, item.install }
			argv = item.install_argv
		elseif M.compare_versions(version, item.minVersion) < 0 then
			state = "outdated"
			commands = { item.upgrade }
			argv = item.upgrade_argv
		end
		table.insert(out, {
			id = item.id,
			name = item.name,
			skill = item.skill,
			minVersion = item.minVersion,
			version = version,
			state = state,
			ok = state == "ok",
			commands = commands,
			argv = argv,
		})
	end
	return out
end

return M
