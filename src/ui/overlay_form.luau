--!strict
-- Overlay form state: owns `layer.ov.` field keys, field defaults, focus and
-- text editing operations shared by host and render.

local field = require("./field")

local M = {}

M.PREFIX = "layer.ov."

export type OverlayForm = {
	fields: { [string]: field.Field },
	focus: string?,
}

function M.empty(): OverlayForm
	return { fields = {}, focus = nil }
end

function M.id(key: string): string
	return M.PREFIX .. key
end

function M.new(specs: any, focus_key: string?): OverlayForm
	local form = M.empty()
	local source = specs
	for key, raw in pairs(source) do
		local spec: any = raw
		local id = M.id(tostring(key))
		local f = field.new(tostring(spec.text or ""), spec.multi == true)
		f.placeholder = spec.placeholder
		form.fields[id] = f
	end
	if focus_key and focus_key ~= "" then
		form.focus = M.id(focus_key)
	end
	return form
end

function M.ensure(form: OverlayForm, key: string): field.Field
	local id = M.id(key)
	local f = form.fields[id]
	if not f then
		f = field.new("", false)
		form.fields[id] = f
	end
	return f
end

function M.get(form: OverlayForm, key: string): field.Field?
	return form.fields[M.id(key)]
end

function M.text(form: OverlayForm, key: string): string
	local f = form.fields[M.id(key)]
	return if f then f.text else ""
end

function M.set_text(form: OverlayForm, key: string, text: string): ()
	local f = M.ensure(form, key)
	f.text = tostring(text or "")
	f.cursor = field.len16(f.text)
end

function M.focus_id(form: OverlayForm, key: string?): string?
	if key and key ~= "" then
		form.focus = M.id(key)
	else
		form.focus = nil
	end
	return form.focus
end

function M.focus_by_id(form: OverlayForm, id: any): boolean
	if type(id) ~= "string" or not form.fields[id] then
		return false
	end
	form.focus = id
	local f = form.fields[id]
	f.cursor = field.len16(f.text)
	return true
end

function M.clear_focus(form: OverlayForm): ()
	form.focus = nil
end

function M.handle_key(form: OverlayForm, key: any): boolean
	local f = if form.focus then form.fields[form.focus] else nil
	if not f then
		return false
	end
	return field.key(f, key)
end

function M.props(form: OverlayForm, key: string): any
	local f = M.ensure(form, key)
	return {
		key = key,
		text = f.text,
		cursor = f.cursor,
		placeholder = f.placeholder,
		multi = f.multi,
	}
end

return M
