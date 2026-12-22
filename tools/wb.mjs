#!/usr/bin/env node

import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";

const DRAFT_REL = ".workbench/curriculum.draft.json";
const MISSION_REL = "MISSION.md";
const PLACEHOLDERS = ["待主会话与你确认", "待填写", "_待"];
const MODES = new Set(["new", "adjust", "rewrite"]);

class WbError extends Error {
  constructor(code, message, details) {
    super(message);
    this.code = code;
    this.details = details;
  }
}

function usage() {
  return [
    "用法（在工作区根目录运行）：",
    "  node tools/wb.mjs mission set [--input <JSON文件|->]",
    "  node tools/wb.mjs curriculum draft [--input <JSON文件|->]",
    "  node tools/wb.mjs lesson prepare --lesson-id <课程id>",
    "  node tools/wb.mjs lesson publish --lesson-id <课程id> [--input <HTML文件|->]",
    "  node tools/wb.mjs note publish [--target <notes/...md>] [--input <Markdown文件|->]",
    "  node tools/wb.mjs record publish --dir <learning-records/...> [--input <Markdown文件|->]",
  ].join("\n");
}

const COMMAND_MAP = new Map([
  ["mission set", "mission-set"],
  ["curriculum draft", "curriculum-draft"],
  ["lesson prepare", "lesson-prepare"],
  ["lesson publish", "lesson-publish"],
  ["note publish", "note-publish"],
  ["record publish", "record-publish"],
]);

const OPTION_MAP = new Map([
  ["--input", "input"],
  ["--lesson-id", "lessonId"],
  ["--target", "target"],
  ["--dir", "dir"],
]);

function parseArgs(argv) {
  if (argv.includes("--help")) {
    return { help: true };
  }
  const command = COMMAND_MAP.get(`${argv[0] ?? ""} ${argv[1] ?? ""}`);
  if (!command) {
    throw new WbError("invalid_usage", usage());
  }
  const options = {};
  for (let i = 2; i < argv.length; i += 1) {
    const name = argv[i];
    const key = OPTION_MAP.get(name);
    if (!key) {
      throw new WbError("invalid_usage", `未知参数：${name}\n${usage()}`);
    }
    const value = argv[i + 1];
    if (value === undefined) {
      throw new WbError("invalid_usage", `${name} 需要参数值`);
    }
    options[key] = value;
    i += 1;
  }
  return { command, options };
}

function toPosix(value) {
  return String(value).replaceAll("\\", "/");
}

function isDir(path) {
  try {
    return statSync(path).isDirectory();
  } catch {
    return false;
  }
}

function findRoot() {
  const root = resolve(process.cwd());
  if (!isDir(join(root, ".workbench"))) {
    throw new WbError("workspace_not_found", "当前目录不是工作区根目录（缺少 .workbench）", {
      root: toPosix(root),
    });
  }
  return toPosix(root);
}

function parseJson(raw, code, label, details) {
  const text = String(raw).replace(/^\uFEFF/, "");
  try {
    return JSON.parse(text);
  } catch (error) {
    throw new WbError(code, `${label} 不是有效 JSON`, { ...details, detail: String(error?.message || error) });
  }
}

function readJsonFile(path, code, label) {
  let raw;
  try {
    raw = readFileSync(path, "utf8");
  } catch (error) {
    throw new WbError("read_failed", `${label} 读取失败`, { path: toPosix(path), detail: String(error?.message || error) });
  }
  return parseJson(raw, code, label, { path: toPosix(path) });
}

function readRawInput(inputOption) {
  if (inputOption === undefined || inputOption === "-") {
    return { text: readFileSync(0, "utf8"), absPath: null };
  }
  const absPath = resolve(inputOption);
  if (!existsSync(absPath)) {
    throw new WbError("input_not_found", `输入文件不存在：${toPosix(absPath)}`, { path: toPosix(absPath) });
  }
  try {
    return { text: readFileSync(absPath, "utf8"), absPath };
  } catch (error) {
    throw new WbError("read_failed", "输入文件读取失败", {
      path: toPosix(absPath),
      detail: String(error?.message || error),
    });
  }
}

