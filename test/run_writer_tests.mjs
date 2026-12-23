import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const script = resolve(here, "../tools/wb.mjs");

let passed = 0;
let failed = 0;

function check(label, fn) {
  try {
    fn();
    passed += 1;
    console.log(`ok ${label}`);
  } catch (error) {
    failed += 1;
    console.log(`FAIL ${label}: ${error?.stack || error}`);
  }
}

function run(args, opts) {
  const actualArgs = args.slice();
  let cwd = opts.cwd;
  const rootIndex = actualArgs.indexOf("--root");
  if (rootIndex >= 0) {
    cwd = actualArgs[rootIndex + 1];
    actualArgs.splice(rootIndex, 2);
  }
  const res = spawnSync(process.execPath, [script, ...actualArgs], {
    cwd,
    encoding: "utf8",
    input: opts.input,
  });
  let out = null;
  let err = null;
  try {
    out = res.stdout.trim() ? JSON.parse(res.stdout.trim()) : null;
  } catch {
    out = res.stdout;
  }
  try {
    err = res.stderr.trim() ? JSON.parse(res.stderr.trim()) : null;
  } catch {
    err = res.stderr;
  }
  return { status: res.status, out, err };
}

function workspace() {
  const root = mkdtempSync(join(tmpdir(), "wb-writer-"));
  mkdirSync(join(root, ".workbench"), { recursive: true });
  writeState(root, "curricula.json", {
    schemaVersion: 2,
    topic: "测试",
    currentId: "",
    curricula: [],
  });
  return root;
}

function writeState(root, name, value) {
  const path = join(root, ".workbench", name);
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, typeof value === "string" ? value : `${JSON.stringify(value, null, 2)}\n`, "utf8");
  return path;
}

function writeFile(path, value) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, value, "utf8");
  return path;
}

function withWorkspace(fn) {
  const root = workspace();
  try {
    fn(root);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

const validModules = [
  {
    title: "基础",
    goal: "掌握基础",
    lessons: [
      { title: "认识界面", objective: "能说出主要区域", minutes: 20 },
      { title: "创建项目", objective: "能创建并运行项目", minutes: 25 },
    ],
  },
];

const validMission = {
  title: "系统学习 Bash",
  why: "能在日常脚本中可靠地处理文件与进程。",
  success: ["独立编写带参数校验的脚本"],
  constraints: ["每周 2–3 小时"],
  out_of_scope: ["Shell 之外的系统管理"],
};

check("mission set renders canonical MISSION.md and removes workspace input", () => {
  withWorkspace((root) => {
    const input = writeState(root, "mission.input.json", validMission);
    const res = run(["mission", "set", "--root", root, "--input", input], {});
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.ok, true);
    assert.equal(res.out.ready, true);
    assert.equal(res.out.removedInput, ".workbench/mission.input.json");
    assert.equal(existsSync(input), false);
    const text = readFileSync(join(root, "MISSION.md"), "utf8");
    assert.equal(
      text,
      [
        "# Mission: 系统学习 Bash",
        "",
        "## Why",
        "能在日常脚本中可靠地处理文件与进程。",
        "",
        "## Success looks like",
        "- 独立编写带参数校验的脚本",
        "",
        "## Constraints",
        "- 每周 2–3 小时",
        "",
        "## Out of scope",
        "- Shell 之外的系统管理",
        "",
      ].join("\n")
    );
  });
});

check("mission set accepts stdin and keeps external input files", () => {
  withWorkspace((root) => {
    const external = join(root, "mission.json");
    writeFile(external, JSON.stringify(validMission));
    const res = run(["mission", "set", "--root", root, "--input", external], {});
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(existsSync(external), true);
    const stdin = run(["mission", "set", "--root", root], { input: JSON.stringify(validMission) });
    assert.equal(stdin.status, 0, JSON.stringify(stdin.err));
    assert.equal(stdin.out.removedInput, undefined);
  });
});

check("mission set rejects missing fields, placeholders, and multiline titles", () => {
  withWorkspace((root) => {
    const missing = { ...validMission };
    delete missing.constraints;
    const input = writeState(root, "mission.input.json", missing);
    let res = run(["mission", "set", "--root", root, "--input", input], {});
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "missing_field");
    assert.equal(res.err.field, "constraints");
    assert.equal(existsSync(join(root, "MISSION.md")), false);
    assert.equal(existsSync(input), true);

    writeState(root, "mission.input.json", { ...validMission, why: "待填写" });
    res = run(["mission", "set", "--root", root, "--input", input], {});
    assert.equal(res.err.error, "placeholder_text");
    assert.equal(res.err.field, "why");

    writeState(root, "mission.input.json", { ...validMission, title: "第一行\n第二行" });
    res = run(["mission", "set", "--root", root, "--input", input], {});
    assert.equal(res.err.error, "invalid_field");
    assert.equal(res.err.field, "title");
  });
});

