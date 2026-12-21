--!strict
-- Workspace metadata defaults, normalization and patch operations. Session id
-- allocation is injected by the caller.

local M = {}

export type NextSessionId = (string, string) -> string

function M.default_meta(id: string): any
	return {
		schemaVersion = 1,
		id = id,
		topic = "",
		createdAt = 0,
		updatedAt = 0,
		resetAt = 0,
		setupSessionId = "",
		mainSessionId = "",
		mainSeededAt = 0,
		tutorSessionId = "",
	}
end

function M.normalize(id: string, raw: any): any
	return {
		schemaVersion = 1,
		id = id,
		topic = tostring(raw.topic or ""),
		createdAt = tonumber(raw.createdAt) or 0,
		updatedAt = tonumber(raw.updatedAt) or 0,
		resetAt = tonumber(raw.resetAt) or 0,
		setupSessionId = tostring(raw.setupSessionId or ""),
		mainSessionId = tostring(raw.mainSessionId or ""),
		mainSeededAt = tonumber(raw.mainSeededAt) or 0,
		tutorSessionId = tostring(raw.tutorSessionId or ""),
	}
end

function M.apply_patch(meta: any, patch: any, now: number, next_session_id: NextSessionId): (any?, string?, boolean?)
	local p: any = if type(patch) == "table" then patch else {}
	local OPS: { [string]: () -> (any?, string?, boolean?) } = {
		ensure_session = function()
			local kind = tostring(p.kind or "main")
			local field = if kind == "main" then "mainSessionId" else "setupSessionId"
			if tostring(meta[field] or "") == "" then
				meta[field] = next_session_id(kind, kind)
				if kind == "main" then
					meta.mainSeededAt = 0
				end
			end
			return meta, nil
		end,
		ensure_tutor = function()
			if tostring(meta.tutorSessionId or "") == "" then
				meta.tutorSessionId = next_session_id("tutor", "tutor")
			end
			return meta, nil
		end,
		stamp_main_seeded = function()
			if (tonumber(meta.mainSeededAt) or 0) ~= 0 then
				return meta, nil, true
			end
			meta.mainSeededAt = now
			return meta, nil
		end,
		reset = function()
			meta.setupSessionId = ""
			meta.mainSessionId = ""
			meta.mainSeededAt = 0
			meta.resetAt = now
			return meta, nil
		end,
	}
	local handler = OPS[tostring(p.op or "")]
	if not handler then
		return nil, "invalid_op"
	end
	return handler()
end

return M
