import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const script = resolve(here, "../tools/wb.mjs");
const fakeAm = resolve(here, "fixtures/fake_am.mjs");
const require = createRequire(import.meta.url);
const runtime = require("../tools/lesson/lesson_runtime.js");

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

function draftFence(type, payload) {
  return "```lesson-" + type + "\n" + JSON.stringify(payload) + "\n```";
}

function buildLessonDraft() {
  return [
    "---",
    "title: 变量与导出",
    "subtitle: 看清导出变量如何进入子进程",
    "template: doc",
    "theme: paper",
    "mode: auto",
    "---",
    "",
    "本课说明变量导出与子进程环境的关系。",
    "",
    "## 演示：交互实验",
    "",
    draftFence("step", {
      title: "导出与子进程",
      steps: [
        { label: "父 Shell", note: "设置变量", state: { app: "/srv" } },
        { label: "子进程", note: "只继承导出变量", state: { app: "(空)" } },
      ],
    }),
    "",
    draftFence("state", {
      title: "变量导出",
      controls: [
        { key: "export", label: "导出变量", type: "checkbox", default: false },
        {
          key: "stage",
          label: "阶段",
          type: "select",
          options: [
            { value: "parent", label: "父 Shell" },
            { value: "child", label: "子进程" },
          ],
          default: "parent",
        },
        { key: "offset", label: "偏移", type: "range", min: 0, max: 10, step: 1, default: 0 },
        { key: "pattern", label: "模式", type: "text", default: ".txt" },
      ],
      rules: [
        {
          when: { export: true, stage: "child", offset: { min: 2 } },
          state: { 可见: "是" },
          note: "命中规则",
        },
      ],
      fallback: { state: { 可见: "否" }, note: "" },
    }),
    "",
    draftFence("compare", {
      title: "BRE 与 ERE",
      columns: [
        { id: "bre", label: "BRE" },
        { id: "ere", label: "ERE" },
      ],
      rows: [{ label: "分组", cells: { bre: "\\(...\\)", ere: "(...)" }, note: "" }],
    }),
    "",
    draftFence("matcher", {
      title: "grep -E 匹配",
      mode: "regex",
      sample: "deploy\nerror\ndeploy ok",
      pattern: "^deploy",
      presets: [{ label: "行首 deploy", pattern: "^deploy" }],
    }),
    "",
    draftFence("flow", {
      title: "管道执行",
      stages: [
        { id: "in", label: "输入" },
        { id: "grep", label: "grep" },
        { id: "wc", label: "wc" },
      ],
      steps: [
        { label: "开始", active: ["in"], note: "输入行" },
        { label: "过滤", active: ["grep"], note: "过滤" },
      ],
    }),
    "",
    draftFence("sandbox", {
      title: "统计行数",
      files: { "notes.txt": "alpha\nbeta\n" },
      env: { NAME: "learner" },
      examples: [{ label: "统计行数", command: "cat notes.txt | wc -l" }],
      goal: "用管道统计行数",
    }),
    "",
    "```lesson-custom title=\"字符串区间标尺\" height=\"420\"",
    '<div class="wb-stack"><p class="wb-muted">测试槽</p></div>',
    "---script---",
    "function init(root, kit) {",
    '  const btn = kit.button("运行", () => kit.status("结果").set("完成", "ok"));',
    "  root.append(btn);",
    "}",
    "```",
    "",
    "## 检索练习",
    "",
    draftFence("quiz", {
      title: "检索练习",
      questions: [
        {
          id: "q1",
          type: "single",
          prompt: "应使用哪个命令？",
          options: ["echo", "grep"],
          answer: 1,
          reasons: ["echo 只输出文本", "grep 用于检索"],
          explain: "grep 用于按模式检索文本。",
        },
        {
          id: "q2",
          type: "multi",
          prompt: "哪些是导出变量？",
          options: ["A", "B", "C"],
          answers: [0, 2],
          reasons: ["r0", "r1", "r2"],
          explain: "A 与 C 正确。",
        },
        {
          id: "q3",
          type: "fill",
          prompt: "统计行数的命令片段",
          answers: ["wc -l"],
          explain: "wc -l 统计行数。",
        },
        {
          id: "q4",
          type: "order",
          prompt: "排列管道步骤",
          items: ["输入", "过滤", "计数"],
          correct: [2, 0, 1],
          explain: "顺序正确。",
        },
      ],
    }),
    "",
  ].join("\n");
}