check("curriculum draft consumes pending metadata and pending resources", () => {
  withWorkspace((root) => {
    writeFile(join(root, "docs/a.md"), "# a");
    writeState(root, "curriculum.pending.json", {
      targetId: "c2",
      mode: "new",
      name: "第 2 期",
      intent: "补齐脚本能力",
      resources: ["docs/a.md", "docs/missing.md"],
      request: "",
      createdAt: 1,
    });
    const input = writeState(root, "curriculum.draft.input.json", {
      name: "第 2 期（对齐后）",
      intent: "补齐脚本能力",
      modules: [
        {
          title: "基础",
          goal: "掌握基础",
          lessons: [
            { title: "认识界面", objective: "能说出主要区域", minutes: 5 },
            { title: "创建项目", objective: "能创建并运行项目", minutes: 99 },
          ],
        },
      ],
    });
    const res = run(["curriculum", "draft", "--root", root, "--input", input], {});
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.mode, "new");
    assert.equal(res.out.targetId, "c2");
    assert.equal(res.out.modules, 1);
    assert.equal(res.out.lessons, 2);
    assert.equal(res.out.removedInput, ".workbench/curriculum.draft.input.json");
    assert.equal(existsSync(input), false);
    assert.deepEqual(res.out.warnings, [{ code: "resource_not_found", path: "docs/missing.md" }]);
    const draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(draft.schemaVersion, 2);
    assert.equal(draft.mode, "new");
    assert.equal(draft.targetId, "c2");
    assert.equal(draft.name, "第 2 期（对齐后）");
    assert.deepEqual(draft.resources, ["docs/a.md", "docs/missing.md"]);
    assert.equal(draft.modules[0].title, "基础");
    assert.equal(draft.modules[0].goal, "掌握基础");
    assert.equal(draft.modules[0].lessons[0].minutes, 10);
    assert.equal(draft.modules[0].lessons[1].minutes, 60);
    assert.equal(draft.modules[0].lessons[0].objective, "能说出主要区域");
    assert.equal(Object.prototype.hasOwnProperty.call(draft, "restart"), false);
  });
});

check("curriculum draft locks pending mode and targetId", () => {
  withWorkspace((root) => {
    writeState(root, "curriculum.pending.json", {
      targetId: "c2",
      mode: "new",
      name: "第 2 期",
      intent: "补齐脚本能力",
      resources: [],
    });
    const input = writeState(root, "curriculum.draft.input.json", {
      mode: "adjust",
      targetId: "c2",
      name: "第 2 期",
      intent: "补齐脚本能力",
      modules: validModules,
    });
    let res = run(["curriculum", "draft", "--root", root, "--input", input], {});
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "target_mismatch");
    assert.equal(existsSync(join(root, ".workbench/curriculum.draft.json")), false);
    assert.equal(existsSync(input), true);

    writeState(root, "curriculum.draft.input.json", {
      mode: "new",
      targetId: "c9",
      name: "第 2 期",
      intent: "补齐脚本能力",
      modules: validModules,
    });
    res = run(["curriculum", "draft", "--root", root, "--input", input], {});
    assert.equal(res.err.error, "target_mismatch");
  });
});

