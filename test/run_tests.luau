--!strict
-- Domain unit tests. Run with `bash test/build.sh [luau]`.

local paths = require("../src/domain/paths")
local policy = require("../src/domain/policy")
local curriculum = require("../src/domain/curriculum")
local teacher = require("../src/domain/teacher")
local note_templates = require("../src/domain/note_templates")
local notes = require("../src/domain/notes")
local annotations = require("../src/domain/annotations")
local prompts = require("../src/domain/prompts")
local clean = require("../src/domain/clean")
local snapshot = require("../src/domain/snapshot")
local view_html = require("../src/domain/view_html")
local links = require("../src/domain/links")
local ids = require("../src/domain/ids")
local rules = require("../src/domain/rules")

local passed = 0
local failed = 0
local function check(label: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("ok " .. label)
	else
		failed += 1
		print("FAIL " .. label .. ": " .. tostring(err))
	end
end

local function eq(actual: any, expected: any, msg: string?)
	if actual ~= expected then
		error((msg or "value") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual), 2)
	end
end

local function truthy(v: any, msg: string?)
	if not v then
		error(msg or "expected truthy", 2)
	end
end

-- Deterministic 64-hex stub for pure modules; shape only, not real SHA-256.
local function stub_sha(input: string): string
	local out = {}
	local seed = 7
	for i = 1, #input do
		seed = (seed * 131 + string.byte(input, i)) % 65536
	end
	for i = 1, 64 do
		seed = (seed * 131 + i) % 65536
		table.insert(out, string.format("%x", seed % 16))
	end
	return table.concat(out)
end

check("paths: normalize_rel rejects traversal and absolute paths", function()
	eq(paths.normalize_rel("lessons\\a.html"), "lessons/a.html")
	eq(paths.normalize_rel("./a/./b"), "a/b")
	eq(paths.normalize_rel("../b"), nil)
	eq(paths.normalize_rel("/etc/passwd"), nil)
	eq(paths.normalize_rel("C:/x"), nil)
end)

check("paths: resolve_inside stays inside root", function()
	local abs, err = paths.resolve_inside("D:/ws", "lessons/a.html", true)
	eq(abs, "D:/ws/lessons/a.html")
	eq(err, nil)
	local none, e2 = paths.resolve_inside("D:/ws", "../outside.txt", true)
	eq(none, nil)
	eq(e2, "path_outside_workspace")
end)

check("paths: file_url formats Windows and POSIX paths", function()
	eq(paths.file_url("C:/a b/x.html", true), "file:///C:/a%20b/x.html")
	eq(paths.file_url("/a/x.html", false), "file:///a/x.html")
end)

check("paths: slug_title keeps CJK and ASCII, trims punctuation", function()
	eq(paths.slug_title("第 1 课：Hello, World!"), "第-1-课-hello-world")
	eq(paths.slug_title("***"), "lesson")
end)

check("policy: lesson scope, sibling prefix, main curriculum and state", function()
	eq(policy.can_write("lesson", "lessons/b.html", { targetFile = "lessons/a.html" }), false)
	eq(policy.can_write("lesson", "lessons/a.html", { targetFile = "lessons/a.html" }), true)
	eq(policy.classify("lessons-old/a.html").id, "other")
	eq(policy.classify("lessons/a.html").id, "lesson")
	eq(policy.can_write("main", "CURRICULUM.md"), true)
	eq(policy.can_write("main", "@state/curriculum.json"), true)
	eq(policy.can_write("main", "@state/annotations.json"), false)
	eq(policy.can_write("lesson", "@state/curriculum.json", { targetFile = "lessons/a.html" }), false)
end)

check("policy: protected specs cover other lessons and curriculum, not host state", function()
	local specs = policy.protected_specs("lesson")
	local has_lesson_dir = false
	for _, dir in specs.dirs do
		if dir.dir == "lessons" then
			has_lesson_dir = true
		end
	end
	truthy(has_lesson_dir, "lesson dir protected")
	local has_curriculum = false
	local has_state = false
	for _, f in specs.files do
		if f == "@state/curriculum.json" then
			has_curriculum = true
		end
		if f == "@state/sessions.json" then
			has_state = true
		end
	end
	truthy(has_curriculum, "curriculum state protected")
	eq(has_state, false)
end)

