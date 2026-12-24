--!strict
-- Window half: commands, routes, agent tracking, and the KV action channel
-- between the panel block (host half) and browser/docs/agent capabilities.
-- No business state lives here.

local tern = require("tern")
local features = require("./src/adapters/features")
local paths = require("./src/domain/paths")
local agent_resolver = require("./src/domain/agent_resolver")
local view_links = require("./src/domain/view_links")

local BLOCK_KIND = "tern-learn-workbench.workbench"
local is_windows = tern.runtime.os == "windows"

local function file_url_for(path_or_url: string): string
	if string.sub(path_or_url, 1, 7) == "file://" then
		return path_or_url
	end
	return paths.file_url(path_or_url, is_windows)
end

local function kv_get(key: string): any
	return tern.kv.get(key)
end

local function kv_set(key: string, value: any): ()
	tern.kv.set(key, value)
end

local function view_roots(): { [string]: string }
	local value = kv_get("view.roots")
	local out: { [string]: string } = {}
	if type(value) == "table" then
		for k, v in pairs(value) do
			if type(k) == "string" and type(v) == "string" then
				out[k] = v
			end
		end
	end
	return out
end

local function remember_view_root(url: string, root: string): ()
	if url == "" or root == "" then
		return
	end
	local roots = view_roots()
	if roots[url] == root then
		return
	end
	roots[url] = root
	kv_set("view.roots", roots)
end

local handle_view_link_markers: any = nil

local function tracked_panes(): { number }
	local out: { number } = {}
	local list = kv_get("track.panes")
	if type(list) == "table" then
		for _, item in ipairs(list) do
			local n = tonumber(item)
			if n then
				table.insert(out, n)
			end
		end
	end
	return out
end

local function save_tracked_panes(list: { number }): ()
	kv_set("track.panes", tern.json.array(list))
end

local function add_tracked_pane(pane: number): ()
	local list = tracked_panes()
	for _, item in list do
		if item == pane then
			return
		end
	end
	table.insert(list, pane)
	save_tracked_panes(list)
end

local function remove_tracked_pane(pane: number): ()
	local kept: { number } = {}
	for _, item in tracked_panes() do
		if item ~= pane then
			table.insert(kept, item)
		end
	end
	save_tracked_panes(kept)
end

local function panel_panes(cx: any): { any }
	local out: { any } = {}
	for _, p in cx.session:panes() do
		if p.block == BLOCK_KIND then
			table.insert(out, p)
		end
	end
	return out
end

local function find_panel(cx: any, preferred_pane: number?): number?
	local panels = panel_panes(cx)
	if #panels == 0 then
		return nil
	end
	if preferred_pane then
		local info = cx.session:pane(preferred_pane)
		if info then
			local tab = info.tab
			for _, p in panels do
				if p.tab == tab then
					return p.pane
				end
			end
		end
	end
	return panels[1].pane
end

local function focus_if_present(cx: any, pane: number): boolean
	if cx.session:pane(pane) then
		pcall(function()
			cx.layout:focus(pane)
		end)
		return true
	end
	return false
end

local function live_agents_map(cx: any): { [number]: any }
	local map: { [number]: any } = {}
	for _, agent in cx.agents:list() do
		if type(agent) == "table" and type(agent.pane) == "number" then
			map[agent.pane] = agent
		end
	end
	return map
end

local function find_agent_by_session(cx: any, session_id: string): number?
	for _, agent in cx.agents:list() do
		if type(agent) == "table" and type(agent.pane) == "number" and agent_resolver.matches_session(agent, session_id) then
			return agent.pane
		end
	end
	return nil
end

local function find_tracked_agent(cx: any, session_id: string): number?
	local agents = live_agents_map(cx)
	for _, pane in tracked_panes() do
		local track = kv_get("agent.track." .. tostring(pane))
		if agent_resolver.matches_track(agents[pane], track, session_id) then
			return pane
		end
	end
	return nil
end

local function sync_agent_track(pane: number, agent: any): ()
	local key = "agent.track." .. tostring(pane)
	local track = kv_get(key)
	if type(track) ~= "table" then
		return
	end
	if agent_resolver.update_track_identity(track, agent, tostring(track.sessionId or "")) then
		kv_set(key, track)
	end
end