function readInput(inputOption) {
  const source = readRawInput(inputOption);
  const details = source.absPath === null ? {} : { path: toPosix(source.absPath) };
  return {
    data: parseJson(source.text, "invalid_json", "输入", details),
    absPath: source.absPath,
  };
}

function textOf(value) {
  if (typeof value === "string") {
    return value.trim();
  }
  if (typeof value === "number" && Number.isFinite(value)) {
    return String(value);
  }
  return "";
}

function plainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function normalizeRel(raw) {
  const s = toPosix(raw);
  if (s.includes("\0")) {
    throw new WbError("invalid_resource", "资源路径包含非法字符");
  }
  if (s.startsWith("/") || s.startsWith("//") || /^[A-Za-z]:/.test(s)) {
    throw new WbError("invalid_resource", "资源路径必须是工作区相对路径");
  }
  const parts = [];
  for (const part of s.split("/")) {
    if (part === "..") {
      throw new WbError("invalid_resource", "资源路径不能跳出工作区");
    }
    if (part !== "." && part !== "") {
      parts.push(part);
    }
  }
  return parts.join("/");
}

function normalizeResources(list, root) {
  const out = [];
  const seen = new Set();
  const warnings = [];
  for (let i = 0; i < list.length; i += 1) {
    if (out.length >= 100) {
      break;
    }
    const item = list[i];
    if (typeof item !== "string") {
      warnings.push({ code: "resource_skipped", index: i, value: item });
      continue;
    }
    let value = item.trim().replaceAll("\\", "/");
    while (value.startsWith("./")) {
      value = value.slice(2);
    }
    if (value === "") {
      continue;
    }
    let rel;
    try {
      rel = normalizeRel(value);
    } catch {
      warnings.push({ code: "resource_skipped", index: i, value: item });
      continue;
    }
    if (rel === "" || seen.has(rel)) {
      continue;
    }
    seen.add(rel);
    out.push(rel);
    if (!existsSync(join(root, rel))) {
      warnings.push({ code: "resource_not_found", path: rel });
    }
  }
  return { resources: out, warnings };
}

function toMinutes(value) {
  if (value === undefined || value === null || value === "") {
    return 20;
  }
  const n = Number(value);
  if (!Number.isFinite(n)) {
    return 20;
  }
  const rounded = Math.floor(n + 0.5);
  if (rounded < 10) {
    return 10;
  }
  if (rounded > 60) {
    return 60;
  }
  return rounded;
}

function normalizeModules(input) {
  if (!Array.isArray(input.modules) || input.modules.length === 0) {
    throw new WbError("no_modules", "草稿必须包含非空的 modules 数组");
  }
  const modules = [];
  const warnings = [];
  for (let mi = 0; mi < input.modules.length; mi += 1) {
    const rawModule = input.modules[mi];
    if (!plainObject(rawModule) || !Array.isArray(rawModule.lessons)) {
      warnings.push({ code: "module_skipped", module: mi + 1 });
      continue;
    }
    const lessons = [];
    for (let li = 0; li < rawModule.lessons.length; li += 1) {
      const rawLesson = rawModule.lessons[li];
      const title = plainObject(rawLesson) ? textOf(rawLesson.title) : "";
      if (title === "") {
        warnings.push({ code: "lesson_skipped", module: mi + 1, lesson: li + 1 });
        continue;
      }
      lessons.push({
        title,
        objective: textOf(rawLesson.objective),
        minutes: toMinutes(rawLesson.minutes),
      });
    }
    if (lessons.length === 0) {
      warnings.push({ code: "module_skipped", module: mi + 1 });
      continue;
    }
    const title = textOf(rawModule.title) === "" ? `模块 ${mi + 1}` : textOf(rawModule.title);
    modules.push({ title, goal: textOf(rawModule.goal), lessons });
  }
  if (modules.length === 0) {
    throw new WbError("no_modules", "草稿没有可用的模块或课程");
  }
  return { modules, warnings };
}

function readPending(root) {
  const path = join(root, ".workbench/curriculum.pending.json");
  if (!existsSync(path)) {
    return null;
  }
  const raw = readJsonFile(path, "invalid_json", "curriculum.pending.json");
  if (!plainObject(raw)) {
    throw new WbError("invalid_json", "curriculum.pending.json 必须是对象");
  }
  return {
    targetId: textOf(raw.targetId),
    mode: textOf(raw.mode),
    name: textOf(raw.name),
    intent: textOf(raw.intent),
    resources: Array.isArray(raw.resources)
      ? raw.resources.filter((item) => typeof item === "string")
      : [],
  };
}

