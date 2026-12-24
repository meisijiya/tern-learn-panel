#!/usr/bin/env node

import { createHash } from "node:crypto";
import { writeFileSync } from "node:fs";

function parseFrontmatter(text) {
  const lines = text.split(/\r?\n/);
  const meta = {};
  let start = 0;
  if (lines[0] === "---") {
    for (let i = 1; i < lines.length; i += 1) {
      if (lines[i] === "---") {
        start = i + 1;
        break;
      }
      const match = /^([A-Za-z0-9_-]+)\s*:\s*(.*)$/.exec(lines[i]);
      if (match) {
        meta[match[1]] = match[2].trim().replace(/^["']|["']$/g, "");
      }
    }
  }
  return { meta, lines: lines.slice(start) };
}

function escapeHtml(value) {
  return String(value).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

const args = process.argv.slice(2);
if (args[0] !== "render") {
  process.stderr.write("fake am: unknown command\n");
  process.exit(2);
}
const inputIndex = args.indexOf("-");
if (inputIndex < 0) {
  process.stderr.write("fake am: expected stdin input '-'\n");
  process.exit(2);
}
const outIndex = args.indexOf("-o");
if (outIndex < 0 || !args[outIndex + 1]) {
  process.stderr.write("fake am: missing -o output\n");
  process.exit(2);
}
const flagValue = (name, fallback) => {
  const idx = args.indexOf(name);
  return idx >= 0 && args[idx + 1] ? args[idx + 1] : fallback;
};
const theme = flagValue("--theme", "paper");
const template = flagValue("--template", "doc");
const mode = flagValue("--mode", "auto");

const raw = await new Promise((resolve) => {
  let data = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => {
    data += chunk;
  });
  process.stdin.on("end", () => resolve(data));
});

const { meta, lines } = parseFrontmatter(raw);
const title = meta.title || "课程标题";
const lang = meta.lang || "en";
const bodyParts = [];
let i = 0;
let panelCount = 0;
while (i < lines.length) {
  const line = lines[i];
  const fence = /^(`{3,})(.*)$/.exec(line);
  if (fence) {
    const marker = fence[1];
    const info = fence[2].trim();
    let close = -1;
    for (let j = i + 1; j < lines.length; j += 1) {
      const m = /^(`{3,})\s*$/.exec(lines[j]);
      if (m && m[1].length >= marker.length) {
        close = j;
        break;
      }
    }
    const body = lines.slice(i + 1, close < 0 ? lines.length : close).join("\n");
    if (info.split(/\s+/)[0] === "html") {
      bodyParts.push(body);
    } else if (body.trim() !== "") {
      bodyParts.push(`<pre class="am-code">${escapeHtml(body)}</pre>`);
    }
    i = close < 0 ? lines.length : close + 1;
    continue;
  }
  if (/^##\s+/.test(line)) {
    panelCount += 1;
    bodyParts.push(`<h2>${escapeHtml(line.replace(/^##\s+/, ""))}</h2>`);
    i += 1;
    continue;
  }
  if (line.trim() !== "") {
    bodyParts.push(`<p>${escapeHtml(line)}</p>`);
  }
  i += 1;
}

const fixedScript = "(function(){/* fake am runtime */})();";
const scriptHash = createHash("sha256").update(fixedScript, "utf8").digest("base64");
const text =
  "这段正文用于满足课程页检查的内容长度要求，说明关键概念、操作步骤与结果。".repeat(12);
const html = `<!DOCTYPE html>
<html lang="${escapeHtml(lang)}">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'sha256-${scriptHash}'; style-src 'unsafe-inline'; img-src data:">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="generator" content="Answer me with HTML 0.6.5">
<title>${escapeHtml(title)}</title>
<style>
:root { --paper: #f7f4ee; --bg: #fbf9f5; --ink: #1f1b16; --ink-2: #544d45; --ink-3: #7a7268; --line: #ddd5c9; --line-2: #c7beb1; --fill: #eee8dd; --accent: #8a4b1f; --accent-bg: #f4e3d3; --ok: #2f6b3a; --ok-bg: #e2f0e4; --err: #9b2c2c; --err-bg: #f7e1e1; --warn: #8a5a00; --warn-bg: #f8eed3; --font-sans: system-ui, sans-serif; --font-mono: ui-monospace, monospace; --radius: 6px; }
.am-doc { max-width: 916px; margin: 0 auto; padding: 40px 28px 64px; }
.am-toolbar { position: fixed; top: 12px; right: 12px; }
@media print { .am-toolbar { display: none; } }
</style>
</head>
<body>
<div class="am-toolbar" data-am-root-theme="${escapeHtml(theme)}"><button type="button">Reply</button></div>
<main class="${template === "sheet" ? "am-sheet" : "am-doc"}" data-am-template="${escapeHtml(template)}" data-am-theme="${escapeHtml(theme)}" data-am-mode="${escapeHtml(mode)}">
<header class="am-head"><h1>${escapeHtml(title)}</h1></header>
<p>${escapeHtml(text)}</p>
${bodyParts.join("\n")}
<svg viewBox="0 0 10 10" role="img" aria-label="示意图"><rect width="10" height="10"></rect></svg>
<p><a href="https://example.com/source">来源</a></p>
</main>
<textarea id="am-source" hidden readonly aria-hidden="true">${escapeHtml(raw)}</textarea>
<script>${fixedScript}</script>
</body>
</html>
`;

writeFileSync(args[outIndex + 1], html, "utf8");
process.stdout.write(`✓ ${args[outIndex + 1]} (${panelCount} panels)\n`);
