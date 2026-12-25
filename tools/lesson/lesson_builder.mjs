import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));

export const LESSON_TEMPLATES = new Set(["doc", "sheet"]);
export const LESSON_THEMES = new Set(["paper", "blueprint", "shadcn"]);
export const LESSON_MODES = new Set(["auto", "light", "dark"]);

const FIXED_TYPES = new Set(["step", "state", "compare", "quiz", "matcher", "flow", "sandbox"]);
const CUSTOM_CLASSES = new Set([
  "wb-block",
  "wb-stack",
  "wb-row",
  "wb-grid",
  "wb-card",
  "wb-muted",
  "wb-mono",
  "wb-pill",
  "wb-btn",
  "wb-kv",
  "wb-state-ok",
  "wb-state-err",
  "wb-sr-only",
]);

export class BuilderError extends Error {
  constructor(code, message, details = {}) {
    super(message);
    this.code = code;
    this.details = details;
  }
}

export function safeLessonId(lessonId) {
  return String(lessonId ?? "").replace(/[^A-Za-z0-9_-]/g, "_");
}

export function normalizeScriptText(text) {
  return String(text).replace(/\r\n?/g, "\n");
}

export function lessonPaths(root, lessonId) {
  const safe = safeLessonId(lessonId);
  return {
    draftRel: `.workbench/lesson-${safe}.draft.md`,
    draftAbs: join(root, `.workbench/lesson-${safe}.draft.md`),
    builtRel: `.workbench/lesson-${safe}.built.html`,
    builtAbs: join(root, `.workbench/lesson-${safe}.built.html`),
    amMdRel: `.workbench/lesson-${safe}.am.md`,
    amMdAbs: join(root, `.workbench/lesson-${safe}.am.md`),
    amOutRel: `.workbench/lesson-${safe}.am.html`,
    amOutAbs: join(root, `.workbench/lesson-${safe}.am.html`),
  };
}

export function parseFrontmatter(draft) {
  const lines = String(draft ?? "").replace(/\r\n?/g, "\n").split("\n");
  const meta = {};
  if (lines[0] !== "---") {
    return { meta, hasFrontmatter: false };
  }
  for (let i = 1; i < lines.length; i += 1) {
    if (lines[i] === "---") {
      return { meta, hasFrontmatter: true };
    }
    const match = /^([A-Za-z0-9_-]+)\s*:\s*(.*)$/.exec(lines[i]);
    if (match) {
      let value = match[2].trim();
      if (
        (value.startsWith('"') && value.endsWith('"')) ||
        (value.startsWith("'") && value.endsWith("'"))
      ) {
        value = value.slice(1, -1);
      }
      meta[match[1]] = value;
    }
  }
  return { meta, hasFrontmatter: false };
}

function parseFenceOpen(line) {
  return /^(\s*)(`{3,}|~{3,})(.*)$/.exec(line);
}

function isFenceClose(line, marker) {
  const closing = /^\s*(`{3,}|~{3,})\s*$/.exec(line);
  return Boolean(closing && closing[1][0] === marker[0] && closing[1].length >= marker.length);
}

function findFenceClose(lines, start, marker) {
  for (let j = start + 1; j < lines.length; j += 1) {
    if (isFenceClose(lines[j], marker)) {
      return j;
    }
  }
  return -1;
}

function stripFencedBlocks(markdown) {
  const lines = String(markdown ?? "").split("\n");
  const out = [];
  let fence = null;
  for (const line of lines) {
    const match = parseFenceOpen(line);
    if (fence) {
      if (isFenceClose(line, fence)) {
        fence = null;
      }
      continue;
    }
    if (match) {
      fence = match[2];
      continue;
    }
    out.push(line);
  }
  return out.join("\n");
}

function defaultLessonLang(source) {
  const prose = stripFencedBlocks(source);
  const cjk = (prose.match(/[\u3400-\u9fff]/g) || []).length;
  return cjk >= 20 ? "zh-CN" : undefined;
}

function withDefaultLessonLang(markdown, source) {
  const { meta, hasFrontmatter } = parseFrontmatter(source);
  if (meta.lang && String(meta.lang).trim() !== "") {
    return markdown;
  }
  const lang = defaultLessonLang(source);
  if (!lang) {
    return markdown;
  }
  const lines = markdown.split("\n");
  if (hasFrontmatter && lines[0] === "---") {
    let end = -1;
    for (let i = 1; i < lines.length; i += 1) {
      if (lines[i] === "---") {
        end = i;
        break;
      }
    }
    if (end > 0) {
      lines.splice(end, 0, `lang: ${lang}`);
      return lines.join("\n");
    }
  }
  return `---\nlang: ${lang}\n---\n${markdown}`;
}

function isPlainObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function nonEmptyString(value) {
  return typeof value === "string" && value.trim() !== "";
}

function blockError(errors, block, path, message, hint) {
  errors.push({
    code: "invalid_block",
    message: `${block}${path ? ` ${path}：` : "："}${message}`,
    hint: hint || "按 docs/lesson-design.md 的组件协议修正该字段",
    block,
    ...(path ? { path } : {}),
  });
}

function checkKeys(errors, block, path, obj, allowed) {
  for (const key of Object.keys(obj)) {
    if (!allowed.includes(key)) {
      blockError(errors, block, path ? `${path}.${key}` : key, `未知字段 ${key}`, "删除未定义的字段");
    }
  }
}

function checkOptionalString(errors, block, path, obj, key) {
  if (Object.prototype.hasOwnProperty.call(obj, key) && typeof obj[key] !== "string") {
    blockError(errors, block, path ? `${path}.${key}` : key, `${key} 必须是字符串`);
  }
}

function checkStringMap(errors, block, path, value, required = true) {
  if (value === undefined) {
    if (required) {
      blockError(errors, block, path, "必填字段缺失", "写一个 字符串 -> 字符串 的对象");
    }
    return;
  }
  if (!isPlainObject(value)) {
    blockError(errors, block, path, "必须是 字符串 -> 字符串 的对象");
    return;
  }
  for (const [key, item] of Object.entries(value)) {
    if (typeof item !== "string") {
      blockError(errors, block, `${path}.${key}`, "值必须是字符串");
    }
  }
}