function normalizeCollection(raw) {
  const source = plainObject(raw) ? raw : {};
  const curricula = Array.isArray(source.curricula)
    ? source.curricula.filter((item) => plainObject(item))
    : [];
  let currentId = textOf(source.currentId);
  if (currentId === "" || !curricula.some((item) => textOf(item.id) === currentId)) {
    currentId = curricula.length > 0 ? textOf(curricula[0].id) : "";
  }
  return { schemaVersion: 2, currentId, curricula };
}

function readCollection(root) {
  const primary = join(root, ".workbench/curricula.json");
  if (!existsSync(primary)) {
    return { schemaVersion: 2, currentId: "", curricula: [] };
  }
  return normalizeCollection(readJsonFile(primary, "invalid_json", "curricula.json"));
}

function findCurriculum(collection, id) {
  if (!id) {
    return null;
  }
  return collection.curricula.find((item) => textOf(item.id) === id) || null;
}

function nextCurriculumId(collection) {
  let max = 0;
  for (const item of collection.curricula) {
    const match = /^c(\d+)$/.exec(textOf(item.id));
    if (match) {
      max = Math.max(max, Number(match[1]));
    }
  }
  return `c${max + 1}`;
}

function validCurriculumId(id) {
  return /^[A-Za-z0-9_-]+$/.test(id);
}

function writeAtomic(path, content) {
  mkdirSync(dirname(path), { recursive: true });
  const temp = `${path}.tmp-${process.pid}-${Date.now()}`;
  try {
    writeFileSync(temp, content, "utf8");
    renameSync(temp, path);
  } catch (error) {
    try {
      rmSync(temp, { force: true });
    } catch {
      // Ignore cleanup failures; the original error is more useful.
    }
    throw new WbError("write_failed", `写入失败：${toPosix(path)}`, {
      path: toPosix(path),
      detail: String(error?.message || error),
    });
  }
}

function consumeInput(absPath, root, outputPath) {
  if (!absPath) {
    return null;
  }
  const rel = toPosix(relative(resolve(root), absPath));
  if (!rel.startsWith(".workbench/") || resolve(absPath) === resolve(outputPath)) {
    return null;
  }
  try {
    rmSync(absPath, { force: true });
    return rel;
  } catch {
    return null;
  }
}

function normalizeNoteTags(input) {
  const out = [];
  const seen = new Set();
  for (const raw of String(input ?? "").split(/[,，、]/)) {
    if (out.length >= 6) {
      break;
    }
    let tag = raw.trim().replace(/^#+/, "").trim();
    tag = Array.from(tag).slice(0, 24).join("");
    if (tag !== "" && !seen.has(tag)) {
      seen.add(tag);
      out.push(tag);
    }
  }
  return out;
}

function normalizeMarkdown(raw) {
  return String(raw ?? "")
    .replace(/^\uFEFF/, "")
    .replace(/\r\n?/g, "\n");
}

function parseHeadingBody(content, missingTitleMessage, emptyBodyMessage) {
  const start = content.search(/\S/);
  if (start < 0) {
    throw new WbError("missing_title", missingTitleMessage);
  }
  const trimmed = content.slice(start);
  const newline = trimmed.indexOf("\n");
  const firstLine = (newline >= 0 ? trimmed.slice(0, newline) : trimmed).replace(/\r$/, "");
  if (!firstLine.startsWith("# ")) {
    throw new WbError("missing_title", missingTitleMessage);
  }
  const title = firstLine.slice(2).trim();
  if (title === "") {
    throw new WbError("missing_title", missingTitleMessage);
  }
  const body = (newline >= 0 ? trimmed.slice(newline + 1) : "").trim();
  if (body === "" && emptyBodyMessage !== "") {
    throw new WbError("empty_body", emptyBodyMessage);
  }
  return { title, body };
}

function parseNoteForPublish(raw) {
  const normalized = normalizeMarkdown(raw);
  let body = normalized;
  let tags = [];
  const comment = normalized.match(/^\s*`?<!--([\s\S]*?)-->/);
  if (comment) {
    const tagMatch = comment[1].match(/^\s*[Ww][Bb]-[Tt][Aa][Gg][Ss]\s*:\s*([^\n]*?)\s*$/);
    if (tagMatch) {
      tags = normalizeNoteTags(tagMatch[1]);
      let after = normalized.slice(comment[0].length);
      if (after.startsWith("`")) {
        after = after.slice(1);
      }
      const newline = after.indexOf("\n");
      body = newline >= 0 ? after.slice(newline + 1) : "";
    }
  }
  const parsed = parseHeadingBody(body, "笔记缺少 # 标题 行", "");
  return { title: parsed.title, tags, body: parsed.body };
}