-- ------------------------------------------------------------------ bus --

local inflight: { [number]: boolean } = {}
local poll_timer: any = nil
local send_track_event: (any, any, string, number) -> ()
local stopped = false

local function send_refresh(cx: any, panel_pane: number): boolean
	if not cx or not cx.session then
		return false
	end
	local present = false
	pcall(function()
		present = cx.session:pane(panel_pane) ~= nil
	end)
	if not present then
		return false
	end
	local ok = pcall(function()
		cx.session:event(panel_pane, { ev = "action", id = "bus", act = "refresh" })
	end)
	return ok
end

local function respond(cx: any, panel_pane: number, seq: number, ok: boolean, value: any?, err: string?)
	inflight[panel_pane] = nil
	kv_set("bus.res." .. tostring(panel_pane), {
		seq = seq,
		ok = ok,
		value = value,
		error = err,
	})
	-- The response is durable in kv; poll() resends the refresh event until
	-- the host consumes and deletes it, so a dropped event cannot wedge the UI.
	if cx then
		send_refresh(cx, panel_pane)
	end
end

local function open_doc_sync(cx: any, root: string, rel: string, line: number?): (boolean, any, string?)
	local abs, err = paths.resolve_inside(root, rel, is_windows)
	if not abs then
		return false, nil, err or "path_outside_workspace"
	end
	local l = line
	if l ~= nil then
		l = tonumber(l)
		if not l or l < 1 then
			l = nil
		end
	end
	if features.DOCS_OPEN and cx.docs ~= nil then
		local ok, pane = pcall(function()
			return cx.docs:open(abs, { how = "beside", line = l })
		end)
		if ok then
			return true, { pane = pane, fallback = false }, nil
		end
	end
	local ok2 = pcall(function()
		cx:open(abs, "beside")
	end)
	if ok2 then
		return true, { fallback = true }, nil
	end
	return false, nil, "open_failed"
end

local function reload_browser(cx: any, panel_pane: number, seq: number, args: any)
	local view_path = tostring(args.view_path or args.viewPath or "")
	local url = if view_path ~= "" then file_url_for(view_path) else ""
	local root = tostring(args.root or "")
	cx.browser:call({ op = "blocks" }):next(function(result: any, err: any, cx2: any)
		if not cx2 then
			respond(nil, panel_pane, seq, false, nil, "window_context_lost")
			return
		end
		if not result or result.error or not result.ok then
			respond(cx2, panel_pane, seq, false, nil, tostring((result and result.error and result.error.message) or err or "browser_blocks_failed"))
			return
		end
		local target: any = nil
		for _, block in result.ok.blocks or {} do
			if url == "" or block.url == url or block.url == view_path then
				target = block
				break
			end
		end
		if not target then
			respond(cx2, panel_pane, seq, true, { reloaded = false })
			return
		end
		if root ~= "" then
			remember_view_root(url, root)
			remember_view_root(tostring(target.url or ""), root)
		end
		pcall(function()
			cx2.layout:focus(target.block)
		end)
		pcall(function()
			cx2:action("browser.reload")
		end)
		focus_if_present(cx2, panel_pane)
		respond(cx2, panel_pane, seq, true, { reloaded = true, pane = target.block })
	end)
end

