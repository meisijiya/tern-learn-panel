--!strict
-- Domain unit tests. Run with `bash test/build.sh [luau]`.

local paths = require("../src/domain/paths")
local policy = require("../src/domain/policy")
local curriculum = require("../src/domain/curriculum")
local teacher = require("../src/domain/teacher")
local lesson_template = require("../src/domain/lesson_template")
local note_templates = require("../src/domain/note_templates")
local notes = require("../src/domain/notes")
local answers = require("../src/domain/answers")
local deps = require("../src/domain/deps")
local annotations = require("../src/domain/annotations")
local prompts = require("../src/domain/prompts")
local clean = require("../src/domain/clean")
local snapshot = require("../src/domain/snapshot")
local view_html = require("../src/domain/view_html")
local view_links = require("../src/domain/view_links")
local links = require("../src/domain/links")
local ids = require("../src/domain/ids")
local rules = require("../src/domain/rules")
local state_io = require("../src/domain/state_io")
local agent_resolver = require("../src/domain/agent_resolver")
local overlay_form = require("../src/ui/overlay_form")
local field = require("../src/ui/field")
local command_registry = require("../src/domain/command_registry")
local workspace_meta = require("../src/domain/workspace_meta")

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

check("paths: is_within matches normalized prefix boundaries", function()
	eq(paths.is_within("lessons/a.html", "lessons"), true)
	eq(paths.is_within("lessons", "lessons/"), true)
	eq(paths.is_within("lessons-old/a.html", "lessons"), false)
	eq(paths.is_within("MISSION.md", "@state"), false)
	eq(paths.is_within("\\lessons\\a.html", "lessons"), true)
	eq(paths.is_within("anything", ""), false)
end)

check("paths: file_url formats Windows and POSIX paths", function()
	eq(paths.file_url("C:/a b/x.html", true), "file:///C:/a%20b/x.html")
	eq(paths.file_url("/a/x.html", false), "file:///a/x.html")
end)

check("paths: slug_title keeps CJK and ASCII, trims punctuation", function()
	eq(paths.slug_title("第 1 课：Hello, World!"), "第-1-课-hello-world")
	eq(paths.slug_title("***"), "lesson")
end)

check("policy: lesson scope, sibling prefix, main curriculum draft and state", function()
	eq(policy.can_write("lesson", "lessons/b.html", { targetFile = "lessons/a.html" }), false)
	eq(policy.can_write("lesson", "lessons/a.html", { targetFile = "lessons/a.html" }), true)
	eq(policy.classify("lessons-old/a.html").id, "other")
	eq(policy.classify("lessons/a.html").id, "lesson")
	eq(policy.can_write("main", "CURRICULUM.md"), false)
	eq(policy.can_write("main", "@state/curriculum.draft.json"), true)
	eq(policy.can_write("main", "@state/curricula.json"), false)
	eq(policy.can_write("main", "@state/annotations.json"), false)
	eq(policy.can_write("lesson", "@state/curricula.json", { targetFile = "lessons/a.html" }), false)
	eq(policy.can_write("lesson", "@state/curriculum.draft.json", { targetFile = "lessons/a.html" }), false)
	eq(policy.classify(".workbench/curricula.json").id, "curriculumState")
	eq(policy.classify(".workbench/curriculum.draft.json").id, "curriculumDraft")
	eq(policy.classify(".workbench/curriculum.draft.error.json").id, "curriculumDraftError")
end)

check("policy: protected specs cover other lessons and curriculum draft, not host state", function()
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
		if f == "@state/curriculum.draft.json" then
			has_curriculum = true
		end
		if f == "@state/sessions.json" then
			has_state = true
		end
	end
	truthy(has_curriculum, "curriculum draft protected")
	eq(has_state, false)
	eq(policy.classify(".workbench/curricula.backup.json").id, "appState")
	eq(policy.classify(".workbench/curriculum.pending.json").id, "appState")
	eq(policy.classify(".workbench/curriculum.json").id, "appState")
	eq(policy.classify(".workbench/curriculum.backup.json").id, "appState")
end)