function readNotePaths(root) {
  const path = join(root, ".workbench/notes.json");
  if (!existsSync(path)) {
    return new Set();
  }
  const raw = readJsonFile(path, "notes_invalid", "notes.json");
  const items = plainObject(raw) && Array.isArray(raw.items) ? raw.items : [];
  const paths = new Set();
  for (const item of items) {
    if (plainObject(item) && typeof item.path === "string") {
      paths.add(item.path);
    }
  }
  return paths;
}

function pad2(value) {
  return String(value).padStart(2, "0");
}

function noteFileName(title, date) {
  return `notes/${String(date.getFullYear()).padStart(4, "0")}-${pad2(date.getMonth() + 1)}-${pad2(date.getDate())}-${slugTitle(title, 36)}-${pad2(date.getHours())}${pad2(date.getMinutes())}.md`;
}

function uniqueNotePath(root, title) {
  const taken = readNotePaths(root);
  const base = Date.now();
  for (let offset = 0; offset <= 1440; offset += 1) {
    const rel = noteFileName(title, new Date(base + offset * 60000));
    if (!taken.has(rel) && !existsSync(join(root, rel))) {
      return rel;
    }
  }
  return noteFileName(title, new Date(base));
}

function renderNote(title, tags, body) {
  const tagLine = tags.length > 0 ? `<!-- wb-tags: ${tags.join(", ")} -->\n` : "";
  const bodySuffix = body === "" ? "" : `\n\n${body}`;
  return `${tagLine}# ${title}${bodySuffix}\n`;
}

function parseRecordForPublish(raw) {
  const parsed = parseHeadingBody(
    normalizeMarkdown(raw),
    "学习记录缺少 # 标题 行",
    "学习记录正文不能为空"
  );
  return { title: parsed.title, body: parsed.body, rendered: `# ${parsed.title}\n\n${parsed.body}\n` };
}

function nextRecordNumber(dirAbs) {
  if (!existsSync(dirAbs)) {
    return 1;
  }
  let max = 0;
  for (const name of readdirSync(dirAbs)) {
    const match = name.match(/^(\d{4})-.*\.md$/);
    if (match) {
      max = Math.max(max, Number(match[1]));
    }
  }
  return max + 1;
}

function buildRecordPublish(root, dirOption, rawMarkdown) {
  const rawDir = textOf(dirOption);
  if (rawDir === "") {
    throw new WbError("missing_dir", "必须提供 --dir");
  }
  let dir = "";
  try {
    dir = normalizeRel(rawDir);
  } catch {
    throw new WbError("invalid_dir", "学习记录目录必须是工作区相对路径", { dir: rawDir });
  }
  if (!/^learning-records\/[^/]+$/.test(dir)) {
    throw new WbError("invalid_dir", "学习记录目录必须是 learning-records/<curriculum-id>", { dir });
  }
  const parsed = parseRecordForPublish(rawMarkdown);
  const bytes = Buffer.byteLength(parsed.rendered, "utf8");
  if (bytes > 256 * 1024) {
    throw new WbError("too_large", "学习记录超过 256 KiB 限制", { bytes });
  }
  const dirAbs = join(root, dir);
  let number = nextRecordNumber(dirAbs);
  let target = "";
  while (true) {
    target = `${dir}/${String(number).padStart(4, "0")}-${slugTitle(parsed.title, 50)}.md`;
    if (!existsSync(join(root, target))) {
      break;
    }
    number += 1;
  }
  const absPath = join(root, target);
  writeAtomic(absPath, parsed.rendered);
  return {
    path: target,
    absPath: toPosix(absPath),
    title: parsed.title,
    number,
    bytes,
  };
}

