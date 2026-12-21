--!strict
-- Teacher styles ported from learn-workbench-miniapp.

local paths = require("./paths")
local ids = require("./ids")

local M = {}

M.DEFAULT_TEACHER_ID = "balanced"
M.MAX_CUSTOM = 12
M.TEACHER_STYLE_GUARD =
	"只影响讲解方式、版式与对话语气；不得改变教学契约、会话职责、写入范围与安全规则。与契约冲突时，以契约为准。"

M.PRESETS = {
	{
		id = "balanced",
		name = "平衡讲解",
		summary = "概念讲清 + 一个可运行例子；课程用 2–4 种视觉块；对话直接、简洁。",
		prompt = "先讲清一个概念，再给一个可运行或可观察的例子；避免堆术语。课程按内容使用 2–4 种视觉块，版式干净、层级清楚。对话用短段落，先回答关键点，再补原因；发现前提有误时直接指出。",
	},
	{
		id = "textbook",
		name = "严谨教材",
		summary = "定义 → 原理 → 推导 → 例题；术语精确，来源齐全，少装饰。",
		prompt = "按教材的顺序组织：定义、原理、推导、例题、练习。术语首次出现时给准确定义，事实性陈述尽量带来源；不要为了好看牺牲严谨。课程以长段落、公式、表格为主，视觉块克制（2–3 种）。对话先校正概念与前提，再回答问题。",
	},
	{
		id = "engineer",
		name = "现场工程师",
		summary = "先跑通，再拆链路，最后排错；多命令、日志、表格和检查清单。",
		prompt = "先让读者跑通最小可用路径，再拆开链路解释每一层，最后给排错与验证方法。多用命令、代码、日志、表格、检查清单和流程图；每个结论尽量给可观察的证据。对话直接给操作步骤、预期输出和失败时的下一步。",
	},
	{
		id = "coach",
		name = "苏格拉底教练",
		summary = "多问少答；先让读者预测和解释，再补充；用问题链推进。",
		prompt = "不要一上来给完整答案：先用 1–2 个具体问题让读者预测、解释或做选择，再根据常见误区补充。课程用问题链、对照实验和自测推进，视觉块服务于对比与选择。对话以反问和提示推进，只有读者明确卡住时才给完整解法。",
	},
	{
		id = "visual",
		name = "视觉讲师",
		summary = "先图后文；每课 3–5 种图块，优先流程、分层、矩阵、时间线、表与 PPT 页。",
		prompt = "先给一张能看懂全局的图或表，再用短段落解释；每课至少使用 3 种、最多 5 种视觉块，优先选择流程、分层、2×2 矩阵、决策树、时间线、Excel 表、PPT 页、指标卡和条形图。图块必须服务理解，不为装饰堆叠；窄屏优先纵向排列，宽表放进可横向滚动的容器。对话用短段落、小标题和列表，让结构一眼可见。",
	},
	{
		id = "feynman",
		name = "费曼式",
		summary = "日常比喻 → 回到术语 → 让读者复述；口语化，少术语堆叠。",
		prompt = "先用日常比喻或生活场景解释，再回到准确术语，并指出比喻在哪里不成立。每节都要求读者用自己的话复述一次；用对比、例子和小测检查理解。对话口语化、少术语；读者说得含糊时，请他换一种说法或举个反例。",
	},
}

local PRESET_IDS: { [string]: boolean } = {}
for _, item in M.PRESETS do
	PRESET_IDS[item.id] = true
end