function validateStep(data, errors) {
  const block = "lesson-step";
  checkKeys(errors, block, "", data, ["title", "steps"]);
  checkOptionalString(errors, block, "", data, "title");
  if (!Array.isArray(data.steps) || data.steps.length < 2) {
    blockError(errors, block, "steps", "steps 必须是至少 2 项的数组");
    return;
  }
  data.steps.forEach((step, index) => {
    const path = `steps[${index}]`;
    if (!isPlainObject(step)) {
      blockError(errors, block, path, "步骤必须是对象");
      return;
    }
    checkKeys(errors, block, path, step, ["label", "note", "state"]);
    if (!nonEmptyString(step.label)) {
      blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
    }
    checkOptionalString(errors, block, path, step, "note");
    checkStringMap(errors, block, `${path}.state`, step.state, false);
  });
}

function validateState(data, errors) {
  const block = "lesson-state";
  checkKeys(errors, block, "", data, ["title", "controls", "rules", "fallback"]);
  checkOptionalString(errors, block, "", data, "title");
  const controlMap = new Map();
  if (!Array.isArray(data.controls)) {
    blockError(errors, block, "controls", "controls 必须是数组");
  } else {
    data.controls.forEach((control, index) => {
      const path = `controls[${index}]`;
      if (!isPlainObject(control)) {
        blockError(errors, block, path, "控件必须是对象");
        return;
      }
      const type = control.type;
      const allowedByType = {
        checkbox: ["key", "label", "type", "default"],
        select: ["key", "label", "type", "options", "default"],
        radio: ["key", "label", "type", "options", "default"],
        text: ["key", "label", "type", "default"],
        range: ["key", "label", "type", "min", "max", "step", "default"],
      };
      if (!allowedByType[type]) {
        blockError(errors, block, `${path}.type`, "type 必须是 checkbox/select/radio/text/range");
        return;
      }
      checkKeys(errors, block, path, control, allowedByType[type]);
      if (!nonEmptyString(control.key)) {
        blockError(errors, block, `${path}.key`, "key 必须是非空字符串");
      } else if (controlMap.has(control.key)) {
        blockError(errors, block, `${path}.key`, `控件 key 重复：${control.key}`);
      }
      if (!nonEmptyString(control.label)) {
        blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
      }
      if (!Object.prototype.hasOwnProperty.call(control, "default")) {
        blockError(errors, block, `${path}.default`, "缺少 default");
      }
      if (type === "checkbox") {
        if (typeof control.default !== "boolean") {
          blockError(errors, block, `${path}.default`, "checkbox 的 default 必须是布尔值");
        }
      } else if (type === "select" || type === "radio") {
        const values = [];
        if (!Array.isArray(control.options) || control.options.length === 0) {
          blockError(errors, block, `${path}.options`, "options 必须是非空数组");
        } else {
          control.options.forEach((option, optIndex) => {
            const optPath = `${path}.options[${optIndex}]`;
            if (!isPlainObject(option)) {
              blockError(errors, block, optPath, "选项必须是 {value,label} 对象");
              return;
            }
            checkKeys(errors, block, optPath, option, ["value", "label"]);
            if (typeof option.value !== "string" || option.value === "") {
              blockError(errors, block, `${optPath}.value`, "value 必须是非空字符串");
            } else {
              values.push(option.value);
            }
            if (!nonEmptyString(option.label)) {
              blockError(errors, block, `${optPath}.label`, "label 必须是非空字符串");
            }
          });
        }
        if (typeof control.default !== "string" || !values.includes(control.default)) {
          blockError(errors, block, `${path}.default`, "default 必须是 options 中某个 value");
        }
      } else if (type === "text") {
        if (typeof control.default !== "string") {
          blockError(errors, block, `${path}.default`, "text 的 default 必须是字符串");
        }
      } else if (type === "range") {
        const { min, max, step, default: def } = control;
        if (typeof min !== "number" || !Number.isFinite(min)) {
          blockError(errors, block, `${path}.min`, "min 必须是数字");
        }
        if (typeof max !== "number" || !Number.isFinite(max)) {
          blockError(errors, block, `${path}.max`, "max 必须是数字");
        }
        if (typeof step !== "number" || !Number.isFinite(step) || step <= 0) {
          blockError(errors, block, `${path}.step`, "step 必须是正数");
        }
        if (typeof def !== "number" || !Number.isFinite(def)) {
          blockError(errors, block, `${path}.default`, "default 必须是数字");
        } else if (typeof min === "number" && typeof max === "number" && (def < min || def > max)) {
          blockError(errors, block, `${path}.default`, "default 必须位于 [min, max]");
        }
      }
      if (nonEmptyString(control.key)) {
        controlMap.set(control.key, control);
      }
    });
  }
  if (!Array.isArray(data.rules)) {
    blockError(errors, block, "rules", "rules 必须是数组");
  } else {
    data.rules.forEach((rule, index) => {
      const path = `rules[${index}]`;
      if (!isPlainObject(rule)) {
        blockError(errors, block, path, "规则必须是对象");
        return;
      }
      checkKeys(errors, block, path, rule, ["when", "state", "note"]);
      if (!isPlainObject(rule.when)) {
        blockError(errors, block, `${path}.when`, "when 必须是对象");
      } else {
        for (const [key, condition] of Object.entries(rule.when)) {
          const control = controlMap.get(key);
          if (!control) {
            blockError(errors, block, `${path}.when.${key}`, `when 引用了不存在的控件 ${key}`);
            continue;
          }
          if (control.type === "checkbox") {
            if (typeof condition !== "boolean") {
              blockError(errors, block, `${path}.when.${key}`, "checkbox 条件必须是布尔值");
            }
          } else if (control.type === "select" || control.type === "radio") {
            if (typeof condition !== "string") {
              blockError(errors, block, `${path}.when.${key}`, "select/radio 条件必须是字符串");
            }
          } else if (control.type === "range") {
            if (!isPlainObject(condition)) {
              blockError(errors, block, `${path}.when.${key}`, "range 条件必须是 {min?, max?} 对象");
            } else {
              checkKeys(errors, block, `${path}.when.${key}`, condition, ["min", "max"]);
              if (condition.min === undefined && condition.max === undefined) {
                blockError(errors, block, `${path}.when.${key}`, "range 条件至少需要 min 或 max");
              }
              if (condition.min !== undefined && typeof condition.min !== "number") {
                blockError(errors, block, `${path}.when.${key}.min`, "min 必须是数字");
              }
              if (condition.max !== undefined && typeof condition.max !== "number") {
                blockError(errors, block, `${path}.when.${key}.max`, "max 必须是数字");
              }
            }
          } else if (control.type === "text") {
            if (typeof condition === "string") {
              // 精确字符串匹配
            } else if (isPlainObject(condition)) {
              checkKeys(errors, block, `${path}.when.${key}`, condition, ["regex"]);
              if (typeof condition.regex !== "string") {
                blockError(errors, block, `${path}.when.${key}.regex`, "regex 必须是字符串");
              } else {
                try {
                  new RegExp(condition.regex);
                } catch (error) {
                  blockError(errors, block, `${path}.when.${key}.regex`, "regex 不是合法正则");
                }
              }
            } else {
              blockError(errors, block, `${path}.when.${key}`, "text 条件必须是字符串或 {regex}");
            }
          }
        }
      }
      checkStringMap(errors, block, `${path}.state`, rule.state, true);
      checkOptionalString(errors, block, path, rule, "note");
    });
  }
  if (!isPlainObject(data.fallback)) {
    blockError(errors, block, "fallback", "fallback 必填且必须是对象");
  } else {
    checkKeys(errors, block, "fallback", data.fallback, ["state", "note"]);
    checkStringMap(errors, block, "fallback.state", data.fallback.state, true);
    checkOptionalString(errors, block, "fallback", data.fallback, "note");
  }
}

