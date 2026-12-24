--!strict
-- Shared normalization and patch helpers for user-defined prompt items.

local paths = require("./paths")
local ids = require("./ids")

local M = {}

export type NormalizeOpts = {
	prefix: string,
	id_pattern: string,
	max_custom: number,
	prompt_max: number,
	name_max: number,
	summary_max: number?,
	default_name: string,
	default_summary: string?,
	salt_step: number,
	is_reserved: (string) -> boolean,
}

export type PatchOpts = {
	prefix: string,
	max_custom: number,
	missing_error: string,
	default_name: string,
	default_summary: string?,
}

function M.clean_text(value: any, max_cps: number): string
	local s = tostring(value or ""):gsub("\r\n", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
	return paths.utf8_truncate(s, max_cps)
end

function M.new_id(prefix: string, now: number, rand: number?): string
	local salt = ids.custom_salt(rand, 36 * 36)
	return prefix .. ids.base36(now) .. ids.base36(salt)
end

function M.normalize(raw_custom: any, opts: NormalizeOpts): { any }
	local seen: { [string]: boolean } = {}
	local custom: { any } = {}
	local list: any = if type(raw_custom) == "table" then raw_custom else {}
	for index, entry in ipairs(list) do
		local e: any = entry
		if type(e) == "table" then
			local prompt = M.clean_text(e.prompt, opts.prompt_max)
			if prompt ~= "" then
				local id = M.clean_text(e.id, 40)
				if not string.match(id, opts.id_pattern) or seen[id] or opts.is_reserved(id) then
					id = M.new_id(opts.prefix, 0, index * opts.salt_step)
					local attempt = 1
					while seen[id] or opts.is_reserved(id) do
						if attempt > 64 then
							id = opts.prefix .. "x" .. ids.base36(index)
							break
						end
						id = M.new_id(opts.prefix, 0, index * opts.salt_step + #custom * 17 + attempt)
						attempt += 1
					end
				end
				seen[id] = true
				local name = M.clean_text(e.name, opts.name_max)
				if name == "" then
					name = opts.default_name
				end
				local item: any = {
					id = id,
					name = name,
					prompt = prompt,
					createdAt = tonumber(e.createdAt) or 0,
					updatedAt = tonumber(e.updatedAt) or 0,
				}
				if opts.summary_max then
					local summary = M.clean_text(e.summary, opts.summary_max)
					if summary == "" then
						summary = opts.default_summary or ""
					end
					item.summary = summary
				end
				table.insert(custom, item)
				if #custom >= opts.max_custom then
					break
				end
			end
		end
	end
	return custom
end

function M.apply_basic(data: any, patch: any, now: number, opts: PatchOpts): (any?, string?)
	local p: any = if type(patch) == "table" then patch else {}
	if type(data.custom) ~= "table" then
		data.custom = {}
	end
	local custom: { any } = data.custom
	local op = tostring(p.op or "")
	if op == "save" then
		local prompt = tostring(p.prompt or "")
		if string.match(prompt, "^%s*$") then
			return nil, "empty_prompt"
		end
		local name = tostring(p.name or "")
		if string.match(name, "^%s*$") then
			name = opts.default_name
		end
		local summary: string? = nil
		if opts.default_summary then
			summary = tostring(p.summary or "")
			if string.match(summary :: string, "^%s*$") then
				summary = opts.default_summary
			end
		end
		local id = tostring(p.id or "")
		if id ~= "" then
			for _, item in ipairs(custom) do
				if item.id == id then
					item.name = name
					item.prompt = prompt
					if summary then
						item.summary = summary
					end
					item.updatedAt = now
					return data, nil
				end
			end
			return nil, opts.missing_error
		end
		if #custom >= opts.max_custom then
			return nil, "too_many"
		end
		local item: any = {
			id = M.new_id(opts.prefix, now, p.rand),
			name = name,
			prompt = prompt,
			createdAt = now,
			updatedAt = now,
		}
		if summary then
			item.summary = summary
		end
		table.insert(custom, item)
		return data, nil
	elseif op == "delete" then
		local kept: { any } = {}
		for _, item in ipairs(custom) do
			if item.id ~= p.id then
				table.insert(kept, item)
			end
		end
		data.custom = kept
		return data, nil
	end
	return nil, "invalid_op"
end

return M