function buildNotePublish(root, targetOption, rawMarkdown) {
  const parsed = parseNoteForPublish(rawMarkdown);
  const rendered = renderNote(parsed.title, parsed.tags, parsed.body);
  const bytes = Buffer.byteLength(rendered, "utf8");
  if (bytes > 2 * 1024 * 1024) {
    throw new WbError("too_large", "笔记文件超过 2 MiB 限制", { bytes });
  }
  let target = "";
  if (targetOption !== undefined) {
    const rawTarget = textOf(targetOption);
    if (rawTarget === "") {
      throw new WbError("invalid_target", "笔记目标路径不能为空");
    }
    try {
      target = normalizeRel(rawTarget);
    } catch {
      throw new WbError("invalid_target", "笔记目标必须是工作区相对路径", { target: rawTarget });
    }
    if (!target.startsWith("notes/") || !target.endsWith(".md")) {
      throw new WbError("invalid_target", "笔记目标必须位于 notes/ 且以 .md 结尾", { target });
    }
  } else {
    target = uniqueNotePath(root, parsed.title);
  }
  const absPath = join(root, target);
  writeAtomic(absPath, rendered);
  return {
    path: target,
    absPath: toPosix(absPath),
    title: parsed.title,
    tags: parsed.tags,
    bytes,
  };
}

function findLessonEntry(collection, lessonId) {
  for (const curriculum of collection.curricula) {
    const modules = Array.isArray(curriculum.modules) ? curriculum.modules : [];
    for (const moduleItem of modules) {
      const lessons = plainObject(moduleItem) && Array.isArray(moduleItem.lessons) ? moduleItem.lessons : [];
      for (const lesson of lessons) {
        if (plainObject(lesson) && textOf(lesson.id) === lessonId) {
          return { curriculum, lesson };
        }
      }
    }
  }
  return null;
}

function slugTitle(title, maxCps) {
  let out = "";
  let count = 0;
  let lastDash = true;
  for (const char of String(title ?? "")) {
    const cp = char.codePointAt(0);
    const isAsciiAlnum = (cp >= 48 && cp <= 57) || (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122);
    const isPunctuation =
      cp >= 0x80 &&
      ((cp >= 0x2000 && cp <= 0x206f) ||
        (cp >= 0x3000 && cp <= 0x303f) ||
        (cp >= 0xff00 && cp <= 0xff0f) ||
        (cp >= 0xff1a && cp <= 0xff20) ||
        (cp >= 0xff3b && cp <= 0xff40) ||
        (cp >= 0xff5b && cp <= 0xff65));
    const accepted = isAsciiAlnum || (cp >= 0x80 && !isPunctuation);
    if (accepted) {
      if (count >= maxCps) {
        break;
      }
      out += cp >= 65 && cp <= 90 ? String.fromCodePoint(cp + 32) : char;
      count += 1;
      lastDash = false;
    } else if (!lastDash && count < maxCps) {
      out += "-";
      lastDash = true;
    }
  }
  const slug = out.replace(/^-+|-+$/g, "");
  return slug === "" ? "lesson" : slug;
}

function lessonNumber(lesson) {
  const value = Number(lesson?.no);
  const number = Number.isFinite(value) && lesson?.no !== null && lesson?.no !== "" ? Math.trunc(value) : 1;
  return String(number).padStart(4, "0");
}

function lessonFileName(curriculumId, lesson) {
  const prefix = curriculumId === "" ? "" : `${curriculumId}-`;
  return `lessons/${prefix}${lessonNumber(lesson)}-${slugTitle(lesson?.title, 50)}.html`;
}

function resolveLessonEntry(root, lessonId) {
  const id = textOf(lessonId);
  if (id === "") {
    throw new WbError("missing_lesson_id", "必须提供 --lesson-id");
  }
  const collection = readCollection(root);
  const entry = findLessonEntry(collection, id);
  if (!entry) {
    throw new WbError("lesson_not_found", `课纲中不存在课程：${id}`, { lessonId: id });
  }
  let target = "";
  const existing = textOf(entry.lesson.file);
  if (existing !== "") {
    let rel = "";
    try {
      rel = normalizeRel(existing);
    } catch {
      rel = "";
    }
    if (rel !== "" && existsSync(join(root, rel))) {
      target = rel;
    }
  }
  if (target === "") {
    target = lessonFileName(textOf(entry.curriculum.id), entry.lesson);
  }
  return { id, entry, target };
}