local function open_lesson(cx: any, panel_pane: number, seq: number, args: any)
	local view_path = tostring(args.view_path or args.viewPath or "")
	if view_path == "" then
		respond(cx, panel_pane, seq, false, nil, "missing_view_path")
		return
	end
	local root = tostring(args.root or "")
	local url = file_url_for(view_path)
	cx.browser:call({ op = "blocks" }):next(function(result: any, err: any, cx2: any)
		if not cx2 then
			respond(nil, panel_pane, seq, false, nil, "window_context_lost")
			return
		end
		if not result or result.error or not result.ok then
			respond(cx2, panel_pane, seq, false, nil, tostring((result and result.error and result.error.message) or err or "browser_blocks_failed"))
			return
		end
		for _, block in result.ok.blocks or {} do
			if block.url == url or block.url == view_path then
				remember_view_root(url, root)
				remember_view_root(tostring(block.url or ""), root)
				-- Browser focus can trap pointer focus switching; keep focus on the panel after reveal.
				focus_if_present(cx2, block.block)
				focus_if_present(cx2, panel_pane)
				respond(cx2, panel_pane, seq, true, { pane = block.block, reused = true })
				return
			end
		end
		-- No live browser block: open one docked beside the panel.
		cx2.browser:call({ op = "open", owner = panel_pane, url = url, how = "beside" }):next(function(opened: any, oerr: any, cx3: any)
			if not cx3 then
				respond(nil, panel_pane, seq, false, nil, "window_context_lost")
				return
			end
			if not opened or opened.error or not opened.ok then
				respond(
					cx3,
					panel_pane,
					seq,
					false,
					nil,
					tostring((opened and opened.error and opened.error.message) or oerr or "browser_open_failed")
				)
				return
			end
			remember_view_root(url, root)
			remember_view_root(tostring(opened.ok.url or ""), root)
			-- Browser focus can trap pointer focus switching; keep focus on the panel after reveal.
			focus_if_present(cx3, panel_pane)
			respond(cx3, panel_pane, seq, true, { pane = opened.ok.block, url = opened.ok.url })
		end)
	end)
end

local function open_lesson_external(cx: any, panel_pane: number, seq: number, args: any)
	local target = tostring(args.view_path or args.viewPath or "")
	if target == "" then
		respond(cx, panel_pane, seq, false, nil, "missing_view_path")
		return
	end
	local url = file_url_for(target)
	local win_target = string.gsub(paths.to_posix(target), "/", "\\")
	local argv = if is_windows
		then { "rundll32.exe", "url.dll,FileProtocolHandler", win_target }
		elseif tern.runtime.os == "macos" then { "open", target }
		else { "xdg-open", target }
	local started, start_err = pcall(function()
		tern.process.run(argv, function(result: any, cx2: any)
			if not cx2 then
				respond(nil, panel_pane, seq, false, nil, "window_context_lost")
				return
			end
			local status = if type(result) == "table" then tonumber(result.status or 0) else 1
			if status ~= 0 then
				local msg = tostring((if type(result) == "table" then result.stderr else nil) or "")
				respond(cx2, panel_pane, seq, false, nil, if msg ~= "" then msg else "browser_open_failed")
				return
			end
			respond(cx2, panel_pane, seq, true, { url = url })
		end)
	end)
	if not started then
		respond(cx, panel_pane, seq, false, nil, tostring(start_err))
	end
end

local function pick_annotation(cx: any, panel_pane: number, seq: number, args: any)
	local view_path = tostring(args.view_path or args.viewPath or "")
	local url = if view_path ~= "" then file_url_for(view_path) else ""
	cx.browser:call({ op = "blocks" }):next(function(result: any, err: any, cx2: any)
		if not cx2 then
			respond(nil, panel_pane, seq, false, nil, "window_context_lost")
			return
		end
		if not result or result.error or not result.ok then
			respond(cx2, panel_pane, seq, false, nil, tostring((result and result.error and result.error.message) or err or "browser_blocks_failed"))
			return
		end
		local target: any = nil
		if url ~= "" then
			for _, block in result.ok.blocks or {} do
				if block.url == url or block.url == view_path then
					target = block
					break
				end
			end
		end
		if not target then
			respond(cx2, panel_pane, seq, true, { error = "先打开课程" })
			return
		end
		cx2.browser:call({ op = "pick", block = target.block }):next(function(picked_result: any, perr: any, cx3: any)
			if not cx3 then
				respond(nil, panel_pane, seq, false, nil, "window_context_lost")
				return
			end
			focus_if_present(cx3, panel_pane)
			if not picked_result or picked_result.error or not picked_result.ok then
				respond(
					cx3,
					panel_pane,
					seq,
					false,
					nil,
					tostring((picked_result and picked_result.error and picked_result.error.message) or perr or "pick_failed")
				)
				return
			end
			local okval = picked_result.ok
			if okval.cancelled then
				respond(cx3, panel_pane, seq, true, { cancelled = true })
				return
			end
			local picked = okval.picked or {}
			local quote = tostring(picked.text or picked.name or "")
			quote = paths.utf8_truncate(quote, 600)
			respond(cx3, panel_pane, seq, true, {
				quote = quote,
				selector = tostring(picked.selector or ""),
			})
		end)
	end)