check("curriculum draft reports target_exists and target_missing with pending", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", {
      schemaVersion: 2,
      currentId: "c1",
      curricula: [{ id: "c1", name: "第 1 期", intent: "基础", resources: [], modules: [] }],
    });
    writeState(root, "curriculum.pending.json", {
      targetId: "c1",
      mode: "new",
      name: "第 1 期",
      intent: "基础",
      resources: [],
    });
    let res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ name: "第 1 期", intent: "基础", modules: validModules }),
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "target_exists");

    writeState(root, "curriculum.pending.json", {
      targetId: "c9",
      mode: "adjust",
      name: "第 9 期",
      intent: "不存在",
      resources: [],
    });
    res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ name: "第 9 期", intent: "不存在", modules: validModules }),
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "target_missing");
  });
});

check("curriculum draft rewrite with pending sets restart true", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", {
      schemaVersion: 2,
      currentId: "c1",
      curricula: [{ id: "c1", name: "第 1 期", intent: "旧路线", resources: [], modules: [] }],
    });
    writeState(root, "curriculum.pending.json", {
      targetId: "c1",
      mode: "rewrite",
      name: "第 1 期",
      intent: "新路线",
      resources: ["docs/a.md"],
    });
    const res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ name: "第 1 期", intent: "新路线", modules: validModules }),
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    const draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(draft.mode, "rewrite");
    assert.equal(draft.targetId, "c1");
    assert.equal(draft.restart, true);
    assert.deepEqual(draft.resources, ["docs/a.md"]);

    let bad = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ restart: false, modules: validModules }),
    });
    assert.equal(bad.status, 2);
    assert.equal(bad.err.error, "target_mismatch");

    writeState(root, "curriculum.pending.json", {
      targetId: "c1",
      mode: "adjust",
      name: "第 1 期",
      intent: "第 1 期",
      resources: [],
    });
    bad = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ restart: true, modules: validModules }),
    });
    assert.equal(bad.status, 2);
    assert.equal(bad.err.error, "target_mismatch");
  });
});

check("curriculum draft without pending follows host target resolution", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", {
      schemaVersion: 2,
      currentId: "c1",
      curricula: [
        {
          id: "c1",
          name: "第 1 期",
          intent: "基础路线",
          resources: ["docs/a.md"],
          modules: [],
        },
      ],
    });
    let res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ mode: "new", name: "新路线", intent: "进阶", modules: validModules }),
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    let draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(draft.targetId, "c2");
    assert.deepEqual(draft.resources, []);

    res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({
        mode: "new",
        targetId: "custom-id",
        name: "新路线",
        intent: "进阶",
        resources: ["src\\main.luau", "./docs/a.md", "docs/a.md"],
        modules: validModules,
      }),
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(draft.targetId, "custom-id");
    assert.deepEqual(draft.resources, ["src/main.luau", "docs/a.md"]);

    res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ mode: "adjust", modules: validModules }),
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(draft.targetId, "c1");
    assert.equal(draft.name, "第 1 期");
    assert.equal(draft.intent, "基础路线");
    assert.deepEqual(draft.resources, ["docs/a.md"]);
    assert.equal(Object.prototype.hasOwnProperty.call(draft, "restart"), false);

    res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ mode: "rewrite", modules: validModules }),
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(Object.prototype.hasOwnProperty.call(draft, "restart"), false);

    res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ mode: "rewrite", restart: true, modules: validModules }),
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(draft.restart, true);
  });
});

check("curriculum draft without pending reports no_current on empty collection", () => {
  withWorkspace((root) => {
    const res = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({ mode: "adjust", modules: validModules }),
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "no_current");
    assert.equal(existsSync(join(root, ".workbench/curriculum.draft.json")), false);
  });
});