function buildLesson(root, draft, extra = []) {
  return run(["lesson", "build", "--lesson-id", "c1-l2", "--input", "-", "--am", fakeAm, ...extra], {
    cwd: root,
    input: draft,
  });
}

function builtLessonHtml(root) {
  const res = buildLesson(root, buildLessonDraft());
  assert.equal(res.status, 0, JSON.stringify(res.err));
  const html = readFileSync(join(root, res.out.built), "utf8");
  rmSync(join(root, res.out.built), { force: true });
  return html;
}

check("lesson prepare branches on missing, legacy html, and built draft targets", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    let res = run(["lesson", "prepare", "--lesson-id", "c1-l2"], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.existing, false);
    assert.equal(res.out.draft, ".workbench/lesson-c1-l2.draft.md");
    assert.equal(readFileSync(join(root, res.out.draft), "utf8"), "");

    writeFile(join(root, "lessons/c1-0002-use-export-variables-信息.html"), "<p>old</p>");
    res = run(["lesson", "prepare", "--lesson-id", "c1-l2"], { cwd: root });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "not_built_lesson");
    assert.equal(res.err.message, "旧格式课程不支持微调，请整节重写");
    assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.built.html")), false);

    const draft = buildLessonDraft();
    const built = buildLesson(root, draft);
    assert.equal(built.status, 0, JSON.stringify(built.err));
    res = run(["lesson", "publish", "--lesson-id", "c1-l2"], {
      cwd: root,
      input: readFileSync(join(root, built.out.built), "utf8"),
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    res = run(["lesson", "prepare", "--lesson-id", "c1-l2"], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.existing, true);
    assert.equal(res.out.draft, ".workbench/lesson-c1-l2.draft.md");
    assert.equal(readFileSync(join(root, res.out.draft), "utf8"), draft);
    assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.built.html")), false);
  });
});

