#!/usr/bin/env node

import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import {
  buildLessonArtifacts,
  BuilderError,
  extractEmbeddedDraft,
  lessonPaths,
  safeLessonId,
} from "./lesson_builder.mjs";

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
    "  node tools/wb.mjs lesson build --lesson-id <课程id> [--input <draft.md|->] [--am <am.mjs>] [--template <doc|sheet>] [--theme <paper|blueprint|shadcn>] [--mode <auto|light|dark>]（theme/mode 省略时由 am 默认）",
    "  node tools/wb.mjs lesson check [--lesson-id <课程id>] [--strict] [--input <HTML文件|->]",
    "  node tools/wb.mjs lesson publish --lesson-id <课程id> [--strict] [--input <HTML文件|->]",
    "  node tools/wb.mjs note publish [--target <notes/...md>] [--input <Markdown文件|->]",
    "  node tools/wb.mjs record publish --dir <learning-records/...> [--input <Markdown文件|->]",
  ].join("\n");
}

const COMMAND_MAP = new Map([
  ["mission set", "mission-set"],
  ["curriculum draft", "curriculum-draft"],
  ["lesson prepare", "lesson-prepare"],
  ["lesson build", "lesson-build"],
  ["lesson check", "lesson-check"],
  ["lesson publish", "lesson-publish"],
  ["note publish", "note-publish"],
  ["record publish", "record-publish"],
]);

const OPTION_MAP = new Map([
  ["--input", "input"],
  ["--lesson-id", "lessonId"],
  ["--target", "target"],
  ["--dir", "dir"],
  ["--am", "am"],
  ["--theme", "theme"],
  ["--template", "template"],
  ["--mode", "mode"],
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
    if (name === "--strict") {
      options.strict = true;
      continue;
    }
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
  const raw = String(curriculumId ?? "");
  const prefix = /^[A-Za-z0-9_-]+$/.test(raw) ? `${raw}-` : "";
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
    if (rel !== "" && /^lessons\/.*\.html$/i.test(rel) && existsSync(join(root, rel))) {
      target = rel;
    }
  }
  if (target === "") {
    target = lessonFileName(textOf(entry.curriculum.id), entry.lesson);
  }
  return { id, entry, target };
}

function lessonInputPath(root, lessonId) {
  const safe = safeLessonId(lessonId);
  const rel = `.workbench/lesson-${safe}.input.html`;
  return { rel, abs: join(root, rel) };
}

function buildLessonPrepare(root, lessonId) {
  const resolved = resolveLessonEntry(root, lessonId);
  const paths = lessonPaths(root, resolved.id);
  const targetAbs = join(root, resolved.target);
  mkdirSync(join(root, ".workbench"), { recursive: true });
  if (existsSync(targetAbs) && statSync(targetAbs).isFile()) {
    const content = readFileSync(targetAbs, "utf8");
    const draft = extractEmbeddedDraft(content);
    if (draft !== null) {
      writeAtomic(paths.draftAbs, draft);
      rmSync(paths.inputAbs, { force: true });
      return {
        lessonId: resolved.id,
        target: resolved.target,
        targetAbs: toPosix(targetAbs),
        input: paths.draftRel,
        inputAbs: toPosix(paths.draftAbs),
        existing: true,
        format: "draft",
      };
    }
    writeAtomic(paths.inputAbs, content);
    return {
      lessonId: resolved.id,
      target: resolved.target,
      targetAbs: toPosix(targetAbs),
      input: paths.inputRel,
      inputAbs: toPosix(paths.inputAbs),
      existing: true,
      format: "html",
    };
  }
  writeAtomic(paths.draftAbs, "");
  rmSync(paths.inputAbs, { force: true });
  return {
    lessonId: resolved.id,
    target: resolved.target,
    targetAbs: toPosix(targetAbs),
    input: paths.draftRel,
    inputAbs: toPosix(paths.draftAbs),
    existing: false,
    format: "draft",
  };
}