check("curriculum draft validates names, modules, lessons, and resources", () => {
  withWorkspace((root) => {
    const base = {
      mode: "new",
      name: "新路线",
      intent: "进阶",
      modules: validModules,
    };
    const cases = [
      [{ ...base, name: "" }, "missing_name"],
      [{ ...base, intent: "" }, "missing_intent"],
      [{ ...base, modules: [] }, "no_modules"],
      [{ mode: "new", name: "新路线", intent: "进阶", curriculum: validModules }, "no_modules"],
      [{ ...base, modules: [{ title: "M", lessons: [] }] }, "no_modules"],
      [{ ...base, modules: [{ title: "M", items: [{ title: "a" }] }] }, "no_modules"],
      [{ ...base, modules: [{ title: "M", lessons: [{ title: "" }] }] }, "no_modules"],
      [{ ...base, modules: [{ title: "M", lessons: [{ name: "a" }] }] }, "no_modules"],
    ];
    for (const [input, code] of cases) {
      const res = run(["curriculum", "draft", "--root", root], { input: JSON.stringify(input) });
      assert.equal(res.status, 2, `${code}: ${JSON.stringify(res.out)}`);
      assert.equal(res.err.error, code);
      assert.equal(existsSync(join(root, ".workbench/curriculum.draft.json")), false);
    }

    const normalized = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({
        ...base,
        modules: [
          {
            title: "",
            goal: "g",
            lessons: [{ title: "A", objective: "o" }, { title: "" }],
          },
        ],
        resources: ["../outside", "C:/abs", "docs/ok.md"],
      }),
    });
    assert.equal(normalized.status, 0, JSON.stringify(normalized.err));
    const draft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(draft.modules[0].title, "模块 1");
    assert.equal(draft.modules[0].lessons.length, 1);
    assert.deepEqual(draft.resources, ["docs/ok.md"]);
    assert.ok(normalized.out.warnings.some((item) => item.code === "resource_skipped"));
    assert.ok(normalized.out.warnings.some((item) => item.code === "lesson_skipped"));

    const skippedFirst = run(["curriculum", "draft", "--root", root], {
      input: JSON.stringify({
        ...base,
        modules: [
          { title: "", lessons: [] },
          { title: "", lessons: [{ title: "B", objective: "o" }] },
        ],
      }),
    });
    assert.equal(skippedFirst.status, 0, JSON.stringify(skippedFirst.err));
    const skippedDraft = JSON.parse(readFileSync(join(root, ".workbench/curriculum.draft.json"), "utf8"));
    assert.equal(skippedDraft.modules[0].title, "模块 2");
  });
});

check("wb requires workspace root cwd and rejects unsupported flags", () => {
  withWorkspace((root) => {
    const nested = join(root, "a", "b");
    mkdirSync(nested, { recursive: true });
    const input = writeState(root, "mission.input.json", validMission);
    const nestedRes = run(["mission", "set", "--input", input], { cwd: nested });
    assert.equal(nestedRes.status, 2);
    assert.equal(nestedRes.err.error, "workspace_not_found");

    const res = run(["mission", "set", "--input", input], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.root, root.replaceAll("\\", "/"));

    const raw = spawnSync(process.execPath, [script, "mission", "set", "--root", root, "--input", input], {
      cwd: root,
      encoding: "utf8",
    });
    assert.equal(raw.status, 2);
    assert.equal(JSON.parse(raw.stderr).error, "invalid_usage");

    const bad = run(["curriculum", "draft"], { cwd: root, input: "{bad" });
    assert.equal(bad.status, 2);
    assert.equal(bad.err.error, "invalid_json");

    const missing = run(["mission", "set", "--root", root, "--input", join(root, "none.json")], {});
    assert.equal(missing.status, 2);
    assert.equal(missing.err.error, "input_not_found");
  });
});