check("lesson build creates a built artifact with runtime, CSP hash, and embedded draft", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const draft = buildLessonDraft();
    const res = buildLesson(root, draft);
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.ok, true);
    assert.equal(res.out.command, "lesson-build");
    assert.equal(res.out.built, ".workbench/lesson-c1-l2.built.html");
    assert.deepEqual(res.out.warnings, []);
    assert.equal(res.out.metrics.built, true);
    assert.equal(res.out.metrics.topNav, true);
    assert.equal(res.out.metrics.readProgress, true);
    assert.equal(res.out.metrics.activeSection, true);
    assert.ok(res.out.metrics.demoControls >= 6);
    const built = readFileSync(join(root, res.out.built), "utf8");
    assert.ok(built.includes('data-wb-lesson="1"'));
    assert.ok(built.includes('<html lang="zh-CN"'));
    assert.ok(built.includes('id="wb-lesson-source"'));
    assert.ok(built.includes("wb-lesson-nav"));
    assert.ok(built.includes('role="progressbar"'));
    assert.ok(built.includes('aria-live="polite" role="log"'));
    assert.ok(built.includes("data-wb-block=\"step\""));
    assert.ok(built.includes("data-wb-block=\"custom\""));
    assert.ok(built.includes("window.__WB_LESSONS__"));
    assert.ok(built.includes("window.__WB_CUSTOM__"));
    assert.ok(built.includes("wb-b8"));
    const lessonScript = /<script>([^<]*window\.__WB_LESSONS__[\s\S]*?)<\/script>/.exec(built);
    assert.ok(lessonScript, "lesson script present");
    const browserScript = lessonScript[1].replace(/\r\n?/g, "\n");
    assert.equal(lessonScript[1], browserScript, "lesson script uses LF line endings");
    const expectedHash = createHash("sha256").update(browserScript, "utf8").digest("base64");
    assert.ok(built.includes(`'sha256-${expectedHash}'`), "CSP includes lesson script hash");
    const csp = /<meta[^>]*http-equiv="Content-Security-Policy"[^>]*>/.exec(built)[0];
    assert.ok((csp.match(/sha256-/g) || []).length >= 2, "CSP keeps am script hash and adds lesson hash");
    assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.am.md")), false);
    assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.am.html")), false);

    const check = run(["lesson", "check", "--input", res.out.built], {
      cwd: root,
    });
    assert.equal(check.status, 0, JSON.stringify(check.err));
    assert.deepEqual(check.out.warnings, []);
    assert.equal(check.out.metrics.built, true);
    assert.equal(check.out.metrics.demoSection, true);
    assert.equal(check.out.metrics.practiceSection, true);
    assert.equal(check.out.metrics.activeSection, true);

    const crlf = built.replace(
      /(<script>)([^<]*window\.__WB_LESSONS__[\s\S]*?)(<\/script>)/,
      (match, open, body, close) => open + body.replace(/\n/g, "\r\n") + close
    );
    const crlfRes = run(["lesson", "check", "--input", "-"], { cwd: root, input: crlf });
    assert.equal(crlfRes.status, 0, JSON.stringify(crlfRes.err));

    const tampered = built.replace(/(script-src\s+)[^;]*/i, "$1'unsafe-inline'");
    const tamperedRes = run(["lesson", "check", "--input", "-"], { cwd: root, input: tampered });
    assert.equal(tamperedRes.status, 2);
    const tamperedCodes = new Set((tamperedRes.err.errors || []).map((item) => item.code));
    assert.ok(tamperedCodes.has("weak_csp"), JSON.stringify(tamperedRes.err));
    assert.ok(tamperedCodes.has("script_csp_mismatch"), JSON.stringify(tamperedRes.err));

    writeState(root, "lesson-c1-l2.draft.md", draft);
    const publish = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", res.out.built], {
      cwd: root,
    });
    assert.equal(publish.status, 0, JSON.stringify(publish.err));
    assert.equal(publish.out.path, "lessons/c1-0002-use-export-variables-信息.html");
    assert.equal(existsSync(join(root, res.out.built)), false);
    assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.draft.md")), false);

    const prepare = run(["lesson", "prepare", "--lesson-id", "c1-l2"], { cwd: root });
    assert.equal(prepare.status, 0, JSON.stringify(prepare.err));
    assert.equal(readFileSync(join(root, prepare.out.draft), "utf8"), draft);

    const override = buildLesson(root, draft, ["--theme", "blueprint", "--template", "sheet", "--mode", "dark"]);
    assert.equal(override.status, 0, JSON.stringify(override.err));
    const overrideHtml = readFileSync(join(root, override.out.built), "utf8");
    assert.ok(overrideHtml.includes('data-am-theme="paper"'));
    assert.ok(overrideHtml.includes('data-am-template="doc"'));
    assert.ok(overrideHtml.includes('data-am-mode="auto"'));

    const sheetDraft = draft.replace("template: doc", "template: sheet");
    const sheet = buildLesson(root, sheetDraft);
    assert.equal(sheet.status, 0, JSON.stringify(sheet.err));
    assert.ok(readFileSync(join(root, sheet.out.built), "utf8").includes('data-am-template="sheet"'));

    const englishDraft = draft.replace("mode: auto\n", "mode: auto\nlang: en\n");
    const english = buildLesson(root, englishDraft);
    assert.equal(english.status, 0, JSON.stringify(english.err));
    assert.ok(readFileSync(join(root, english.out.built), "utf8").includes('<html lang="en"'));

    const friendlyDraft = draft
      .replace("测试槽", "路径 a//b，箭头 a &#8594; b")
      .replace(
        '  const btn = kit.button("运行", () => kit.status("结果").set("完成", "ok"));\n  root.append(btn);',
        '  // 注释 top location\n  const parent = root;\n  const btn = kit.button("top location", () => kit.status("结果").set("完成", "ok"));\n  root.append(btn);'
      );
    const friendly = buildLesson(root, friendlyDraft);
    assert.equal(friendly.status, 0, JSON.stringify(friendly.err));
  });
});

