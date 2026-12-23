--!strict
-- Shared agent pane resolution: validate session args, reuse a live pane, or
-- start one via the agents API or a layout split. The window injects cx access.

local M = {}

export type Env = {
	feature_agents: boolean,
	find_existing: (string) -> number?,
	pane_exists: (number) -> boolean,
	focused: () -> number?,
	start_agents: (string, string) -> number?,
	split: (number, string, string, boolean) -> (number?, string?),
	focus: (number) -> (),
	register: (number, boolean) -> (),
}

export type ResolveResult = { pane: number?, reused: boolean, error: string? }

export type AskOutcome = "delivered" | "retry" | "exited" | "failed"

export type PromptStep = "done" | "exited" | "retry" | "give_up"

function M.validate_args(args: any): (string?, string?, string?)
	local root = tostring(args.root or "")
	local session_id = tostring(args.session_id or args.sessionId or "")
	if session_id == "" or not string.match(session_id, "^[%x%-]+$") then
		return nil, nil, "invalid_session"
	end
	if root == "" then
		return nil, nil, "missing_root"
	end
	return root, session_id, nil
end

function M.ask_outcome(result: any): AskOutcome
	if type(result) ~= "table" then
		return "failed"
	end
	local status = result.status
	if status == "accepted" or status == "queued" then
		return "delivered"
	end
	if status == "busy" then
		return "retry"
	end
	if status == "exited" then
		return "exited"
	end
	return "failed"
end

function M.prompt_step(outcome: AskOutcome, attempt: number, max_attempts: number): PromptStep
	if outcome == "delivered" then
		return "done"
	end
	if outcome == "exited" then
		return "exited"
	end
	if attempt < max_attempts then
		return "retry"
	end
	return "give_up"
end

function M.session_file_matches(path: any, session_id: string): boolean
	if type(path) ~= "string" or path == "" or session_id == "" then
		return false
	end
	local name = string.match(path, "([^/\\]+)$") or path
	if string.sub(name, -6) == ".jsonl" then
		name = string.sub(name, 1, #name - 6)
	end
	if name == session_id then
		return true
	end
	local suffix = string.sub(name, -#session_id)
	if suffix ~= session_id or #name <= #session_id then
		return false
	end
	local sep = string.sub(name, #name - #session_id, #name - #session_id)
	return sep == "_" or sep == "-"
end

function M.matches_session(agent: any, session_id: string): boolean
	if type(agent) ~= "table" or session_id == "" or agent.state == "exited" then
		return false
	end
	if type(agent.command) == "string" and string.find(agent.command, "--session-id " .. session_id, 1, true) then
		return true
	end
	return M.session_file_matches(agent.omp_session_file, session_id)
end

function M.update_track_identity(track: any, agent: any, session_id: string): boolean
	if type(track) ~= "table" or type(agent) ~= "table" or session_id == "" then
		return false
	end
	if not M.matches_session(agent, session_id) then
		return false
	end
	local changed = false
	if type(agent.pid) == "number" and track.pid ~= agent.pid then
		track.pid = agent.pid
		changed = true
	end
	if
		type(agent.omp_session_file) == "string"
		and agent.omp_session_file ~= ""
		and track.sessionFile ~= agent.omp_session_file
	then
		track.sessionFile = agent.omp_session_file
		changed = true
	end
	return changed
end

function M.matches_track(agent: any, track: any, session_id: string): boolean
	if type(agent) ~= "table" or type(track) ~= "table" or session_id == "" or track.sessionId ~= session_id then
		return false
	end
	if not M.matches_session(agent, session_id) then
		local has_command = type(agent.command) == "string" and agent.command ~= ""
		local has_file = type(agent.omp_session_file) == "string" and agent.omp_session_file ~= ""
		if has_command or has_file then
			return false
		end
	end
	if type(track.pid) == "number" and type(agent.pid) == "number" and track.pid ~= agent.pid then
		return false
	end
	if
		type(track.sessionFile) == "string"
		and track.sessionFile ~= ""
		and type(agent.omp_session_file) == "string"
		and agent.omp_session_file ~= ""
		and track.sessionFile ~= agent.omp_session_file
	then
		return false
	end
	return true
end

function M.resolve(env: Env, args: any, opts: any): ResolveResult
	local options: any = if type(opts) == "table" then opts else {}
	local root, session_id, verr = M.validate_args(args)
	if verr or not root or not session_id then
		return { pane = nil, reused = false, error = verr or "invalid_session" }
	end
	local precheck = options.precheck
	if type(precheck) == "function" then
		local perr = (precheck :: () -> any)()
		if perr ~= nil and perr ~= "" then
			return { pane = nil, reused = false, error = tostring(perr) }
		end
	end
	local existing = env.find_existing(session_id)
	if existing then
		env.register(existing, true)
		return { pane = existing, reused = true }
	end
	local panel_pane = tonumber(options.panel_pane) or 0
	local focus = options.focus == true
	if env.feature_agents then
		local pane = env.start_agents(root, session_id)
		if not pane then
			return { pane = nil, reused = false, error = "agent_start_failed" }
		end
		env.register(pane, false)
		return { pane = pane, reused = false }
	end
	local target = if env.pane_exists(panel_pane) then panel_pane else (env.focused() or panel_pane)
	if not env.pane_exists(target) then
		return { pane = nil, reused = false, error = "no_pane_to_split" }
	end
	local previous_focus: number? = nil
	if not focus then
		local focused = env.focused()
		if focused then
			previous_focus = focused
		end
	end
	local pane, split_error = env.split(target, root, session_id, focus)
	if not pane then
		return { pane = nil, reused = false, error = split_error or "agent_start_failed" }
	end
	if previous_focus then
		env.focus(previous_focus)
	end
	env.register(pane, false)
	return { pane = pane, reused = false }
end

return M