function lessonHtml(marker = "") {
  return `<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>课程标题</title>
<style>
.topbar { position: sticky; top: 0; }
@media print { .no-print { display: none; } }
@media (prefers-reduced-motion: reduce) { * { animation: none; transition: none; } }
@media (max-width: 390px) { body { display: block; } }
button:focus-visible { outline: 2px solid; }
</style>
</head>
<body>
<nav class="topbar" aria-label="本课目录"><a href="#lab">实验台</a></nav>
<div class="read-progress"></div>
<h1>课程标题</h1>
<h2 id="lab">实验台：观察状态</h2>
<p>${"关键知识说明。".repeat(60)}${marker}</p>
<a href="https://example.com/source">来源</a>
<div aria-live="polite" role="log"></div>
<svg viewBox="0 0 10 10"><rect width="10" height="10"></rect></svg>
<button type="button">运行</button>
<button type="button">单步</button>
<h2>检索练习</h2>
<button type="button">提交</button>
<button type="button">重置</button>
<script>
document.querySelector("button").addEventListener("click", function () {});
var links = document.querySelectorAll(".topbar a");
var io = new IntersectionObserver(function () {
  links.forEach(function (link) { link.classList.toggle("is-active", false); link.setAttribute("aria-current", "true"); });
});
</script>
</body>
</html>`;
}

const lessonCollection = {
  schemaVersion: 2,
  currentId: "c1",
  curricula: [
    {
      id: "c1",
      name: "第 1 期",
      intent: "写脚本",
      resources: [],
      modules: [
        {
          title: "基础",
          goal: "",
          lessons: [
            {
              id: "c1-l2",
              no: 2,
              title: "Use Export & Variables 信息!",
              objective: "o",
              minutes: 20,
              status: "planned",
            },
          ],
        },
      ],
    },
  ],
};

check("lesson prepare copies an existing target or initializes an empty input", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    let res = run(["lesson", "prepare", "--lesson-id", "c1-l2"], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.existing, false);
    assert.equal(res.out.input, ".workbench/lesson-c1-l2.input.html");
    assert.equal(readFileSync(join(root, res.out.input), "utf8"), "");

    writeFile(join(root, "lessons/c1-0002-use-export-variables-信息.html"), "<p>old</p>");
    res = run(["lesson", "prepare", "--lesson-id", "c1-l2"], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.existing, true);
    assert.equal(readFileSync(join(root, res.out.input), "utf8"), "<p>old</p>");
  });
});

check("lesson publish resolves the host path, writes atomically, and removes workspace input", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const html = lessonHtml();
    const input = writeState(root, "lesson-c1-l2.input.html", html);
    const res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", input], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "lessons/c1-0002-use-export-variables-信息.html");
    assert.deepEqual(res.out.warnings, []);
    assert.equal(
      readFileSync(join(root, "lessons/c1-0002-use-export-variables-信息.html"), "utf8"),
      html
    );
    assert.equal(existsSync(input), false);
  });
});

check("lesson publish reuses an existing lesson.file and falls back when it is missing", () => {
  withWorkspace((root) => {
    const collection = structuredClone(lessonCollection);
    collection.curricula[0].modules[0].lessons[0].file = "lessons/custom-l2.html";
    writeState(root, "curricula.json", collection);
    writeFile(join(root, "lessons/custom-l2.html"), "old");
    const rewritten = lessonHtml("rewrite");
    let res = run(["lesson", "publish", "--lesson-id", "c1-l2"], {
      cwd: root,
      input: rewritten,
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "lessons/custom-l2.html");
    assert.equal(readFileSync(join(root, "lessons/custom-l2.html"), "utf8"), rewritten);

    rmSync(join(root, "lessons/custom-l2.html"));
    const recreated = lessonHtml("recreate");
    res = run(["lesson", "publish", "--lesson-id", "c1-l2"], {
      cwd: root,
      input: recreated,
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "lessons/c1-0002-use-export-variables-信息.html");
    assert.equal(
      readFileSync(join(root, "lessons/c1-0002-use-export-variables-信息.html"), "utf8"),
      recreated
    );
  });
});

check("lesson publish rejects missing ids, missing lessons, empty content, and oversized input", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    let res = run(["lesson", "publish", "--lesson-id"], { cwd: root, input: "<p>x</p>" });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_usage");

    res = run(["lesson", "publish", "--lesson-id", "missing"], { cwd: root, input: "<p>x</p>" });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_not_found");

    res = run(["lesson", "publish", "--lesson-id", "c1-l2"], { cwd: root, input: "   " });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "empty_file");
    assert.equal(existsSync(join(root, "lessons/c1-0002-use-export-variables-信息.html")), false);

    res = run(["lesson", "publish", "--lesson-id", "c1-l2"], {
      cwd: root,
      input: "x".repeat(2 * 1024 * 1024 + 1),
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "too_large");
  });
});