function analyzeLessonHtml(rawHtml, options = {}) {
  const content = String(rawHtml ?? "").replace(/^\uFEFF/, "");
  const strict = options.strict !== false;
  const qualitySeverity = strict ? "error" : "warning";
  const issues = [];
  const add = (stage, severity, code, message, hint) => issues.push({ stage, severity, code, message, hint });
  const bytes = Buffer.byteLength(content, "utf8");
  const styleText = [...content.matchAll(/<style\b[^>]*>([\s\S]*?)<\/style>/gi)].map((m) => m[1]).join("\n");
  const scripts = [...content.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)];
  const inlineScripts = scripts.filter((m) => !/\bsrc\s*=/i.test(m[1]) && m[2].trim() !== "").length;
  const cspMetas = [...content.matchAll(/<meta\b[^>]*http-equiv=["']Content-Security-Policy["'][^>]*>/gi)];
  const built =
    /<body[^>]*\bdata-wb-lesson="1"/i.test(content) &&
    /<textarea\b[^>]*\bid=["']wb-lesson-source["']/i.test(content) &&
    /<meta\s+name=["']generator["']\s+content=["']Answer me with HTML/i.test(content) &&
    cspMetas.length > 0;
  const markup = content
    .replace(/<script\b[\s\S]*?<\/script>/gi, " ")
    .replace(/<style\b[\s\S]*?<\/style>/gi, " ");
  const visible = content
    .replace(/<script\b[\s\S]*?<\/script>/gi, " ")
    .replace(/<style\b[\s\S]*?<\/style>/gi, " ")
    .replace(/<[^>]+>/g, " ")
    .replace(/&[a-z#0-9]+;/gi, " ")
    .replace(/\s+/g, " ")
    .trim();
  const textChars = visible.length;
  const count = (re) => (content.match(re) || []).length;
  const h1 = count(/<h1\b/gi);
  const headings = count(/<h[1-6]\b/gi);
  const nativeControls = count(/<(?:button|input|select|textarea|summary)\b/gi);
  const componentBlocks = built ? count(/data-wb-block="(?:step|state|compare|matcher|flow|sandbox)"/gi) : 0;
  const controls = nativeControls + componentBlocks;
  const links = count(/<a\b[^>]*\bhref\s*=/gi);
  const svg = count(/<svg\b/gi);
  const canvas = count(/<canvas\b/gi);
  const tables = count(/<table\b/gi);
  const headingMatches = [...content.matchAll(/<h[1-6]\b[^>]*>([\s\S]*?)<\/h[1-6]>/gi)];
  const headingText = headingMatches.map((m) => m[1]).join(" ");
  const demoHeadingPattern = /实验|演示|演算|推演|模拟|探索|可视化|互动|lab|demo|simulation|explorer/i;
  const practiceHeadingPattern = /练习|自测|检索|测验|检查点|quiz|practice|exercise/i;
  const demoSection = demoHeadingPattern.test(headingText);
  const practiceSection = practiceHeadingPattern.test(headingText);
  let demoControls = 0;
  for (let i = 0; i < headingMatches.length; i += 1) {
    const heading = headingMatches[i];
    if (!demoHeadingPattern.test(heading[1])) {
      continue;
    }
    const start = heading.index + heading[0].length;
    const end = i + 1 < headingMatches.length ? headingMatches[i + 1].index : content.length;
    const block = content.slice(start, end);
    const native = (block.match(/<(?:button|input|select|textarea)\b/gi) || []).length;
    const components = built
      ? (block.match(/data-wb-block="(?:step|state|compare|matcher|flow|sandbox)"/g) || []).length
      : 0;
    const count = native + components;
    if (count > demoControls) {
      demoControls = count;
    }
  }
  const idCounts = new Map();
  for (const match of markup.matchAll(/<[a-z][^>]*\bid\s*=\s*["']([^"']+)["']/gi)) {
    idCounts.set(match[1], (idCounts.get(match[1]) || 0) + 1);
  }
  const duplicateIds = [...idCounts.entries()].filter(([, count]) => count > 1).map(([id]) => id);
  const printRules = /@media\s+print/i.test(styleText);
  const reducedMotion = /prefers-reduced-motion/i.test(styleText);
  const responsive = /@media[^{]*max-width/i.test(styleText);
  const focusStyle = /:focus-visible|:focus\b/i.test(styleText);
  const liveFeedback = /aria-live\s*=|role\s*=\s*["'](?:status|log|alert)/i.test(content);
  const hasNavElement = /<nav\b/i.test(content);
  const stickyNav =
    hasNavElement &&
    [...styleText.matchAll(/([^{}]+)\{([^{}]*)\}/g)].some(
      (m) =>
        /position\s*:\s*(?:sticky|fixed)/i.test(m[2]) &&
        /(?:^|[\s,>+~.])(?:nav|wb-lesson-nav|topbar|top-bar|topnav|site-nav|lesson-nav|toc|masthead|header)\b/i.test(m[1])
    );
  const scrollProgress = /(?:read|scroll|reading|page)[-_]?progress\b|aria-valuenow\s*=|<progress\b/i.test(content);
  const lessonScriptText = scripts
    .filter((m) => !/wb:reading:|window\.__LEARN__/.test(m[2]))
    .map((m) => m[2])
    .join("\n");
  const observesScroll = /IntersectionObserver|addEventListener\(\s*["']scroll|onscroll\s*=/i.test(lessonScriptText);
  const navScope = /querySelectorAll?\(\s*["'`][^"'`]*(?:nav|topbar|top-bar|topnav|toc|menu|outline|section-link|chapter)/i.test(lessonScriptText);
  const navState = /setAttribute\(\s*["']aria-current|aria-current\s*=|classList\.(?:add|remove|toggle)\(\s*["'](?:is-)?(?:active|current)/i.test(
    lessonScriptText
  );
  const scrollSpy = observesScroll && navScope && navState;

  if (bytes > 2 * 1024 * 1024) {
    add("structure", "error", "too_large", "课程文件超过 2 MiB 限制", "压缩内联样式与数据，或移出不必要的资源");
  }
  if (!/^\s*<!doctype\s+html>/i.test(content)) {
    add("structure", "error", "missing_doctype", "缺少 <!DOCTYPE html>", "文件以 <!DOCTYPE html> 开头");
  }
  if (!built) {
    add(
      "structure",
      qualitySeverity,
      "not_built_lesson",
      "课程页不是由课程构建器生成",
      "编写课程草稿并运行 lesson build，不要手写整页 HTML"
    );
  }
  if (!/<html\b/i.test(content) || !/<head\b/i.test(content) || !/<body\b/i.test(content)) {
    add("structure", "error", "missing_document_structure", "缺少 html、head 或 body 结构", "使用完整的 html/head/body 文档结构");
  }
  if (!/<title\b[^>]*>[\s\S]*?\S[\s\S]*?<\/title>/i.test(content)) {
    add("structure", "error", "missing_title", "缺少非空 <title>", "在 head 中写课程标题");
  }
  if (!/<html\b[^>]*\blang\s*=/i.test(content)) {
    add("structure", "warning", "missing_lang", "html 元素缺少 lang 属性", "设置 lang=\"zh-CN\" 或课程正文语言");
  }
  if (!/<meta\b[^>]*name\s*=\s*["']?viewport/i.test(content)) {
    add("structure", "error", "missing_viewport", "缺少 viewport meta", "加入 width=device-width, initial-scale=1");
  }
  if (h1 === 0) {
    add("structure", "error", "missing_h1", "缺少 h1 课程标题", "用 h1 呈现课程标题");
  } else if (h1 > 1) {
    add("structure", "warning", "multiple_h1", "存在多个 h1", "只保留一个课程标题");
  }
  if (textChars < 300) {
    add("structure", "error", "thin_content", "可读正文过少（不足 300 字符）", "把关键知识写成完整语义的 DOM 文本");
  }
  if (styleText.trim() === "") {
    add("visual", "warning", "no_inline_style", "没有内联 <style>", "样式内联在文件中，保证单文件自包含");
  }

  if (/<script\b[^>]*\bsrc\s*=/i.test(content)) {
    add("structure", "error", "external_script", "引用了外部脚本", "把脚本内联到 <script> 中");
  }
  if (built) {
    const cspSeverity = strict ? "error" : "warning";
    if (cspMetas.length !== 1) {
      add(
        "structure",
        cspSeverity,
        "csp_count",
        `构建产物必须恰好包含 1 条 CSP meta，实际 ${cspMetas.length} 条`,
        "不要手工拼接 CSP；修改草稿后重新运行 lesson build"
      );
    }
    const cspAttr = /content\s*=\s*(?:"([^"]*)"|'([^']*)')/i.exec(cspMetas[0][0]);
    const cspPolicy = cspAttr ? cspAttr[1] ?? cspAttr[2] ?? "" : "";
    const scriptSrc = (/script-src\s+([^;]*)/i.exec(cspPolicy) || [])[1] || "";
    if (/'unsafe-inline'|'unsafe-eval'|\*|data:|blob:/i.test(scriptSrc)) {
      add(
        "structure",
        cspSeverity,
        "weak_csp",
        "构建产物 CSP script-src 过宽",
        "由 lesson build 生成 hash CSP，移除 unsafe-inline、unsafe-eval 与通配符"
      );
    }
    const hashes = new Set([...scriptSrc.matchAll(/'sha256-([^']+)'/g)].map((m) => m[1]));
    const missing = scripts
      .filter((m) => !/\bsrc\s*=/i.test(m[1]) && m[2].trim() !== "")
      .map((m) => createHash("sha256").update(m[2], "utf8").digest("base64"))
      .filter((hashValue) => !hashes.has(hashValue));
    if (missing.length > 0) {
      add(
        "structure",
        cspSeverity,
        "script_csp_mismatch",
        `有 ${missing.length} 个内联脚本未列入 CSP sha256`,
        "不要手工修改构建产物；修改草稿后重新运行 lesson build"
      );
    }
  }
  if (/@import\b/i.test(styleText)) {
    add("structure", "error", "external_css_import", "CSS 使用了 @import", "把需要的内容内联进样式");
  }
  if (/url\(\s*["']?(?:https?:)?\/\//i.test(styleText)) {
    add("structure", "error", "external_css_resource", "CSS 引用了远程资源", "改用内联字体栈、data URI 或本地内联数据");
  }
  if (/<(?:iframe|object|embed)\b/i.test(markup)) {
    add("structure", "error", "external_embed", "页面包含 iframe、object 或 embed", "页面需单文件自包含，移除外部嵌入");
  }
  let localStylesheet = false;
  for (const match of content.matchAll(/<link\b[^>]*>/gi)) {
    const tag = match[0];
    const rel = (tag.match(/\brel\s*=\s*["']?([^"'\s>]+)/i) || [])[1] || "";
    const href = (tag.match(/\bhref\s*=\s*["']([^"']*)["']/i) || [])[1] || "";
    if (!rel.toLowerCase().split(/\s+/).includes("stylesheet")) {
      continue;
    }
    if (href.startsWith("data:")) {
      continue;
    }
    if (/^(?:https?:)?\/\//i.test(href)) {
      add("structure", "error", "external_stylesheet", "引用了远程样式表", "把样式内联到 <style> 中");
    } else if (href !== "") {
      localStylesheet = true;
      add(
        "structure",
        strict ? "error" : "warning",
        "local_stylesheet",
        "引用了本地样式表",
        strict ? "把样式内联到 <style> 中，保证课程文件自包含" : "建议把样式内联，保证直接打开与工作台内一致"
      );
    }
  }
  for (const match of content.matchAll(/<img\b[^>]*\bsrc\s*=\s*["']([^"']*)["']/gi)) {
    const src = match[1];
    if (src.startsWith("data:")) {
      continue;
    }
    if (/^(?:https?:)?\/\//i.test(src)) {
      add("structure", "warning", "remote_image", "引用了远程图片", "改为 data URI 或内联 SVG");
    } else {
      add("structure", "warning", "local_image", "引用了本地图片", "改为 data URI 或内联 SVG，保证单文件可迁移");
    }
  }

  if (inlineScripts === 0) {
    add("interaction", "error", "missing_inline_script", "没有内联脚本", "用原生 JS 实现可操作演示与练习反馈");
  }
  if (controls === 0) {
    add("interaction", "error", "no_interactive_controls", "没有可操作控件", "加入 button、input、select 等原生控件");
  } else if (controls < 4) {
    add("interaction", "warning", "few_controls", "可操作控件较少", "确认演示与练习都有可操作入口");
  }
  if (!demoSection) {
    add("interaction", qualitySeverity, "no_demo_section", "没有识别到演示/实验区标题", "用清楚的小节标题标出可操作演示");
  } else if (demoControls === 0) {
    add("interaction", qualitySeverity, "missing_interactive_demo", "演示区没有可操作控件", "在演示区加入 button、input、select 等原生控件并即时反馈");
  }
  for (const id of duplicateIds) {
    add("structure", qualitySeverity, "duplicate_id", `页面存在重复 id：${id}`, "合并或重命名重复元素，保证整页 id 唯一");
  }
  if (!liveFeedback) {
    add("interaction", "warning", "missing_live_feedback", "没有 aria-live 或 role=log/status/alert 反馈区", "为演示输出与练习结果提供可访问的即时反馈");
  }
  if (!stickyNav) {
    if (localStylesheet && !strict) {
      add(
        "interaction",
        "warning",
        "nav_unverified",
        "样式位于外部文件，无法核对顶部粘性导航",
        "把样式内联进课程文件后可自动检查，旧课可保持最小修改"
      );
    } else {
      add("interaction", qualitySeverity, "missing_top_nav", "缺少顶部粘性导航栏", "加入 position: sticky 的顶部导航，包含章节链接与当前章节高亮");
    }
  }
  if (!scrollProgress) {
    add("interaction", qualitySeverity, "missing_read_progress", "缺少阅读进度指示", "在页面顶部加入固定阅读进度条");
  }
  if (hasNavElement && !scrollSpy) {
    add("interaction", qualitySeverity, "missing_active_section_highlight", "缺少章节高亮同步", "用 IntersectionObserver 或滚动监听高亮当前章节");
  }
  if (strict && built) {
    const hasBuilderNav = /class=["'][^"']*\bwb-lesson-nav\b/i.test(content);
    const hasProgressRole = /role=["']progressbar["']/i.test(content);
    if (!hasBuilderNav && stickyNav) {
      add("interaction", "error", "missing_top_nav", "缺少课程导航 .wb-lesson-nav", "由 lesson build 注入顶部导航");
    }
    if (!hasProgressRole && scrollProgress) {
      add("interaction", "error", "missing_read_progress", "缺少 role=\"progressbar\" 阅读进度条", "由 lesson build 注入阅读进度");
    }
  }
  if (!practiceSection) {
    add("practice", qualitySeverity, "no_practice_section", "没有识别到练习区标题", "设置带即时反馈与解析的检索练习");
  }
  if (svg + canvas === 0) {
    add("visual", "warning", "no_graphic_primitives", "没有 svg 或 canvas 图示", "考虑用内联 SVG 或动态 DOM 图示呈现关键关系");
  }
  if (links === 0) {
    add("structure", "warning", "no_links", "没有发现来源链接", "在每个事实性论断附近给出链接并列出主要来源");
  }

  if (!printRules) {
    if (localStylesheet && !strict) {
      add(
        "accessibility",
        "warning",
        "print_rules_unverified",
        "样式位于外部文件，无法核对 @media print",
        "把样式内联进课程文件后可自动检查，旧课可保持最小修改"
      );
    } else {
      add("accessibility", "error", "missing_print_rules", "缺少 @media print 样式", "打印时保留正文与图注，隐藏交互控件");
    }
  }
  if (!reducedMotion) {
    add("accessibility", "warning", "missing_reduced_motion", "缺少 prefers-reduced-motion 处理", "在减少动态偏好下停用或缩短动画");
  }
  if (!responsive) {
    add("accessibility", "warning", "missing_responsive_layout", "缺少窄屏媒体查询", "在 max-width: 390px 下单列显示");
  }
  if (!focusStyle) {
    add("accessibility", "warning", "missing_focus_style", "缺少焦点样式", "为可交互元素设置 :focus-visible");
  }

  const stageIds = [
    ["structure", "结构与自包含"],
    ["interaction", "动态演示"],
    ["practice", "检索练习"],
    ["visual", "视觉与图形"],
    ["accessibility", "可达性与响应式"],
  ];
  const stages = stageIds.map(([id, name]) => {
    const items = issues.filter((item) => item.stage === id);
    const status = items.some((item) => item.severity === "error")
      ? "fail"
      : items.some((item) => item.severity === "warning")
        ? "warn"
        : "pass";
    return { id, name, status, issues: items };
  });
  const errors = issues.filter((item) => item.severity === "error");
  const warnings = issues.filter((item) => item.severity === "warning");
  return {
    ok: errors.length === 0,
    errors,
    warnings,
    stages,
    metrics: {
      bytes,
      textChars,
      headings,
      h1,
      controls,
      inlineScripts,
      styleBytes: Buffer.byteLength(styleText, "utf8"),
      links,
      svg,
      canvas,
      tables,
      demoSection,
      practiceSection,
      printRules,
      reducedMotion,
      responsive,
      focusStyle,
      liveFeedback,
      topNav: stickyNav,
      readProgress: scrollProgress,
      activeSection: scrollSpy,
      demoControls,
      duplicateIds,
      strict,
      built,
    },
  };
}

function buildLessonCheck(rawHtml, options) {
  const analysis = analyzeLessonHtml(rawHtml, options);
  if (!analysis.ok) {
    throw new WbError("lesson_check_failed", "课程页未通过自动检查", {
      errors: analysis.errors,
      warnings: analysis.warnings,
      stages: analysis.stages,
      metrics: analysis.metrics,
    });
  }
  return analysis;
}

function buildLessonPublish(root, lessonId, rawHtml, options = {}) {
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
  const existed = existsSync(absPath);
  const analysis = buildLessonCheck(content, { strict: options.strict === true || !existed });
  writeAtomic(absPath, content);
  rmSync(lessonPaths(root, resolved.id).draftAbs, { force: true });
  return {
    lessonId: resolved.id,
    title: textOf(resolved.entry.lesson.title),
    path: resolved.target,
    absPath: toPosix(absPath),
    bytes,
    warnings: analysis.warnings,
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
  if (command === "lesson-build") {
    const resolved = resolveLessonEntry(root, options.lessonId);
    let draftText = "";
    if (options.input === "-") {
      draftText = readFileSync(0, "utf8");
    } else if (options.input !== undefined) {
      draftText = readRawInput(options.input).text;
    } else {
      const draftPath = lessonPaths(root, resolved.id).draftAbs;
      if (!existsSync(draftPath)) {
        throw new WbError("input_not_found", `草稿文件不存在：${toPosix(draftPath)}`, { path: toPosix(draftPath) });
      }
      draftText = readFileSync(draftPath, "utf8");
    }
    let result;
    try {
      result = buildLessonArtifacts({
        root,
        lessonId: resolved.id,
        draft: draftText,
        amPath: options.am,
        theme: options.theme,
        template: options.template,
        mode: options.mode,
        analyze: analyzeLessonHtml,
      });
    } catch (error) {
      if (error instanceof BuilderError) {
        throw new WbError(error.code, error.message, error.details);
      }
      throw error;
    }
    process.stdout.write(`${JSON.stringify({ ok: true, command: "lesson-build", root, ...result })}\n`);
    return;
  }
  if (command === "lesson-check") {
    const { text } = readRawInput(options.input);
    let strict = true;
    if (options.strict !== true && options.lessonId !== undefined) {
      const resolved = resolveLessonEntry(root, options.lessonId);
      strict = !existsSync(join(root, resolved.target));
    }
    const result = buildLessonCheck(text, { strict });
    process.stdout.write(`${JSON.stringify({ ok: true, command, root, ...result })}\n`);
    return;
  }
  if (command === "lesson-publish") {
    const { text, absPath } = readRawInput(options.input);
    const result = buildLessonPublish(root, options.lessonId, text, options);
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
