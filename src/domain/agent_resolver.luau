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
