--!strict
-- Host command protocol: registry entries declare snapshot/idle preconditions
-- next to their handler, and confirmation dialogs carry a pending command.

local M = {}

export type CommandSpec = {
	needs_snapshot: boolean?,
	needs_idle: boolean?,
	keep_manager: boolean?,
	primary_of: string?,
	primary_check: ((any) -> boolean)?,
	run: (any) -> (),
}

export type Registry = {
	commands: { [string]: CommandSpec },
	primary: { [string]: string },
}

function M.new(): Registry
	return { commands = {}, primary = {} }
end

function M.register(registry: Registry, act: string, spec: CommandSpec): ()
	registry.commands[act] = spec
	if spec.primary_of then
		registry.primary[spec.primary_of] = act
	end
end

function M.get(registry: Registry, act: string): CommandSpec?
	return registry.commands[act]
end

function M.overlay_primary(registry: Registry, state: any): string?
	local overlay = state.overlay
	if type(overlay) ~= "table" then
		return nil
	end
	local act = registry.primary[tostring(overlay.kind or "")]
	if not act then
		return nil
	end
	local spec = registry.commands[act]
	if spec and spec.primary_check and not spec.primary_check(state) then
		return nil
	end
	return act
end

function M.precondition(spec: CommandSpec, has_snapshot: boolean, busy: () -> boolean): string?
	if spec.needs_snapshot ~= false and not has_snapshot then
		return "needs_snapshot"
	end
	if spec.needs_idle and busy() then
		return "busy"
	end
	return nil
end

function M.confirm_payload(spec: any): any
	return {
		title = spec.title,
		body = spec.body,
		confirm_label = spec.confirm_label,
		danger = spec.danger,
		command = { act = tostring(spec.act or ""), value = tostring(spec.value or "") },
	}
end

function M.confirm_target(registry: Registry, overlay: any): (CommandSpec?, string, string)
	if type(overlay) ~= "table" or overlay.kind ~= "confirm" then
		return nil, "", ""
	end
	local data = if type(overlay.data) == "table" then overlay.data else {}
	local pending = data.command
	if type(pending) ~= "table" then
		return nil, "", ""
	end
	local act = tostring(pending.act or "")
	local value = tostring(pending.value or "")
	return registry.commands[act], act, value
end

return M
