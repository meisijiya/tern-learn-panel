--!strict

local M = {}

M.DEFAULT_ID = "paper"
M.THEME_GUARD =
	"只影响课程页的视觉、版式与交互设计；不得改变教学契约、教学内容要求、会话职责与写入范围。与契约冲突时，以契约为准。"
local DIRECTION_NOTE =
	"这些是方向参考，不构成固定模板；配色、版式、字体、图示与交互围绕具体知识自由发挥。"

M.PRESETS = {
	{
		id = "paper",
		name = "纸页",
		summary = "暖白纸面、衬线标题与页边注释；单步实验与清晰层级。",
		prompt = "采用纸页般的阅读体验：暖白纸面、衬线标题与墨色正文，低干扰的排版与克制的动效，像一篇经过编辑的课程文章。信息按阅读顺序展开，可加入读前说明、页内目录、章节编号、页边来源注、核心结论与「想一想」提示，帮助读者沿线索阅读。互动演示像页边实验：用单步、进度拖动或前后切换呈现关键状态变化，必要时可让读者在页面中实际运行代码并对照结果；练习以清晰选项加提交与解析呈现。保持左右边缘齐整、层级与留白清楚，文字对比度足够，窄屏单列可读，键盘可操作且焦点可见，打印时保留正文与静态图注、隐藏交互控件。" .. DIRECTION_NOTE,
	},
	{
		id = "lab",
		name = "实验室",
		summary = "深色数据面板与调试台；源码、队列、输出并置。",
		prompt = "采用深色实验室与调试台风格：深色背景、高对比数据面板，等宽字体突出代码、状态与数值，参数与实时输出并置，像调试器或实验台。内容可围绕「实验目标—规则—调试器—断言检查」组织：先把知识要点讲清，再让演示与讲解并置，演示提供自动运行、暂停、单步、回退、重置、速度或参数切换等控制，实时展示调用栈、队列、阶段等状态及执行日志，并可让读者在页面里实际运行短代码验证。练习可用检查点或断言检查的形式，点选即给对错与原因。控制区触控目标清晰、键盘可达，窄屏时面板纵向排列，尊重 prefers-reduced-motion。" .. DIRECTION_NOTE,
	},
	{
		id = "atlas",
		name = "图谱台",
		summary = "浅色网格与图谱推演；可按视图分步或跳转步骤推进。",
		prompt = "采用浅色图谱台风格：浅色网格背景、清晰的知识图谱与分步推演，反馈即时。内容可组织为知识节点卡片与可切换视图的推演台：节点按主题关系排布并附来源与思考提示，推演台用流程图、时间线、队列状态等视图展示过程的因果顺序，支持单步、自动推进、进度拖动与任意步骤跳转，读者能直接看到当前所处阶段与状态差异。配色以清晰的深色文字与克制的强调色为主，图示与交互服务理解。保持左右边缘齐整、层级清楚，窄屏单列可用，键盘可操作且焦点可见，打印时保留正文、静态图注并隐藏交互控件。" .. DIRECTION_NOTE,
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
	return { id = preset.id, name = preset.name, summary = preset.summary }
end

function M.resolve(data: any): any
	local state = M.normalize(data)
	local preset = M.preset_by_id(state.selected) or M.preset_by_id(M.DEFAULT_ID)
	local view = public_view(preset)
	view.prompt = preset.prompt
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
		return nil, "unknown_theme"
	end
	local state = M.normalize(data)
	state.selected = selected
	return state, nil
end

function M.theme_prefix(active: any): string
	if type(active) ~= "table" or not active.prompt or active.prompt == "" then
		return ""
	end
	return "【设计主题：" .. tostring(active.name or "") .. "】" .. tostring(active.prompt) .. "\n" .. M.THEME_GUARD .. "\n\n"
end

return M