check("curriculum: preserves file/status/sessionId by title, restart clears", function()
	local previous = {
		modules = {
			{
				id = "m1",
				title = "旧模块",
				lessons = { { id = "l1", no = 1, title = "旧课", status = "done", file = "lessons/0001-old.html", sessionId = "s1" } },
			},
		},
	}
	local next = { modules = { { title = "新模块", lessons = { { title = "旧课", objective = "x", minutes = 20 } } } } }
	local kept = curriculum.normalize(next, previous, "topic").value
	eq(kept.modules[1].lessons[1].status, "done")
	eq(kept.modules[1].lessons[1].file, "lessons/0001-old.html")
	eq(kept.modules[1].lessons[1].sessionId, "s1")
	local restart_raw = {
		restart = true,
		modules = { { title = "新模块", lessons = { { title = "旧课", objective = "x", minutes = 999 } } } },
	}
	local restarted = curriculum.normalize(restart_raw, previous, "topic").value
	eq(restarted.modules[1].lessons[1].status, "planned")
	eq(restarted.modules[1].lessons[1].file, "")
	eq(restarted.modules[1].lessons[1].sessionId, "")
	eq(restarted.modules[1].lessons[1].minutes, 60)
end)

check("curriculum: invalid minutes and missing titles", function()
	local res = curriculum.normalize(
		{ modules = { { title = "M", lessons = { { title = "A", minutes = "nope" }, { objective = "no title" } } } } },
		nil,
		"t"
	)
	eq(res.value.modules[1].lessons[1].minutes, 20)
	eq(#res.value.modules[1].lessons, 1)
	eq(#res.issues, 1)
end)

check("curriculum: merge_import handles restart and errors", function()
	local previous = { modules = { { id = "m1", title = "旧", lessons = { { id = "l1", no = 1, title = "旧课", status = "done", file = "lessons/0001-old.html", sessionId = "s1" } } } } }
	local raw = { restart = true, modules = { { title = "M", lessons = { { title = "新课", objective = "o", minutes = 20 } } } } }
	local merged = curriculum.merge_import(raw, previous, "t")
	eq(merged.restarted, true)
	eq(merged.value.modules[1].lessons[1].status, "planned")
	local bad = curriculum.merge_import(nil, previous, "t")
	eq(bad.error, "invalid_json")
	local empty = curriculum.merge_import({ modules = {} }, previous, "t")
	eq(empty.error, "no_modules")
	eq(empty.value.modules[1].title, "旧")
end)

check("curriculum: wants_rewrite and changed", function()
	eq(curriculum.wants_rewrite("请重写课纲"), true)
	eq(curriculum.wants_rewrite("不要重写课纲"), false)
	eq(curriculum.wants_rewrite("先调整第二课"), false)
	local a = { modules = { { title = "M", lessons = { { title = "A", objective = "o", minutes = 20 } } } } }
	local b = { modules = { { title = "M", lessons = { { title = "A", objective = "o", minutes = 25 } } } } }
	eq(curriculum.changed(a, a), false)
	eq(curriculum.changed(b, a), true)
end)

check("prompts: context packet pulls handoff before six-record cut", function()
	local packet = prompts.build_context_packet({
		workspace = { name = "W", root = "D:/ws", mission = "# Mission: T\n\n## Why\nlearn it" },
		curriculum = {
			modules = {
				{
					title = "M",
					lessons = {
						{ no = 1, title = "一", status = "done" },
						{ no = 2, title = "二", status = "active" },
						{ no = 3, title = "三", status = "planned" },
					},
				},
			},
		},
		lesson = { no = 2, title = "二", objective = "o", minutes = 20 },
		records = {
			{ title = "前 1", excerpt = "r1" },
			{ title = "前 2", excerpt = "r2" },
			{ title = "前 3", excerpt = "r3" },
			{ title = "前 4", excerpt = "r4" },
			{ title = "前 5", excerpt = "r5" },
			{ title = "前 6", excerpt = "r6" },
			{ title = "前 7", excerpt = "r7" },
			{ title = "待第 2 课：补 inner_id", excerpt = string.rep("交" .. "接", 400) },
			{ title = "待第 3 课：补 GT", excerpt = "别的课" },
		},
		main_session = { messages = { { role = "assistant", text = "主结论" } } },
	})
	truthy(string.find(packet, "前序课程留给本课的交接", 1, true), "handoff section")
	truthy(string.find(packet, "inner_id", 1, true), "handoff kept")
	truthy(string.find(packet, "前 6", 1, true), "sixth ordinary record")
	eq(string.find(packet, "前 7", 1, true) ~= nil, false)
	eq(string.find(packet, "待第 3 课", 1, true) == nil, true)
	local h_start = string.find(packet, "【前序课程留给本课的交接】", 1, true)
	local h_end = string.find(packet, "【已完成课程的学习记录】", 1, true)
	local h_section = string.sub(packet, h_start or 1, (h_end or #packet) - 1)
	truthy(utf8.len(h_section) < 1900, "handoff summary clipped")
end)

check("prompts: setup replaces ask_user, lesson seed includes follow-up rule", function()
	local ws = { name = "W", root = "D:/ws", data_dir = "D:/data/ws1" }
	local setup = prompts.setup_prompt(ws, "D:/data/ws1/rules/teach.md")
	eq(string.find(setup, "ask_user", 1, true), nil)
	truthy(string.find(setup, "交互提问工具", 1, true) ~= nil)
	local seed = prompts.lesson_seed_prompt(
		ws,
		"D:/data/ws1/rules/teach.md",
		{ no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"CTX"
	)
	truthy(string.find(seed, "以下规则适用于本会话后续每一轮", 1, true) ~= nil)
	truthy(string.find(seed, "0002-x.html", 1, true) ~= nil)
	local cur = prompts.curriculum_prompt(ws, "D:/data/ws1/rules/teach.md", true)
	truthy(string.find(cur, "D:/data/ws1/curriculum.json", 1, true) ~= nil)
	truthy(string.find(cur, "重新对齐", 1, true) ~= nil)
	local rewrite = prompts.lesson_rewrite_prompt(
		ws,
		"D:/data/ws1/rules/teach.md",
		{ no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"CTX"
	)
	truthy(string.find(rewrite, "先不要覆盖文件", 1, true) ~= nil)
	truthy(string.find(rewrite, "整份覆盖同一个文件", 1, true) ~= nil)
	local adjust = prompts.lesson_adjust_prompt(
		ws,
		"D:/data/ws1/rules/teach.md",
		{ no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"CTX"
	)
	truthy(string.find(adjust, "不是整节重写", 1, true) ~= nil)
	truthy(string.find(adjust, "越界写入会被拒绝或还原", 1, true) ~= nil)
end)

check("view_html: escapes script close, injects base, CSP, bridge, inline css", function()
	local html = '<html><head><link rel="stylesheet" href="../assets/course.css"></head><body><p>x</p></body></html>'
	local out = view_html.build(html, {
		wsId = "ws_1",
		lessonId = "l1",
		rel = "lessons/0001-a.html",
		baseUrl = "file:///D:/ws/lessons/0001-a.html",
		resetAt = 123,
		annotations = { { id = "an1", quote = "</script><script>alert(1)</script>", note = "n" } },
		routeEnabled = false,
		bridge = "console.log('bridge'); // </script>",
		read_asset = function(rel: string)
			if rel == "assets/course.css" then
				return ".lesson { color: red; }"
			end
			return nil
		end,
	})
	truthy(string.find(out, '<meta charset="utf-8"><base href="file:///D:/ws/lessons/0001-a.html">', 1, true) ~= nil)
	eq(select(2, string.gsub(out, '<meta http%-equiv="Content%-Security%-Policy"', "")) , 1)
	truthy(string.find(out, "\\u003c/script", 1, true) ~= nil)
	truthy(string.find(out, "window.__LEARN__=", 1, true) ~= nil)
	truthy(string.find(out, ".lesson { color: red; }", 1, true) ~= nil)
	truthy(string.find(out, "<style>", 1, true) ~= nil)
	local bridge_marks = select(2, string.gsub(out, "console%.log%('bridge'%)", ""))
	eq(bridge_marks, 1)
	-- JSON payload must not contain a raw closing script tag.
	local payload = string.match(out, "window.__LEARN__=(.-);</script>")
	truthy(payload ~= nil)
	eq(string.find(payload, "</script", 1, true), nil)
end)

check("links: relative code links and ignored external/anchor links", function()
	local html = table.concat({
		'<a href="https://example.com/a">外链</a>',
		'<a href="#section">锚点</a>',
		"<a class='x' href='../src/main.py#L12'>示例 <b>代码</b></a>",
	}, "\n")
	local found = links.parse(html, "lessons/0001-a.html")
	eq(#found, 1)
	eq(found[1].rel, "src/main.py")
	eq(found[1].line, 12)
	eq(found[1].label, "示例 代码")
	local ranged = links.parse(
		'<a href="../src/main.py#L12-L18">函数</a><a href="src/a.rs:7-9">范围</a>',
		"lessons/0001-a.html"
	)
	eq(#ranged, 2)
	eq(ranged[1].rel, "src/main.py")
	eq(ranged[1].line, 12)
	eq(ranged[1].endLine, 18)
	eq(ranged[2].line, 7)
	eq(ranged[2].endLine, 9)
end)

check("snapshot: restores changed protected, deletes new protected, ignores allowed", function()
	local snapshot_data = {
		files = { ["MISSION.md"] = "old mission" },
		missing = { ["sessions.json"] = true },
		dirs = { ["lessons"] = {} },
	}
	local current = {
		files = {
			["MISSION.md"] = "changed",
			["lessons/0001-a.html"] = "changed own",
			["lessons/0002-b.html"] = "intruder",
			["sessions.json"] = "new state",
		},
		dirs = { ["lessons"] = { "lessons/0002-b.html" } },
	}
	local plan = snapshot.plan_restore(snapshot_data, current)
	eq(plan.writes["MISSION.md"], "old mission")
	eq(plan.writes["lessons/0001-a.html"], nil)
	eq(plan.deletes["lessons/0002-b.html"], true)
	eq(plan.deletes["sessions.json"], true)
	eq(plan.deletes["lessons/0001-a.html"], nil)
end)

check("ids: uuid shape, variant, workspace id", function()
	local u = ids.session_uuid(stub_sha, "ws_1", "lesson", "l1", 100)
	truthy(string.match(u, "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-4%x%x%x%-[89ab]%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") ~= nil, "uuid shape: " .. u)
	eq(ids.workspace_id(stub_sha, "D:/WS/", true), ids.workspace_id(stub_sha, "d:/ws", true))
	truthy(string.match(ids.workspace_id(stub_sha, "D:/WS", true), "^ws_%x+$") ~= nil)
	truthy(string.match(ids.view_file(stub_sha, "l1"), "^lesson_%x+%.html$") ~= nil)
end)

check("notes: parse tags/title body, names and reconcile", function()
	local parsed = notes.parse_note("<!-- wb-tags: 路由, #状态 -->\n# 笔记标题\n\n## 必记\n- 一条\n")
	eq(#parsed.tags, 2)
	eq(parsed.tags[1], "路由")
	eq(parsed.tags[2], "状态")
	eq(parsed.title, "笔记标题")
	eq(parsed.body, "## 必记\n- 一条")
	eq(parsed.has_tag_line, true)
	local name = notes.note_file_name("第 3 课 · 问答卡", 2026, 12, 20, 9, 5)
	truthy(string.match(name, "^notes/2026%-12%-20%-.-%-0905%.md$") ~= nil, name)
	local idx = {
		schemaVersion = 1,
		items = {
			{ id = "n_keep", title = "Keep", path = "notes/keep.md", status = "ready" },
			{ id = "n_gone", title = "Gone", path = "notes/gone.md", status = "ready" },
			{ id = "n_run", title = "Run", path = "notes/run.md", status = "running" },
		},
	}
	local rec = notes.reconcile(idx, { { path = "notes/keep.md" }, { path = "notes/new.md", title = "New" } }, stub_sha, 500)
	local paths_seen = {}
	for _, item in rec.items do
		paths_seen[item.path] = true
	end
	eq(paths_seen["notes/keep.md"], true)
	eq(paths_seen["notes/gone.md"], nil)
	eq(paths_seen["notes/run.md"], true)
	eq(paths_seen["notes/new.md"], true)
end)

check("annotations: normalize bounds and CRUD", function()
	local created = annotations.add({ schemaVersion = 1, items = {} }, "l1", string.rep("q", 700), "note", 100, 0.3)
	truthy(created ~= nil)
	eq(#created.items[1].quote, 600)
	local updated = annotations.update(created, created.items[1].id, nil, "edited", 200)
	eq(updated.items[1].note, "edited")
	local removed = annotations.remove(updated, created.items[1].id)
	eq(#removed.items, 0)
	local normalized = annotations.normalize({ items = { { id = "a", lessonId = "", note = "x" }, { id = "b", lessonId = "l", note = "" } } })
	eq(#normalized.items, 0)
end)

check("clean: fixed rows, reset paths, empty measure", function()
	local rows = clean.rows()
	eq(#rows, 7)
	local keys = {}
	for _, row in rows do
		keys[row.key] = row.default
	end
	eq(keys.lessons, true)
	eq(keys.docs, false)
	eq(keys.state, false)
	local rp = clean.reset_paths()
	eq(#rp > 8, true)
	eq(#clean.measure(nil), 0)
	eq(#clean.measure({}), 0)
	local measured = clean.measure({ { rel = "lessons", kind = "dir", entries = { { bytes = 10 }, { bytes = 5 } } }, { rel = "MISSION.md", kind = "file", bytes = 7 } })
	eq(measured[1].files, 2)
	eq(measured[1].bytes, 15)
	eq(measured[2].bytes, 7)
end)

check("teacher: presets, custom limits and prefix", function()
	eq(#teacher.PRESETS, 6)
	local state = teacher.normalize({ selected = "missing", custom = { { id = "bad id", name = string.rep("x", 30), prompt = "p" } } })
	eq(state.selected, "balanced")
	eq(#state.custom, 1)
	truthy(string.match(state.custom[1].id, "^c_[a-z0-9]+$") ~= nil)
	eq(#state.custom[1].name, 24)
	local all = teacher.normalize({ custom = (function()
		local list = {}
		for i = 1, 15 do
			table.insert(list, { id = "c_" .. i, name = "n", prompt = "p" .. i })
		end
		return list
	end)() })
	eq(#all.custom, 12)
	local prefix = teacher.teacher_prefix(teacher.resolve({ selected = "feynman" }))
	truthy(string.find(prefix, "【老师风格：费曼式】", 1, true) ~= nil)
end)

check("custom ids: collision retries terminate and stay distinct", function()
	local t = teacher.normalize({ custom = {
		{ id = "c_0l", name = "a", prompt = "p1" },
		{ id = "c_0n", name = "b", prompt = "p2" },
		{ id = "bad id", name = "c", prompt = "p3" },
	} })
	eq(#t.custom, 3)
	eq(t.custom[1].id, "c_0l")
	eq(t.custom[2].id, "c_0n")
	truthy(t.custom[3].id ~= t.custom[1].id)
	truthy(t.custom[3].id ~= t.custom[2].id)
	local nt = note_templates.normalize({ custom = {
		{ id = "t_0x", name = "a", prompt = "p1" },
		{ id = "t_0z", name = "b", prompt = "p2" },
		{ id = "bad id", name = "c", prompt = "p3" },
	} })
	eq(#nt.custom, 3)
	eq(nt.custom[1].id, "t_0x")
	eq(nt.custom[2].id, "t_0z")
	truthy(nt.custom[3].id ~= nt.custom[1].id)
	truthy(nt.custom[3].id ~= nt.custom[2].id)
	local a = annotations.add({ schemaVersion = 1, items = {} }, "l1", "", "note", 100, 3)
	truthy(a ~= nil)
	truthy(string.sub(a.items[1].id, -2) ~= "_0")
end)

check("note templates and rules", function()
	eq(#note_templates.TEMPLATES, 6)
	eq(note_templates.by_id("nope").id, "essence")
	local text = rules.build("D:/data/ws1/.workbench/curriculum.json")
	truthy(string.find(text, "D:/data/ws1/.workbench/curriculum.json", 1, true) ~= nil)
	truthy(string.find(text, "随目录一起迁移", 1, true) ~= nil or string.find(text, "随目录迁移", 1, true) ~= nil)
	truthy(string.find(text, "视觉组件", 1, true) ~= nil)
end)


check("policy: literal .workbench state paths map to state artifacts", function()
	local policy = require("../src/domain/policy")
	eq(policy.classify(".workbench/curriculum.json").id, "curriculumState")
	eq(policy.classify(".workbench/sessions.json").id, "appState")
	eq(policy.classify(".workbench/rules/teach.md").id, "appState")
	eq(policy.can_write("main", ".workbench/curriculum.json", nil), true)
	eq(policy.can_write("lesson", ".workbench/curriculum.json", { targetFile = "lessons/0001-a.html" }), false)
	eq(policy.can_write("lesson", ".workbench/sessions.json", { targetFile = "lessons/0001-a.html" }), false)
	eq(policy.can_write("note", ".workbench/rules/teach.md", nil), false)
	eq(policy.classify(".workbench/note_templates.json").id, "appState")
	eq(policy.can_write("main", ".workbench/note_templates.json", nil), false)
	eq(policy.can_write("lesson", ".workbench/note_templates.json", { targetFile = "lessons/0001-a.html" }), false)
	eq(policy.can_write("note", ".workbench/note_templates.json", nil), false)
	eq(policy.under_any(".workbench/curriculum.json", { "@state" }), true)
end)


check("note templates: custom normalize and lookup", function()
	local nt = require("../src/domain/note_templates")
	local state = nt.normalize({ custom = {
		{ id = "bad id", name = "  我的模板  ", summary = "  摘要  ", prompt = "  写一个自定义结构  " },
		{ name = "no prompt", prompt = "   " },
	} })
	eq(#state.custom, 1)
	local item = state.custom[1]
	truthy(string.match(item.id, "^t_[a-z0-9]+$") ~= nil)
	eq(item.name, "我的模板")
	eq(item.summary, "摘要")
	eq(item.prompt, "写一个自定义结构")
	eq(nt.by_id(item.id, state).name, "我的模板")
	eq(#nt.public(state), #nt.TEMPLATES + 1)
	eq(nt.by_id("missing", state).id, nt.DEFAULT_NOTE_TEMPLATE)
end)

check("notes: extra requirement persists on note item", function()
	local notes = require("../src/domain/notes")
	local raw = notes.normalize({ items = {
		{ id = "n_1", title = "t", path = "notes/a.md", status = "ready", request = "重点\n加例子" },
	} })
	eq(raw.items[1].request, "重点\n加例子")
end)

check("prompts: note extra requirements injected completely", function()
	local prompts = require("../src/domain/prompts")
	local text = prompts.note_prompt(
		{ root = "D:/data/ws1", data_dir = "D:/data/ws1/.workbench" },
		"D:/data/ws1/.workbench/rules/teach.md",
		"测试笔记",
		"notes/2026-01-01-test-0000.md",
		{ { id = "l1", no = 1, title = "课", file = "lessons/0001-a.html" } },
		{},
		{ name = "精华索引", prompt = "## 必记\n- 一条" },
		"第一行：重点讲 A\n第二行：补充 B 例子\n第三行：少讲 C"
	)
	truthy(string.find(text, "第一行：重点讲 A", 1, true) ~= nil)
	truthy(string.find(text, "第二行：补充 B 例子", 1, true) ~= nil)
	truthy(string.find(text, "第三行：少讲 C", 1, true) ~= nil)
	truthy(string.find(text, "用户额外要求（必须完整、逐条落实", 1, true) ~= nil)
	truthy(string.find(text, "以用户额外要求为准", 1, true) ~= nil)
end)

check("notes: storage roundtrip keeps multiline request", function()
	local stored = notes.to_storage({ items = { { id = "n1", title = "T", path = "notes/n1.md", status = "ready", templateId = "essence", request = "第一行\n第二行\n第三行" } } })
	eq(stored.items[1].request, "第一行\n第二行\n第三行", "stored request")
	eq(notes.normalize(stored).items[1].request, "第一行\n第二行\n第三行", "read request")
end)

check("notes: storage applies array helper to empty items", function()
	local empty = notes.to_storage({ items = {} }, function(t: any): any
		if #t == 0 then
			return { array = true }
		end
		return t
	end)
	eq(empty.items.array, true, "empty items wrapped by array helper")
	local calls = 0
	local one = notes.to_storage({ items = { { id = "n1", title = "T", path = "notes/n1.md", status = "ready", lessonIds = { "l1" }, tags = { "a" } } } }, function(t: any): any
		calls += 1
		return t
	end)
	eq(calls, 3, "array helper covers items, lessonIds, tags")
	eq(#one.items, 1)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("domain tests failed")
end