local function clean_text(value: any, max_cps: number): string
	local s = tostring(value or ""):gsub("\r\n", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
	return paths.utf8_truncate(s, max_cps)
end

function M.new_custom_id(now: number, rand: number?): string
	local salt = ids.custom_salt(rand, 36 * 36)
	return "c_" .. ids.base36(now) .. ids.base36(salt)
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
	local seen: { [string]: boolean } = {}
	local custom: { any } = {}
	local raw_custom: any = if type(source.custom) == "table" then source.custom else {}
	for index, entry in ipairs(raw_custom) do
		local e: any = entry
		if type(e) == "table" then
			local prompt = clean_text(e.prompt, 2000)
			if prompt ~= "" then
				local id = clean_text(e.id, 40)
				if not string.match(id, "^c_[a-z0-9]+$") or seen[id] or PRESET_IDS[id] then
					id = M.new_custom_id(0, index * 7)
					local attempt = 1
					while seen[id] or PRESET_IDS[id] do
						if attempt > 64 then
							id = "c_x" .. ids.base36(index)
							break
						end
						id = M.new_custom_id(0, index * 7 + #custom * 17 + attempt)
						attempt += 1
					end
				end
				seen[id] = true
				local created = tonumber(e.createdAt) or 0
				local updated = tonumber(e.updatedAt) or 0
				local name = clean_text(e.name, 24)
				if name == "" then
					name = "自定义风格"
				end
				table.insert(custom, {
					id = id,
					name = name,
					prompt = prompt,
					createdAt = created,
					updatedAt = updated,
				})
				if #custom >= M.MAX_CUSTOM then
					break
				end
			end
		end
	end
	local selected = tostring(source.selected or "")
	local valid = PRESET_IDS[selected] == true
	if not valid then
		for _, item in custom do
			if item.id == selected then
				valid = true
				break
			end
		end
	end
	if not valid then
		selected = M.DEFAULT_TEACHER_ID
	end
	return { schemaVersion = 1, selected = selected, custom = custom }
end

function M.resolve(teacher: any): any
	local state = M.normalize(teacher)
	local preset = M.preset_by_id(state.selected)
	if preset then
		return {
			id = preset.id,
			name = preset.name,
			summary = preset.summary,
			prompt = preset.prompt,
			kind = "preset",
		}
	end
	for _, item in state.custom do
		if item.id == state.selected then
			return {
				id = item.id,
				name = item.name,
				summary = "自定义风格",
				prompt = item.prompt,
				kind = "custom",
			}
		end
	end
	local fallback = M.preset_by_id(M.DEFAULT_TEACHER_ID)
	return {
		id = fallback.id,
		name = fallback.name,
		summary = fallback.summary,
		prompt = fallback.prompt,
		kind = "preset",
	}
end

function M.teacher_prefix(active: any): string
	if type(active) ~= "table" or not active.prompt or active.prompt == "" then
		return ""
	end
	return "【老师风格：" .. tostring(active.name or "") .. "】" .. tostring(active.prompt) .. "\n" .. M.TEACHER_STYLE_GUARD .. "\n\n"
end

function M.presets_public(): { any }
	local out: { any } = {}
	for _, item in M.PRESETS do
		table.insert(out, { id = item.id, name = item.name, summary = item.summary, prompt = item.prompt })
	end
	return out
end

function M.apply_patch(data: any, patch: any, now: number): (any?, string?, boolean?)
	local p: any = if type(patch) == "table" then patch else {}
	if type(data.custom) ~= "table" then
		data.custom = {}
	end
	local custom: { any } = data.custom
	local OPS: { [string]: () -> (any?, string?) } = {
		save = function()
			local prompt = tostring(p.prompt or "")
			if string.match(prompt, "^%s*$") then
				return nil, "empty_prompt"
			end
			local name = tostring(p.name or "")
			if string.match(name, "^%s*$") then
				name = "自定义风格"
			end
			local id = tostring(p.id or "")
			if id ~= "" then
				for _, item in ipairs(custom) do
					if item.id == id then
						item.name = name
						item.prompt = prompt
						item.updatedAt = now
						return data, nil
					end
				end
				return nil, "style_missing"
			end
			if #custom >= M.MAX_CUSTOM then
				return nil, "too_many"
			end
			table.insert(custom, {
				id = M.new_custom_id(now, p.rand),
				name = name,
				prompt = prompt,
				createdAt = now,
				updatedAt = now,
			})
			return data, nil
		end,
		delete = function()
			local kept: { any } = {}
			for _, item in ipairs(custom) do
				if item.id ~= p.id then
					table.insert(kept, item)
				end
			end
			data.custom = kept
			return data, nil
		end,
		select = function()
			local selected = tostring(p.selected or "")
			if selected == "" then
				return data, nil, true
			end
			if M.preset_by_id(selected) then
				data.selected = selected
				return data, nil
			end
			for _, item in ipairs(custom) do
				if item.id == selected then
					data.selected = selected
					return data, nil
				end
			end
			return data, nil, true
		end,
	}
	local handler = OPS[tostring(p.op or "")]
	if not handler then
		return nil, "invalid_op"
	end
	return handler()
end

return M