end

local function ask_agent(cx: any, pane: number, prompt: string): (agent_resolver.AskOutcome, string?)
	-- try_ask arrived in Tern 1.0.2; older Terns expose only ask.
	local has_try_ask = type(cx.agents.try_ask) == "function"
	if has_try_ask then
		local ok, result = pcall(function()
			return cx.agents:try_ask(pane, prompt)
		end)
		if not ok then
			return "failed", tostring(result)
		end
		return agent_resolver.ask_outcome(result), nil
	end
	local ok, err = pcall(function()
		cx.agents:ask(pane, prompt)
	end)
	if ok then
		return "delivered", nil
	end
	return "failed", tostring(err)
end

local function deliver_prompt_later(pane: number, prompt: string, attempt: number)
	if prompt == "" then
		return
	end
	tern.timer(300, function(cx: any)
		if not cx then
			return
		end
		if not cx.session:pane(pane) then
			return
		end
		local step = agent_resolver.prompt_step(ask_agent(cx, pane, prompt), attempt, 12)
		if step == "done" then
			return
		end
		if step == "exited" then
			pcall(function()
				cx:toast("error", "会话已退出，提示词未投递")
			end)
			return
		end
		if step == "retry" then
			deliver_prompt_later(pane, prompt, attempt + 1)
			return
		end
		pcall(function()
			cx:toast("error", "提示词后台投递失败，请打开会话后重试")
		end)
	end)
end

local function agent_track(args: any, panel_pane: number, session_id: string): any
	return {
		wsId = tostring(args.ws_id or args.wsId or ""),
		kind = tostring(args.kind or ""),
		targetId = tostring(args.target_id or args.targetId or ""),
		sessionId = session_id,
		panelPane = panel_pane,
		title = tostring(args.title or ""),
	}
end

local function resolve_or_start_agent(cx: any, panel_pane: number, args: any, opts: any): any
	local session_id = tostring(args.session_id or args.sessionId or "")
	local env: agent_resolver.Env = {
		feature_agents = features.AGENT_START == "agents",
		find_existing = function(sid: string): number?
			local existing = find_agent_by_session(cx, sid) or find_tracked_agent(cx, sid)
			if existing and cx.session:pane(existing) then
				return existing
			end
			return nil
		end,
		pane_exists = function(pane: number): boolean
			local ok, present = pcall(function()
				return cx.session:pane(pane) ~= nil
			end)
			return ok and present == true
		end,
		focused = function(): number?
			local focused: number? = nil
			pcall(function()
				focused = cx.session:focused()
			end)
			return focused
		end,
		start_agents = function(root: string, sid: string): number?
			local ok, res = pcall(function()
				return cx.agents:start({
					prompt = "",
					cwd = root,
					command = "omp --session-id " .. sid,
					how = "split",
				})
			end)
			if ok and type(res) == "number" then
				return res
			end
			return nil
		end,
		split = function(target: number, root: string, sid: string, focus: boolean): (number?, string?)
			local ok, res = pcall(function()
				return cx.layout:split(
					target,
					"right",
					{ cwd = root, command = "omp --session-id " .. sid },
					{ focus = focus }
				)
			end)
			if ok then
				if type(res) == "number" then
					return res, nil
				end
				return nil, if focus then "split_returned_no_pane" else "agent_start_failed"
			end
			return nil, if focus then tostring(res) else "agent_start_failed"
		end,
		focus = function(pane: number): ()
			pcall(function()
				if cx.session:pane(pane) then
					cx.layout:focus(pane)
				end
			end)
		end,
		register = function(pane: number, reused: boolean): ()
			kv_set("agent.track." .. tostring(pane), agent_track(args, panel_pane, session_id))
			add_tracked_pane(pane)
			if not reused then
				kv_set("agent.result." .. tostring(pane), nil)
			end
			sync_agent_track(pane, live_agents_map(cx)[pane])
		end,
	}
	return agent_resolver.resolve(env, args, opts)
end

local function open_agent(cx: any, panel_pane: number, seq: number, args: any)
	local result = resolve_or_start_agent(cx, panel_pane, args, { panel_pane = panel_pane, focus = true })
	if result.error then
		respond(cx, panel_pane, seq, false, nil, tostring(result.error))
		return
	end
	if result.reused and result.pane then
		focus_if_present(cx, result.pane)
	end
	respond(cx, panel_pane, seq, true, {
		pane = result.pane,
		reused = if result.reused then true else nil,
	})