check("lesson check reports staged errors, warnings, and metrics", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const target = "lessons/c1-0002-use-export-variables-信息.html";
    const bad = "<!DOCTYPE html><html><head><title>T</title></head><body><h1>T</h1><p>短</p><script src=\"https://cdn.example/x.js\"></script><script>var x=1;</script></body></html>";
    let res = run(["lesson", "check"], { cwd: root, input: bad });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    const codes = new Set(res.err.errors.map((item) => item.code));
    for (const code of ["external_script", "missing_viewport", "missing_print_rules", "thin_content", "missing_top_nav", "no_demo_section", "no_practice_section"]) {
      assert.ok(codes.has(code), code);
    }
    assert.ok(res.err.stages.some((stage) => stage.id === "structure" && stage.status === "fail"));
    assert.ok(res.err.metrics.bytes > 0);

    const good = lessonHtml();
    res = run(["lesson", "check"], { cwd: root, input: good });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.ok, true);
    assert.deepEqual(res.out.errors, []);
    assert.deepEqual(res.out.warnings, []);
    assert.equal(res.out.metrics.demoSection, true);
    assert.equal(res.out.metrics.practiceSection, true);
    assert.equal(res.out.metrics.svg, 1);
    assert.equal(res.out.metrics.topNav, true);
    assert.equal(res.out.metrics.readProgress, true);
    assert.equal(res.out.metrics.activeSection, true);
    assert.equal(res.out.metrics.demoControls, 2);

    const duplicate = lessonHtml('<span id="bench"></span><span id="bench"></span>');
    res = run(["lesson", "check"], { cwd: root, input: duplicate });
    assert.equal(res.status, 2);
    assert.ok(res.err.errors.some((item) => item.code === "duplicate_id"));

    const staticLesson = lessonHtml()
      .replace('<h2 id="lab">实验台：观察状态</h2>', '<h2 id="lab">概念说明</h2>')
      .replace(/<button type="button">运行<\/button>\s*<button type="button">单步<\/button>/, "");
    res = run(["lesson", "check"], { cwd: root, input: staticLesson });
    assert.equal(res.status, 2);
    assert.ok(res.err.errors.some((item) => item.code === "no_demo_section"));

    const emptyDemo = lessonHtml().replace(
      /<button type="button">运行<\/button>\s*<button type="button">单步<\/button>/,
      ""
    );
    res = run(["lesson", "check"], { cwd: root, input: emptyDemo });
    assert.equal(res.status, 2);
    assert.ok(res.err.errors.some((item) => item.code === "missing_interactive_demo"));

    res = run(["lesson", "publish", "--lesson-id", "c1-l2"], { cwd: root, input: bad });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    assert.equal(existsSync(join(root, target)), false);

    writeFile(join(root, target), "old");
    const sparse = "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>T</title><style>@media print {}</style></head><body><nav><span>正文</span></nav><h1>T</h1><p>" + "正文内容".repeat(90) + "</p><button>走</button><script>var x=1;</script></body></html>";
    res = run(["lesson", "check", "--lesson-id", "c1-l2"], { cwd: root, input: sparse });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    const warnCodes = new Set(res.out.warnings.map((item) => item.code));
    for (const code of ["missing_reduced_motion", "missing_responsive_layout", "missing_focus_style", "no_graphic_primitives", "no_links", "missing_top_nav", "missing_read_progress", "missing_active_section_highlight", "no_demo_section"]) {
      assert.ok(warnCodes.has(code), code);
    }
    res = run(["lesson", "publish", "--lesson-id", "c1-l2"], { cwd: root, input: sparse });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.ok(res.out.warnings.some((item) => item.code === "missing_top_nav"));

    res = run(["lesson", "check", "--lesson-id", "c1-l2", "--strict"], { cwd: root, input: sparse });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    assert.ok(res.err.errors.some((item) => item.code === "missing_top_nav"));

    const beforeStrict = readFileSync(join(root, target), "utf8");
    res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--strict"], { cwd: root, input: emptyDemo });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    assert.ok(res.err.errors.some((item) => item.code === "missing_interactive_demo"));
    assert.equal(readFileSync(join(root, target), "utf8"), beforeStrict);

    const bridged = lessonHtml().replace(
      /<script>[\s\S]*?<\/script>/,
      '<script>var x = 1;</script><script>/* wb:reading: */ window.__LEARN__={}; window.addEventListener("scroll", function () {}); document.querySelectorAll(".nav a").forEach(function (a) { a.classList.toggle("is-active", false); });</script>'
    );
    res = run(["lesson", "check", "--lesson-id", "c1-l2"], { cwd: root, input: bridged });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.metrics.activeSection, false);
    assert.ok(res.out.warnings.some((item) => item.code === "missing_active_section_highlight"));

    const legacy = lessonHtml()
      .replace(/<style>[\s\S]*?<\/style>/, '<link rel="stylesheet" href="../assets/course.css">');
    res = run(["lesson", "check", "--lesson-id", "c1-l2"], { cwd: root, input: legacy });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    const legacyCodes = new Set(res.out.warnings.map((item) => item.code));
    assert.ok(legacyCodes.has("local_stylesheet"));
    assert.ok(legacyCodes.has("print_rules_unverified"));
    assert.ok(legacyCodes.has("nav_unverified"));
    assert.equal(legacyCodes.has("missing_print_rules"), false);
    assert.equal(legacyCodes.has("missing_top_nav"), false);

    res = run(["lesson", "check", "--lesson-id", "c1-l2", "--strict"], { cwd: root, input: legacy });
    assert.equal(res.status, 2);
    const strictLegacyCodes = new Set(res.err.errors.map((item) => item.code));
    assert.ok(strictLegacyCodes.has("local_stylesheet"));
    assert.ok(strictLegacyCodes.has("missing_top_nav"));
    assert.ok(strictLegacyCodes.has("missing_print_rules"));
  });
});