function lessonInputPath(root, lessonId) {
  const safe = String(lessonId).replace(/[^A-Za-z0-9_-]/g, "_");
  const rel = `.workbench/lesson-${safe}.input.html`;
  return { rel, abs: join(root, rel) };
}

function buildLessonPrepare(root, lessonId) {
  const resolved = resolveLessonEntry(root, lessonId);
  const input = lessonInputPath(root, resolved.id);
  const targetAbs = join(root, resolved.target);
  let content = "";
  let existed = false;
  if (existsSync(targetAbs) && statSync(targetAbs).isFile()) {
    content = readFileSync(targetAbs, "utf8");
    existed = true;
  }
  writeAtomic(input.abs, content);
  return {
    lessonId: resolved.id,
    target: resolved.target,
    targetAbs: toPosix(targetAbs),
    input: input.rel,
    inputAbs: toPosix(input.abs),
    existing: existed,
  };
}

function buildLessonPublish(root, lessonId, rawHtml) {
  const resolved = resolveLessonEntry(root, lessonId);
  const content = String(rawHtml ?? "").replace(/^\uFEFF/, "");
  if (content.trim() === "") {
    throw new WbError("empty_file", "课程 HTML 内容为空");
  }
  const bytes = Buffer.byteLength(content, "utf8");
  if (bytes > 2 * 1024 * 1024) {
    throw new WbError("too_large", "课程文件超过 2 MiB 限制", { bytes });
  }
  const absPath = join(root, resolved.target);
  writeAtomic(absPath, content);
  return {
    lessonId: resolved.id,
    title: textOf(resolved.entry.lesson.title),
    path: resolved.target,
    absPath: toPosix(absPath),
    bytes,
  };
}

function buildMission(root, input) {
  if (!plainObject(input)) {
    throw new WbError("invalid_json", "MISSION 输入必须是 JSON 对象");
  }
  for (const field of ["title", "why", "success", "constraints", "out_of_scope"]) {
    if (!Object.prototype.hasOwnProperty.call(input, field)) {
      throw new WbError("missing_field", `缺少字段 ${field}`, { field });
    }
  }
  const title = textOf(input.title);
  if (title === "") {
    throw new WbError("missing_field", "title 不能为空", { field: "title" });
  }
  if (/[\r\n]/.test(title)) {
    throw new WbError("invalid_field", "title 必须是单行文本", { field: "title" });
  }
  const why = textOf(input.why);
  if (why === "") {
    throw new WbError("missing_field", "why 不能为空", { field: "why" });
  }
  const lists = {};
  for (const field of ["success", "constraints", "out_of_scope"]) {
    if (!Array.isArray(input[field])) {
      throw new WbError("invalid_field", `${field} 必须是字符串数组`, { field });
    }
    if (input[field].length === 0) {
      throw new WbError("missing_field", `${field} 至少需要一项`, { field });
    }
    const items = [];
    for (let i = 0; i < input[field].length; i += 1) {
      const item = textOf(input[field][i]);
      if (item === "") {
        throw new WbError("invalid_field", `${field} 第 ${i + 1} 项不能为空`, { field, index: i });
      }
      if (/[\r\n]/.test(item)) {
        throw new WbError("invalid_field", `${field} 第 ${i + 1} 项必须是单行文本`, { field, index: i });
      }
      items.push(item);
    }
    lists[field] = items;
  }
  const checkPlaceholder = (value, field) => {
    for (const token of PLACEHOLDERS) {
      if (value.includes(token)) {
        throw new WbError("placeholder_text", `${field} 含有模板占位文本：${token}`, { field, token });
      }
    }
  };
  checkPlaceholder(title, "title");
  checkPlaceholder(why, "why");
  for (const field of ["success", "constraints", "out_of_scope"]) {
    for (let i = 0; i < lists[field].length; i += 1) {
      checkPlaceholder(lists[field][i], `${field}[${i}]`);
    }
  }
  const content = [
    `# Mission: ${title}`,
    "",
    "## Why",
    why,
    "",
    "## Success looks like",
    ...lists.success.map((item) => `- ${item}`),
    "",
    "## Constraints",
    ...lists.constraints.map((item) => `- ${item}`),
    "",
    "## Out of scope",
    ...lists.out_of_scope.map((item) => `- ${item}`),
    "",
  ].join("\n");
  const outputPath = join(root, MISSION_REL);
  writeAtomic(outputPath, content);
  return {
    path: toPosix(outputPath),
    title,
    bytes: content.length,
    ready: true,
  };
}