end

local function inject_agent(cx: any, panel_pane: number, seq: number, args: any)
	local prompt = tostring(args.prompt or "")
	local result = resolve_or_start_agent(cx, panel_pane, args, {
		panel_pane = panel_pane,
		focus = false,
		precheck = function(): string?
			if prompt == "" then
				return "empty_prompt"
			end
			return nil
		end,
	})
	if result.error or not result.pane then
		respond(cx, panel_pane, seq, false, nil, tostring(result.error or "agent_start_failed"))
		return
	end
	local pane = result.pane :: number
	if result.reused or features.AGENT_START == "agents" then
		local outcome, err = ask_agent(cx, pane, prompt)
		if outcome == "exited" then
			respond(cx, panel_pane, seq, false, nil, "agent_exited")
			return
		end
		if outcome == "failed" then
			respond(cx, panel_pane, seq, false, nil, tostring(err or "agent_ask_failed"))
			return
		end
		if outcome == "retry" then
			deliver_prompt_later(pane, prompt, 0)
			respond(cx, panel_pane, seq, true, {
				pane = pane,
				reused = if result.reused then true else nil,
				queued = true,
			})
			return
		end
		respond(cx, panel_pane, seq, true, {
			pane = pane,
			reused = if result.reused then true else nil,
		})
		return
	end
	deliver_prompt_later(pane, prompt, 0)
	respond(cx, panel_pane, seq, true, { pane = pane })
end

local function stop_workspace_agents(cx: any, panel_pane: number, seq: number, args: any)
	local ws_id = tostring(args.ws_id or args.wsId or "")
	local live = live_agents_map(cx)
	local stopped_count = 0
	local kept: { number } = {}
	for _, pane in tracked_panes() do
		local track = kv_get("agent.track." .. tostring(pane))
		if type(track) == "table" and track.wsId == ws_id then
			local agent = live[pane]
			local session_id = tostring(track.sessionId or "")
			if session_id ~= "" and agent and agent_resolver.matches_track(agent, track, session_id) then
				kv_set("agent.track." .. tostring(pane), nil)
				local ok = pcall(function()
					cx.agents:stop(pane)
				end)
				if ok then
					stopped_count += 1
				end
				kv_set("agent.result." .. tostring(pane), nil)
			elseif agent then
				kv_set("agent.track." .. tostring(pane), nil)
				kv_set("agent.result." .. tostring(pane), nil)
			end
		else
			table.insert(kept, pane)
		end
	end
	save_tracked_panes(kept)
	respond(cx, panel_pane, seq, true, { stopped = stopped_count })
end

local function dispatch(cx: any, panel_pane: number, req: any)
	local seq = tonumber(req.seq) or 0
	local op = tostring(req.op or "")
	local args = if type(req.args) == "table" then req.args else {}
	if op == "open_lesson" then
		open_lesson(cx, panel_pane, seq, args)
	elseif op == "open_lesson_external" then
		open_lesson_external(cx, panel_pane, seq, args)
	elseif op == "reload_browser" then
		reload_browser(cx, panel_pane, seq, args)
	elseif op == "pick_annotation" then
		pick_annotation(cx, panel_pane, seq, args)
	elseif op == "open_agent" then
		open_agent(cx, panel_pane, seq, args)
	elseif op == "inject_agent" then
		inject_agent(cx, panel_pane, seq, args)
	elseif op == "stop_workspace_agents" then
		stop_workspace_agents(cx, panel_pane, seq, args)
	elseif op == "open_doc" then
		local ok, value, err = open_doc_sync(cx, tostring(args.root or ""), tostring(args.rel or ""), args.line)
		respond(cx, panel_pane, seq, ok, value, err)
	elseif op == "focus_pane" then
		local pane = tonumber(args.pane)
		local focused = pane ~= nil and focus_if_present(cx, pane)
		respond(cx, panel_pane, seq, true, { focused = focused })
	elseif op == "open_panel" then
		local pane = find_panel(cx, panel_pane)
		if pane then
			focus_if_present(cx, pane)
			respond(cx, panel_pane, seq, true, { pane = pane })
		else
			local new_pane = cx:new_block(BLOCK_KIND, nil, "beside")
			if new_pane then
				respond(cx, panel_pane, seq, true, { pane = new_pane })
			else
				cx:toast("error", "学习工作台没有加载")
				respond(cx, panel_pane, seq, false, nil, "block_unavailable")
			end
		end
	else
		respond(cx, panel_pane, seq, false, nil, "unknown_op")
	end