check("lesson build normalizes CRLF and lone CR runtime script line endings before CSP hashing", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const draft = buildLessonDraft();
    const toolsCopy = mkdtempSync(join(tmpdir(), "wb-tools-"));
    try {
      cpSync(dirname(script), toolsCopy, { recursive: true });
      const runtimePath = join(toolsCopy, "lesson", "lesson_runtime.js");
      const runtimeText = readFileSync(runtimePath, "utf8").replace(/\r\n?/g, "\n");
      writeFileSync(runtimePath, runtimeText.replace(/\n/g, "\r\n").replace("\r\n", "\r"), "utf8");
      const res = spawnSync(
        process.execPath,
        [join(toolsCopy, "wb.mjs"), "lesson", "build", "--lesson-id", "c1-l2", "--input", "-", "--am", fakeAm],
        { cwd: root, input: draft, encoding: "utf8" }
      );
      assert.equal(res.status, 0, res.stderr || res.stdout);
      const out = JSON.parse(res.stdout.trim());
      const built = readFileSync(join(root, out.built), "utf8");
      const lessonScript = /<script>([^<]*window\.__WB_LESSONS__[\s\S]*?)<\/script>/.exec(built);
      assert.ok(lessonScript, "lesson script present");
      assert.ok(!/\r/.test(lessonScript[1]), "lesson script uses LF line endings");
      const expectedHash = createHash("sha256").update(lessonScript[1], "utf8").digest("base64");
      assert.ok(built.includes(`'sha256-${expectedHash}'`), "CSP includes normalized lesson script hash");
    } finally {
      rmSync(toolsCopy, { recursive: true, force: true });
    }
  });
});