function resolveDraftMode(input, pending) {
  let mode = textOf(input.mode);
  if (pending) {
    const pendingMode = textOf(pending.mode);
    if (!MODES.has(pendingMode)) {
      throw new WbError("invalid_json", `待确认课纲的 mode 无效：${pendingMode || "（空）"}`, { mode: pendingMode });
    }
    if (mode !== "" && mode !== pendingMode) {
      throw new WbError("target_mismatch", `草稿 mode 与待确认课纲不一致：期望 ${pendingMode}`, {
        actualMode: mode,
        expectedMode: pendingMode,
        expectedTargetId: pending.targetId,
      });
    }
    return pendingMode;
  }
  if (!MODES.has(mode)) {
    throw new WbError("invalid_json", '没有待确认课纲时，输入 JSON 必须提供 mode："new"、"adjust" 或 "rewrite"');
  }
  return mode;
}

function resolveDraftTarget(input, mode, pending, collection) {
  if (pending) {
    const targetId = pending.targetId;
    const requestedTarget = textOf(input.targetId);
    if (requestedTarget !== "" && requestedTarget !== targetId) {
      throw new WbError("target_mismatch", `草稿 targetId 与待确认课纲不一致：期望 ${targetId}`, {
        actualTargetId: requestedTarget,
        expectedMode: pending.mode,
        expectedTargetId: targetId,
      });
    }
    if (mode === "new") {
      if (findCurriculum(collection, targetId)) {
        throw new WbError("target_exists", `目标课纲已存在：${targetId}`, { targetId });
      }
      return { targetId, targetCurriculum: null };
    }
    const targetCurriculum = findCurriculum(collection, targetId);
    if (!targetCurriculum) {
      throw new WbError("target_missing", `目标课纲不存在：${targetId}`, { targetId });
    }
    return { targetId, targetCurriculum };
  }
  if (mode === "new") {
    const desired = textOf(input.targetId);
    const targetId = validCurriculumId(desired) && !findCurriculum(collection, desired) ? desired : nextCurriculumId(collection);
    return { targetId, targetCurriculum: null };
  }
  const desired = textOf(input.targetId);
  const requested = desired !== "" ? findCurriculum(collection, desired) : null;
  if (requested) {
    return { targetId: desired, targetCurriculum: requested };
  }
  const currentId = textOf(collection.currentId);
  const current = currentId !== "" ? findCurriculum(collection, currentId) : null;
  if (current) {
    return { targetId: currentId, targetCurriculum: current };
  }
  throw new WbError("no_current", "没有当前课纲，无法调整或重写", { targetId: desired });
}

function resolveDraftNameIntent(input, mode, targetCurriculum, targetId) {
  let name = textOf(input.name);
  let intent = textOf(input.intent);
  if (mode === "new") {
    if (name === "") {
      throw new WbError("missing_name", "新建课纲必须提供 name", { targetId });
    }
    if (intent === "") {
      throw new WbError("missing_intent", "新建课纲必须提供 intent", { targetId });
    }
    return { name, intent };
  }
  if (name === "") {
    name = textOf(targetCurriculum?.name);
  }
  if (intent === "") {
    intent = textOf(targetCurriculum?.intent);
  }
  return { name, intent };
}

function resolveDraftResources(input, pending, targetCurriculum, root) {
  let resourcesInput;
  if (Array.isArray(input.resources)) {
    resourcesInput = input.resources;
  } else if (pending && Array.isArray(pending.resources)) {
    resourcesInput = pending.resources;
  } else {
    resourcesInput = Array.isArray(targetCurriculum?.resources) ? targetCurriculum.resources : [];
  }
  return normalizeResources(resourcesInput, root);
}