end

local function poll_step(cx: any): ()
	local tracked = tracked_panes()
	local live: { [number]: any } = if #tracked > 0 then live_agents_map(cx) else {}
	for _, pane in tracked do
		sync_agent_track(pane, live[pane])
		if kv_get("agent.result." .. tostring(pane)) ~= nil then
			local track = kv_get("agent.track." .. tostring(pane))
			if type(track) == "table" then
				local target = find_panel(cx, tonumber(track.panelPane))
				if target then
					if tonumber(track.panelPane) ~= target then
						track.panelPane = target
						kv_set("agent.track." .. tostring(pane), track)
					end
					send_track_event(cx, target, "turn_end", pane)
				end
			end
		else
			local track = kv_get("agent.track." .. tostring(pane))
			if type(track) == "table" then
				local present = false
				pcall(function()
					present = cx.session:pane(pane) ~= nil
				end)
				if not present then
					kv_set("agent.track." .. tostring(pane), nil)
					remove_tracked_pane(pane)
				end
			end
		end
	end
	for _, pane in panel_panes(cx) do
		local id = pane.pane
		local res = kv_get("bus.res." .. tostring(id))
		if type(res) == "table" then
			-- Resend the refresh event until the host consumes and deletes res.
			send_refresh(cx, id)
		elseif not inflight[id] then
			local req = kv_get("bus.req." .. tostring(id))
			if type(req) == "table" then
				kv_set("bus.req." .. tostring(id), nil)
				inflight[id] = true
				local ok, err = pcall(dispatch, cx, id, req)
				if not ok and inflight[id] then
					respond(cx, id, tonumber(req.seq) or 0, false, nil, "dispatch_error: " .. tostring(err))
				end
			end
		end
	end
end

local function poll(cx: any)
	if stopped then
		return
	end
	if cx then
		pcall(poll_step, cx)
		if handle_view_link_markers then
			pcall(handle_view_link_markers, cx)
		end
	end
	if not stopped then
		poll_timer = tern.timer(250, poll)
	end
end

-- ---------------------------------------------------------------- command --

local function open_panel_command(cx: any)
	local existing = find_panel(cx, cx.session:focused())
	if existing then
		focus_if_present(cx, existing)
		return
	end
	local pane = cx:new_block(BLOCK_KIND, nil, "beside")
	if not pane then
		cx:toast("error", "学习工作台没有加载")
	end
end

tern.command({
	id = "open",
	title = "学习工作台",
	description = "打开或聚焦学习工作台面板",
	icon = "list",
	run = open_panel_command,
})

local function queue_annotate(cx: any, panel: number, lesson_id: string, quote: string)
	kv_set("bus.pending." .. tostring(panel), {
		type = "annotate",
		lessonId = lesson_id,
		quote = paths.utf8_truncate(quote, 600),
	})
	send_refresh(cx, panel)
end

local function panel_workspace_id(pane: number): string
	local panel_ws = kv_get("panel.ws." .. tostring(pane))
	if type(panel_ws) ~= "table" then
		return ""
	end
	return tostring(panel_ws.wsId or "")
end

local function find_workspace_panel(cx: any, ws_id: string, preferred_pane: number?): number?
	local first_match: number? = nil
	for _, p in panel_panes(cx) do
		local matches = panel_workspace_id(p.pane) == ws_id
		if matches and p.pane == preferred_pane then
			return p.pane
		end
		if matches and not first_match then
			first_match = p.pane
		end
	end
	return first_match
end