check("policy: protected specs exclude own lesson and keep context for non-main", function()
	local function dir_entry(specs: any, dir: string): any
		for _, entry in ipairs(specs.dirs) do
			if entry.dir == dir then
				return entry
			end
		end
		return nil
	end
	eq(dir_entry(policy.protected_specs("main"), "@state/context"), nil)
	truthy(dir_entry(policy.protected_specs("lesson"), "@state/context") ~= nil, "lesson protects context dir")
	local own_lessons = dir_entry(policy.protected_specs("lesson", "lessons/0001-a.html"), "lessons")
	truthy(own_lessons ~= nil, "lesson dir protected")
	eq(#own_lessons.exclude, 1)
	eq(own_lessons.exclude[1], "lessons/0001-a.html")
	local plain_lessons = dir_entry(policy.protected_specs("lesson"), "lessons")
	truthy(plain_lessons ~= nil, "lesson dir protected without target")
	eq(plain_lessons.exclude, nil)
	local main_lessons = dir_entry(policy.protected_specs("main", "lessons/0001-a.html"), "lessons")
	truthy(main_lessons ~= nil, "lessons protected for main")
	eq(main_lessons.exclude, nil)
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

local function sample_curriculum(id: string, name: string, title: string): any
	return {
		id = id,
		name = name,
		intent = "路线 " .. name,
		resources = { "docs/a.md" },
		createdAt = 10,
		updatedAt = 20,
		resetAt = 0,
		modules = {
			{
				id = "m1",
				title = "M",
				goal = "G",
				lessons = {
					{
						id = id .. "-l1",
						no = 1,
						title = title,
						objective = "o",
						minutes = 20,
						status = "done",
						file = "lessons/" .. id .. "-0001-x.html",
						sessionId = "s-" .. id,
						notes = "",
					},
				},
			},
		},
	}
end

check("curriculum: plan_change and merge_draft new/adjust/rewrite and errors", function()
	local function plan_and_merge(coll: any, draft: any, opts: any): (any, any)
		local options: any = if type(opts) == "table" then opts else {}
		local plan = curriculum.plan_change(coll, draft, options.pending, {
			topic = options.topic,
			now = options.now,
			last_user = options.last_user,
		})
		return curriculum.merge_draft(plan), plan
	end
	local c1 = sample_curriculum("c1", "第 1 期", "旧课")
	local collection = { schemaVersion = 2, topic = "t", updatedAt = 0, currentId = "c1", curricula = { c1 } }
	local new_draft = {
		schemaVersion = 2,
		mode = "new",
		targetId = "c2",
		name = "第 2 期",
		intent = "学新资料",
		resources = { "docs/new-a.md" },
		modules = { { title = "新模块", lessons = { { title = "新课", objective = "o", minutes = 20 } } } },
	}
	local created, created_plan = plan_and_merge(collection, new_draft, { topic = "t", now = 100 })
	eq(created_plan.mode, "new")
	eq(created_plan.targetId, "c2")
	eq(created_plan.restart, false)
	eq(created_plan.error, nil)
	eq(created.error, nil)
	eq(created.created, true)
	eq(created.targetId, "c2")
	eq(created.collection.currentId, "c2")
	eq(#created.collection.curricula, 2)
	eq(created.collection.curricula[1].id, "c1")
	eq(created.collection.curricula[1].modules[1].lessons[1].status, "done")
	eq(created.collection.curricula[2].name, "第 2 期")
	eq(created.collection.curricula[2].intent, "学新资料")
	eq(created.collection.curricula[2].createdAt, 100)
	eq(created.collection.curricula[2].updatedAt, 100)
	eq(created.collection.curricula[2].resetAt, 0)
	eq(created.collection.curricula[2].modules[1].lessons[1].id, "c2-l1")
	eq(created.collection.curricula[2].resources[1], "docs/new-a.md")

	local adjust_keep = {
		schemaVersion = 2,
		mode = "adjust",
		targetId = "c1",
		name = "第 1 期（改）",
		modules = { { title = "M2", lessons = { { title = "旧课", objective = "o2", minutes = 25 } } } },
	}
	local adjusted, adjusted_plan = plan_and_merge(created.collection, adjust_keep, { topic = "t", now = 200 })
	eq(adjusted_plan.mode, "adjust")
	eq(adjusted_plan.restart, false)
	eq(adjusted.error, nil)
	eq(adjusted.created, false)
	eq(adjusted.restarted, false)
	eq(adjusted.collection.currentId, "c2")
	local adj_c1 = curriculum.find_curriculum(adjusted.collection, "c1")
	eq(adj_c1.name, "第 1 期（改）")
	eq(adj_c1.intent, "路线 第 1 期")
	local adj_lesson = curriculum.all_lessons(adj_c1)[1]
	eq(adj_lesson.id, "c1-l1")
	eq(adj_lesson.status, "done")
	eq(adj_lesson.file, "lessons/c1-0001-x.html")
	eq(adj_lesson.sessionId, "s-c1")

	local rewrite_draft = {
		schemaVersion = 2,
		mode = "rewrite",
		targetId = "c2",
		restart = true,
		name = "第 2 期",
		intent = "重写",
		modules = { { title = "新", lessons = { { title = "新课2", objective = "o", minutes = 20 } } } },
	}
	local rewritten, rewritten_plan = plan_and_merge(adjusted.collection, rewrite_draft, { topic = "t", now = 300 })
	eq(rewritten_plan.mode, "rewrite")
	eq(rewritten_plan.restart, true)
	eq(rewritten.error, nil)
	eq(rewritten.restarted, true)
	eq(rewritten.collection.currentId, "c2")
	local rw_c2 = curriculum.find_curriculum(rewritten.collection, "c2")
	eq(rw_c2.resetAt, 300)
	eq(curriculum.all_lessons(rw_c2)[1].status, "planned")
	eq(curriculum.all_lessons(rw_c2)[1].file, "")
	eq(curriculum.find_curriculum(rewritten.collection, "c1").modules[1].lessons[1].status, "done")

	local pending_adjust = { mode = "adjust", targetId = "c1" }
	local adjust_rewrite_draft = {
		mode = "adjust",
		targetId = "c1",
		modules = { { title = "新模块", lessons = { { title = "新课", objective = "o", minutes = 20 } } } },
	}
	local restart_draft = {
		mode = "adjust",
		targetId = "c1",
		restart = true,
		modules = { { title = "新模块", lessons = { { title = "新课", objective = "o", minutes = 20 } } } },
	}
	local restart_plan = curriculum.plan_change(collection, restart_draft, pending_adjust, {
		topic = "t",
		now = 400,
	})
	eq(restart_plan.error, nil)
	eq(restart_plan.restart, true)
	local text_rewrite_plan = curriculum.plan_change(collection, adjust_rewrite_draft, pending_adjust, {
		topic = "t",
		now = 400,
		last_user = "重写课纲中的第 2 课",
	})
	eq(text_rewrite_plan.error, nil)
	eq(text_rewrite_plan.restart, false)
	local keep_plan = curriculum.plan_change(collection, adjust_rewrite_draft, pending_adjust, {
		topic = "t",
		now = 400,
		last_user = "特别想调整第一课",
	})
	eq(keep_plan.error, nil)
	eq(keep_plan.restart, false)
	local draft_override = {
		mode = "adjust",
		targetId = "c1",
		modules = {
			{
				title = "M",
				lessons = {
					{
						id = "c1-l1",
						title = "A",
						objective = "o",
						minutes = 20,
						status = "planned",
						file = "../MISSION.md",
						sessionId = "evil",
					},
				},
			},
		},
	}
	local override_plan = curriculum.plan_change(collection, draft_override, pending_adjust, { topic = "t", now = 401 })
	local override_merged = curriculum.merge_draft(override_plan)
	local override_lesson = curriculum.all_lessons(override_merged.curriculum)[1]
	eq(override_lesson.status, "done")
	eq(override_lesson.file, "lessons/c1-0001-x.html")
	eq(override_lesson.sessionId, "s-c1")
	local bad_file = curriculum.normalize(
		{ modules = { { title = "M", lessons = { { title = "A", objective = "o", file = "../MISSION.md" } } } } },
		nil,
		"t",
		{ curriculumId = "c1" }
	)
	eq(curriculum.all_lessons(bad_file.value)[1].file, "")
	eq(curriculum.lesson_file_name("../x", { no = 1, title = "A" }), "lessons/0001-a.html")

	eq(plan_and_merge(collection, { mode = "new" }, { pending = { mode = "adjust", targetId = "c1" } }).error, "target_mismatch")
	eq(
		plan_and_merge(
			collection,
			{ mode = "new", targetId = "c1", name = "N", intent = "i", modules = { { title = "M", lessons = { { title = "A" } } } } },
			{ pending = { mode = "new", targetId = "c1" } }
		).error,
		"target_exists"
	)
	eq(plan_and_merge(collection, { mode = "adjust", targetId = "c9" }, { pending = { mode = "adjust", targetId = "c9" } }).error, "target_missing")
	eq(plan_and_merge(collection, "bad", { topic = "t" }).error, "invalid_json")
	eq(plan_and_merge(collection, { mode = "weird" }, { topic = "t" }).error, "invalid_json")
	eq(
		plan_and_merge(collection, {
			mode = "new",
			name = "",
			intent = "i",
			modules = { { title = "M", lessons = { { title = "A" } } } },
		}, { topic = "t" }).error,
		"missing_name"
	)
	eq(
		plan_and_merge(collection, {
			mode = "new",
			name = "N",
			intent = "",
			modules = { { title = "M", lessons = { { title = "A" } } } },
		}, { topic = "t" }).error,
		"missing_intent"
	)
	eq(
		plan_and_merge(collection, { mode = "new", name = "N", intent = "i", modules = {} }, { topic = "t" }).error,
		"no_modules"
	)
	eq(
		plan_and_merge(created.collection, { mode = "adjust", targetId = "c1", modules = {} }, { topic = "t" }).error,
		"no_modules"
	)
	eq(
		plan_and_merge(
			created.collection,
			{ mode = "rewrite", targetId = "c2", restart = true, modules = {} },
			{ topic = "t" }
		).error,
		"no_modules"
	)
	eq(plan_and_merge({ schemaVersion = 2, currentId = "", curricula = {} }, { mode = "adjust", targetId = "c1", modules = { { title = "M", lessons = { { title = "A" } } } } }, { topic = "t" }).error, "no_current")
end)

check("curriculum: migrate_legacy keeps lessons and creates c1", function()
	local raw = {
		schemaVersion = 1,
		topic = "T",
		updatedAt = 55,
		modules = {
			{
				id = "m1",
				title = "M",
				lessons = {
					{
						id = "l1",
						no = 1,
						title = "旧课",
						objective = "o",
						minutes = 20,
						status = "done",
						file = "lessons/0001-old.html",
						sessionId = "s1",
						notes = "n",
					},
				},
			},
		},
	}
	local coll = curriculum.migrate_legacy(raw, "T", 999, { createdAt = 11, resetAt = 7 })
	eq(coll.schemaVersion, 2)
	eq(coll.currentId, "c1")
	eq(#coll.curricula, 1)
	local entry = coll.curricula[1]
	eq(entry.id, "c1")
	eq(entry.name, "第 1 期")
	eq(entry.intent, "")
	eq(#entry.resources, 0)
	eq(entry.createdAt, 11)
	eq(entry.updatedAt, 55)
	eq(entry.resetAt, 7)
	local lesson = curriculum.all_lessons(entry)[1]
	eq(lesson.id, "l1")
	eq(lesson.status, "done")
	eq(lesson.file, "lessons/0001-old.html")
	eq(lesson.sessionId, "s1")
	eq(lesson.notes, "n")
end)

check("curriculum: normalize ids unique across curricula and lesson_file_name", function()
	local res = curriculum.normalize(
		{ modules = { { title = "M", lessons = { { title = "A" } } } } },
		nil,
		"t",
		{ curriculumId = "c1", usedLessonIds = { ["c1-l1"] = true } }
	)
	eq(res.value.modules[1].lessons[1].id, "c1-l1-2")
	eq(res.value.id, "c1")
	local file = curriculum.lesson_file_name("c2", { no = 1, title = "Hello 课" })
	eq(
		curriculum.lesson_file_name("c1", { no = 2, title = "Use Export & Variables 信息!" }),
		"lessons/c1-0002-use-export-variables-信息.html"
	)
	local stale_lesson = {
		no = 2,
		title = "Use Export & Variables 信息!",
		file = "lessons/custom-stale.html",
	}
	eq(
		curriculum.resolve_lesson_target("D:/ws", { id = "c1" }, stale_lesson, function(path: string): boolean
			return path == "D:/ws/lessons/custom-stale.html"
		end),
		"lessons/custom-stale.html"
	)
	eq(
		curriculum.resolve_lesson_target("D:/ws", { id = "c1" }, stale_lesson, function(_path: string): boolean
			return false
		end),
		"lessons/c1-0002-use-export-variables-信息.html"
	)
	truthy(string.match(file, "^lessons/c2%-0001%-") ~= nil, file)
	local coll = curriculum.normalize_collection({
		schemaVersion = 2,
		currentId = "c1",
		curricula = {
			{ id = "c1", name = "一", modules = { { title = "M", lessons = { { id = "l1", title = "A" } } } } },
			{ id = "c2", name = "二", modules = { { title = "M", lessons = { { id = "l1", title = "B" } } } } },
		},
	}, "t").value
	eq(curriculum.all_lessons(coll.curricula[1])[1].id, "l1")
	eq(curriculum.all_lessons(coll.curricula[2])[1].id, "l1-2")
	eq(curriculum.current(coll).id, "c1")
	eq(curriculum.next_curriculum_id(coll), "c3")
	eq(curriculum.next_curriculum_name(coll), "第 3 期")
end)

check("curriculum: resources normalization and uncovered files", function()
	local res = curriculum.normalize_resources({
		"./docs/a.md",
		"docs\\b.md",
		"docs//c.md/",
		"/abs.md",
		"C:/drive.md",
		"../up.md",
		"",
		"docs/a.md",
		"src",
	})
	eq(#res, 4)
	eq(res[1], "docs/a.md")
	eq(res[2], "docs/b.md")
	eq(res[3], "docs/c.md")
	eq(res[4], "src")
	local collection = {
		schemaVersion = 2,
		currentId = "c1",
		curricula = { { id = "c1", resources = { "docs/a.md", "src" } } },
	}
	local uncovered = curriculum.uncovered_resources({ "docs/a.md", "docs/b.md", "src/main.luau", "new/x.md" }, collection)
	eq(#uncovered, 2)
	eq(uncovered[1], "docs/b.md")
	eq(uncovered[2], "new/x.md")
end)

check("curriculum: wants_rewrite and changed", function()
	eq(curriculum.wants_rewrite("请重写课纲"), true)
	eq(curriculum.wants_rewrite("不要重写课纲"), false)
	eq(curriculum.wants_rewrite("别重写课纲"), false)
	eq(curriculum.wants_rewrite("先别重写课纲"), false)
	eq(curriculum.wants_rewrite("特别想重写课纲"), true)
	eq(curriculum.wants_rewrite("别的课纲重写一下"), true)
	eq(curriculum.wants_rewrite("先调整第二课"), false)
	local a = { modules = { { title = "M", lessons = { { title = "A", objective = "o", minutes = 20 } } } } }
	local b = { modules = { { title = "M", lessons = { { title = "A", objective = "o", minutes = 25 } } } } }
	eq(curriculum.changed(a, a), false)
	eq(curriculum.changed(b, a), true)
end)

check("curriculum: draft schema and restart rule shared by prompts and rules", function()
	local schema = curriculum.draft_schema_text()
	truthy(string.find(schema, '"schemaVersion":2', 1, true) ~= nil)
	truthy(string.find(schema, '"mode":"new|adjust|rewrite"', 1, true) ~= nil)
	local built = rules.build(
		"D:/ws/.workbench/curriculum.draft.json",
		"D:/ws/.workbench/curricula.json",
		"D:/plugin/tools/wb.mjs"
	)
	truthy(string.find(built, schema, 1, true) ~= nil)
	truthy(string.find(built, curriculum.RESTART_RULE, 1, true) ~= nil)
	truthy(string.find(built, 'node "D:/plugin/tools/wb.mjs"', 1, true) ~= nil)
	truthy(string.find(built, "D:/plugin/docs/lesson-design.md", 1, true) ~= nil)
	truthy(string.find(built, "五个阶段", 1, true) ~= nil)
	truthy(
		string.find(
			built,
			'lesson check --input "D:/ws/.workbench/lesson-<lesson-id>.input.html" --lesson-id "<lesson-id>"',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			built,
			'lesson publish --lesson-id "<lesson-id>" --input "D:/ws/.workbench/lesson-<lesson-id>.input.html"',
			1,
			true
		) ~= nil
	)
	truthy(string.find(built, "D:/ws/.workbench/lesson-<lesson-id>.draft.md", 1, true) ~= nil)
	truthy(
		string.find(
			built,
			'lesson build --lesson-id "<lesson-id>" --input "D:/ws/.workbench/lesson-<lesson-id>.draft.md" --template "<template>"',
			1,
			true
		) ~= nil
	)
	truthy(string.find(built, "lesson-custom", 1, true) ~= nil)
	truthy(string.find(built, "内嵌课程草稿", 1, true) ~= nil)
	truthy(
		string.find(
			built,
			'note publish [--target "<notes/...md>"] --input "D:/ws/.workbench/note-*.input.md"',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			built,
			'record publish --dir "learning-records/<curriculum-id>" --input "D:/ws/.workbench/record-*.input.md"',
			1,
			true
		) ~= nil
	)
	truthy(string.find(built, "`--input <JSON、HTML 或 Markdown 文件>`", 1, true) ~= nil)
	truthy(
		string.find(
			built,
			'node "D:/plugin/tools/wb.mjs" mission set --input "D:/ws/.workbench/mission.input.json"',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			built,
			'node "D:/plugin/tools/wb.mjs" curriculum draft --input "D:/ws/.workbench/curriculum.draft.input.json"',
			1,
			true
		) ~= nil
	)
	eq(string.find(built, "@DRAFT_SCHEMA@", 1, true), nil)
	eq(string.find(built, "@RESTART_RULE@", 1, true), nil)
	eq(string.find(built, "@WRITER_COMMAND@", 1, true), nil)
	eq(string.find(built, "@MISSION_COMMAND@", 1, true), nil)
	eq(string.find(built, "@DRAFT_COMMAND@", 1, true), nil)
	eq(string.find(built, "@MISSION_INPUT@", 1, true), nil)
	eq(string.find(built, "@DRAFT_INPUT@", 1, true), nil)
	eq(string.find(built, "@MISSION_JSON@", 1, true), nil)
	eq(string.find(built, "@DRAFT_JSON@", 1, true), nil)
	eq(string.find(built, "@MISSION_FIELDS@", 1, true), nil)
	eq(string.find(built, "@DRAFT_FIELDS@", 1, true), nil)
	eq(string.find(built, "@NO_PENDING_NOTE@", 1, true), nil)
	eq(string.find(built, "@ROOT@", 1, true), nil)
	eq(string.find(built, "@LESSON_DRAFT@", 1, true), nil)
	eq(string.find(built, "@LESSON_BUILD@", 1, true), nil)
	local summary = curriculum.draft_error_summary("target_mismatch", { mode = "new", targetId = "c2" })
	truthy(string.find(summary, "待确认：new c2", 1, true) ~= nil)
	truthy(string.find(summary, "不一致", 1, true) ~= nil)
	local record = curriculum.draft_error_record(
		"target_mismatch",
		{ mode = "new", targetId = "c2" },
		{ mode = "adjust", targetId = "c1" },
		1234,
		"invalid_json"
	)
	eq(record.mode, "adjust")
	eq(record.targetId, "c1")
	eq(record.expectedMode, "new")
	eq(record.expectedTargetId, "c2")
	eq(record.detail, "invalid_json")
	eq(record.at, 1234)
	local ws = { name = "W", root = "D:/ws", data_dir = "D:/data/ws1", writer_path = "D:/plugin/tools/wb.mjs" }
	local new_prompt = prompts.curriculum_new_prompt(ws, "D:/data/rules/contract.md", {
		draft_path = "D:/data/d.json",
		target_id = "c9",
	})
	truthy(string.find(new_prompt, curriculum.draft_schema_text("new", "c9"), 1, true) ~= nil)
	local rewrite_prompt = prompts.curriculum_rewrite_prompt(ws, "D:/data/rules/contract.md", {
		draft_path = "D:/data/d.json",
		current_id = "c1",
		name = "第 1 期",
	})
	truthy(string.find(rewrite_prompt, curriculum.draft_schema_text("rewrite", "c1", true), 1, true) ~= nil)
	truthy(string.find(rewrite_prompt, curriculum.RESTART_RULE, 1, true) ~= nil)
	local adjust_prompt = prompts.curriculum_prompt(ws, "D:/data/rules/contract.md", {
		draft_path = "D:/data/d.json",
		target_id = "c1",
		name = "第 1 期",
	})
	truthy(string.find(adjust_prompt, curriculum.draft_schema_text("adjust", "c1"), 1, true) ~= nil)
	truthy(string.find(adjust_prompt, curriculum.RESTART_RULE, 1, true) ~= nil)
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
	local ws = { name = "W", root = "D:/ws", data_dir = "D:/data/ws1", writer_path = "D:/plugin/tools/wb.mjs" }
	local setup = prompts.setup_prompt(ws, "D:/data/ws1/rules/contract.md")
	eq(string.find(setup, "ask_user", 1, true), nil)
	truthy(string.find(setup, "交互提问工具", 1, true) ~= nil)
	truthy(string.find(setup, 'node "D:/plugin/tools/wb.mjs" mission set', 1, true) ~= nil)
	truthy(string.find(setup, "D:/ws/.workbench/mission.input.json", 1, true) ~= nil)
	local seed_main = prompts.main_seed_prompt(ws, "D:/data/ws1/rules/contract.md", false)
	truthy(string.find(seed_main, 'node "D:/plugin/tools/wb.mjs" mission set', 1, true) ~= nil)
	eq(string.find(seed_main, "mattpocock-skills", 1, true), nil)
	local seed = prompts.lesson_seed_prompt(
		ws,
		"D:/data/ws1/rules/contract.md",
		{ id = "c1-l2", no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"CTX",
		"learning-records/c1"
	)
	truthy(string.find(seed, "以下规则适用于本会话后续每一轮", 1, true) ~= nil)
	eq(string.find(seed, "mattpocock-skills", 1, true), nil)
	eq(string.find(seed, "视觉组件", 1, true), nil)
	eq(string.find(seed, "course.css", 1, true), nil)
	truthy(string.find(seed, "按输出 format 分支", 1, true) ~= nil)
	truthy(string.find(seed, "format 为 draft", 1, true) ~= nil)
	truthy(string.find(seed, "format 为 html", 1, true) ~= nil)
	truthy(string.find(seed, "动态网页", 1, true) ~= nil)
	truthy(string.find(seed, "可操作", 1, true) ~= nil)
	truthy(string.find(seed, "检索练习", 1, true) ~= nil)
	truthy(string.find(seed, "课程模板", 1, true) ~= nil)
	eq(string.find(seed, "设计主题", 1, true), nil)
	truthy(string.find(seed, "0002-x.html", 1, true) ~= nil)
	truthy(string.find(seed, "learning-records/c1/", 1, true) ~= nil)
	truthy(string.find(seed, "D:/plugin/docs/lesson-design.md", 1, true) ~= nil)
	truthy(string.find(seed, "五个阶段", 1, true) ~= nil)
	truthy(string.find(seed, "顶部常驻粘性导航栏", 1, true) ~= nil)
	truthy(string.find(seed, "阅读进度条", 1, true) ~= nil)
	truthy(string.find(seed, "提供重做或清空入口", 1, true) ~= nil)
	truthy(string.find(seed, "answer-me-with-html", 1, true) ~= nil)
	truthy(string.find(seed, "/skill:answer-me-with-html", 1, true) ~= nil)
	truthy(string.find(seed, "SKILL.md", 1, true) ~= nil)
	eq(select(2, string.gsub(seed, "/skill:answer%-me%-with%-html", "")), 1)
	truthy(string.find(seed, "lesson-*", 1, true) ~= nil)
	truthy(string.find(seed, "不得手写完整 HTML", 1, true) ~= nil or string.find(seed, "不要手写完整 HTML", 1, true) ~= nil)
	truthy(string.find(seed, "html 或 svg 围栏", 1, true) ~= nil)
	truthy(string.find(seed, "lesson-custom", 1, true) ~= nil)
	truthy(string.find(seed, "演示/实验", 1, true) ~= nil)
	truthy(string.find(seed, "练习/自测", 1, true) ~= nil)
	truthy(
		string.find(
			seed,
			'node "D:/plugin/tools/wb.mjs" lesson build --lesson-id "c1-l2" --input "D:/ws/.workbench/lesson-c1-l2.draft.md" --template "doc"',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			seed,
			'node "D:/plugin/tools/wb.mjs" lesson check --input "D:/ws/.workbench/lesson-c1-l2.input.html" --lesson-id "c1-l2" --strict',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			seed,
			'node "D:/plugin/tools/wb.mjs" lesson publish --lesson-id "c1-l2" --input "D:/ws/.workbench/lesson-c1-l2.input.html" --strict',
			1,
			true
		) ~= nil
	)
	truthy(string.find(seed, "D:/ws/.workbench/lesson-c1-l2.draft.md", 1, true) ~= nil)
	local seed_sheet = prompts.lesson_seed_prompt(
		{ name = "W", root = "D:/ws", data_dir = "D:/data/ws1", writer_path = "D:/plugin/tools/wb.mjs", template = lesson_template.resolve({ selected = "sheet" }) },
		"D:/data/ws1/rules/contract.md",
		{ id = "c1-l2", no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"CTX",
		"learning-records/c1"
	)
	truthy(
		string.find(
			seed_sheet,
			'lesson build --lesson-id "c1-l2" --input "D:/ws/.workbench/lesson-c1-l2.draft.md" --template "sheet"',
			1,
			true
		) ~= nil
	)
	eq(string.find(seed_sheet, "--theme", 1, true), nil)
	truthy(string.find(seed, "D:/ws/.workbench/lesson-c1-l2.input.html", 1, true) ~= nil)
	truthy(
		string.find(
			seed,
			'node "D:/plugin/tools/wb.mjs" lesson prepare --lesson-id "c1-l2"',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			seed,
			'node "D:/plugin/tools/wb.mjs" record publish --dir "learning-records/c1" --input "D:/ws/.workbench/record-c1.input.md"',
			1,
			true
		) ~= nil
	)
	local collection = {
		schemaVersion = 2,
		currentId = "c1",
		curricula = {
			{ id = "c1", name = "第 1 期", intent = "学基础", resources = { "docs/a.md" }, modules = { { title = "M", lessons = { { no = 1, title = "一", status = "done" } } } } },
			{ id = "c2", name = "第 2 期", intent = "学进阶", resources = {}, modules = {} },
		},
	}
	local cur = prompts.curriculum_prompt(ws, "D:/data/ws1/rules/contract.md", {
		draft_path = "D:/data/ws1/.workbench/curriculum.draft.json",
		target_id = "c1",
		name = "第 1 期",
		intent = "学基础",
		resources = { "docs/a.md" },
		request = "",
		collection = collection,
	})
	truthy(string.find(cur, "D:/data/ws1/.workbench/curriculum.draft.json", 1, true) ~= nil)
	truthy(string.find(cur, 'mode:"adjust"', 1, true) ~= nil)
	truthy(string.find(cur, "第 1 期", 1, true) ~= nil)
	local rewrite = prompts.lesson_rewrite_prompt(
		ws,
		"D:/data/ws1/rules/contract.md",
		{ id = "c1-l2", no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"CTX",
		"learning-records/c1"
	)
	truthy(string.find(rewrite, "先不要覆盖文件", 1, true) ~= nil)
	truthy(string.find(rewrite, "重写草稿并重建同一个课程文件", 1, true) ~= nil)
	truthy(string.find(rewrite, "/skill:answer-me-with-html", 1, true) ~= nil)
	eq(select(2, string.gsub(rewrite, "/skill:answer%-me%-with%-html", "")), 1)
	truthy(string.find(rewrite, "整份覆盖", 1, true) == nil)
	truthy(string.find(rewrite, "lesson build --lesson-id", 1, true) ~= nil)
	truthy(string.find(rewrite, "lesson publish --lesson-id", 1, true) ~= nil)
	truthy(
		string.find(
			rewrite,
			'lesson publish --lesson-id "c1-l2" --input "D:/ws/.workbench/lesson-c1-l2.input.html" --strict',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			rewrite,
			'lesson check --input "D:/ws/.workbench/lesson-c1-l2.input.html" --lesson-id "c1-l2" --strict',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			rewrite,
			'node "D:/plugin/tools/wb.mjs" lesson prepare --lesson-id "c1-l2"',
			1,
			true
		) ~= nil
	)
	local adjust = prompts.lesson_adjust_prompt(
		ws,
		"D:/data/ws1/rules/contract.md",
		{ id = "c1-l2", no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"CTX",
		"learning-records/c1"
	)
	truthy(string.find(adjust, "不是整节重写", 1, true) ~= nil)
	truthy(string.find(adjust, "越界写入会被拒绝或还原", 1, true) ~= nil)
	truthy(string.find(adjust, "lesson build --lesson-id", 1, true) ~= nil)
	truthy(string.find(adjust, "lesson publish --lesson-id", 1, true) ~= nil)
	truthy(string.find(adjust, "按输出 format 分支", 1, true) ~= nil)
	truthy(string.find(adjust, "format 为 draft", 1, true) ~= nil)
	truthy(string.find(adjust, "format 为 html", 1, true) ~= nil)
	truthy(
		string.find(
			adjust,
			'lesson build --lesson-id "c1-l2" --input "D:/ws/.workbench/lesson-c1-l2.draft.md" --template "doc"',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			adjust,
			'lesson check --input "D:/ws/.workbench/lesson-c1-l2.input.html" --lesson-id "c1-l2" --strict',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			adjust,
			'lesson check --input "D:/ws/.workbench/lesson-c1-l2.input.html" --lesson-id "c1-l2"',
			1,
			true
		) ~= nil
	)
	truthy(
		string.find(
			adjust,
			'lesson publish --lesson-id "c1-l2" --input "D:/ws/.workbench/lesson-c1-l2.input.html"',
			1,
			true
		) ~= nil
	)
	truthy(string.find(adjust, "D:/ws/.workbench/lesson-c1-l2.draft.md", 1, true) ~= nil)
	truthy(string.find(adjust, "不得手写完整 HTML", 1, true) ~= nil or string.find(adjust, "不要手写完整 HTML", 1, true) ~= nil)
	truthy(string.find(adjust, "/skill:answer-me-with-html", 1, true) ~= nil)
	eq(select(2, string.gsub(adjust, "/skill:answer%-me%-with%-html", "")), 1)
	truthy(
		string.find(
			adjust,
			'node "D:/plugin/tools/wb.mjs" lesson prepare --lesson-id "c1-l2"',
			1,
			true
		) ~= nil
	)
	local renewed = prompts.renew_prompt(
		ws,
		"D:/data/ws1/rules/contract.md",
		{ id = "c1-l2", no = 2, title = "二", objective = "o", minutes = 20 },
		"lessons/0002-x.html",
		"上次结论",
		"CTX",
		"learning-records/c1"
	)
	truthy(string.find(renewed, "/skill:answer-me-with-html", 1, true) ~= nil)
	eq(select(2, string.gsub(renewed, "/skill:answer%-me%-with%-html", "")), 1)
end)

check("prompts: curriculum history, new and rewrite prompts, context packet", function()
	local ws = { name = "W", root = "D:/ws", data_dir = "D:/data/ws1", writer_path = "D:/plugin/tools/wb.mjs" }
	local collection = {
		schemaVersion = 2,
		currentId = "c1",
		curricula = {
			{ id = "c1", name = "第 1 期", intent = "学基础", resources = { "docs/a.md" }, modules = { { title = "M", lessons = { { no = 1, title = "一", status = "done" } } } } },
			{ id = "c2", name = "第 2 期", intent = "学进阶", resources = {}, modules = { { title = "N", lessons = { { no = 1, title = "二", status = "planned" } } } } },
		},
	}
	local history = prompts.curriculum_history(collection)
	truthy(string.find(history, "第 1 期", 1, true) ~= nil)
	truthy(string.find(history, "[当前]", 1, true) ~= nil)
	truthy(string.find(history, "[历史]", 1, true) ~= nil)
	truthy(string.find(history, "学基础", 1, true) ~= nil)
	truthy(string.find(history, "覆盖资料：docs/a.md", 1, true) ~= nil)
	truthy(string.find(history, "进度 1/1", 1, true) ~= nil)
	local new_prompt = prompts.curriculum_new_prompt(ws, "D:/data/ws1/rules/contract.md", {
		draft_path = "D:/data/ws1/.workbench/curriculum.draft.json",
		target_id = "c2",
		name = "第 2 期",
		intent = "学进阶",
		resources_selected = { "docs/new-a.md" },
		request = "多用示例",
		collection = collection,
		candidate_resources = { "docs/new-a.md", "docs/new-b.md" },
		uncovered_resources = { "docs/new-a.md", "docs/new-b.md" },
	})
	truthy(string.find(new_prompt, "D:/data/ws1/.workbench/curriculum.draft.json", 1, true) ~= nil)
	truthy(string.find(new_prompt, '"targetId":"c2"', 1, true) ~= nil)
	truthy(string.find(new_prompt, "node \"D:/plugin/tools/wb.mjs\" curriculum draft", 1, true) ~= nil)
	truthy(string.find(new_prompt, "D:/data/ws1/.workbench/curriculum.draft.input.json", 1, true) ~= nil)
	truthy(string.find(new_prompt, "第 1 期", 1, true) ~= nil)
	truthy(string.find(new_prompt, "docs/new-b.md", 1, true) ~= nil)
	truthy(string.find(new_prompt, "对齐", 1, true) ~= nil)
	truthy(string.find(new_prompt, "确认", 1, true) ~= nil)
	local truncated_new = prompts.curriculum_new_prompt(ws, "D:/data/ws1/rules/contract.md", {
		draft_path = "D:/data/ws1/.workbench/curriculum.draft.json",
		target_id = "c2",
		name = "第 2 期",
		intent = "学进阶",
		resources_selected = {},
		request = "",
		collection = collection,
		candidate_resources = { "docs/new-a.md" },
		candidate_truncated = true,
		uncovered_resources = { "docs/new-a.md" },
	})
	truthy(string.find(truncated_new, "清单已截断", 1, true) ~= nil)
	local empty_intent_new = prompts.curriculum_new_prompt(ws, "D:/data/ws1/rules/contract.md", {
		draft_path = "D:/data/ws1/.workbench/curriculum.draft.json",
		target_id = "c2",
		name = "第 2 期",
		intent = "",
		resources_selected = {},
		request = "",
		collection = collection,
		candidate_resources = {},
		uncovered_resources = {},
	})
	truthy(string.find(empty_intent_new, "路线说明为空", 1, true) ~= nil)
	truthy(string.find(empty_intent_new, "不可跳过", 1, true) ~= nil)
	eq(string.find(empty_intent_new, "grill-me", 1, true), nil)
	eq(string.find(empty_intent_new, "mattpocock", 1, true), nil)
	truthy(string.find(empty_intent_new, "每次只问一个具体问题并给出选项", 1, true) ~= nil)
	truthy(string.find(empty_intent_new, "不设固定问题数量上限", 1, true) ~= nil)
	eq(string.find(empty_intent_new, "最多 3 个", 1, true), nil)
	local rewrite_prompt = prompts.curriculum_rewrite_prompt(ws, "D:/data/ws1/rules/contract.md", {
		draft_path = "D:/data/ws1/.workbench/curriculum.draft.json",
		current_id = "c1",
		name = "第 1 期",
		intent = "学基础",
		resources = { "docs/a.md" },
		resources_selected = {},
		request = "",
		collection = collection,
		candidate_resources = { "docs/new-a.md" },
		uncovered_resources = { "docs/new-a.md" },
	})
	truthy(string.find(rewrite_prompt, "restart:true", 1, true) ~= nil)
	truthy(string.find(rewrite_prompt, "只重置当前课纲", 1, true) ~= nil)
	truthy(string.find(rewrite_prompt, '"targetId":"c1"', 1, true) ~= nil)
	local empty_intent_rewrite = prompts.curriculum_rewrite_prompt(ws, "D:/data/ws1/rules/contract.md", {
		draft_path = "D:/data/ws1/.workbench/curriculum.draft.json",
		current_id = "c1",
		name = "第 1 期",
		intent = "",
		resources = { "docs/a.md" },
		resources_selected = {},
		request = "",
		collection = collection,
		candidate_resources = {},
		candidate_truncated = true,
		uncovered_resources = {},
	})
	eq(string.find(empty_intent_rewrite, "skill://grill-me", 1, true), nil)
	truthy(string.find(empty_intent_rewrite, "每次只问一个具体问题并给出选项", 1, true) ~= nil)
	eq(string.find(empty_intent_rewrite, "最多 3 个", 1, true), nil)
	truthy(string.find(empty_intent_rewrite, "清单已截断", 1, true) ~= nil)
	local empty_intent_adjust = prompts.curriculum_prompt(ws, "D:/data/ws1/rules/contract.md", {
		draft_path = "D:/data/ws1/.workbench/curriculum.draft.json",
		target_id = "c1",
		name = "第 1 期",
		intent = "",
		resources = { "docs/a.md" },
		request = "",
		collection = collection,
	})
	eq(string.find(empty_intent_adjust, "skill://grill-me", 1, true), nil)
	eq(string.find(empty_intent_adjust, "最多 3 个", 1, true), nil)
	truthy(string.find(empty_intent_adjust, "不可跳过", 1, true) ~= nil)
	truthy(string.find(empty_intent_adjust, "每次只问一个具体问题并给出选项", 1, true) ~= nil)
	local packet = prompts.build_context_packet({
		workspace = { name = "W", root = "D:/ws", mission = "# Mission: T" },
		curriculum = {
			id = "c1",
			name = "第 1 期",
			intent = "学基础",
			modules = { { title = "M", lessons = { { no = 1, title = "一", status = "done" } } } },
		},
		curricula = collection.curricula,
		current_curriculum_id = "c1",
		lesson = { no = 1, title = "一", objective = "o", minutes = 20 },
		records = { { title = "记录", excerpt = "e", curriculumId = "c2" } },
	})
	truthy(string.find(packet, "当前课纲：第 1 期", 1, true) ~= nil)
	truthy(string.find(packet, "第 1 期：学基础", 1, true) ~= nil)
	truthy(string.find(packet, "【其他课纲】", 1, true) ~= nil)
	truthy(string.find(packet, "第 2 期", 1, true) ~= nil)
	truthy(string.find(packet, "记录（课纲：第 2 期）", 1, true) ~= nil)
	local seed_with_dir = prompts.lesson_seed_prompt(
		ws,
		"D:/data/ws1/rules/contract.md",
		{ id = "c2-l1", no = 1, title = "一", objective = "o", minutes = 20 },
		"lessons/c2-0001-x.html",
		"CTX",
		"learning-records/c2"
	)
	truthy(string.find(seed_with_dir, "learning-records/c2/", 1, true) ~= nil)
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
		linkMap = { ["lessons/b.html"] = "file:///D:/ws/.workbench/views/lesson_b.html" },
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
	local built_html = '<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'sha256-abc=\'; style-src \'unsafe-inline\'; base-uri \'none\'"><title>T</title></head><body><h1>T</h1><script>window.__WB_LESSONS__={blocks:[]};</script></body></html>'
	local out_built = view_html.build(built_html, {
		wsId = "ws_1",
		lessonId = "l1",
		rel = "lessons/0001-a.html",
		baseUrl = "file:///D:/ws/lessons/0001-a.html",
		bridge = "console.log('bridge'); // </script>",
	})
	eq(select(2, string.gsub(out_built, "Content%-Security%-Policy", "")), 1)
	eq(select(2, string.gsub(out_built, '<meta http%-equiv="Content%-Security%-Policy"', "")), 1)
	truthy(string.find(out_built, "script-src 'unsafe-inline' file:", 1, true) ~= nil)
	truthy(string.find(out_built, "img-src file: data:", 1, true) ~= nil)
	eq(string.find(out_built, "img-src file: http:", 1, true), nil)
	eq(string.find(out_built, "base-uri 'none'", 1, true), nil)
	eq(string.find(out_built, "sha256-abc=", 1, true), nil)
	truthy(string.find(out_built, "window.__LEARN__=", 1, true) ~= nil)
	truthy(string.find(out_built, "window.__WB_LESSONS__={blocks:[]};", 1, true) ~= nil)
	-- JSON payload must not contain a raw closing script tag.
	local payload = string.match(out, "window.__LEARN__=(.-);</script>")
	truthy(payload ~= nil)
	eq(string.find(payload, "</script", 1, true), nil)
	truthy(
		string.find(
			out,
			'"linkMap":{"lessons/b.html":"file:///D:/ws/.workbench/views/lesson_b.html"}',
			1,
			true
		) ~= nil
	)
end)

check("view_links: derives workspace root from view URL and parses open markers", function()
	eq(
		view_links.workspace_root_from_view_url(
			"file:///D:/%E5%AD%A6%E4%B9%A0/bash-tutorial/.workbench/views/lesson_db55f63ffdcd.html"
		),
		"D:/学习/bash-tutorial"
	)
	eq(
		view_links.workspace_root_from_view_url(
			"file:///D:/ws/.workbench/views/lesson_a.html#tlw-open=1&rel=docs%2Fx.md&t=1"
		),
		"D:/ws"
	)
	eq(
		view_links.workspace_root_from_view_url("file:///Users/me/ws/.workbench/views/lesson_x.html"),
		"/Users/me/ws"
	)
	eq(view_links.workspace_root_from_view_url("file:///D:/ws/lessons/a.html"), nil)
	eq(view_links.workspace_root_from_view_url("https://example.com/a.html"), nil)
	local marker = view_links.parse_open_hash("tlw-open=1&rel=docs%2Fexpansion.md&line=12&t=99")
	truthy(marker ~= nil)
	eq(marker.rel, "docs/expansion.md")
	eq(marker.line, 12)
	local encoded = view_links.parse_open_hash("tlw-open=1&rel=docs%2F%E5%8F%82%E8%80%83.md&t=1")
	truthy(encoded ~= nil)
	eq(encoded.rel, "docs/参考.md")
	eq(view_links.parse_open_hash("other=1"), nil)
	local route = view_links.parse_route_url("tern-learn-workbench://annotate?lesson=l1&quote=a%20b")
	eq(route ~= nil, true)
	eq(route.action, "annotate")
	eq(route.query.lesson, "l1")
	eq(route.query.quote, "a b")
	local empty_query = view_links.parse_route_url("tern-learn-workbench://open")
	eq(empty_query ~= nil, true)
	eq(empty_query.action, "open")
	eq(next(empty_query.query), nil)
	eq(view_links.parse_route_url("https://example.com/annotate"), nil)
	eq(view_links.parse_route_url(""), nil)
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

local function memory_io(files: { [string]: string }): any
	local function is_dir(abs: string): boolean
		local prefix = abs .. "/"
		for key, _ in pairs(files) do
			if string.sub(key, 1, #prefix) == prefix then
				return true
			end
		end
		return false
	end
	local function exists(abs: string): boolean
		return files[abs] ~= nil or is_dir(abs)
	end
	return {
		exists = exists,
		is_dir = is_dir,
		walk_files = function(root: string, opts: any?): { { rel: string, abs: string } }
			local out: { { rel: string, abs: string } } = {}
			local prefix = root .. "/"
			for key, _ in pairs(files) do
				if string.sub(key, 1, #prefix) == prefix then
					table.insert(out, { rel = string.sub(key, #prefix + 1), abs = key })
				end
			end
			table.sort(out, function(a, b)
				return a.rel < b.rel
			end)
			local max_files = if type(opts) == "table" and type(opts.max) == "number" then opts.max else 1000
			while #out > max_files do
				table.remove(out)
			end
			return out
		end,
		read_text = function(abs: string, _max: number?): (string?, string?)
			local content = files[abs]
			if content == nil then
				return nil, "not_found"
			end
			return content, nil
		end,
		write_text = function(abs: string, content: string): (boolean, string?)
			files[abs] = content
			return true, nil
		end,
		remove = function(abs: string): boolean
			if files[abs] == nil then
				return false
			end
			files[abs] = nil
			return true
		end,
	}
end

check("snapshot: capture and restore through io adapter", function()
	local files: { [string]: string } = {
		["D:/ws/lessons/0001-a.html"] = "own",
		["D:/ws/lessons/0002-b.html"] = "other",
		["D:/ws/MISSION.md"] = "mission",
		["D:/ws/.workbench/context/ctx.md"] = "ctx",
		["D:/ws/.workbench/curriculum.draft.json"] = "draft",
	}
	local io = memory_io(files)
	local scope = { root = "D:/ws", state_dir = "D:/ws/.workbench", kind = "lesson", target = "lessons/0001-a.html" }
	local saved = snapshot.capture(scope, io)
	eq(saved.files["MISSION.md"], "mission")
	eq(saved.files["lessons/0002-b.html"], "other")
	eq(saved.files["@state/context/ctx.md"], "ctx")
	eq(saved.files["@state/curriculum.draft.json"], "draft")
	eq(saved.files["lessons/0001-a.html"], nil)
	local saved_missing: any = saved.missing
	eq(saved_missing["CURRICULUM.md"], true)
	local saved_dirs: any = saved.dirs
	local listed: { [string]: boolean } = {}
	for _, rel in saved_dirs["lessons"] do
		listed[rel] = true
	end
	eq(listed["lessons/0001-a.html"], nil)
	eq(listed["lessons/0002-b.html"], true)
	files["D:/ws/MISSION.md"] = "changed mission"
	files["D:/ws/lessons/0002-b.html"] = nil
	files["D:/ws/lessons/0003-new.html"] = "new lesson"
	files["D:/ws/.workbench/context/ctx.md"] = "changed ctx"
	files["D:/ws/.workbench/context/new.md"] = "new ctx"
	files["D:/ws/CURRICULUM.md"] = "new doc"
	files["D:/ws/lessons/0001-a.html"] = "own changed"
	local result = snapshot.restore(saved, scope, io)
	eq(result.failed, 0)
	eq(#result.warnings, 0)
	eq(files["D:/ws/MISSION.md"], "mission")
	eq(files["D:/ws/lessons/0002-b.html"], "other")
	eq(files["D:/ws/.workbench/context/ctx.md"], "ctx")
	eq(files["D:/ws/lessons/0003-new.html"], nil)
	eq(files["D:/ws/.workbench/context/new.md"], nil)
	eq(files["D:/ws/CURRICULUM.md"], nil)
	eq(files["D:/ws/lessons/0001-a.html"], "own changed")
	local main_files: { [string]: string } = {
		["D:/ws/.workbench/context/ctx.md"] = "ctx",
		["D:/ws/CURRICULUM.md"] = "doc",
	}
	local main_saved = snapshot.capture(
		{ root = "D:/ws", state_dir = "D:/ws/.workbench", kind = "main", target = "" },
		memory_io(main_files)
	)
	eq(main_saved.files["@state/context/ctx.md"], nil)
	local main_dirs: any = main_saved.dirs
	eq(main_dirs["@state/context"], nil)
	eq(main_saved.files["CURRICULUM.md"], "doc")
end)

check("command_registry: preconditions and confirm command payload", function()
	local registry = command_registry.new()
	command_registry.register(registry, "snap", {
		run = function(_ctx: any): ()
			return
		end,
	})
	command_registry.register(registry, "nosnap", {
		needs_snapshot = false,
		run = function(_ctx: any): ()
			return
		end,
	})
	command_registry.register(registry, "idle", {
		needs_idle = true,
		run = function(_ctx: any): ()
			return
		end,
	})
	local snap = command_registry.get(registry, "snap")
	truthy(snap ~= nil)
	eq(command_registry.get(registry, "missing"), nil)
	eq(command_registry.precondition(snap :: any, false, function()
		return false
	end), "needs_snapshot")
	eq(command_registry.precondition(snap :: any, true, function()
		return false
	end), nil)
	local busy_calls = 0
	local idle = command_registry.get(registry, "idle")
	eq(command_registry.precondition(idle :: any, true, function()
		busy_calls += 1
		return true
	end), "busy")
	eq(busy_calls, 1)
	eq(command_registry.precondition(idle :: any, true, function()
		return false
	end), nil)
	eq(command_registry.precondition(command_registry.get(registry, "nosnap") :: any, false, function()
		return false
	end), nil)
	local payload = command_registry.confirm_payload({
		title = "T",
		body = "B",
		confirm_label = "OK",
		danger = true,
		act = "snap",
		value = "v",
	})
	eq(payload.command.act, "snap")
	eq(payload.command.value, "v")
	eq(payload.danger, true)
	local target, act, value = command_registry.confirm_target(registry, { kind = "confirm", data = payload })
	eq(target, snap)
	eq(act, "snap")
	eq(value, "v")
	local missing, mact, mvalue = command_registry.confirm_target(registry, {
		kind = "confirm",
		data = { command = { act = "missing", value = "" } },
	})
	eq(missing, nil)
	eq(mact, "missing")
	eq(mvalue, "")
	local empty_target, empty_act = command_registry.confirm_target(registry, { kind = "confirm", data = {} })
	eq(empty_target, nil)
	eq(empty_act, "")
	local nil_target, nil_act = command_registry.confirm_target(registry, nil)
	eq(nil_target, nil)
	eq(nil_act, "")
	command_registry.register(registry, "go_clean", {
		primary_of = "clean",
		run = function(_ctx: any): ()
			return
		end,
	})
	command_registry.register(registry, "go_checked", {
		primary_of = "checked",
		primary_check = function(state: any): boolean
			return state.ready == true
		end,
		run = function(_ctx: any): ()
			return
		end,
	})
	eq(command_registry.overlay_primary(registry, { overlay = { kind = "clean" } }), "go_clean")
	eq(command_registry.overlay_primary(registry, { overlay = { kind = "unknown" } }), nil)
	eq(command_registry.overlay_primary(registry, {}), nil)
	eq(command_registry.overlay_primary(registry, { overlay = { kind = "checked" }, ready = false }), nil)
	eq(command_registry.overlay_primary(registry, { overlay = { kind = "checked" }, ready = true }), "go_checked")
end)

check("overlay_form: owns field keys, defaults and editing", function()
	local form = overlay_form.new({
		title = { text = "旧标题", multi = false, placeholder = "标题" },
		body = { text = "第一行", multi = true },
	}, "title")
	eq(overlay_form.id("title"), "layer.ov.title")
	eq(form.focus, "layer.ov.title")
	local title = overlay_form.ensure(form, "title")
	eq(title.text, "旧标题")
	eq(title.cursor, 3)
	eq(title.multi, false)
	eq(title.placeholder, "标题")
	local body = overlay_form.ensure(form, "body")
	eq(body.multi, true)
	overlay_form.set_text(form, "title", "新标题")
	eq(overlay_form.text(form, "title"), "新标题")
	eq(overlay_form.ensure(form, "title").cursor, 3)
	overlay_form.focus_id(form, "body")
	eq(form.focus, "layer.ov.body")
	eq(overlay_form.handle_key(form, { name = "paste", text = "!" }), true)
	eq(overlay_form.text(form, "body"), "第一行!")
	eq(overlay_form.handle_key(form, { name = "enter" }), true)
	eq(overlay_form.text(form, "body"), "第一行!\n")
	eq(overlay_form.focus_by_id(form, "layer.ov.title"), true)
	eq(form.focus, "layer.ov.title")
	eq(overlay_form.focus_by_id(form, "layer.ov.missing"), false)
	local props = overlay_form.props(form, "title")
	eq(props.key, "title")
	eq(props.text, "新标题")
	eq(props.cursor, 3)
	eq(props.multi, false)
	overlay_form.clear_focus(form)
	eq(form.focus, nil)
	eq(overlay_form.handle_key(form, { name = "paste", text = "x" }), false)
end)

check("agent_resolver: reuse, start, legacy split and failure paths", function()
	local function make_env(cfg: any): (any, any)
		local state = { focused = cfg.focused, focused_calls = {}, registered = {}, split_args = nil, started = 0 }
		local env = {
			feature_agents = cfg.feature_agents == true,
			find_existing = function(_sid: string): number?
				return cfg.existing
			end,
			pane_exists = function(pane: number): boolean
				return cfg.panes ~= nil and cfg.panes[pane] == true
			end,
			focused = function(): number?
				return state.focused
			end,
			start_agents = function(_root: string, _sid: string): number?
				state.started += 1
				return cfg.start_result
			end,
			split = function(target: number, _root: string, _sid: string, focus: boolean): (number?, string?)
				state.split_args = { target = target, focus = focus }
				return cfg.split_pane, cfg.split_error
			end,
			focus = function(pane: number): ()
				table.insert(state.focused_calls, pane)
			end,
			register = function(pane: number, reused: boolean): ()
				table.insert(state.registered, { pane = pane, reused = reused })
			end,
		}
		return env, state
	end
	local env = make_env({ panes = { [1] = true } })
	eq(agent_resolver.resolve(env, { root = "D:/ws", session_id = "bad id" }, {}).error, "invalid_session")
	eq(agent_resolver.resolve(env, { root = "", session_id = "abcd-1234" }, {}).error, "missing_root")
	eq(
		agent_resolver.resolve(env, { root = "D:/ws", session_id = "abcd-1234" }, {
			precheck = function(): string?
				return "empty_prompt"
			end,
		}).error,
		"empty_prompt"
	)
	local prechecked = false
	local env_order = make_env({})
	eq(
		agent_resolver.resolve(env_order, { root = "", session_id = "abcd-1234" }, {
			precheck = function(): string?
				prechecked = true
				return "x"
			end,
		}).error,
		"missing_root"
	)
	eq(prechecked, false)

	local env2, st2 = make_env({ feature_agents = true, existing = 7, panes = { [7] = true } })
	local reused = agent_resolver.resolve(env2, { root = "D:/ws", session_id = "abcd-1234" }, { panel_pane = 1 })
	eq(reused.error, nil)
	eq(reused.pane, 7)
	eq(reused.reused, true)
	eq(st2.registered[1].pane, 7)
	eq(st2.registered[1].reused, true)

	local env3, st3 = make_env({ feature_agents = true, start_result = 9, panes = { [1] = true } })
	local started = agent_resolver.resolve(env3, { root = "D:/ws", session_id = "abcd-1234" }, { panel_pane = 1 })
	eq(started.error, nil)
	eq(started.pane, 9)
	eq(started.reused, false)
	eq(st3.started, 1)
	eq(st3.registered[1].pane, 9)
	eq(st3.registered[1].reused, false)

	local env4 = make_env({ feature_agents = true, panes = { [1] = true } })
	eq(agent_resolver.resolve(env4, { root = "D:/ws", session_id = "abcd-1234" }, { panel_pane = 1 }).error, "agent_start_failed")

	local env5, st5 = make_env({ feature_agents = false, split_pane = 5, panes = { [1] = true }, focused = 1 })
	local split = agent_resolver.resolve(env5, { root = "D:/ws", session_id = "abcd-1234" }, { panel_pane = 1, focus = false })
	eq(split.error, nil)
	eq(split.pane, 5)
	eq(st5.split_args.target, 1)
	eq(st5.split_args.focus, false)
	eq(st5.focused_calls[1], 1)
	eq(st5.registered[1].pane, 5)

	local env6 = make_env({ feature_agents = false, panes = {} })
	eq(agent_resolver.resolve(env6, { root = "D:/ws", session_id = "abcd-1234" }, { panel_pane = 1 }).error, "no_pane_to_split")

	local env7 = make_env({
		feature_agents = false,
		split_error = "split_returned_no_pane",
		panes = { [1] = true },
	})
	eq(
		agent_resolver.resolve(env7, { root = "D:/ws", session_id = "abcd-1234" }, { panel_pane = 1, focus = true }).error,
		"split_returned_no_pane"
	)
end)

check("agent_resolver: ask outcomes, session files and tracked panes", function()
	local ask = agent_resolver.ask_outcome
	eq(ask({ status = "accepted" }), "delivered")
	eq(ask({ status = "queued" }), "delivered")
	eq(ask({ status = "busy" }), "retry")
	eq(ask({ status = "exited" }), "exited")
	eq(ask({ status = "other" }), "failed")
	eq(ask(nil), "failed")
	eq(agent_resolver.prompt_step("delivered", 0, 12), "done")
	eq(agent_resolver.prompt_step("exited", 0, 12), "exited")
	eq(agent_resolver.prompt_step("retry", 0, 12), "retry")
	eq(agent_resolver.prompt_step("failed", 11, 12), "retry")
	eq(agent_resolver.prompt_step("retry", 12, 12), "give_up")
	eq(agent_resolver.prompt_step("failed", 12, 12), "give_up")

	local sid = "01a24e24-7e8d-73e7-a978-4fb7561a4e2f"
	local file = "C:/Users/me/.omp/agent/sessions/--D----/2026-12-07T01-35-44-269Z_" .. sid .. ".jsonl"
	eq(agent_resolver.session_file_matches(file, sid), true)
	eq(agent_resolver.session_file_matches("/sessions/" .. sid .. ".jsonl", sid), true)
	eq(agent_resolver.session_file_matches("C:\\sessions\\session-" .. sid .. ".jsonl", sid), true)
	eq(agent_resolver.session_file_matches("C:/sessions/" .. sid .. ".jsonl.bak", sid), false)
	eq(agent_resolver.session_file_matches("C:/sessions/prefix" .. sid .. ".jsonl", sid), false)
	eq(agent_resolver.session_file_matches("C:/sessions/x" .. string.sub(sid, 2) .. ".jsonl", sid), false)
	eq(agent_resolver.session_file_matches("", sid), false)
	eq(agent_resolver.session_file_matches(nil, sid), false)

	local by_command = { pane = 3, command = "omp --session-id " .. sid, state = "idle", pid = 55 }
	local by_file = { pane = 4, command = "omp", omp_session_file = file, state = "working", pid = 100 }
	eq(agent_resolver.matches_session(by_command, sid), true)
	eq(agent_resolver.matches_session(by_file, sid), true)
	eq(agent_resolver.matches_session({ pane = 5, command = "omp --session-id other", state = "idle" }, sid), false)
	eq(agent_resolver.matches_session({ pane = 6, command = "omp --session-id " .. sid, state = "exited" }, sid), false)
	eq(agent_resolver.matches_session(nil, sid), false)
	eq(agent_resolver.matches_session(by_file, ""), false)

	eq(agent_resolver.matches_track(by_file, { sessionId = sid, pid = 100, sessionFile = file }, sid), true)
	eq(agent_resolver.matches_track(by_command, { sessionId = sid, pid = 55 }, sid), true)
	eq(agent_resolver.matches_track(by_command, { sessionId = sid, pid = 56 }, sid), false)
	eq(agent_resolver.matches_track(by_file, { sessionId = sid, pid = 100, sessionFile = "C:/sessions/other.jsonl" }, sid), false)
	eq(agent_resolver.matches_track({ state = "working", pid = 7 }, { sessionId = sid }, sid), true)
	eq(agent_resolver.matches_track({ command = "omp", omp_session_file = "C:/sessions/x_other.jsonl", state = "idle" }, { sessionId = sid }, sid), false)
	eq(agent_resolver.matches_track(by_file, { sessionId = "other" }, sid), false)
	eq(agent_resolver.matches_track({ command = "omp --session-id " .. sid, state = "exited", pid = 100 }, { sessionId = sid, pid = 100 }, sid), false)
	eq(agent_resolver.matches_track(nil, { sessionId = sid }, sid), false)

	local synced = { sessionId = sid, pid = 100, sessionFile = file }
	local other_agent = { command = "omp --session-id other", omp_session_file = "C:/sessions/x_other.jsonl", state = "working", pid = 200 }
	eq(agent_resolver.update_track_identity(synced, other_agent, sid), false)
	eq(synced.pid, 100)
	eq(synced.sessionFile, file)
	eq(agent_resolver.update_track_identity(synced, by_file, sid), false)
	local resumed = { command = "omp --session-id " .. sid, state = "working", pid = 300 }
	eq(agent_resolver.update_track_identity(synced, resumed, sid), true)
	eq(synced.pid, 300)
	eq(synced.sessionFile, file)
	eq(agent_resolver.update_track_identity(synced, resumed, sid), false)
	eq(agent_resolver.update_track_identity(synced, other_agent, ""), false)
	eq(agent_resolver.update_track_identity(nil, by_file, sid), false)
end)

check("state_io: checked read recovers from backup and preserves corrupt primary", function()
	local files: { [string]: string } = {}
	local io = {
		exists = function(abs: string): boolean
			return files[abs] ~= nil
		end,
		mkdir = function(_abs: string): ()
			return
		end,
		read_text = function(abs: string, max: number?): (string?, string?)
			local content = files[abs]
			if content == nil then
				return nil, "not_found"
			end
			if max and #content > max then
				return nil, "too_large"
			end
			return content, nil
		end,
		write_text = function(abs: string, content: string): (boolean, string?)
			files[abs] = content
			return true, nil
		end,
		encode = function(value: any, _pretty: boolean?): string
			return tostring(value)
		end,
		decode = function(raw: string): any
			local text = string.gsub(tostring(raw), "\n$", "")
			if text == "broken" then
				error("invalid")
			end
			return text
		end,
	}
	local value, err, missing, recovered = state_io.read_json_checked(io, "D:/s/a.json", 100)
	eq(value, nil)
	eq(err, nil)
	eq(missing, true)
	eq(recovered, false)
	files["D:/s/a.json"] = "broken"
	local corrupt_value, corrupt_err, corrupt_missing, corrupt_recovered = state_io.read_json_checked(io, "D:/s/a.json", 100)
	eq(corrupt_value, nil)
	eq(corrupt_err, "invalid_json")
	eq(corrupt_missing, false)
	eq(corrupt_recovered, false)
	files["D:/s/a.json.bak"] = "backup\n"
	local bak_value, bak_err, bak_missing, bak_recovered = state_io.read_json_checked(io, "D:/s/a.json", 100)
	eq(bak_value, "backup")
	eq(bak_err, nil)
	eq(bak_missing, false)
	eq(bak_recovered, true)
	local ok = state_io.write_json(io, "D:/s/a.json", "fresh", 100)
	eq(ok, true)
	eq(files["D:/s/a.json"], "fresh\n")
	eq(files["D:/s/a.json.bak"], "backup\n")
	eq(files["D:/s/a.json.corrupt"], "broken")
	ok = state_io.write_json(io, "D:/s/a.json", "next", 100)
	eq(ok, true)
	eq(files["D:/s/a.json"], "next\n")
	eq(files["D:/s/a.json.bak"], "fresh\n")
	local wrote, werr = state_io.write_json(io, "D:/s/a.json", "0123456789", 5)
	eq(wrote, false)
	eq(werr, "too_large")
end)

check("snapshot: capture enforces single-file and total limits", function()
	local oversize_files: { [string]: string } = {
		["D:/ws/MISSION.md"] = string.rep("x", snapshot.MAX_FILE + 1),
	}
	local oversize = snapshot.capture(
		{ root = "D:/ws", state_dir = "D:/ws/.workbench", kind = "lesson", target = "lessons/0001-a.html" },
		memory_io(oversize_files)
	)
	eq(oversize.files["MISSION.md"], nil)
	eq(#(oversize.warnings or {}), 1)
	local chunk = string.rep("y", snapshot.MAX_FILE)
	local total_files: { [string]: string } = {
		["D:/ws/MISSION.md"] = chunk,
		["D:/ws/RESOURCES.md"] = chunk,
		["D:/ws/GLOSSARY.md"] = chunk,
		["D:/ws/NOTES.md"] = chunk,
		["D:/ws/CURRICULUM.md"] = chunk,
	}
	local total = snapshot.capture(
		{ root = "D:/ws", state_dir = "D:/ws/.workbench", kind = "lesson", target = "lessons/0001-a.html" },
		memory_io(total_files)
	)
	eq(total.files["MISSION.md"], chunk)
	eq(total.files["RESOURCES.md"], chunk)
	eq(total.files["GLOSSARY.md"], chunk)
	eq(total.files["NOTES.md"], chunk)
	eq(total.files["CURRICULUM.md"], nil)
	eq(#(total.warnings or {}), 1)
end)

check("snapshot: restore counts failed deletes", function()
	local files: { [string]: string } = {
		["D:/ws/lessons/0001-a.html"] = "own",
		["D:/ws/lessons/0002-b.html"] = "other",
	}
	local scope = { root = "D:/ws", state_dir = "D:/ws/.workbench", kind = "lesson", target = "lessons/0001-a.html" }
	local saved = snapshot.capture(scope, memory_io(files))
	files["D:/ws/lessons/0003-new.html"] = "new"
	local io = memory_io(files)
	io.remove = function(): boolean
		return false
	end
	local result = snapshot.restore(saved, scope, io)
	eq(result.failed, 1)
	eq(files["D:/ws/lessons/0003-new.html"], "new")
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
	eq(#rows, 8)
	local keys = {}
	local row_by_key = {}
	for _, row in rows do
		keys[row.key] = row.default
		row_by_key[row.key] = row
	end
	eq(keys.lessons, true)
	eq(keys.answers, true)
	eq(keys.docs, false)
	eq(keys.state, false)
	eq(rows[1].key, "lessons")
	eq(rows[8].key, "state")
	eq(row_by_key.state.remove_workspace, true)
	eq(row_by_key.lessons.remove_workspace, false)
	eq(row_by_key.answers.paths[1], "answers")
	local rp = clean.reset_paths()
	eq(#rp > 8, true)
	local has_answers_reset = false
	local has_new_state = true
	local has_legacy_state = false
	for _, p in ipairs(rp) do
		if p == "answers" or p == "@state/answers.json" then
			has_answers_reset = true
		end
		if p == "@state/curricula.json" or p == "@state/curricula.backup.json" or p == "@state/curriculum.pending.json" or p == "@state/curriculum.draft.json" then
			has_legacy_state = true
		end
		if p == "@state/curriculum.json" then
			has_new_state = false
		end
	end
	eq(has_answers_reset, false)
	eq(has_legacy_state, true)
	eq(has_new_state, false)
	local keep = clean.keep_on_reset()
	local has_answers_keep = false
	local has_teacher_keep = false
	local has_theme_keep = false
	local has_notes_keep = false
	local has_assets_keep = false
	local has_course_css_keep = false
	for _, p in ipairs(keep) do
		if p == "answers/" then
			has_answers_keep = true
		end
		if p == "@state/teacher.json" then
			has_teacher_keep = true
		end
		if p == "@state/template.json" then
			has_theme_keep = true
		end
		if p == "@state/notes.json" then
			has_notes_keep = true
		end
		if p == "assets/" then
			has_assets_keep = true
		end
		if p == "assets/course.css" then
			has_course_css_keep = true
		end
	end
	eq(has_answers_keep, true)
	eq(has_teacher_keep, true)
	eq(has_theme_keep, true)
	eq(has_notes_keep, true)
	eq(has_assets_keep, true)
	eq(has_course_css_keep, false)
	eq(#clean.measure(nil), 0)
	eq(#clean.measure({}), 0)
	local measured = clean.measure({ { rel = "lessons", kind = "dir", entries = { { bytes = 10 }, { bytes = 5 } } }, { rel = "MISSION.md", kind = "file", bytes = 7 } })
	eq(measured[1].files, 2)
	eq(measured[1].bytes, 15)
	eq(measured[2].bytes, 7)
end)

check("clean: reset paths and keep set derive from artifact manifest", function()
	local reset_set: { [string]: boolean } = {}
	for _, p in ipairs(clean.reset_paths()) do
		reset_set[p] = true
	end
	local keep_set: { [string]: boolean } = {}
	for _, p in ipairs(clean.keep_on_reset()) do
		keep_set[p] = true
	end
	for _, spec in policy.ARTIFACTS do
		truthy(spec.resetMode == nil or spec.resetMode == "delete" or spec.resetMode == "keep", "resetMode: " .. spec.id)
		if spec.resetMode == "delete" then
			for _, p in policy.artifact_paths(spec.id) do
				eq(reset_set[p], true, "reset path missing: " .. tostring(p))
			end
		end
		if spec.cleanRow then
			local found = false
			for _, row in clean.rows() do
				if row.key == spec.cleanRow then
					found = true
				end
			end
			truthy(found, "clean row missing: " .. spec.cleanRow)
		end
	end
	local reset_seen: { [string]: boolean } = {}
	for _, p in ipairs(clean.reset_paths()) do
		eq(reset_seen[p], nil, "duplicate reset path: " .. p)
		reset_seen[p] = true
		eq(keep_set[p], nil, "path both reset and kept: " .. p)
	end
	local row_by_key = {}
	for _, row in clean.rows() do
		row_by_key[row.key] = row
	end
	eq(row_by_key.state.paths[1], "@state")
	eq(#row_by_key.state.paths, 1)
	for _, p in row_by_key.docs.paths do
		truthy(reset_set[p], "docs path reset: " .. p)
	end
	eq(#clean.clean_keys({ "lessons", "unknown", "state" }), 2)
end)

check("notes: normalize drops paths outside notes/", function()
	local data = notes.normalize({ items = {
		{ id = "n1", title = "越界", status = "ready", path = "../MISSION.md" },
		{ id = "n2", title = "绝对", status = "ready", path = "notes/../x.md" },
		{ id = "n3", title = "正常", status = "ready", path = "notes/ok.md" },
	} })
	eq(data.items[1].path, "")
	eq(data.items[2].path, "")
	eq(data.items[3].path, "notes/ok.md")
end)

check("field: cursor and edits step over surrogate pairs", function()
	local f = field.new("a😀", false)
	eq(f.cursor, 3)
	truthy(field.key(f, { name = "left" }))
	eq(f.cursor, 1)
	truthy(field.key(f, { name = "right" }))
	eq(f.cursor, 3)
	f.cursor = 2
	truthy(field.key(f, { name = "backspace" }))
	eq(f.text, "a")
	eq(f.cursor, 1)
	local g = field.new("a😀", false)
	g.cursor = 2
	truthy(field.key(g, { name = "delete" }))
	eq(g.text, "a")
	eq(g.cursor, 1)
	local h = field.new("a😀", false)
	h.cursor = 2
	truthy(field.key(h, { name = "x", text = "z" }))
	eq(h.text, "az😀")
	eq(h.cursor, 2)
end)

check("domain patches: notes, teacher, templates and workspace meta", function()
	local notes_data = notes.normalize({ items = {
		{ id = "n1", title = "旧", status = "running", path = "notes/a.md", lessonIds = { "l1", "l2" } },
	} })
	local renamed, nerr = notes.apply_patch(notes_data, { op = "rename", id = "n1", title = "新" }, 100)
	eq(nerr, nil)
	eq(renamed.title, "新")
	eq(renamed.updatedAt, 100)
	local _, empty_title = notes.apply_patch(notes_data, { op = "rename", id = "n1", title = "  " }, 100)
	eq(empty_title, "empty_title")
	notes.apply_patch(notes_data, { op = "set_tags", id = "n1", tags = { "a", "a", "b" } }, 101)
	eq(#notes_data.items[1].tags, 2)
	notes.apply_patch(notes_data, { op = "update", id = "n1", status = "done", title = "改" }, 102)
	eq(notes_data.items[1].status, "done")
	eq(notes_data.items[1].title, "改")
	local failed = notes.apply_patch(notes_data, { op = "fail_running" }, 103)
	eq(failed, 0)
	notes.apply_patch(notes_data, { op = "drop_lesson_refs", lesson_ids = { l1 = true } }, 104)
	eq(#notes_data.items[1].lessonIds, 1)
	eq(notes_data.items[1].lessonIds[1], "l2")
	local deleted_path = notes.apply_patch(notes_data, { op = "delete", id = "n1" }, 105)
	eq(deleted_path, "notes/a.md")
	eq(#notes_data.items, 0)
	local _, bad_op = notes.apply_patch(notes_data, { op = "unknown" }, 106)
	eq(bad_op, "invalid_op")
	local restored = notes.apply_patch(notes_data, { op = "replace", data = { items = { { id = "n2", title = "回" } } } }, 107)
	eq(#restored.items, 1)

	local teacher_data = teacher.normalize({ selected = "balanced" })
	local saved, terr = teacher.apply_patch(teacher_data, {
		op = "save",
		name = " ",
		prompt = "p1",
		rand = 0.2,
	}, 200)
	eq(terr, nil)
	eq(saved.custom[1].name, "自定义风格")
	local custom_id = saved.custom[1].id
	teacher.apply_patch(teacher_data, { op = "select", selected = custom_id }, 201)
	eq(teacher_data.selected, custom_id)
	local _, empty_prompt = teacher.apply_patch(teacher_data, { op = "save", name = "x", prompt = " ", rand = 0.3 }, 202)
	eq(empty_prompt, "empty_prompt")
	local _, missing_style = teacher.apply_patch(teacher_data, { op = "save", id = "c_missing", name = "x", prompt = "p" }, 203)
	eq(missing_style, "style_missing")
	local _, empty_select, skip_select = teacher.apply_patch(teacher_data, { op = "select", selected = "missing" }, 204)
	eq(empty_select, nil)
	eq(skip_select, true)
	teacher.apply_patch(teacher_data, { op = "delete", id = custom_id }, 205)
	eq(#teacher_data.custom, 0)
	for i = 1, 12 do
		teacher_data.custom[i] = { id = "c_" .. i, name = "n", prompt = "p" .. i }
	end
	local _, too_many = teacher.apply_patch(teacher_data, { op = "save", name = "n", prompt = "p", rand = 0.4 }, 206)
	eq(too_many, "too_many")

	local templates_data = note_templates.normalize(nil)
	local tsaved, terrs = note_templates.apply_patch(templates_data, {
		op = "save",
		name = " ",
		summary = " ",
		prompt = "tp",
		rand = 0.5,
	}, 300)
	eq(terrs, nil)
	eq(tsaved.custom[1].name, "自定义模板")
	eq(tsaved.custom[1].summary, "自定义笔记模板")
	note_templates.apply_patch(templates_data, { op = "delete", id = tsaved.custom[1].id }, 301)
	eq(#templates_data.custom, 0)
	local _, tmissing = note_templates.apply_patch(templates_data, { op = "save", id = "c_missing", prompt = "x" }, 302)
	eq(tmissing, "template_missing")

	local meta = workspace_meta.default_meta("ws_1")
	local ids = { main = "sid-main", setup = "sid-setup", tutor = "sid-tutor" }
	local next_calls = 0
	local function next_id(kind: string, _key: string): string
		next_calls += 1
		return ids[kind]
	end
	local ensured = workspace_meta.apply_patch(meta, { op = "ensure_session", kind = "main" }, 400, next_id)
	eq(ensured.mainSessionId, "sid-main")
	eq(ensured.mainSeededAt, 0)
	workspace_meta.apply_patch(meta, { op = "ensure_session", kind = "main" }, 401, next_id)
	eq(next_calls, 1)
	workspace_meta.apply_patch(meta, { op = "ensure_session", kind = "setup" }, 402, next_id)
	eq(meta.setupSessionId, "sid-setup")
	workspace_meta.apply_patch(meta, { op = "ensure_tutor" }, 403, next_id)
	eq(meta.tutorSessionId, "sid-tutor")
	eq(next_calls, 3)
	workspace_meta.apply_patch(meta, { op = "stamp_main_seeded" }, 404, next_id)
	eq(meta.mainSeededAt, 404)
	local _, _, skipped = workspace_meta.apply_patch(meta, { op = "stamp_main_seeded" }, 405, next_id)
	eq(skipped, true)
	workspace_meta.apply_patch(meta, { op = "reset" }, 406, next_id)
	eq(meta.mainSessionId, "")
	eq(meta.setupSessionId, "")
	eq(meta.mainSeededAt, 0)
	eq(meta.resetAt, 406)
	local _, meta_err = workspace_meta.apply_patch(meta, { op = "unknown" }, 407, next_id)
	eq(meta_err, "invalid_op")
end)

check("teacher: presets, custom limits and prefix", function()
	eq(#teacher.PRESETS, 6)
	for _, preset in ipairs(teacher.PRESETS) do
		eq(string.find(preset.summary, "视觉", 1, true), nil, "summary visual: " .. preset.id)
		eq(string.find(preset.prompt, "视觉", 1, true), nil, "prompt visual: " .. preset.id)
		eq(string.find(preset.prompt, "版式", 1, true), nil, "prompt layout: " .. preset.id)
		eq(string.find(preset.prompt, "图块", 1, true), nil, "prompt block: " .. preset.id)
	end
	eq(teacher.normalize({ selected = "visual" }).selected, "intuition")
	truthy(string.find(teacher.TEACHER_STYLE_GUARD, "只影响讲解方式与对话语气", 1, true) ~= nil)
	truthy(string.find(teacher.TEACHER_STYLE_GUARD, "不决定课程页的视觉主题", 1, true) ~= nil)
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
	local text = rules.build(
		"D:/data/ws1/.workbench/curriculum.draft.json",
		"D:/data/ws1/.workbench/curricula.json",
		"D:/plugin/tools/wb.mjs"
	)
	truthy(string.find(text, "D:/data/ws1/.workbench/curriculum.draft.json", 1, true) ~= nil)
	truthy(string.find(text, "D:/data/ws1/.workbench/curricula.json", 1, true) ~= nil)
	truthy(string.find(text, "随目录一起迁移", 1, true) ~= nil or string.find(text, "随目录迁移", 1, true) ~= nil)
	truthy(string.find(text, "动态网页", 1, true) ~= nil)
	truthy(string.find(text, "可操作", 1, true) ~= nil)
	truthy(string.find(text, "检索练习", 1, true) ~= nil)
	truthy(string.find(text, "课程模板", 1, true) ~= nil)
	eq(string.find(text, "设计主题", 1, true), nil)
	truthy(string.find(text, "D:/plugin/docs/lesson-design.md", 1, true) ~= nil)
	truthy(string.find(text, "lesson check --input", 1, true) ~= nil)
	truthy(string.find(text, "lesson build --lesson-id", 1, true) ~= nil)
	truthy(string.find(text, "lesson-<lesson-id>.draft.md", 1, true) ~= nil)
	truthy(string.find(text, "lesson-custom", 1, true) ~= nil)
	truthy(string.find(text, "内嵌课程草稿", 1, true) ~= nil)
	truthy(string.find(text, "五个阶段", 1, true) ~= nil)
	truthy(string.find(text, "顶部常驻粘性导航栏", 1, true) ~= nil)
	truthy(string.find(text, "--strict", 1, true) ~= nil)
	eq(string.find(text, "视觉组件", 1, true), nil)
	eq(string.find(text, "mattpocock-skills", 1, true), nil)
	eq(string.find(text, "course.css", 1, true), nil)
	truthy(string.find(text, "多份课纲", 1, true) ~= nil)
	truthy(string.find(text, 'node "D:/plugin/tools/wb.mjs"', 1, true) ~= nil)
	truthy(string.find(text, "状态写入脚本", 1, true) ~= nil)
	truthy(string.find(text, "mode", 1, true) ~= nil)
	truthy(string.find(text, "仅", 1, true) ~= nil or string.find(text, "只重置目标课纲", 1, true) ~= nil)
end)


check("policy: literal .workbench state paths map to state artifacts", function()
	local policy = require("../src/domain/policy")
	eq(policy.classify(".workbench/curricula.json").id, "curriculumState")
	eq(policy.classify(".workbench/curriculum.draft.json").id, "curriculumDraft")
	eq(policy.classify(".workbench/curriculum.json").id, "appState")
	eq(policy.classify(".workbench/sessions.json").id, "appState")
	eq(policy.classify(".workbench/rules/contract.md").id, "appState")
	eq(policy.can_write("main", ".workbench/curricula.json", nil), false)
	eq(policy.can_write("main", ".workbench/curriculum.draft.json", nil), true)
	eq(policy.can_write("lesson", ".workbench/curriculum.draft.json", { targetFile = "lessons/0001-a.html" }), false)
	eq(policy.can_write("lesson", ".workbench/curricula.json", { targetFile = "lessons/0001-a.html" }), false)
	eq(policy.can_write("lesson", ".workbench/sessions.json", { targetFile = "lessons/0001-a.html" }), false)
	eq(policy.can_write("note", ".workbench/rules/contract.md", nil), false)
	eq(policy.can_write("main", ".workbench/curriculum.pending.json", nil), false)
	eq(policy.classify(".workbench/note_templates.json").id, "appState")
	eq(policy.can_write("main", ".workbench/note_templates.json", nil), false)
	eq(policy.can_write("lesson", ".workbench/note_templates.json", { targetFile = "lessons/0001-a.html" }), false)
	eq(policy.can_write("note", ".workbench/note_templates.json", nil), false)
	eq(policy.under_any(".workbench/curricula.json", { "@state" }), true)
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
		{ root = "D:/data/ws1", data_dir = "D:/data/ws1/.workbench", writer_path = "D:/plugin/tools/wb.mjs" },
		"D:/data/ws1/.workbench/rules/contract.md",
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
	truthy(
		string.find(
			text,
			'node "D:/plugin/tools/wb.mjs" note publish --target "notes/2026-01-01-test-0000.md" --input "D:/data/ws1/.workbench/note-2026-01-01-test-0000.input.md"',
			1,
			true
		) ~= nil
	)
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

check("answers: title_from_html, reconcile, cleanup hint", function()
	eq(answers.title_from_html("<html><head><title>TCP 握手 &amp; 状态</title></head></html>", "fallback"), "TCP 握手 & 状态")
	local html = "<html><head><title>TCP 握手 &amp; 状态</title></head><body>abc</body></html>"
	local rec = answers.reconcile({ items = {} }, { { path = "answers/2026-12-21-tcp-2230.html", html = html } }, stub_sha, 100)
	eq(#rec.items, 1)
	local item = rec.items[1]
	truthy(string.match(item.id, "^a_") ~= nil)
	eq(item.title, "TCP 握手 & 状态")
	eq(item.bytes, #html)
	eq(item.hash, stub_sha(html))
	eq(item.createdAt, 100)
	eq(item.updatedAt, 100)
	local rec2 = answers.reconcile(rec, { { path = "answers/2026-12-21-tcp-2230.html", html = html } }, stub_sha, 200)
	eq(rec2.items[1].updatedAt, 100)
	local changed_html = string.gsub(html, "TCP", "UDP")
	local rec3 = answers.reconcile(rec2, { { path = "answers/2026-12-21-tcp-2230.html", html = changed_html } }, stub_sha, 300)
	eq(rec3.items[1].updatedAt, 300)
	eq(rec3.items[1].hash, stub_sha(changed_html))
	eq(rec3.items[1].bytes, #changed_html)
	eq(rec3.items[1].title, "UDP 握手 & 状态")
	local rec4 = answers.reconcile(rec3, {}, stub_sha, 400)
	eq(#rec4.items, 0)
	local ignored = answers.reconcile({ items = {} }, {
		{ path = "../x.html", html = html },
		{ path = "lessons/a.html", html = html },
		{ path = "answers/bad.txt", html = html },
	}, stub_sha, 500)
	eq(#ignored.items, 0)
	local many = { items = {} }
	for i = 1, 50 do
		table.insert(many.items, { id = "a_" .. tostring(i), path = "answers/p" .. tostring(i) .. ".html", title = "p" .. tostring(i) })
	end
	eq(answers.needs_cleanup_hint(many), false)
	table.insert(many.items, { id = "a_51", path = "answers/p51.html", title = "p51" })
	eq(answers.needs_cleanup_hint(many), true)
	local big = { items = { { id = "a_big", path = "answers/big.html", title = "big", bytes = 20 * 1024 * 1024 + 1 } } }
	eq(answers.needs_cleanup_hint(big), true)
end)

check("deps: version compare, evaluate states and commands", function()
	eq(deps.compare_versions("0.6.4", "0.6.4"), 0)
	truthy(deps.compare_versions("0.6.3", "0.6.4") < 0)
	truthy(deps.compare_versions("0.6.4", "0.6.5") < 0)
	local ok_items = deps.evaluate({
		["answer-me-with-html@answer-me-with-html"] = { version = "0.6.4" },
	})
	eq(#ok_items, 1)
	eq(ok_items[1].id, "answer-me-with-html@answer-me-with-html")
	eq(ok_items[1].state, "ok")
	eq(#ok_items[1].commands, 0)
	local missing = deps.evaluate({})
	eq(#missing, 1)
	eq(missing[1].state, "missing")
	eq(missing[1].commands[1], "omp plugin marketplace add QingYunA/answer-me-with-html")
	eq(missing[1].commands[2], "omp plugin install answer-me-with-html@answer-me-with-html")
	local outdated = deps.evaluate({
		["answer-me-with-html@answer-me-with-html"] = { version = "0.6.3" },
	})
	eq(#outdated, 1)
	eq(outdated[1].state, "outdated")
	eq(outdated[1].commands[1], "omp plugin upgrade answer-me-with-html@answer-me-with-html")
end)

check("lesson template: presets, normalize, patch and resolve", function()
	eq(#lesson_template.PRESETS, 2)
	eq(lesson_template.DEFAULT_ID, "doc")
	local seen: { [string]: boolean } = {}
	for _, preset in ipairs(lesson_template.PRESETS) do
		seen[preset.id] = true
		truthy(preset.name ~= "")
		truthy((utf8.len(preset.summary) or 9999) <= 40, "summary too long: " .. preset.id)
		truthy(preset.template == preset.id)
		eq(preset.prompt, nil)
		eq(preset.theme, nil)
		eq(preset.mode, nil)
	end
	eq(seen["doc"], true)
	eq(seen["sheet"], true)
	local doc = lesson_template.resolve({ selected = "doc" })
	eq(doc.template, "doc")
	eq(doc.selected, "doc")
	local sheet = lesson_template.resolve({ selected = "sheet" })
	eq(sheet.template, "sheet")
	eq(sheet.selected, "sheet")
	eq(lesson_template.normalize(nil).selected, "doc")
	eq(lesson_template.normalize({ selected = "missing" }).selected, "doc")
	local state = lesson_template.normalize(nil)
	local updated, err = lesson_template.apply_patch(state, { op = "select", selected = "sheet" })
	eq(err, nil)
	eq(updated.selected, "sheet")
	truthy(updated ~= state)
	eq(state.selected, "doc")
	local bad, bad_err = lesson_template.apply_patch(lesson_template.normalize(nil), { op = "select", selected = "nope" })
	eq(bad, nil)
	eq(bad_err, "unknown_template")
	local _, op_err = lesson_template.apply_patch(lesson_template.normalize(nil), { op = "delete" })
	eq(op_err, "invalid_op")
	local pub = lesson_template.presets_public()
	eq(#pub, 2)
	eq(pub[1].template, "doc")
	eq(pub[1].prompt, nil)
end)

check("policy: tutor write scope and boundary lines", function()
	eq(policy.can_write("tutor", "answers/a.html", nil), true)
	eq(policy.can_write("tutor", "notes/n.md", nil), true)
	eq(policy.can_write("tutor", "lessons/0001-a.html", nil), false)
	eq(policy.can_write("tutor", "@state/curricula.json", nil), false)
	eq(policy.can_write("tutor", "@state/curriculum.draft.json", nil), false)
	eq(policy.can_write("tutor", "learning-records/0001-x.md", nil), false)
	local specs = policy.protected_specs("tutor")
	local has_lessons = false
	local has_curriculum = false
	local has_answers = false
	local has_notes = false
	for _, dir in ipairs(specs.dirs) do
		if dir.dir == "lessons" then
			has_lessons = true
		elseif dir.dir == "answers" then
			has_answers = true
		elseif dir.dir == "notes" then
			has_notes = true
		end
	end
	for _, f in ipairs(specs.files) do
		if f == "@state/curriculum.draft.json" or f == "@state/curricula.json" then
			has_curriculum = true
		end
	end
	truthy(has_lessons, "lessons protected for tutor")
	truthy(has_curriculum, "curriculum state protected for tutor")
	eq(has_answers, false)
	eq(has_notes, false)
	local lines = policy.boundary_lines()
	truthy(string.find(lines, "辅导老师", 1, true) ~= nil)
	truthy(string.find(lines, "`answers/*.html`", 1, true) ~= nil)
	truthy(string.find(lines, "临时输入文件", 1, true) ~= nil)
	truthy(string.find(policy.scope_lines("lesson"), ".workbench/*.input.*", 1, true) ~= nil)
end)

check("prompts: tutor seed, handoff and contexts", function()
	local ws = { name = "W", root = "D:/ws", data_dir = "D:/data/ws1", writer_path = "D:/plugin/tools/wb.mjs" }
	local brief = prompts.tutor_brief({
		workspace = { name = "W", root = "D:/ws", mission = "# Mission: T\n\n## Why\nlearn TCP" },
		curriculum = {
			modules = {
				{ title = "M", lessons = { { no = 1, title = "一", status = "planned", file = "lessons/0001-a.html" } } },
			},
		},
		notes = { { title = "笔记A", path = "notes/a.md" } },
		records = { { title = "记录A" } },
	})
	truthy(string.find(brief, "learn TCP", 1, true) ~= nil)
	truthy(string.find(brief, "笔记A", 1, true) ~= nil)
	local seed = prompts.tutor_seed_prompt(ws, "D:/data/ws1/rules/contract.md", brief, nil)
	truthy(string.find(seed, "answer-me-with-html", 1, true) ~= nil)
	truthy(string.find(seed, "answers/YYYY-MM-DD-<slug>-<HHMM>.html", 1, true) ~= nil)
	truthy(string.find(seed, "notes/YYYY-MM-DD-<slug>-<HHMM>.md", 1, true) ~= nil)
	truthy(string.find(seed, "wb-tags", 1, true) ~= nil)
	truthy(string.find(seed, "辅导老师", 1, true) ~= nil)
	truthy(string.find(seed, "learn TCP", 1, true) ~= nil)
	truthy(string.find(seed, "0001-a.html", 1, true) ~= nil)
	truthy(
		string.find(
			seed,
			'node "D:/plugin/tools/wb.mjs" note publish --input "D:/ws/.workbench/note-tutor.input.md"',
			1,
			true
		) ~= nil
	)
	local handoff_text = "课程：第 1 课《一》"
	local handoff = prompts.tutor_handoff_prompt(ws, "D:/data/ws1/rules/contract.md", handoff_text)
	truthy(string.find(handoff, handoff_text, 1, true) ~= nil)
	truthy(string.find(handoff, "等用户提问", 1, true) ~= nil)
	local nc = prompts.tutor_note_context(ws, { title = "笔记A", path = "notes/a.md" })
	truthy(string.find(nc, "D:/ws/notes/a.md", 1, true) ~= nil)
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("domain tests failed")
end