function resolveDraftRestart(input, mode, pending) {
  if (input.restart !== undefined && typeof input.restart !== "boolean") {
    throw new WbError("invalid_json", "restart 必须是布尔值", { field: "restart" });
  }
  if (pending !== null) {
    const expectedRestart = pending.mode === "rewrite";
    if (input.restart !== undefined && input.restart !== expectedRestart) {
      throw new WbError("target_mismatch", "待确认课纲的 restart 由 pending 锁定", {
        field: "restart",
        expectedRestart,
      });
    }
    return expectedRestart;
  }
  return mode !== "new" && input.restart === true;
}

function buildCurriculumDraft(root, input) {
  if (!plainObject(input)) {
    throw new WbError("invalid_json", "课纲草稿输入必须是 JSON 对象");
  }
  const pending = readPending(root);
  const collection = readCollection(root);
  const mode = resolveDraftMode(input, pending);
  const target = resolveDraftTarget(input, mode, pending, collection);
  const { name, intent } = resolveDraftNameIntent(input, mode, target.targetCurriculum, target.targetId);
  const resourceResult = resolveDraftResources(input, pending, target.targetCurriculum, root);
  const modulesResult = normalizeModules(input);
  const restart = resolveDraftRestart(input, mode, pending);
  const draft = {
    schemaVersion: 2,
    mode,
    targetId: target.targetId,
    ...(restart ? { restart: true } : {}),
    name,
    intent,
    resources: resourceResult.resources,
    modules: modulesResult.modules,
  };
  const outputPath = join(root, DRAFT_REL);
  writeAtomic(outputPath, `${JSON.stringify(draft, null, 2)}\n`);
  const lessonCount = modulesResult.modules.reduce((sum, module) => sum + module.lessons.length, 0);
  return {
    path: toPosix(outputPath),
    mode,
    targetId: target.targetId,
    name,
    intent,
    resources: resourceResult.resources.length,
    modules: modulesResult.modules.length,
    lessons: lessonCount,
    restart,
    warnings: [...resourceResult.warnings, ...modulesResult.warnings],
  };
}

function finishPublish(command, root, result, inputAbs, outputAbs) {
  const target = outputAbs;
  const removedInput = consumeInput(inputAbs, root, target);
  const payload = { ok: true, command, root, ...result };
  if (removedInput !== null) {
    payload.removedInput = removedInput;
  }
  process.stdout.write(`${JSON.stringify(payload)}\n`);
}

function main() {
  const parsed = parseArgs(process.argv.slice(2));
  if (parsed.help) {
    process.stdout.write(`${usage()}\n`);
    return;
  }
  const { command, options } = parsed;
  const root = findRoot();
  if (command === "lesson-prepare") {
    const result = buildLessonPrepare(root, options.lessonId);
    process.stdout.write(`${JSON.stringify({ ok: true, command, root, ...result })}\n`);
    return;
  }
  if (command === "lesson-publish") {
    const { text, absPath } = readRawInput(options.input);
    const result = buildLessonPublish(root, options.lessonId, text);
    finishPublish(command, root, result, absPath, resolve(result.absPath));
    return;
  }
  if (command === "note-publish") {
    const { text, absPath } = readRawInput(options.input);
    const result = buildNotePublish(root, options.target, text);
    finishPublish(command, root, result, absPath, resolve(result.absPath));
    return;
  }
  if (command === "record-publish") {
    const { text, absPath } = readRawInput(options.input);
    const result = buildRecordPublish(root, options.dir, text);
    finishPublish(command, root, result, absPath, resolve(result.absPath));
    return;
  }
  const { data, absPath } = readInput(options.input);
  const result = command === "mission-set" ? buildMission(root, data) : buildCurriculumDraft(root, data);
  const outputPath = join(root, command === "mission-set" ? MISSION_REL : DRAFT_REL);
  finishPublish(command, root, result, absPath, outputPath);
}

try {
  main();
} catch (error) {
  const code = error instanceof WbError ? error.code : "unexpected_error";
  const details = error instanceof WbError && error.details !== undefined ? error.details : {};
  const message = error instanceof Error ? error.message : String(error);
  process.stderr.write(`${JSON.stringify({ ok: false, error: code, message, ...details })}\n`);
  process.exitCode = 2;
}