local function annotate_selection_command(cx: any)
	local selection = cx.session:selection(nil, { max_chars = 600 })
	local source = if type(selection) == "table" then selection.source else nil
	if type(source) ~= "table" or source.chat ~= true then
		cx:toast("info", "先在老师对话中选中文本")
		return
	end
	local quote = string.match(tostring(selection.text or ""), "^%s*(.-)%s*$") or ""
	if quote == "" then
		cx:toast("warning", "选区没有可用的文本")
		return
	end
	local pane = tonumber(selection.pane)
	local track = if pane then kv_get("agent.track." .. tostring(pane)) else nil
	if type(track) ~= "table" or tostring(track.kind or "") ~= "lesson" then
		cx:toast("info", "选区不在课程的老师对话中")
		return
	end
	local ws_id = tostring(track.wsId or "")
	local lesson_id = tostring(track.targetId or "")
	if ws_id == "" or lesson_id == "" then
		cx:toast("warning", "分支会话缺少课程信息")
		return
	end
	local panel = find_workspace_panel(cx, ws_id, tonumber(track.panelPane))
	if not panel then
		cx:toast("info", "先打开该课程所属工作区的学习工作台")
		return
	end
	focus_if_present(cx, panel)
	queue_annotate(cx, panel, lesson_id, quote)
	cx:toast("info", "已把选区填入批注弹窗")
end

tern.command({
	id = "annotate_selection",
	title = "用对话选区新建批注",
	description = "把老师对话中选中的文本填入当前课程的批注弹窗",
	icon = "list",
	run = annotate_selection_command,
})

-- ----------------------------------------------------------------- route --

local view_poll_tick = 0
local view_link_handled: { [number]: string } = {}

local function root_for_view_url(roots: { [string]: string }, base: string): string?
	local direct = roots[base]
	if direct then
		return direct
	end
	local decoded = paths.percent_decode(base)
	for key, root in pairs(roots) do
		if paths.percent_decode(key) == decoded then
			return root
		end
	end
	return nil
end

handle_view_link_markers = function(cx: any): ()
	view_poll_tick += 1
	if view_poll_tick % 2 ~= 0 then
		return
	end
	local roots = view_roots()
	cx.browser:call({ op = "blocks" }):next(function(result: any, _: any, cx2: any)
		if not cx2 or not result or result.error or not result.ok then
			return
		end
		for _, block in ipairs(result.ok.blocks or {}) do
			local block_url = tostring(block.url or "")
			local base, hash = string.match(block_url, "^([^#]*)#(.*)$")
			if not base then
				base = block_url
			end
			local root = root_for_view_url(roots, base) or root_for_view_url(roots, block_url)
			if not root then
				local derived = view_links.workspace_root_from_view_url(base)
				if derived then
					root = derived
					roots[base] = derived
					remember_view_root(base, derived)
				end
			end
			if root then
				local pane = tonumber(block.block)
				local marker = view_links.parse_open_hash(hash or "")
				if marker and pane then
					if view_link_handled[pane] ~= hash then
						open_doc_sync(cx2, root, marker.rel, marker.line)
						view_link_handled[pane] = hash
					end
				elseif pane then
					view_link_handled[pane] = nil
				end
			end
		end
	end)
end

tern.route.link(function(link: any, cx: any): any
	local parsed = view_links.parse_route_url(tostring(link.url or ""))
	if not parsed then
		return nil
	end
	local action = parsed.action
	local q = parsed.query
	if action == "annotate" then
		local panel = find_panel(cx, link.pane)
		if not panel then
			return nil
		end
		queue_annotate(cx, panel, tostring(q.lesson or ""), tostring(q.quote or ""))
		return { handled = true }
	elseif action == "ask" then
		local lesson_id = tostring(q.lesson or "")
		local quote = paths.utf8_truncate(tostring(q.quote or ""), 600)
		local panel = find_panel(cx, link.pane)
		if not panel then
			return nil
		end
		local ws_id = panel_workspace_id(panel)
		local agent: number? = nil
		local agents = live_agents_map(cx)
		for _, pane in tracked_panes() do
			local track = kv_get("agent.track." .. tostring(pane))
			local live_agent = agents[pane]
			if
				type(track) == "table"
				and track.kind == "lesson"
				and tostring(track.targetId or "") == lesson_id
				and (ws_id == "" or tostring(track.wsId or "") == ws_id)
				and live_agent
				and agent_resolver.matches_track(live_agent, track, tostring(track.sessionId or ""))
			then
				agent = pane
				break
			end
		end
		if not agent then
			return nil
		end
		focus_if_present(cx, agent)
		cx:copy("> " .. quote .. "\n")
		cx:toast("info", "引用已复制，粘贴到课程会话继续提问")
		return { handled = true }
	elseif action == "open" then
		local rel = tostring(q.rel or "")
		if rel == "" then
			return nil
		end
		local panel = find_panel(cx, link.pane)
		if not panel then
			return nil
		end
		local ws = kv_get("panel.ws." .. tostring(panel))
		if type(ws) ~= "table" or type(ws.root) ~= "string" or ws.root == "" then
			return nil
		end
		local line = tonumber(q.line)
		local ok = open_doc_sync(cx, ws.root, rel, line)
		if not ok then
			return nil
		end
		return { handled = true }
	end
	return nil
end)