function validateCompare(data, errors) {
  const block = "lesson-compare";
  checkKeys(errors, block, "", data, ["title", "columns", "rows"]);
  checkOptionalString(errors, block, "", data, "title");
  const columnIds = [];
  if (!Array.isArray(data.columns) || data.columns.length === 0) {
    blockError(errors, block, "columns", "columns 必须是非空数组");
  } else {
    data.columns.forEach((column, index) => {
      const path = `columns[${index}]`;
      if (!isPlainObject(column)) {
        blockError(errors, block, path, "列必须是 {id,label} 对象");
        return;
      }
      checkKeys(errors, block, path, column, ["id", "label"]);
      if (!nonEmptyString(column.id)) {
        blockError(errors, block, `${path}.id`, "id 必须是非空字符串");
      } else if (columnIds.includes(column.id)) {
        blockError(errors, block, `${path}.id`, `列 id 重复：${column.id}`);
      } else {
        columnIds.push(column.id);
      }
      if (!nonEmptyString(column.label)) {
        blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
      }
    });
  }
  if (!Array.isArray(data.rows) || data.rows.length === 0) {
    blockError(errors, block, "rows", "rows 必须是非空数组");
  } else {
    data.rows.forEach((row, index) => {
      const path = `rows[${index}]`;
      if (!isPlainObject(row)) {
        blockError(errors, block, path, "行必须是对象");
        return;
      }
      checkKeys(errors, block, path, row, ["label", "cells", "note"]);
      if (!nonEmptyString(row.label)) {
        blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
      }
      checkOptionalString(errors, block, path, row, "note");
      if (!isPlainObject(row.cells)) {
        blockError(errors, block, `${path}.cells`, "cells 必须是列 id 到文本的对象");
      } else {
        for (const key of Object.keys(row.cells)) {
          if (!columnIds.includes(key)) {
            blockError(errors, block, `${path}.cells.${key}`, `cells 引用了不存在的列 ${key}`);
          }
          if (typeof row.cells[key] !== "string") {
            blockError(errors, block, `${path}.cells.${key}`, "单元格必须是字符串");
          }
        }
        for (const id of columnIds) {
          if (!Object.prototype.hasOwnProperty.call(row.cells, id)) {
            blockError(errors, block, `${path}.cells.${id}`, `缺少列 ${id} 的单元格`);
          }
        }
      }
    });
  }
}

