--!strict

local paths = require("./paths")

local M = {}

M.MISSION_JSON_EXAMPLE = '{"title":"...","why":"...","success":["..."],"constraints":["..."],"out_of_scope":["..."]}'
M.DRAFT_JSON_EXAMPLE =
	'{"name":"...","intent":"...","resources":["工作区相对路径"],"modules":[{"title":"...","goal":"...","lessons":[{"title":"...","objective":"...","minutes":20}]}]}'
M.MISSION_FIELDS_NOTE = "title、why 与三个数组必填且非空，数组每项为单行文本，不得含占位文本"
M.DRAFT_FIELDS_NOTE =
	"name/intent 在 new 时必填，adjust/rewrite 省略时沿用原值；resources 可省略；modules 非空，模块与课程 title 非空"
M.NO_PENDING_NOTE =
	'存在待确认课纲请求时，脚本读取 `.workbench/curriculum.pending.json` 锁定 `mode`、`targetId`、`restart`；没有 pending 时，按 `curricula.json` 解析目标，需要时在输入 JSON 中补 `mode`、`targetId`，`rewrite` 需要显式 `"restart":true`。'

function M.path(plugin_dir: string): string
	return paths.join(plugin_dir, "tools/wb.mjs")
end

function M.command(writer_path: string): string
	assert(writer_path ~= "", "writer_path is required")
	return 'node "' .. paths.to_posix(writer_path) .. '"'
end

function M.mission_input_path(root: string): string
	return paths.join(root, ".workbench/mission.input.json")
end

function M.root_from_draft_path(draft_path: string): string
	return paths.dirname(paths.dirname(paths.to_posix(draft_path)))
end

function M.draft_input_path(draft_path: string): string
	return paths.join(paths.dirname(paths.to_posix(draft_path)), "curriculum.draft.input.json")
end

function M.lesson_input_path(root: string, lesson_id: string): string
	local safe_id = string.gsub(lesson_id, "[^%w_-]", "_")
	return paths.join(root, ".workbench/lesson-" .. safe_id .. ".input.html")
end

function M.lesson_draft_path(root: string, lesson_id: string): string
	local safe_id = string.gsub(lesson_id, "[^%w_-]", "_")
	return paths.join(root, ".workbench/lesson-" .. safe_id .. ".draft.md")
end

function M.mission_command(writer_path: string, input_path: string): string
	return M.command(writer_path) .. ' mission set --input "' .. paths.to_posix(input_path) .. '"'
end

function M.draft_command(writer_path: string, input_path: string): string
	return M.command(writer_path) .. ' curriculum draft --input "' .. paths.to_posix(input_path) .. '"'
end

function M.lesson_prepare_command(writer_path: string, lesson_id: string): string
	return M.command(writer_path) .. ' lesson prepare --lesson-id "' .. lesson_id .. '"'
end

function M.lesson_build_command(
	writer_path: string,
	lesson_id: string,
	draft_path: string,
	template: string?
): string
	local cmd = M.command(writer_path)
		.. ' lesson build --lesson-id "'
		.. lesson_id
		.. '" --input "'
		.. paths.to_posix(draft_path)
		.. '"'
	if template and template ~= "" then
		cmd = cmd .. ' --template "' .. template .. '"'
	end
	return cmd
end

function M.lesson_check_command(
	writer_path: string,
	input_path: string,
	lesson_id: string?,
	strict: boolean?
): string
	local suffix = ""
	if lesson_id and lesson_id ~= "" then
		suffix = suffix .. ' --lesson-id "' .. lesson_id .. '"'
	end
	if strict then
		suffix = suffix .. " --strict"
	end
	return M.command(writer_path)
		.. ' lesson check --input "'
		.. paths.to_posix(input_path)
		.. '"'
		.. suffix
end

function M.lesson_publish_command(
	writer_path: string,
	lesson_id: string,
	input_path: string,
	strict: boolean?
): string
	return M.command(writer_path)
		.. ' lesson publish --lesson-id "'
		.. lesson_id
		.. '" --input "'
		.. paths.to_posix(input_path)
		.. '"'
		.. (if strict then " --strict" else "")
end

function M.note_input_path(root: string, key: string): string
	local safe_key = string.gsub(key, "[^%w_-]", "_")
	return paths.join(root, ".workbench/note-" .. safe_key .. ".input.md")
end

function M.note_publish_command(writer_path: string, input_path: string, target: string): string
	assert(target ~= "", "note target is required")
	return M.command(writer_path)
		.. ' note publish --target "'
		.. paths.to_posix(target)
		.. '" --input "'
		.. paths.to_posix(input_path)
		.. '"'
end

function M.note_publish_new_command(writer_path: string, input_path: string): string
	return M.command(writer_path) .. ' note publish --input "' .. paths.to_posix(input_path) .. '"'
end

function M.record_input_path(root: string, key: string): string
	local safe_key = string.gsub(key, "[^%w_-]", "_")
	return paths.join(root, ".workbench/record-" .. safe_key .. ".input.md")
end

function M.record_publish_command(writer_path: string, record_dir: string, input_path: string): string
	return M.command(writer_path)
		.. ' record publish --dir "'
		.. paths.to_posix(record_dir)
		.. '" --input "'
		.. paths.to_posix(input_path)
		.. '"'
end

function M.lesson_input_pattern(root: string): string
	return paths.join(root, ".workbench/lesson-<lesson-id>.input.html")
end

function M.lesson_draft_pattern(root: string): string
	return paths.join(root, ".workbench/lesson-<lesson-id>.draft.md")
end

function M.note_input_pattern(root: string): string
	return paths.join(root, ".workbench/note-*.input.md")
end

function M.record_input_pattern(root: string): string
	return paths.join(root, ".workbench/record-*.input.md")
end

function M.lesson_rule_command(writer_path: string, root: string): string
	return M.lesson_publish_command(writer_path, "<lesson-id>", M.lesson_input_pattern(root))
end

function M.lesson_check_rule_command(writer_path: string, root: string): string
	return M.lesson_check_command(writer_path, M.lesson_input_pattern(root), "<lesson-id>")
end

function M.lesson_build_rule_command(writer_path: string, root: string): string
	return M.lesson_build_command(writer_path, "<lesson-id>", M.lesson_draft_pattern(root), "<template>")
end

function M.design_guide_path(writer_path: string): string
	local plugin_dir = paths.dirname(paths.dirname(paths.to_posix(writer_path)))
	return paths.join(plugin_dir, "docs/lesson-design.md")
end

function M.note_rule_command(writer_path: string, root: string): string
	return M.command(writer_path)
		.. ' note publish [--target "<notes/...md>"] --input "'
		.. paths.to_posix(M.note_input_pattern(root))
		.. '"'
end

function M.record_rule_command(writer_path: string, root: string): string
	return M.record_publish_command(writer_path, "learning-records/<curriculum-id>", M.record_input_pattern(root))
end

return M
