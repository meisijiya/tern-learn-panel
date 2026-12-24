--!strict

local M = {}

M.DEFAULT_ID = "doc"

M.PRESETS = {
	{
		id = "doc",
		name = "文档",
		template = "doc",
		summary = "按章节阅读的课程文档，适合概念、命令与流程讲解。",
	},
	{
		id = "sheet",
		name = "看板",
		template = "sheet",
		summary = "分栏看板与并排演示，适合对照、速查与操作清单。",
	},
}

local PRESET_IDS: { [string]: boolean } = {}
for _, item in M.PRESETS do
	PRESET_IDS[item.id] = true
end

function M.preset_by_id(id: string?): any?
	for _, item in M.PRESETS do
		if item.id == id then
			return item
		end
	end
	return nil
end

function M.normalize(raw: any): any
	local source: any = if type(raw) == "table" then raw else {}
	local selected = tostring(source.selected or "")
	if not PRESET_IDS[selected] then
		selected = M.DEFAULT_ID
	end
	return { schemaVersion = 1, selected = selected }
end

local function public_view(preset: any): any
	return { id = preset.id, name = preset.name, template = preset.template, summary = preset.summary }
end

function M.resolve(data: any): any
	local state = M.normalize(data)
	local preset = M.preset_by_id(state.selected) or M.preset_by_id(M.DEFAULT_ID)
	local view = public_view(preset)
	view.selected = state.selected
	return view
end

function M.presets_public(): { any }
	local out: { any } = {}
	for _, item in M.PRESETS do
		table.insert(out, public_view(item))
	end
	return out
end

function M.apply_patch(data: any, patch: any): (any?, string?)
	local p: any = if type(patch) == "table" then patch else {}
	if tostring(p.op or "") ~= "select" then
		return nil, "invalid_op"
	end
	local selected = tostring(p.selected or "")
	if not PRESET_IDS[selected] then
		return nil, "unknown_template"
	end
	local state = M.normalize(data)
	state.selected = selected
	return state, nil
end

return M