function validateQuiz(data, errors) {
  const block = "lesson-quiz";
  checkKeys(errors, block, "", data, ["title", "questions"]);
  checkOptionalString(errors, block, "", data, "title");
  if (!Array.isArray(data.questions) || data.questions.length < 2) {
    blockError(errors, block, "questions", "questions 必须是至少 2 题的数组");
    return;
  }
  const seenIds = new Set();
  data.questions.forEach((question, index) => {
    const path = `questions[${index}]`;
    if (!isPlainObject(question)) {
      blockError(errors, block, path, "题目必须是对象");
      return;
    }
    if (!nonEmptyString(question.id)) {
      blockError(errors, block, `${path}.id`, "id 必须是非空字符串");
    } else if (seenIds.has(question.id)) {
      blockError(errors, block, `${path}.id`, `题 id 重复：${question.id}`);
    } else {
      seenIds.add(question.id);
    }
    if (!nonEmptyString(question.prompt)) {
      blockError(errors, block, `${path}.prompt`, "prompt 必须是非空字符串");
    }
    if (!nonEmptyString(question.explain)) {
      blockError(errors, block, `${path}.explain`, "每题必须有非空 explain");
    }
    const type = question.type;
    const base = ["id", "type", "prompt", "explain"];
    if (type === "single" || type === "multi") {
      const allowed = base.concat(["options", type === "single" ? "answer" : "answers", "reasons"]);
      checkKeys(errors, block, path, question, allowed);
      const options = question.options;
      if (!Array.isArray(options) || options.length < 2) {
        blockError(errors, block, `${path}.options`, "options 必须是至少 2 项的数组");
      } else {
        options.forEach((option, optIndex) => {
          if (!nonEmptyString(option)) {
            blockError(errors, block, `${path}.options[${optIndex}]`, "选项必须是非空字符串");
          }
        });
      }
      if (!Array.isArray(question.reasons) || !Array.isArray(options) || question.reasons.length !== options.length) {
        blockError(errors, block, `${path}.reasons`, "reasons 必须与 options 等长");
      } else {
        question.reasons.forEach((reason, reasonIndex) => {
          if (typeof reason !== "string") {
            blockError(errors, block, `${path}.reasons[${reasonIndex}]`, "reason 必须是字符串");
          }
        });
      }
      if (type === "single") {
        if (
          !Number.isInteger(question.answer) ||
          !Array.isArray(options) ||
          question.answer < 0 ||
          question.answer >= options.length
        ) {
          blockError(errors, block, `${path}.answer`, "answer 必须是合法的选项下标");
        }
      } else {
        if (!Array.isArray(question.answers) || question.answers.length === 0) {
          blockError(errors, block, `${path}.answers`, "answers 必须是非空下标数组");
        } else {
          const seen = new Set();
          question.answers.forEach((answer, aIndex) => {
            if (
              !Number.isInteger(answer) ||
              !Array.isArray(options) ||
              answer < 0 ||
              answer >= options.length
            ) {
              blockError(errors, block, `${path}.answers[${aIndex}]`, "answers 必须是合法的选项下标");
            } else if (seen.has(answer)) {
              blockError(errors, block, `${path}.answers[${aIndex}]`, "answers 不能重复");
            }
            seen.add(answer);
          });
        }
      }
    } else if (type === "fill") {
      checkKeys(errors, block, path, question, base.concat(["answers", "ignoreCase"]));
      if (!Array.isArray(question.answers) || question.answers.length === 0) {
        blockError(errors, block, `${path}.answers`, "answers 必须是非空字符串数组");
      } else {
        question.answers.forEach((answer, aIndex) => {
          if (!nonEmptyString(answer)) {
            blockError(errors, block, `${path}.answers[${aIndex}]`, "答案必须是非空字符串");
          }
        });
      }
      if (question.ignoreCase !== undefined && typeof question.ignoreCase !== "boolean") {
        blockError(errors, block, `${path}.ignoreCase`, "ignoreCase 必须是布尔值");
      }
    } else if (type === "order") {
      checkKeys(errors, block, path, question, base.concat(["items", "correct"]));
      const items = question.items;
      if (!Array.isArray(items) || items.length < 2) {
        blockError(errors, block, `${path}.items`, "items 必须是至少 2 项的数组");
      } else {
        items.forEach((item, itemIndex) => {
          if (!nonEmptyString(item)) {
            blockError(errors, block, `${path}.items[${itemIndex}]`, "item 必须是非空字符串");
          }
        });
      }
      if (!Array.isArray(question.correct) || !Array.isArray(items) || question.correct.length !== items.length) {
        blockError(errors, block, `${path}.correct`, "correct 必须与 items 等长");
      } else {
        const seen = new Set();
        question.correct.forEach((value, cIndex) => {
          if (!Number.isInteger(value) || value < 0 || value >= items.length || seen.has(value)) {
            blockError(errors, block, `${path}.correct[${cIndex}]`, "correct 必须是 0..items.length-1 的排列");
          }
          seen.add(value);
        });
      }
    } else {
      blockError(errors, block, `${path}.type`, "type 必须是 single/multi/fill/order");
    }
  });
}

function validateMatcher(data, errors) {
  const block = "lesson-matcher";
  const mode = data.mode;
  if (mode !== "regex" && mode !== "glob" && mode !== "literal") {
    blockError(errors, block, "mode", "mode 必须是 regex/glob/literal");
  }
  const allowed =
    mode === "glob"
      ? ["title", "mode", "targets", "pattern", "flags", "presets"]
      : ["title", "mode", "sample", "pattern", "flags", "presets"];
  checkKeys(errors, block, "", data, allowed);
  checkOptionalString(errors, block, "", data, "title");
  if (typeof data.pattern !== "string") {
    blockError(errors, block, "pattern", "pattern 必须是字符串");
  }
  if (mode === "glob") {
    if (!Array.isArray(data.targets) || data.targets.length === 0) {
      blockError(errors, block, "targets", "glob 模式需要非空的 targets 数组");
    } else {
      data.targets.forEach((target, index) => {
        if (!nonEmptyString(target)) {
          blockError(errors, block, `targets[${index}]`, "target 必须是非空字符串");
        }
      });
    }
  } else if (typeof data.sample !== "string") {
    blockError(errors, block, "sample", "sample 必须是字符串");
  }
  if (data.flags !== undefined) {
    if (!Array.isArray(data.flags)) {
      blockError(errors, block, "flags", "flags 必须是数组");
    } else {
      const seen = new Set();
      data.flags.forEach((flag, index) => {
        const path = `flags[${index}]`;
        if (!isPlainObject(flag)) {
          blockError(errors, block, path, "flag 必须是对象");
          return;
        }
        checkKeys(errors, block, path, flag, ["key", "label", "default"]);
        if (!["i", "v", "n", "c"].includes(flag.key)) {
          blockError(errors, block, `${path}.key`, "key 必须是 i/v/n/c");
        } else if (seen.has(flag.key)) {
          blockError(errors, block, `${path}.key`, `flag 重复：${flag.key}`);
        }
        seen.add(flag.key);
        if (!nonEmptyString(flag.label)) {
          blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
        }
        if (typeof flag.default !== "boolean") {
          blockError(errors, block, `${path}.default`, "default 必须是布尔值");
        }
      });
    }
  }
  if (data.presets !== undefined) {
    if (!Array.isArray(data.presets)) {
      blockError(errors, block, "presets", "presets 必须是数组");
    } else {
      data.presets.forEach((preset, index) => {
        const path = `presets[${index}]`;
        if (!isPlainObject(preset)) {
          blockError(errors, block, path, "preset 必须是 {label,pattern} 对象");
          return;
        }
        checkKeys(errors, block, path, preset, ["label", "pattern"]);
        if (!nonEmptyString(preset.label)) {
          blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
        }
        if (typeof preset.pattern !== "string") {
          blockError(errors, block, `${path}.pattern`, "pattern 必须是字符串");
        }
      });
    }
  }
}