check("lesson build rejects invalid blocks, raw fences, and invalid custom slots without writing input", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const prefix = ["---", "title: 校验", "---", "", "## 演示：交互实验", ""].join("\n");
    const suffix = ["", "## 检索练习", "", "内容", ""].join("\n");
    const wrap = (body, frontmatter = "") => prefix.replace("---\ntitle: 校验\n---", `---\ntitle: 校验\n${frontmatter}---`) + body + suffix;
    const custom = (html, script) =>
      ["```lesson-custom title=\"槽\"", html, "---script---", script, "```"].join("\n");
    const cases = [
      {
        name: "missing steps",
        draft: wrap(draftFence("step", { steps: [{ label: "只有一步" }] })),
        code: "invalid_block",
      },
      {
        name: "invalid json",
        draft: wrap("```lesson-step\n{not json\n```"),
        code: "invalid_block",
      },
      {
        name: "unknown field",
        draft: wrap(
          draftFence("state", {
            controls: [],
            rules: [],
            fallback: { state: {} },
            extra: 1,
          })
        ),
        code: "invalid_block",
      },
      {
        name: "unknown lesson fence",
        draft: wrap("```lesson-widget\n{}\n```"),
        code: "unknown_lesson_block",
      },
      { name: "html fence", draft: wrap("```html\n<div>hi</div>\n```"), code: "raw_fence_forbidden" },
      { name: "svg fence", draft: wrap("```svg\n<svg></svg>\n```"), code: "raw_fence_forbidden" },
      { name: "tilde html fence", draft: wrap("~~~html\n<div>hi</div>\n~~~"), code: "raw_fence_forbidden" },
      { name: "uppercase html fence", draft: wrap("```HTML\n<div>hi</div>\n```"), code: "raw_fence_forbidden" },
      {
        name: "custom slash event attribute",
        draft: wrap(
          custom(
            '<div class="wb-stack"><img/src=x/onerror="alert(1)"></div>',
            "function init(root, kit) {}"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom entity external url",
        draft: wrap(
          custom(
            '<div class="wb-stack"><a href="https:&#47;&#47;evil.example/">x</a></div>',
            "function init(root, kit) {}"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom global bracket access",
        draft: wrap(
          custom(
            '<div class="wb-stack"><p class="wb-muted">x</p></div>',
            "function init(root, kit) { window['open']('//x'); }"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom Function constructor",
        draft: wrap(
          custom(
            '<div class="wb-stack"><p class="wb-muted">x</p></div>',
            "function init(root, kit) { Function('1')(); }"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom script tag",
        draft: wrap(custom('<div class="wb-stack"><script>alert(1)</script></div>', "function init(root, kit) {}")),
        code: "invalid_custom_block",
      },
      {
        name: "custom fetch",
        draft: wrap(
          custom(
            '<div class="wb-stack"><p class="wb-muted">x</p></div>',
            "function init(root, kit) { fetch('x'); }"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom style attr",
        draft: wrap(
          custom(
            '<div class="wb-stack" style="color: red"><p class="wb-muted">x</p></div>',
            "function init(root, kit) {}"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom slash style attr",
        draft: wrap(
          custom(
            '<div class="wb-stack"/style="color: red"><p class="wb-muted">x</p></div>',
            "function init(root, kit) {}"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom protocol-relative script literal",
        draft: wrap(
          custom(
            '<div class="wb-stack"><p class="wb-muted">x</p></div>',
            'function init(root, kit) { const u = "//evil.example/x"; }'
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom hardcoded color",
        draft: wrap(
          custom(
            '<div class="wb-stack"><p class="wb-muted" title="#ff0000">x</p></div>',
            "function init(root, kit) {}"
          )
        ),
        code: "invalid_custom_block",
      },
      {
        name: "custom missing init",
        draft: wrap(custom('<div class="wb-stack"><p class="wb-muted">x</p></div>', "const x = 1;")),
        code: "invalid_custom_block",
      },
      {
        name: "invalid template",
        draft: wrap("正文", "template: poster\n"),
        code: "invalid_template",
      },
      {
        name: "invalid theme",
        draft: wrap("正文", "theme: neon\n"),
        code: "invalid_theme",
      },
      {
        name: "invalid mode",
        draft: wrap("正文", "mode: sepia\n"),
        code: "invalid_mode",
      },
    ];
    for (const item of cases) {
      const res = buildLesson(root, item.draft);
      assert.equal(res.status, 2, `${item.name}: expected failure, got ${JSON.stringify(res.out)}`);
      assert.equal(res.err.error, "lesson_build_failed", item.name);
      assert.ok(Array.isArray(res.err.errors) && res.err.errors.length > 0, `${item.name}: errors list`);
      assert.ok(
        res.err.errors.some((error) => error.code === item.code),
        `${item.name}: expected ${item.code}, got ${JSON.stringify(res.err.errors.map((e) => e.code))}`
      );
      assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.built.html")), false, item.name);
      assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.am.md")), false, item.name);
      assert.equal(existsSync(join(root, ".workbench/lesson-c1-l2.am.html")), false, item.name);
    }
  });
});

check("lesson build does not count custom slots as demo controls", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const draft = [
      "---",
      "title: 校验",
      "---",
      "",
      "## 演示：交互实验",
      "",
      '```lesson-custom title="槽"',
      '<div class="wb-stack"><p class="wb-muted">静态内容</p></div>',
      "---script---",
      "function init(root, kit) {}",
      "```",
      "",
      "## 检索练习",
      "",
      "内容",
      "",
    ].join("\n");
    const res = buildLesson(root, draft);
    assert.equal(res.status, 2, JSON.stringify(res.out));
    assert.equal(res.err.error, "lesson_check_failed");
    assert.ok(
      res.err.errors.some((error) => error.code === "missing_interactive_demo"),
      JSON.stringify(res.err)
    );
  });
});

check("lesson checker rejects legacy pages and always enforces the built lesson baseline", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const legacy = lessonHtml();
    let res = run(["lesson", "check"], { cwd: root, input: legacy });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    assert.ok(res.err.errors.some((item) => item.code === "not_built_lesson"));

    const strictArg = run(["lesson", "check", "--strict"], { cwd: root, input: legacy });
    assert.equal(strictArg.status, 2);
    assert.equal(strictArg.err.error, "invalid_usage");

    const builtText = builtLessonHtml(root);
    res = run(["lesson", "check", "--input", "-"], { cwd: root, input: builtText });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.deepEqual(res.out.warnings, []);
    assert.equal(res.out.metrics.built, true);

    const noNav = builtText.replace('class="wb-lesson-nav"', 'class="x-nav"');
    res = run(["lesson", "check"], { cwd: root, input: noNav });
    assert.equal(res.status, 2);
    assert.ok(res.err.errors.some((item) => item.code === "missing_top_nav"));

    const noProgress = builtText.replace('role="progressbar"', 'role="x"');
    res = run(["lesson", "check"], { cwd: root, input: noProgress });
    assert.equal(res.status, 2);
    assert.ok(res.err.errors.some((item) => item.code === "missing_read_progress"));

    writeFile(join(root, "lessons/c1-0002-use-export-variables-信息.html"), legacy);
    res = run(["lesson", "check"], { cwd: root, input: legacy });
    assert.equal(res.status, 2);
    assert.ok(res.err.errors.some((item) => item.code === "not_built_lesson"));

    const tamperedBuilt = builtText.replace(/(script-src\s+)[^;]*/i, "$1'unsafe-inline'");
    res = run(["lesson", "check"], { cwd: root, input: tamperedBuilt });
    assert.equal(res.status, 2);
    const tamperedCodes = new Set(res.err.errors.map((item) => item.code));
    assert.ok(tamperedCodes.has("weak_csp"), JSON.stringify(res.err));
    assert.ok(tamperedCodes.has("script_csp_mismatch"), JSON.stringify(res.err));

    const publishStrict = run(["lesson", "publish", "--lesson-id", "c1-l2", "--strict"], {
      cwd: root,
      input: tamperedBuilt,
    });
    assert.equal(publishStrict.status, 2);
    assert.equal(publishStrict.err.error, "invalid_usage");

    res = run(["lesson", "publish", "--lesson-id", "c1-l2"], { cwd: root, input: tamperedBuilt });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    assert.ok(res.err.errors.some((item) => item.code === "weak_csp"));
  });
});

check("runtime pure functions: sandbox command subset and pattern matcher", () => {
  const base = {
    cwd: "/work",
    files: {
      "notes.txt": "alpha\nbeta\n",
      "deploy.log": "deploy\nerror\ndeploy ok\n",
      "data.csv": "a,1\nb,2\n",
      "dir/x.txt": "x",
    },
    vars: { NAME: "learner" },
    exported: ["NAME"],
    lastExit: 0,
  };
  const runSb = (command, state = base) => runtime.runSandbox(state, command);

  let res = runSb('echo "hi $NAME" \'${NAME}\' $((2+3*4))');
  assert.equal(res.stdout, "hi learner ${NAME} 14\n");
  assert.equal(res.exit, 0);

  res = runSb(
    "NAME=local; echo $NAME; export NAME=exported; env | grep NAME; SECRET=1; env"
  );
  assert.equal(res.stdout, "local\nNAME=exported\nNAME=exported\n");
  assert.equal(res.stderr, "");

  res = runSb("cat notes.txt | wc -l");
  assert.equal(res.stdout, "2\n");
  res = runSb("echo hi > out.txt; cat out.txt; echo more >> out.txt; cat out.txt");
  assert.equal(res.stdout, "hi\nhi\nmore\n");
  res = runSb("cat missing.txt");
  assert.equal(res.exit, 1);
  assert.ok(res.stderr.includes("No such file or directory"));

  res = runSb("false || echo ok; true && echo yes; false; echo $?");
  assert.equal(res.stdout, "ok\nyes\n1\n");

  res = runSb("echo $((2+3*4)) ${NAME:1:3} ${NAME:-none} ${MISSING:-fallback} ${NAME#le} ${NAME%er}");
  assert.equal(res.stdout, "14 ear learner fallback arner learn\n");

  res = runSb("grep -n deploy deploy.log");
  assert.equal(res.stdout, "1:deploy\n3:deploy ok\n");
  res = runSb("grep -c deploy deploy.log");
  assert.equal(res.stdout, "2\n");
  res = runSb("grep -vi deploy deploy.log");
  assert.equal(res.stdout, "error\n");
  res = runSb("printf 'b\\na\\na\\n' | sort | uniq -c");
  assert.equal(res.stdout, "2 a\n1 b\n");
  res = runSb("cut -d , -f 1 data.csv");
  assert.equal(res.stdout, "a\nb\n");
  res = runSb("echo hello | tr a-z A-Z");
  assert.equal(res.stdout, "HELLO\n");
  res = runSb("echo hello | tr -d l");
  assert.equal(res.stdout, "heo\n");
  res = runSb("printf 'a\\nb\\nc\\n' | head -n 2");
  assert.equal(res.stdout, "a\nb\n");
  res = runSb("printf 'a\\nb\\nc\\n' | tail -n 1");
  assert.equal(res.stdout, "c\n");
  res = runSb("echo *.txt");
  assert.equal(res.stdout, "notes.txt\n");
  res = runSb("false; echo $?");
  assert.equal(res.stdout, "1\n");

  res = runSb("foo bar");
  assert.equal(res.exit, 127);
  assert.equal(res.stderr, "sb: foo: command not supported in lesson sandbox\n");
  res = runSb("echo $(date)");
  assert.equal(res.exit, 127);
  assert.ok(res.stderr.includes("command not supported in lesson sandbox"));

  const sample = "Deploy\nerror\ndeploy ok";
  let match = runtime.matchLessonPattern({ mode: "regex", sample }, "^deploy", {});
  assert.equal(match.count, 1);
  assert.equal(match.display, "deploy ok");
  match = runtime.matchLessonPattern({ mode: "regex", sample }, "^deploy", { i: true, n: true });
  assert.equal(match.count, 2);
  assert.equal(match.display, "1: Deploy\n3: deploy ok");
  match = runtime.matchLessonPattern({ mode: "regex", sample }, "^deploy", { i: true, c: true });
  assert.equal(match.display, "2");
  match = runtime.matchLessonPattern({ mode: "regex", sample }, "^deploy", { v: true });
  assert.equal(match.count, 2);
  assert.equal(match.display, "Deploy\nerror");
  match = runtime.matchLessonPattern({ mode: "literal", sample: "Alpha\nbeta" }, "alpha", { i: true });
  assert.equal(match.count, 1);

  const targets = ["a.txt", ".hidden.txt", "b.md", "c.txt"];
  match = runtime.matchLessonPattern({ mode: "glob", targets }, "*.txt", {});
  assert.equal(match.count, 2);
  assert.deepEqual(match.all.map((item) => item.hit), [true, false, false, true]);
  match = runtime.matchLessonPattern({ mode: "glob", targets }, "*.txt", { v: true });
  assert.equal(match.count, 2);
  match = runtime.matchLessonPattern({ mode: "glob", targets }, "[ac].txt", {});
  assert.equal(match.count, 2);
  match = runtime.matchLessonPattern({ mode: "glob", targets }, "?.txt", {});
  assert.equal(match.count, 2);
  assert.equal(runtime.globToRegExp("*.txt").test("a.txt"), true);
  assert.equal(runtime.globToRegExp("*.txt").test("a.md"), false);
});

check("lesson publish resolves the host path, writes atomically, and removes built artifact and draft", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const target = "lessons/c1-0002-use-export-variables-信息.html";
    writeFile(join(root, target), "old");
    const html = builtLessonHtml(root);
    const input = writeState(root, "lesson-c1-l2.built.html", html);
    const draft = writeState(root, "lesson-c1-l2.draft.md", buildLessonDraft());
    const res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", input], { cwd: root });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, target);
    assert.deepEqual(res.out.warnings, []);
    assert.equal(readFileSync(join(root, target), "utf8"), html);
    assert.equal(existsSync(input), false);
    assert.equal(existsSync(draft), false);
  });
});

check("lesson publish reuses an existing lesson.file and falls back when it is missing", () => {
  withWorkspace((root) => {
    const collection = structuredClone(lessonCollection);
    collection.curricula[0].modules[0].lessons[0].file = "lessons/custom-l2.html";
    writeState(root, "curricula.json", collection);
    writeFile(join(root, "lessons/custom-l2.html"), "old");
    const rewritten = builtLessonHtml(root);
    let res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", "-"], {
      cwd: root,
      input: rewritten,
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "lessons/custom-l2.html");
    assert.equal(readFileSync(join(root, "lessons/custom-l2.html"), "utf8"), rewritten);

    rmSync(join(root, "lessons/custom-l2.html"));
    res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", "-"], {
      cwd: root,
      input: rewritten,
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "lessons/c1-0002-use-export-variables-信息.html");
    assert.equal(readFileSync(join(root, res.out.path), "utf8"), rewritten);
  });
});

check("lesson publish ignores lesson.file outside lessons/ and unsafe curriculum ids", () => {
  withWorkspace((root) => {
    writeFile(join(root, "MISSION.md"), "keep");
    const collection = structuredClone(lessonCollection);
    collection.curricula[0].modules[0].lessons[0].file = "MISSION.md";
    writeState(root, "curricula.json", collection);
    const html = builtLessonHtml(root);
    let res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", "-"], {
      cwd: root,
      input: html,
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "lessons/c1-0002-use-export-variables-信息.html");
    assert.equal(readFileSync(join(root, "MISSION.md"), "utf8"), "keep");

    const unsafe = structuredClone(lessonCollection);
    unsafe.curricula[0].id = "../escape";
    unsafe.curricula[0].modules[0].lessons[0].file = "";
    writeState(root, "curricula.json", unsafe);
    res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", "-"], {
      cwd: root,
      input: html,
    });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.equal(res.out.path, "lessons/0002-use-export-variables-信息.html");
    assert.equal(existsSync(join(root, "lessons", "0002-use-export-variables-信息.html")), true);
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

check("lesson check reports staged errors, built baseline, and metrics", () => {
  withWorkspace((root) => {
    writeState(root, "curricula.json", lessonCollection);
    const target = "lessons/c1-0002-use-export-variables-信息.html";
    const bad = "<!DOCTYPE html><html><head><title>T</title></head><body><h1>T</h1><p>短</p><script src=\"https://cdn.example/x.js\"></script><script>var x=1;</script></body></html>";
    let res = run(["lesson", "check"], { cwd: root, input: bad });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    const codes = new Set(res.err.errors.map((item) => item.code));
    for (const code of [
      "external_script",
      "missing_viewport",
      "missing_print_rules",
      "thin_content",
      "missing_top_nav",
      "no_demo_section",
      "no_practice_section",
      "not_built_lesson",
    ]) {
      assert.ok(codes.has(code), code);
    }
    assert.ok(res.err.stages.some((stage) => stage.id === "structure" && stage.status === "fail"));
    assert.ok(res.err.metrics.bytes > 0);

    const good = lessonHtml();
    res = run(["lesson", "check"], { cwd: root, input: good });
    assert.equal(res.status, 2);
    assert.ok(res.err.errors.some((item) => item.code === "not_built_lesson"));
    assert.equal(res.err.metrics.built, false);
    assert.equal(res.err.metrics.demoSection, true);
    assert.equal(res.err.metrics.practiceSection, true);
    assert.equal(res.err.metrics.svg, 1);
    assert.equal(res.err.metrics.topNav, true);
    assert.equal(res.err.metrics.readProgress, true);
    assert.equal(res.err.metrics.activeSection, true);
    assert.equal(res.err.metrics.demoControls, 2);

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

    rmSync(join(root, target), { force: true });
    res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", "-"], { cwd: root, input: bad });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");
    assert.equal(existsSync(join(root, target)), false);

    const sparse = "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>T</title><style>@media print {}</style></head><body><nav><span>正文</span></nav><h1>T</h1><p>" + "正文内容".repeat(90) + "</p><button>走</button><script>var x=1;</script></body></html>";
    res = run(["lesson", "check"], { cwd: root, input: sparse });
    assert.equal(res.status, 2);
    const sparseCodes = new Set(res.err.errors.map((item) => item.code));
    for (const code of ["missing_top_nav", "missing_read_progress", "missing_active_section_highlight", "no_demo_section", "not_built_lesson"]) {
      assert.ok(sparseCodes.has(code), code);
    }
    res = run(["lesson", "publish", "--lesson-id", "c1-l2", "--input", "-"], { cwd: root, input: sparse });
    assert.equal(res.status, 2);
    assert.equal(res.err.error, "lesson_check_failed");

    const bridged = lessonHtml().replace(
      /<script>[\s\S]*?<\/script>/,
      '<script>var x = 1;</script><script>/* wb:reading: */ window.__LEARN__={}; window.addEventListener("scroll", function () {}); document.querySelectorAll(".nav a").forEach(function (a) { a.classList.toggle("is-active", false); });</script>'
    );
    res = run(["lesson", "check"], { cwd: root, input: bridged });
    assert.equal(res.status, 2);
    assert.equal(res.err.metrics.activeSection, false);
    assert.ok(res.err.errors.some((item) => item.code === "missing_active_section_highlight"));

    const legacy = lessonHtml()
      .replace(/<style>[\s\S]*?<\/style>/, '<link rel="stylesheet" href="../assets/course.css">');
    res = run(["lesson", "check"], { cwd: root, input: legacy });
    assert.equal(res.status, 2);
    const legacyCodes = new Set(res.err.errors.map((item) => item.code));
    assert.ok(legacyCodes.has("local_stylesheet"));
    assert.ok(legacyCodes.has("missing_print_rules"));
    assert.ok(legacyCodes.has("missing_top_nav"));

    const built = builtLessonHtml(root);
    res = run(["lesson", "check", "--input", "-"], { cwd: root, input: built });
    assert.equal(res.status, 0, JSON.stringify(res.err));
    assert.deepEqual(res.out.warnings, []);
    assert.equal(res.out.metrics.built, true);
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