check("note publish normalizes tags and title, writes the exact target, and removes workspace input", () => {
  withWorkspace((root) => {
    const target = "notes/2026-01-01-test-0000.md";
    const input = writeState(root, "note-2026-01-01-test-0000.input.md", [
      "<!-- wb-tags: #Shell， Bash、CLI, #Shell -->",
      "#   测试笔记  ",
      "",
      "> 一句话",
      "",
      "正文",
      "",
    ].join("\n"));
    let res = run(["note", "publish", "--target", target, "--input", input], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, target);
    assert.deepEqual(res.out.tags, ["Shell", "Bash", "CLI"]);
    assert.equal(
      readFileSync(join(root, target), "utf8"),
      "<!-- wb-tags: Shell, Bash, CLI -->\n# 测试笔记\n\n> 一句话\n\n正文\n"
    );
    assert.equal(existsSync(input), false);

    res = run(["note", "publish", "--target", target], {
      cwd: root,
      input: "<!-- wb-tags: 改写 -->\n# 新标题\n\n新正文",
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(
      readFileSync(join(root, target), "utf8"),
      "<!-- wb-tags: 改写 -->\n# 新标题\n\n新正文\n"
    );
  });
});

check("note publish without target creates unique dated note paths", () => {
  withWorkspace((root) => {
    const input = "<!-- wb-tags: 笔记 -->\n# Hello, Note!\n\n> 摘要\n\n正文";
    const first = run(["note", "publish"], { cwd: root, input });
    assert.equal(first.status, 0, JSON.stringify(first.err));
    assert.match(first.out.path, /^notes\/\d{4}-\d{2}-\d{2}-hello-note-\d{4}\.md$/);
    assert.equal(existsSync(join(root, first.out.path)), true);

    const second = run(["note", "publish"], { cwd: root, input });
    assert.equal(second.status, 0, JSON.stringify(second.err));
    assert.notEqual(second.out.path, first.out.path);
    assert.equal(existsSync(join(root, second.out.path)), true);
  });
});

check("note publish validates tags, title, body, and target", () => {
  withWorkspace((root) => {
    let res = run(["note", "publish"], { cwd: root, input: "# 标题\n\n正文" });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.deepEqual(res.out.tags, []);
    assert.equal(readFileSync(join(root, res.out.path), "utf8"), "# 标题\n\n正文\n");

    res = run(["note", "publish"], { cwd: root, input: "<!-- wb-tags: a -->\n\n正文" });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "missing_title");

    res = run(["note", "publish"], { cwd: root, input: "<!-- wb-tags: a -->\n# 标题\n\n   " });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.deepEqual(res.out.tags, ["a"]);
    assert.equal(readFileSync(join(root, res.out.path), "utf8"), "<!-- wb-tags: a -->\n# 标题\n");

    res = run(["note", "publish", "--target", "notes/big.md"], {
      cwd: root,
      input: `# 标题\n\n${"x".repeat(2 * 1024 * 1024)}`,
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "too_large");
    assert.equal(existsSync(join(root, "notes/big.md")), false);

    const valid = "<!-- wb-tags: a -->\n# 标题\n\n正文";
    res = run(["note", "publish", "--target", "../x.md"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_target");

    res = run(["note", "publish", "--target", "lessons/a.md"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_target");

    res = run(["note", "publish", "--target", "notes/a.txt"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_target");

    res = run(["note", "publish", "--target"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_usage");
  });
});

check("record publish increments sequence numbers, writes atomically, and removes workspace input", () => {
  withWorkspace((root) => {
    mkdirSync(join(root, "learning-records/c1"), { recursive: true });
    writeFile(join(root, "learning-records/c1/0007-old.md"), "# old\n\nold\n");
    writeFile(join(root, "learning-records/c1/notes.md"), "ignored");
    writeFile(join(root, "learning-records/c1/12345-other.md"), "# other\n\nignored");
    const input = writeState(root, "record-c1.input.md", "# 认识 Shell 基础\n\n已能解释管道与重定向的区别。\n");
    let res = run(
      ["record", "publish", "--dir", "learning-records/c1", "--input", input],
      { cwd: root }
    );
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "learning-records/c1/0008-认识-shell-基础.md");
    assert.equal(
      readFileSync(join(root, "learning-records/c1/0008-认识-shell-基础.md"), "utf8"),
      "# 认识 Shell 基础\n\n已能解释管道与重定向的区别。\n"
    );
    assert.equal(existsSync(input), false);

    res = run(["record", "publish", "--dir", "learning-records/c1"], {
      cwd: root,
      input: "# 第二个记录\n\n内容",
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "learning-records/c1/0009-第二个记录.md");
  });
});

check("record publish validates title, body, and directory", () => {
  withWorkspace((root) => {
    let res = run(["record", "publish", "--dir", "learning-records/c1"], {
      cwd: root,
      input: "没有标题\n\n正文",
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "missing_title");

    res = run(["record", "publish", "--dir", "learning-records/c1"], {
      cwd: root,
      input: "# 标题\n\n   ",
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "empty_body");

    res = run(["record", "publish", "--dir", "learning-records/c1"], {
      cwd: root,
      input: `# 标题\n\n${"x".repeat(256 * 1024)}`,
    });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "too_large");

    const valid = "# 标题\n\n正文";
    res = run(["record", "publish", "--dir", "notes/c1"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_dir");

    res = run(["record", "publish", "--dir", "../learning-records"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_dir");

    res = run(["record", "publish", "--dir", "learning-records"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_dir");

    res = run(["record", "publish", "--dir", "learning-records/c1/extra"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_dir");

    res = run(["record", "publish", "--dir"], { cwd: root, input: valid });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "invalid_usage");
  });
});

console.log(`${passed} passed, ${failed} failed`);
if (failed > 0) {
  process.exit(1);
}