function validateFlow(data, errors) {
  const block = "lesson-flow";
  checkKeys(errors, block, "", data, ["title", "stages", "steps"]);
  checkOptionalString(errors, block, "", data, "title");
  const stageIds = [];
  if (!Array.isArray(data.stages) || data.stages.length === 0) {
    blockError(errors, block, "stages", "stages 必须是非空数组");
  } else {
    data.stages.forEach((stage, index) => {
      const path = `stages[${index}]`;
      if (!isPlainObject(stage)) {
        blockError(errors, block, path, "阶段必须是 {id,label} 对象");
        return;
      }
      checkKeys(errors, block, path, stage, ["id", "label"]);
      if (!nonEmptyString(stage.id)) {
        blockError(errors, block, `${path}.id`, "id 必须是非空字符串");
      } else if (stageIds.includes(stage.id)) {
        blockError(errors, block, `${path}.id`, `阶段 id 重复：${stage.id}`);
      } else {
        stageIds.push(stage.id);
      }
      if (!nonEmptyString(stage.label)) {
        blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
      }
    });
  }
  if (!Array.isArray(data.steps) || data.steps.length < 2) {
    blockError(errors, block, "steps", "steps 必须是至少 2 项的数组");
    return;
  }
  data.steps.forEach((step, index) => {
    const path = `steps[${index}]`;
    if (!isPlainObject(step)) {
      blockError(errors, block, path, "步骤必须是对象");
      return;
    }
    checkKeys(errors, block, path, step, ["label", "active", "note"]);
    if (!nonEmptyString(step.label)) {
      blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
    }
    if (!Array.isArray(step.active)) {
      blockError(errors, block, `${path}.active`, "active 必须是阶段 id 数组");
    } else {
      step.active.forEach((id, idIndex) => {
        if (typeof id !== "string" || !stageIds.includes(id)) {
          blockError(errors, block, `${path}.active[${idIndex}]`, `active 引用了不存在的阶段 ${id}`);
        }
      });
    }
    checkOptionalString(errors, block, path, step, "note");
  });
}

function validateSandbox(data, errors) {
  const block = "lesson-sandbox";
  checkKeys(errors, block, "", data, ["title", "files", "env", "examples", "goal"]);
  checkOptionalString(errors, block, "", data, "title");
  if (data.files !== undefined) {
    if (!isPlainObject(data.files)) {
      blockError(errors, block, "files", "files 必须是路径到文本的对象");
    } else {
      for (const [key, value] of Object.entries(data.files)) {
        if (key.trim() === "") {
          blockError(errors, block, "files", "文件路径不能为空");
        }
        if (typeof value !== "string") {
          blockError(errors, block, `files.${key}`, "文件内容必须是字符串");
        }
      }
    }
  }
  if (data.env !== undefined) {
    if (!isPlainObject(data.env)) {
      blockError(errors, block, "env", "env 必须是 名称 -> 字符串 的对象");
    } else {
      for (const [key, value] of Object.entries(data.env)) {
        if (typeof value !== "string") {
          blockError(errors, block, `env.${key}`, "环境变量值必须是字符串");
        }
      }
    }
  }
  if (data.examples !== undefined) {
    if (!Array.isArray(data.examples)) {
      blockError(errors, block, "examples", "examples 必须是数组");
    } else {
      data.examples.forEach((example, index) => {
        const path = `examples[${index}]`;
        if (!isPlainObject(example)) {
          blockError(errors, block, path, "示例必须是 {label,command} 对象");
          return;
        }
        checkKeys(errors, block, path, example, ["label", "command"]);
        if (!nonEmptyString(example.label)) {
          blockError(errors, block, `${path}.label`, "label 必须是非空字符串");
        }
        if (!nonEmptyString(example.command)) {
          blockError(errors, block, `${path}.command`, "command 必须是非空字符串");
        }
      });
    }
  }
  if (data.goal !== undefined && typeof data.goal !== "string") {
    blockError(errors, block, "goal", "goal 必须是字符串");
  }
}

const VALIDATORS = {
  step: validateStep,
  state: validateState,
  compare: validateCompare,
  quiz: validateQuiz,
  matcher: validateMatcher,
  flow: validateFlow,
  sandbox: validateSandbox,
};