-- ----------------------------------------------------------------- events --

local turn_active: { [number]: boolean } = {}

local function transcript_last(cx: any, pane: number): (string, string)
	local ok, messages = pcall(function()
		return cx.agents:transcript(pane, { last = 6 })
	end)
	if not ok or type(messages) ~= "table" then
		return "", ""
	end
	local last_user = ""
	local last_assistant = ""
	for _, msg in messages do
		if type(msg) == "table" then
			if msg.role == "user" and type(msg.text) == "string" then
				last_user = msg.text
			elseif msg.role == "assistant" and type(msg.text) == "string" then
				last_assistant = msg.text
			end
		end
	end
	return paths.utf8_truncate(last_user, 8000), paths.utf8_truncate(last_assistant, 1500)
end

send_track_event = function(cx: any, panel_pane: any, act: string, pane: number): ()
	local id = tonumber(panel_pane)
	if not id or not cx.session:pane(id) then
		return
	end
	pcall(function()
		cx.session:event(id, { ev = "action", id = "track", act = act, value = tostring(pane) })
	end)
end

tern.on("agent_state", function(ev: any, cx: any)
	if not ev or not cx then
		return
	end
	local pane = tonumber(ev.pane)
	if not pane then
		return
	end
	local track = kv_get("agent.track." .. tostring(pane))
	if type(track) ~= "table" then
		return
	end
	if ev.new == "working" and ev.old ~= "working" then
		if not cx.session:pane(pane) then
			return
		end
		turn_active[pane] = true
		send_track_event(cx, track.panelPane, "turn_start", pane)
	end
end)

tern.on("agent_finished", function(ev: any, cx: any)
	if not ev or not cx then
		return
	end
	local pane = tonumber(ev.pane)
	if not pane then
		return
	end
	local track = kv_get("agent.track." .. tostring(pane))
	if type(track) ~= "table" then
		return
	end
	local last_user, last_assistant = "", ""
	if cx.session:pane(pane) then
		last_user, last_assistant = transcript_last(cx, pane)
	end
	kv_set("agent.result." .. tostring(pane), {
		lastUser = last_user,
		lastAssistant = last_assistant,
		result = tostring(ev.result or ""),
	})
	turn_active[pane] = false
	send_track_event(cx, track.panelPane, "turn_end", pane)
end)

tern.on("pane_closed", function(ev: any, cx: any)
	if not ev or not cx then
		return
	end
	local pane = tonumber(ev.pane)
	if not pane then
		return
	end
	local track = kv_get("agent.track." .. tostring(pane))
	if type(track) ~= "table" then
		return
	end
	if turn_active[pane] then
		local result = kv_get("agent.result." .. tostring(pane))
		if type(result) ~= "table" then
			kv_set("agent.result." .. tostring(pane), {
				lastUser = "",
				lastAssistant = "",
				result = "closed",
			})
		end
		turn_active[pane] = false
		send_track_event(cx, track.panelPane, "turn_end", pane)
		-- Keep track/tracked entry until host acks by deleting agent.result.
	elseif kv_get("agent.result." .. tostring(pane)) == nil then
		kv_set("agent.track." .. tostring(pane), nil)
		remove_tracked_pane(pane)
	end
end)

tern.on("unload", function(_cx: any)
	stopped = true
	if poll_timer then
		pcall(function()
			poll_timer:cancel()
		end)
		poll_timer = nil
	end
end)

poll_timer = tern.timer(250, poll)