function escapeHtmlAttribute(value) {
  return String(value)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

function escapeHtmlText(value) {
  return String(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function customError(errors, message) {
  errors.push({
    code: "invalid_custom_block",
    message: `lesson-custom：${message}`,
    hint: "受限自定义槽只允许 wb-* 工具类、主题变量与 kit API；详见 docs/lesson-design.md",
    block: "lesson-custom",
  });
}

function decodeCustomEntities(text) {
  return String(text)
    .replace(/&#x([0-9a-f]+);?/gi, (_, hex) => {
      const code = Number.parseInt(hex, 16);
      return Number.isFinite(code) && code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : "";
    })
    .replace(/&#([0-9]+);?/g, (_, dec) => {
      const code = Number.parseInt(dec, 10);
      return Number.isFinite(code) && code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : "";
    })
    .replace(/&colon;/gi, ":")
    .replace(/&sol;/gi, "/")
    .replace(/&bsol;/gi, "\\")
    .replace(/&lt;/gi, "<")
    .replace(/&gt;/gi, ">")
    .replace(/&quot;/gi, '"')
    .replace(/&apos;/gi, "'")
    .replace(/&amp;/gi, "&");
}

function validateCustomHtml(html, errors) {
  const forbidden = [
    [/<script\b/i, "<script"],
    [/<style\b/i, "<style"],
    [/<iframe\b/i, "<iframe"],
    [/<object\b/i, "<object"],
    [/<embed\b/i, "<embed"],
    [/<(?:meta|base|link|form)\b/i, "meta/base/link/form 标签"],
    [/(?:^|[\s/])on[a-z]+\s*=/i, "内联事件属性 on*="],
    [/(?:^|[\s/])style\s*=/i, "style= 属性"],
  ];
  for (const [pattern, label] of forbidden) {
    const match = pattern.exec(html);
    if (match) {
      customError(errors, `HTML 段禁止 ${label}（匹配：${match[0].trim()}）`);
    }
  }
  const urlAttrs = /\b(?:href|src|action|formaction|xlink:href|poster|srcset)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/gi;
  for (const match of html.matchAll(urlAttrs)) {
    const rawValue = match[1] ?? match[2] ?? match[3] ?? "";
    const value = decodeCustomEntities(rawValue).replace(/\\/g, "/").trim();
    if (/^(?:[a-z][a-z0-9+.-]*:|\/\/)/i.test(value)) {
      customError(errors, `HTML 段禁止外部或脚本 URL（匹配：${rawValue.trim()}）`);
    }
  }
  const colorSource = html.replace(/&#(?:x[0-9a-f]+|[0-9]+);?/gi, " ");
  const colorMatch = /(#[0-9a-fA-F]{3,8}\b|rgba?\s*\(|hsla?\s*\()/.exec(colorSource);
  if (colorMatch) {
    customError(errors, `HTML 段禁止硬编码颜色（匹配：${colorMatch[0]}）`);
  }
  for (const match of html.matchAll(/\bclass\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))/gi)) {
    const value = match[1] ?? match[2] ?? match[3] ?? "";
    for (const name of value.split(/\s+/).filter(Boolean)) {
      if (!CUSTOM_CLASSES.has(name)) {
        customError(errors, `HTML 段使用了未提供的类名 ${name}`);
      }
    }
  }
}

function validateCustomScript(script, errors) {
  const forbidden = [
    [/\beval\s*\(/, "eval("],
    [/\bFunction\s*\(/, "Function("],
    [/\b(?:constructor|__proto__|prototype)\b/, "原型链访问"],
    [/(?:^|[^\w$.])(?:window|document|globalThis|self|top|parent|frames|location|navigator|history)\s*(?:\.|\[)/, "全局宿主对象访问"],
    [/\b(?:sendBeacon|atob|btoa)\b/, "网络或编码接口"],
    [/\b(?:ownerDocument|defaultView|contentWindow)\b/, "宿主逃逸属性"],
    [/\bfetch\s*\(/, "fetch("],
    [/\bXMLHttpRequest\b/, "XMLHttpRequest"],
    [/\bWebSocket\b/, "WebSocket"],
    [/\bEventSource\b/, "EventSource"],
    [/\bimport\s*\(/, "import("],
    [/\bdocument\.write\s*\(/, "document.write"],
    [/\bwindow\.open\s*\(/, "window.open"],
    [/[a-z][a-z0-9+.-]*:\/\//i, "外部 URL 字面量"],
    [/["'`]\/\/[^"'`\s]/, "协议相对 URL 字面量"],
  ];
  for (const [pattern, label] of forbidden) {
    const match = pattern.exec(script);
    if (match) {
      customError(errors, `脚本段禁止 ${label}（匹配：${match[0]}）`);
    }
  }
  if (!/\bfunction\s+init\s*\(/.test(script)) {
    customError(errors, "脚本段必须定义 function init(root, kit)");
    return;
  }
  try {
    // eslint-disable-next-line no-new-func
    new Function(script);
  } catch (error) {
    customError(errors, `脚本段语法错误：${String(error?.message || error)}`);
  }
}

function parseCustomHeader(info, errors) {
  const rest = info.slice("lesson-custom".length).trim();
  const attrs = {};
  if (rest === "") {
    return attrs;
  }
  const pattern = /([A-Za-z][A-Za-z0-9_-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"']+))/g;
  let consumed = 0;
  let match;
  while ((match = pattern.exec(rest))) {
    const gap = rest.slice(consumed, match.index);
    if (gap.trim() !== "") {
      customError(errors, `头部参数格式无效：${gap.trim()}`);
    }
    consumed = match.index + match[0].length;
    const key = match[1];
    const value = match[2] ?? match[3] ?? match[4] ?? "";
    if (key !== "title" && key !== "height") {
      customError(errors, `头部参数只允许 title 与 height，发现 ${key}`);
      continue;
    }
    attrs[key] = value;
  }
  const tail = rest.slice(consumed);
  if (tail.trim() !== "") {
    customError(errors, `头部参数格式无效：${tail.trim()}`);
  }
  if (attrs.height !== undefined && !/^\d+$/.test(attrs.height)) {
    customError(errors, "height 必须是纯数字");
  }
  return attrs;
}

export function preprocessLessonDraft(draft) {
  const errors = [];
  const blocks = [];
  const customs = [];
  const out = [];
  const source = String(draft ?? "").replace(/\r\n?/g, "\n");
  const lines = source.split("\n");
  let nextId = 1;
  let i = 0;
  while (i < lines.length) {
    const open = parseFenceOpen(lines[i]);
    if (!open) {
      out.push(lines[i]);
      i += 1;
      continue;
    }
    const marker = open[2];
    const info = open[3].trim();
    const close = findFenceClose(lines, i, marker);
    if (close < 0) {
      out.push(lines[i]);
      i += 1;
      continue;
    }
    const bodyLines = lines.slice(i + 1, close);
    const firstToken = info.split(/\s+/)[0] || "";
    const lowerToken = firstToken.toLowerCase();
    if (lowerToken === "html" || lowerToken === "svg") {
      errors.push({
        code: "raw_fence_forbidden",
        message: `草稿包含原始 ${lowerToken} 围栏（第 ${i + 1} 行）`,
        hint: "删除原始 html/svg 围栏，改用 lesson-* 互动块与 am 组件",
        block: lowerToken,
      });
      i = close + 1;
      continue;
    }
    if (!firstToken.startsWith("lesson-")) {
      for (let k = i; k <= close; k += 1) {
        out.push(lines[k]);
      }
      i = close + 1;
      continue;
    }
    const id = `wb-b${nextId}`;
    nextId += 1;
    if (firstToken === "lesson-custom") {
      const customBefore = errors.length;
      const attrs = parseCustomHeader(info, errors);
      const splitIndex = bodyLines.findIndex((line) => line === "---script---");
      const htmlPart = bodyLines
        .slice(0, splitIndex < 0 ? bodyLines.length : splitIndex)
        .join("\n")
        .trim();
      const scriptPart = splitIndex < 0 ? "" : bodyLines.slice(splitIndex + 1).join("\n").trim();
      validateCustomHtml(htmlPart, errors);
      validateCustomScript(scriptPart, errors);
      if (errors.length === customBefore) {
        customs.push({ id, title: attrs.title, height: attrs.height, html: htmlPart, script: scriptPart });
        const titleAttr = attrs.title !== undefined ? ` data-wb-title="${escapeHtmlAttribute(attrs.title)}"` : "";
        const heightAttr = attrs.height !== undefined ? ` data-wb-height="${attrs.height}"` : "";
        out.push("```html");
        out.push(
          `<section class="wb-block wb-custom" data-wb-block="custom" data-wb-id="${id}"${titleAttr}${heightAttr}>${htmlPart}</section>`
        );
        out.push("```");
      }
      i = close + 1;
      continue;
    }
    const type = firstToken.slice("lesson-".length);
    if (!FIXED_TYPES.has(type) || !VALIDATORS[type]) {
      errors.push({
        code: "unknown_lesson_block",
        message: `未知互动块：${firstToken}（第 ${i + 1} 行）`,
        hint: "固定组件：lesson-step/state/compare/quiz/matcher/flow/sandbox；自定义用 lesson-custom",
        block: firstToken,
      });
      i = close + 1;
      continue;
    }
    let data;
    try {
      data = JSON.parse(bodyLines.join("\n"));
    } catch (error) {
      errors.push({
        code: "invalid_block",
        message: `${firstToken} 正文不是有效 JSON：${String(error?.message || error)}`,
        hint: "固定组件正文写一个 JSON 对象",
        block: firstToken,
      });
      i = close + 1;
      continue;
    }
    if (!isPlainObject(data)) {
      errors.push({
        code: "invalid_block",
        message: `${firstToken} 正文必须是 JSON 对象`,
        hint: "固定组件正文写一个 JSON 对象",
        block: firstToken,
      });
      i = close + 1;
      continue;
    }
    const before = errors.length;
    VALIDATORS[type](data, errors);
    if (errors.length === before) {
      blocks.push({ id, type, ...data });
      out.push("```html");
      out.push(`<div class="wb-block" data-wb-block="${type}" data-wb-id="${id}"></div>`);
      out.push("```");
    }
    i = close + 1;
  }
  return { errors, preprocessed: out.join("\n"), blocks, customs, source };
}

export function resolveAmScript(explicit, env = process.env) {
  if (explicit && existsSync(resolve(explicit))) {
    return resolve(explicit);
  }
  if (env && env.WB_AM_SCRIPT && existsSync(env.WB_AM_SCRIPT)) {
    return resolve(env.WB_AM_SCRIPT);
  }
  const home = homedir();
  const agents = join(home, ".agents", "skills", "answer-me-with-html", "scripts", "am.mjs");
  if (existsSync(agents)) {
    return agents;
  }
  const cacheDir = join(home, ".omp", "plugins", "cache", "plugins");
  if (existsSync(cacheDir)) {
    let entries = [];
    try {
      entries = readdirSync(cacheDir)
        .filter((name) => name.startsWith("answer-me-with-html"))
        .sort();
    } catch {
      entries = [];
    }
    for (let i = entries.length - 1; i >= 0; i -= 1) {
      const candidate = join(cacheDir, entries[i], "answer-me-with-html", "scripts", "am.mjs");
      if (existsSync(candidate)) {
        return candidate;
      }
    }
  }
  const claude = join(home, ".claude", "skills", "answer-me-with-html", "scripts", "am.mjs");
  if (existsSync(claude)) {
    return claude;
  }
  return null;
}

function writeAtomic(path, content) {
  const temp = `${path}.tmp-${process.pid}`;
  writeFileSync(temp, content, "utf8");
  renameSync(temp, path);
}

function checkAmAnchors(html) {
  const required = [
    ["<body>", /<body\b[^>]*>/i.test(html)],
    ["</head>", /<\/head>/i.test(html)],
    ["</body>", /<\/body>/i.test(html)],
    ["CSP meta", /<meta\s+[^>]*http-equiv=["']Content-Security-Policy["'][^>]*>/i.test(html)],
    ["generator meta", /<meta\s+name=["']generator["']\s+content=["']Answer me with HTML/i.test(html)],
    ["<main class=\"am-doc|am-sheet\">", /<main\b[^>]*class=["'][^"']*\bam-(?:doc|sheet)\b/i.test(html)],
    ["#am-source", /<textarea\b[^>]*id=["']am-source["']/i.test(html)],
  ];
  const missing = required.filter(([, ok]) => !ok).map(([name]) => name);
  const cspMatch = /<meta\s+[^>]*http-equiv=["']Content-Security-Policy["'][^>]*>/i.exec(html);
  let policy = "";
  if (cspMatch) {
    const contentMatch = /content=(?:"([^"]*)"|'([^']*)')/i.exec(cspMatch[0]);
    policy = contentMatch ? (contentMatch[1] ?? contentMatch[2] ?? "") : "";
    if (!/script-src\s+/i.test(policy)) {
      missing.push("CSP script-src");
    }
  }
  return { missing, cspMatch, policy };
}

export function buildLessonArtifacts(options) {
  const opts = options || {};
  const { root, lessonId, draft, amPath, analyze } = opts;
  const source = String(draft ?? "");
  const { meta } = parseFrontmatter(source);
  const paths = lessonPaths(root, lessonId);

  const errors = [];
  const pre = preprocessLessonDraft(source);
  const amInput = withDefaultLessonLang(pre.preprocessed, source);
  errors.push(...pre.errors);

  const configErrors = [];
  const checkChoice = (label, code, value, allowed) => {
    if (value !== undefined && value !== "" && !allowed.has(value)) {
      configErrors.push({
        code,
        message: `${label} 必须是 ${Array.from(allowed).join("/")}：${value}`,
        hint: "在草稿 frontmatter 或命令参数中使用允许的取值",
      });
    }
  };
  checkChoice("frontmatter template", "invalid_template", meta.template, LESSON_TEMPLATES);
  checkChoice("frontmatter theme", "invalid_theme", meta.theme, LESSON_THEMES);
  checkChoice("frontmatter mode", "invalid_mode", meta.mode, LESSON_MODES);
  checkChoice("--template", "invalid_template", opts.template, LESSON_TEMPLATES);
  checkChoice("--theme", "invalid_theme", opts.theme, LESSON_THEMES);
  checkChoice("--mode", "invalid_mode", opts.mode, LESSON_MODES);
  errors.push(...configErrors);

  const finalTemplate = meta.template || opts.template || "doc";
  const finalTheme = meta.theme || opts.theme;
  const finalMode = meta.mode || opts.mode;
  if (errors.length > 0) {
    throw new BuilderError("lesson_build_failed", "课程草稿未通过校验", { errors });
  }

  const amScript = resolveAmScript(amPath);
  if (!amScript) {
    throw new BuilderError(
      "am_not_found",
      "未找到 answer-me-with-html 的 am.mjs",
      {
        hint: "运行 omp plugin install answer-me-with-html@answer-me-with-html，或用 --am 指向技能内的 scripts/am.mjs",
      }
    );
  }

  mkdirSync(join(root, ".workbench"), { recursive: true });
  const cleanup = () => {
    rmSync(paths.amMdAbs, { force: true });
    rmSync(paths.amOutAbs, { force: true });
  };
  try {
    writeFileSync(paths.amMdAbs, amInput, "utf8");
    const amArgs = [amScript, "render", "-", "-o", paths.amOutAbs, "--no-open", "--style", "80", "--template", finalTemplate];
    if (finalTheme) {
      amArgs.push("--theme", finalTheme);
    }
    if (finalMode) {
      amArgs.push("--mode", finalMode);
    }
    const render = spawnSync(process.execPath, amArgs, { cwd: root, input: amInput, encoding: "utf8" });
    if (render.status !== 0 || !existsSync(paths.amOutAbs)) {
      const stderr = String(render.stderr || "").trim();
      const stdout = String(render.stdout || "").trim();
      const message = stderr || stdout || "am render 未生成页面";
      throw new BuilderError("am_render_failed", message, {
        stderr,
        stdout,
        ...(render.error ? { detail: String(render.error.message || render.error) } : {}),
      });
    }
    const amHtml = readFileSync(paths.amOutAbs, "utf8");
    const anchor = checkAmAnchors(amHtml);
    if (anchor.missing.length > 0) {
      throw new BuilderError(
        "am_output_invalid",
        `am 输出缺少约定锚点：${anchor.missing.join("、")}`,
        { missing: anchor.missing, hint: "需要 answer-me-with-html >= 0.6.4 的输出结构" }
      );
    }

    const navHtml =
      '<nav class="wb-lesson-nav" data-wb-nav aria-label="本课目录">' +
      '<div class="wb-nav-links"></div>' +
      '<div class="wb-progress" role="progressbar" aria-label="阅读进度" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0">' +
      "<span></span></div></nav>" +
      '<div class="wb-live wb-sr-only" aria-live="polite" role="log"></div>';

    const bodyMatch = /<body\b[^>]*>/i.exec(amHtml);
    const bodyTag = bodyMatch[0].replace(/>$/, ' data-wb-lesson="1">');
    let html =
      amHtml.slice(0, bodyMatch.index) +
      bodyTag +
      navHtml +
      amHtml.slice(bodyMatch.index + bodyMatch[0].length);

    const runtimeCss = readFileSync(join(HERE, "lesson_runtime.css"), "utf8");
    const runtimeJs = readFileSync(join(HERE, "lesson_runtime.js"), "utf8");
    const styleTag = `<style id="wb-lesson-style">\n${runtimeCss}\n</style>\n`;
    const headClose = html.search(/<\/head>/i);
    html = html.slice(0, headClose) + styleTag + html.slice(headClose);

    const blocksJson = JSON.stringify({ blocks: pre.blocks })
      .replace(/</g, "\\u003c")
      .replace(/\u2028/g, "\\u2028")
      .replace(/\u2029/g, "\\u2029");
    const customCode = pre.customs
      .map((custom) => {
        const head = `(function(){\n${custom.script}\n; window.__WB_CUSTOM__[${JSON.stringify(custom.id)}] = init; })();`;
        return head.replace(/<\/script/gi, "<\\/script");
      })
      .join("\n");
    let lessonScript = [
      `window.__WB_LESSONS__ = ${blocksJson};`,
      "window.__WB_CUSTOM__ = {};",
      customCode,
      runtimeJs,
    ]
      .filter((part) => part !== "")
      .join("\n");
    lessonScript = normalizeScriptText(lessonScript.replace(/<\/script/gi, "<\\/script"));

    const hash = createHash("sha256").update(lessonScript, "utf8").digest("base64");
    const embedded = `<textarea id="wb-lesson-source" hidden readonly aria-hidden="true">${escapeHtmlText(source)}</textarea>\n<script>${lessonScript}</script>\n`;
    const bodyClose = html.lastIndexOf("</body>");
    html = html.slice(0, bodyClose) + embedded + html.slice(bodyClose);

    const cspCheck = checkAmAnchors(html);
    if (cspCheck.missing.length > 0) {
      throw new BuilderError(
        "am_output_invalid",
        `am 输出缺少约定锚点：${cspCheck.missing.join("、")}`,
        { missing: cspCheck.missing, hint: "需要 answer-me-with-html >= 0.6.4 的输出结构" }
      );
    }
    let policy = cspCheck.policy;
    if (/sha256-/.test(policy) && policy.indexOf(`'sha256-${hash}'`) !== -1) {
      // 重复构建时不留重复 hash
    } else {
      policy = policy.replace(
        /(script-src\s+[^;]*?)(\s*)(;|$)/i,
        (match, directive, space, end) => `${directive} 'sha256-${hash}'${space}${end}`
      );
    }
    const cspTag = cspCheck.cspMatch[0].replace(
      /(content=)(["'])([\s\S]*?)\2/i,
      (match, attr, quote) => `${attr}${quote}${policy}${quote}`
    );
    html =
      html.slice(0, cspCheck.cspMatch.index) +
      cspTag +
      html.slice(cspCheck.cspMatch.index + cspCheck.cspMatch[0].length);

    const report = typeof analyze === "function" ? analyze(html) : null;
    if (report && report.errors && report.errors.length > 0) {
      throw new BuilderError("lesson_check_failed", "课程页未通过自动检查", {
        errors: report.errors,
        warnings: report.warnings,
        stages: report.stages,
        metrics: report.metrics,
      });
    }
    writeAtomic(paths.builtAbs, html);
    return {
      lessonId,
      built: paths.builtRel,
      warnings: report ? report.warnings : [],
      metrics: report ? report.metrics : {},
    };
  } finally {
    cleanup();
  }
}

export function decodeHtmlEntities(text) {
  return String(text)
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&amp;/g, "&");
}

export function extractEmbeddedDraft(html) {
  const match = /<textarea\b[^>]*\bid=["']wb-lesson-source["'][^>]*>([\s\S]*?)<\/textarea>/i.exec(
    String(html ?? "")
  );
  if (!match) {
    return null;
  }
  return decodeHtmlEntities(match[1]);
}
