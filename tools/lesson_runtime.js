(function () {
  "use strict";

  var DEFAULT_TITLES = {
    step: "分步推演",
    state: "参数状态机",
    compare: "对照切换",
    quiz: "即时练习",
    matcher: "模式匹配器",
    flow: "流程步骤",
    sandbox: "命令沙箱"
  };

  var DEFAULT_MATCHER_FLAGS = [
    { key: "i", label: "忽略大小写", default: false },
    { key: "v", label: "反选", default: false },
    { key: "n", label: "显示行号", default: true },
    { key: "c", label: "计数", default: false }
  ];

  function compareStrings(a, b) {
    return a < b ? -1 : a > b ? 1 : 0;
  }

  // ---------------------------------------------------------- glob & matcher

  function globToRegExp(glob, ignoreCase) {
    var pattern = String(glob == null ? "" : glob);
    var out = "^";
    for (var i = 0; i < pattern.length; i += 1) {
      var ch = pattern[i];
      if (ch === "*") {
        out += "[^/]*";
      } else if (ch === "?") {
        out += "[^/]";
      } else if (ch === "[") {
        var close = pattern.indexOf("]", i + 1);
        if (close > i + 1) {
          var cls = pattern.slice(i + 1, close);
          if (cls[0] === "!") {
            cls = "^" + cls.slice(1);
          } else if (cls[0] === "^") {
            cls = "\\^" + cls.slice(1);
          }
          cls = cls.replace(/\\/g, "\\\\").replace(/\]/g, "\\]");
          out += "[" + cls + "]";
          i = close;
        } else {
          out += "\\[";
        }
      } else {
        out += ch.replace(/[\\^$.*+?()|[\]{}]/g, "\\$&");
      }
    }
    out += "$";
    return new RegExp(out, ignoreCase ? "i" : "");
  }

  function splitSampleLines(text) {
    var lines = String(text == null ? "" : text).split("\n");
    if (lines.length > 0 && lines[lines.length - 1] === "") {
      lines.pop();
    }
    return lines;
  }

  function matchLessonPattern(data, patternText, flags) {
    var source = data || {};
    var mode = source.mode === "glob" || source.mode === "literal" ? source.mode : "regex";
    var f = flags || {};
    var ignoreCase = Boolean(f.i);
    var invert = Boolean(f.v);
    var numbered = Boolean(f.n);
    var countOnly = Boolean(f.c);
    var pattern = String(patternText == null ? "" : patternText);
    var items;
    var testLine;
    if (mode === "glob") {
      items = Array.isArray(source.targets) ? source.targets.map(String) : [];
      var re;
      try {
        re = globToRegExp(pattern, ignoreCase);
      } catch (error) {
        return { ok: false, error: "模式无效", count: 0, lines: [], all: [], display: "" };
      }
      testLine = function (text) {
        if (text.charAt(0) === "." && pattern.charAt(0) !== ".") {
          return false;
        }
        return re.test(text);
      };
    } else {
      items = splitSampleLines(source.sample);
      if (mode === "literal") {
        var needle = ignoreCase ? pattern.toLowerCase() : pattern;
        testLine = function (text) {
          var hay = ignoreCase ? text.toLowerCase() : text;
          return hay.indexOf(needle) !== -1;
        };
      } else {
        var rx;
        try {
          rx = new RegExp(pattern, ignoreCase ? "i" : "");
        } catch (error) {
          return { ok: false, error: "正则表达式无效", count: 0, lines: [], all: [], display: "" };
        }
        testLine = function (text) {
          rx.lastIndex = 0;
          return rx.test(text);
        };
      }
    }
    var all = items.map(function (text, index) {
      var base = false;
      try {
        base = testLine(text);
      } catch (error) {
        base = false;
      }
      return { text: text, index: index, hit: invert ? !base : base };
    });
    var selected = all.filter(function (item) {
      return item.hit;
    });
    var labeled = selected.map(function (item) {
      return {
        text: item.text,
        index: item.index,
        label: numbered && mode !== "glob" ? item.index + 1 + ": " + item.text : item.text
      };
    });
    return {
      ok: true,
      mode: mode,
      count: selected.length,
      lines: labeled,
      all: all,
      display: countOnly ? String(selected.length) : labeled.map(function (item) {
        return item.label;
      }).join("\n")
    };
  }

  // ------------------------------------------------------- command sandbox

  function initialState(state) {
    var src = state || {};
    return {
      cwd: "/work",
      files: Object.assign({}, src.files || {}),
      vars: Object.assign({}, src.vars || {}),
      exported: Array.isArray(src.exported) ? src.exported.slice() : [],
      lastExit: typeof src.lastExit === "number" ? src.lastExit : 0
    };
  }

  function getVar(state, name) {
    if (Object.prototype.hasOwnProperty.call(state.vars, name)) {
      var value = state.vars[name];
      return value == null ? "" : String(value);
    }
    return "";
  }

  function relPath(raw) {
    var text = String(raw == null ? "" : raw).replace(/\\/g, "/");
    if (text === "/work" || text === "/work/") {
      return "";
    }
    if (text.indexOf("/work/") === 0) {
      text = text.slice(6);
    } else if (text.charAt(0) === "/") {
      text = text.slice(1);
    }
    var parts = [];
    text.split("/").forEach(function (seg) {
      if (seg === "" || seg === ".") {
        return;
      }
      if (seg === "..") {
        parts.pop();
        return;
      }
      parts.push(seg);
    });
    return parts.join("/");
  }

  function findArithmeticEnd(text, start) {
    var depth = 0;
    for (var i = start; i < text.length; i += 1) {
      var ch = text[i];
      if (ch === "(") {
        depth += 1;
      } else if (ch === ")") {
        if (depth === 0) {
          if (text[i + 1] === ")") {
            return i;
          }
          return -1;
        }
        depth -= 1;
      }
    }
    return -1;
  }

  function expandSimple(text, state) {
    var out = "";
    var i = 0;
    var src = String(text);
    while (i < src.length) {
      if (src[i] === "$") {
        var ex = expandDollar(src, i, state);
        out += ex.value;
        i = ex.next;
      } else {
        out += src[i];
        i += 1;
      }
    }
    return out;
  }

  function expandParam(state, content) {
    var sep = content.indexOf(":-");
    if (sep > 0) {
      var name = content.slice(0, sep);
      var value = getVar(state, name);
      if (value === "") {
        return expandSimple(content.slice(sep + 2), state);
      }
      return value;
    }
    var sliceMatch = /^([A-Za-z_][A-Za-z0-9_]*):(-?\d+)(?::(-?\d+))?$/.exec(content);
    if (sliceMatch) {
      var base = getVar(state, sliceMatch[1]);
      var offset = Number(sliceMatch[2]);
      if (sliceMatch[3] !== undefined) {
        var length = Number(sliceMatch[3]);
        if (length < 0) {
          return base.slice(offset, base.length + length);
        }
        return base.slice(offset, offset + length);
      }
      return base.slice(offset);
    }
    var prefixMatch = /^([A-Za-z_][A-Za-z0-9_]*)#(.*)$/.exec(content);
    if (prefixMatch) {
      var prefixBase = getVar(state, prefixMatch[1]);
      var prefix = prefixMatch[2];
      return prefixBase.indexOf(prefix) === 0 ? prefixBase.slice(prefix.length) : prefixBase;
    }
    var suffixMatch = /^([A-Za-z_][A-Za-z0-9_]*)%(.*)$/.exec(content);
    if (suffixMatch) {
      var suffixBase = getVar(state, suffixMatch[1]);
      var suffix = suffixMatch[2];
      if (suffix !== "" && suffixBase.slice(-suffix.length) === suffix) {
        return suffixBase.slice(0, -suffix.length);
      }
      return suffixBase;
    }
    if (content === "?") {
      return String(state.lastExit);
    }
    if (/^[A-Za-z_][A-Za-z0-9_]*$/.test(content)) {
      return getVar(state, content);
    }
    return "";
  }

  function evalArithmetic(expr, state) {
    var src = expandSimple(expr, state);
    var pos = 0;

    function skipSpace() {
      while (pos < src.length && /\s/.test(src[pos])) {
        pos += 1;
      }
    }

    function parseFactor() {
      skipSpace();
      if (src[pos] === "(") {
        pos += 1;
        var inner = parseSum();
        skipSpace();
        if (src[pos] === ")") {
          pos += 1;
        }
        return inner;
      }
      var sign = 1;
      while (src[pos] === "+" || src[pos] === "-") {
        if (src[pos] === "-") {
          sign = -sign;
        }
        pos += 1;
        skipSpace();
      }
      var start = pos;
      while (pos < src.length && /\d/.test(src[pos])) {
        pos += 1;
      }
      if (start === pos) {
        throw new Error("invalid arithmetic");
      }
      return sign * parseInt(src.slice(start, pos), 10);
    }

    function parseProduct() {
      var left = parseFactor();
      for (;;) {
        skipSpace();
        var op = src[pos];
        if (op !== "*" && op !== "/" && op !== "%") {
          break;
        }
        pos += 1;
        var right = parseFactor();
        if ((op === "/" || op === "%") && right === 0) {
          throw new Error("division by zero");
        }
        if (op === "*") {
          left *= right;
        } else if (op === "/") {
          left = Math.trunc(left / right);
        } else {
          left = left % right;
        }
      }
      return left;
    }

    function parseSum() {
      var left = parseProduct();
      for (;;) {
        skipSpace();
        var op = src[pos];
        if (op !== "+" && op !== "-") {
          break;
        }
        pos += 1;
        var right = parseProduct();
        left = op === "+" ? left + right : left - right;
      }
      return left;
    }

    var result = parseSum();
    skipSpace();
    if (pos !== src.length) {
      throw new Error("invalid arithmetic");
    }
    return result;
  }

  function expandDollar(text, i, state) {
    if (text.slice(i, i + 3) === "$((") {
      var end = findArithmeticEnd(text, i + 3);
      if (end > 0) {
        var value = 0;
        try {
          value = evalArithmetic(text.slice(i + 3, end), state);
        } catch (error) {
          value = 0;
        }
        return { value: String(value), next: end + 2 };
      }
    }
    if (text[i + 1] === "{") {
      var close = text.indexOf("}", i + 2);
      if (close > 0) {
        return { value: expandParam(state, text.slice(i + 2, close)), next: close + 1 };
      }
    }
    if (text[i + 1] === "?") {
      return { value: String(state.lastExit), next: i + 2 };
    }
    var nameMatch = /^[A-Za-z_][A-Za-z0-9_]*/.exec(text.slice(i + 1));
    if (nameMatch) {
      return { value: getVar(state, nameMatch[0]), next: i + 1 + nameMatch[0].length };
    }
    return { value: "$", next: i + 1 };
  }

  function splitTopLevel(line) {
    var segments = [];
    var buf = "";
    var joiner = ";";
    var i = 0;
    while (i < line.length) {
      var ch = line[i];
      if (ch === "'") {
        var single = line.indexOf("'", i + 1);
        var singleEnd = single < 0 ? line.length : single + 1;
        buf += line.slice(i, singleEnd);
        i = singleEnd;
        continue;
      }
      if (ch === '"') {
        var j = i + 1;
        while (j < line.length && line[j] !== '"') {
          if (line[j] === "\\") {
            j += 2;
          } else {
            j += 1;
          }
        }
        j = Math.min(line.length, j + 1);
        buf += line.slice(i, j);
        i = j;
        continue;
      }
      if (ch === "\\") {
        buf += line.slice(i, i + 2);
        i += 2;
        continue;
      }
      if (ch === ";") {
        segments.push({ text: buf, joiner: joiner });
        buf = "";
        joiner = ";";
        i += 1;
        continue;
      }
      if (ch === "&" && line[i + 1] === "&") {
        segments.push({ text: buf, joiner: joiner });
        buf = "";
        joiner = "&&";
        i += 2;
        continue;
      }
      if (ch === "|" && line[i + 1] === "|") {
        segments.push({ text: buf, joiner: joiner });
        buf = "";
        joiner = "||";
        i += 2;
        continue;
      }
      buf += ch;
      i += 1;
    }
    segments.push({ text: buf, joiner: joiner });
    return segments;
  }

  function tokenizeSegment(text, state) {
    var tokens = [];
    var i = 0;
    while (i < text.length) {
      var ch = text[i];
      if (/\s/.test(ch)) {
        i += 1;
        continue;
      }
      if (ch === "|") {
        tokens.push({ type: "op", value: "|" });
        i += 1;
        continue;
      }
      if (ch === ">") {
        if (text[i + 1] === ">") {
          tokens.push({ type: "op", value: ">>" });
          i += 2;
        } else {
          tokens.push({ type: "op", value: ">" });
          i += 1;
        }
        continue;
      }
      if (
        ch === "2" &&
        text[i + 1] === ">" &&
        (i === 0 || /\s/.test(text[i - 1]) || text[i - 1] === "|")
      ) {
        if (text[i + 2] === ">") {
          tokens.push({ type: "op", value: "2>>" });
          i += 3;
        } else {
          tokens.push({ type: "op", value: "2>" });
          i += 2;
        }
        continue;
      }
      var value = "";
      var quoted = false;
      while (i < text.length) {
        var c = text[i];
        if (/\s/.test(c) || c === "|" || c === ">") {
          break;
        }
        if (c === "'") {
          quoted = true;
          var single = text.indexOf("'", i + 1);
          if (single < 0) {
            value += text.slice(i + 1);
            i = text.length;
          } else {
            value += text.slice(i + 1, single);
            i = single + 1;
          }
          continue;
        }
        if (c === '"') {
          quoted = true;
          i += 1;
          while (i < text.length && text[i] !== '"') {
            var dc = text[i];
            if (dc === "\\" && i + 1 < text.length && '"\\$`'.indexOf(text[i + 1]) !== -1) {
              value += text[i + 1];
              i += 2;
              continue;
            }
            if (dc === "$") {
              var doubleEx = expandDollar(text, i, state);
              value += doubleEx.value;
              i = doubleEx.next;
              continue;
            }
            value += dc;
            i += 1;
          }
          if (text[i] === '"') {
            i += 1;
          }
          continue;
        }
        if (c === "\\" && i + 1 < text.length) {
          value += text[i + 1];
          quoted = true;
          i += 2;
          continue;
        }
        if (c === "$") {
          if (text[i + 1] === "(" && text[i + 2] !== "(") {
            tokens.push({ type: "unsupported", value: "$(" });
            value = "";
            i = text.length;
            break;
          }
          var ex = expandDollar(text, i, state);
          value += ex.value;
          i = ex.next;
          continue;
        }
        if (c === "<" || c === "&" || c === "`" || c === "(" || c === ")") {
          tokens.push({ type: "unsupported", value: c });
          value = "";
          i = text.length;
          break;
        }
        value += c;
        i += 1;
      }
      if (i > 0 && tokens.length > 0 && tokens[tokens.length - 1].type === "unsupported") {
        continue;
      }
      tokens.push({ type: "word", value: value, glob: !quoted && /[*?[]/.test(value) });
    }
    return tokens;
  }

  function buildEnv(state) {
    var env = {};
    state.exported.forEach(function (name) {
      env[name] = getVar(state, name);
    });
    return env;
  }

  function writeVirtualFile(state, target, content, append) {
    var key = relPath(target);
    if (key === "") {
      return;
    }
    state.files[key] = append ? (state.files[key] || "") + content : content;
  }

  function sandboxNames(state) {
    var names = {};
    Object.keys(state.files).forEach(function (key) {
      var first = key.split("/")[0];
      if (first !== "") {
        names[first] = true;
      }
    });
    return Object.keys(names).sort(compareStrings);
  }

  function expandGlobs(words, state) {
    var out = [];
    words.forEach(function (word) {
      if (word.glob && /[*?[]/.test(word.value)) {
        var matches = [];
        sandboxNames(state).forEach(function (name) {
          if (name.charAt(0) === "." && word.value.charAt(0) !== ".") {
            return;
          }
          var re;
          try {
            re = globToRegExp(word.value);
          } catch (error) {
            re = null;
          }
          if (re && re.test(name)) {
            matches.push(name);
          }
        });
        if (matches.length > 0) {
          matches.forEach(function (match) {
            out.push(match);
          });
          return;
        }
      }
      out.push(word.value);
    });
    return out;
  }

  function inputLines(text) {
    var lines = String(text == null ? "" : text).split("\n");
    if (lines.length > 0 && lines[lines.length - 1] === "") {
      lines.pop();
    }
    return lines;
  }

  function readFileText(state, path) {
    var key = relPath(path);
    if (Object.prototype.hasOwnProperty.call(state.files, key)) {
      return { ok: true, text: String(state.files[key]) };
    }
    return { ok: false, key: key };
  }

  function splitCommandArgs(args) {
    var flags = {};
    var rest = [];
    var parsing = true;
    args.forEach(function (arg) {
      if (parsing && arg.indexOf("-") === 0 && arg.length > 1) {
        for (var k = 1; k < arg.length; k += 1) {
          flags[arg[k]] = true;
        }
      } else {
        parsing = false;
        rest.push(arg);
      }
    });
    return { flags: flags, rest: rest };
  }

  function expandCharSet(text) {
    var raw = String(text).replace(/\\n/g, "\n").replace(/\\t/g, "\t").replace(/\\\\/g, "\\");
    var chars = Array.from(raw);
    var out = [];
    for (var i = 0; i < chars.length; i += 1) {
      if (i + 2 < chars.length && chars[i + 1] === "-") {
        var start = chars[i].codePointAt(0);
        var end = chars[i + 2].codePointAt(0);
        if (start <= end && end - start <= 128) {
          for (var code = start; code <= end; code += 1) {
            out.push(String.fromCodePoint(code));
          }
          i += 2;
          continue;
        }
      }
      out.push(chars[i]);
    }
    return out;
  }

  function formatPrintf(fmt, args) {
    var out = "";
    var ai = 0;
    var text = String(fmt == null ? "" : fmt);
    for (var i = 0; i < text.length; i += 1) {
      var ch = text[i];
      if (ch === "\\" && i + 1 < text.length) {
        var next = text[i + 1];
        if (next === "n") {
          out += "\n";
        } else if (next === "t") {
          out += "\t";
        } else if (next === "r") {
          out += "\r";
        } else if (next === "\\") {
          out += "\\";
        } else {
          out += next;
        }
        i += 1;
        continue;
      }
      if (ch === "%" && i + 1 < text.length) {
        var spec = text[i + 1];
        if (spec === "%") {
          out += "%";
          i += 1;
          continue;
        }
        if (spec === "s") {
          out += ai < args.length ? String(args[ai]) : "";
          ai += 1;
          i += 1;
          continue;
        }
        if (spec === "d") {
          var num = ai < args.length ? parseInt(args[ai], 10) : 0;
          out += String(Number.isFinite(num) ? num : 0);
          ai += 1;
          i += 1;
          continue;
        }
      }
      out += ch;
    }
    return out;
  }

  function execCommand(name, args, stdin, env, state) {
    function fail(message, exit) {
      return { stdout: "", stderr: message + "\n", exit: exit };
    }
    function unsupported() {
      return {
        stdout: "",
        stderr: "sb: " + name + ": command not supported in lesson sandbox\n",
        exit: 127
      };
    }
    if (name === "true") {
      return { stdout: "", stderr: "", exit: 0 };
    }
    if (name === "false") {
      return { stdout: "", stderr: "", exit: 1 };
    }
    if (name === "pwd") {
      return { stdout: (state.cwd || "/work") + "\n", stderr: "", exit: 0 };
    }
    if (name === "echo") {
      var echoArgs = args.slice();
      var newline = true;
      if (echoArgs[0] === "-n") {
        newline = false;
        echoArgs.shift();
      }
      return { stdout: echoArgs.join(" ") + (newline ? "\n" : ""), stderr: "", exit: 0 };
    }
    if (name === "printf") {
      return {
        stdout: formatPrintf(args[0], args.slice(1)),
        stderr: "",
        exit: 0
      };
    }
    if (name === "env") {
      var envKeys = Object.keys(env).sort(compareStrings);
      return {
        stdout: envKeys.map(function (key) {
          return key + "=" + env[key];
        }).join("\n") + (envKeys.length > 0 ? "\n" : ""),
        stderr: "",
        exit: 0
      };
    }
    if (name === "printenv") {
      var envNames = Object.keys(env).sort(compareStrings);
      if (args.length === 0) {
        return {
          stdout: envNames.map(function (key) {
            return key + "=" + env[key];
          }).join("\n") + (envNames.length > 0 ? "\n" : ""),
          stderr: "",
          exit: 0
        };
      }
      var printed = "";
      var missingEnv = false;
      args.forEach(function (key) {
        if (Object.prototype.hasOwnProperty.call(env, key)) {
          printed += env[key] + "\n";
        } else {
          missingEnv = true;
        }
      });
      return { stdout: printed, stderr: "", exit: missingEnv ? 1 : 0 };
    }
    if (name === "export") {
      args.forEach(function (arg) {
        var eq = arg.indexOf("=");
        if (eq > 0) {
          var key = arg.slice(0, eq);
          state.vars[key] = arg.slice(eq + 1);
          if (state.exported.indexOf(key) === -1) {
            state.exported.push(key);
          }
        } else if (/^[A-Za-z_][A-Za-z0-9_]*$/.test(arg)) {
          if (!Object.prototype.hasOwnProperty.call(state.vars, arg)) {
            state.vars[arg] = "";
          }
          if (state.exported.indexOf(arg) === -1) {
            state.exported.push(arg);
          }
        }
      });
      return { stdout: "", stderr: "", exit: 0 };
    }
    if (name === "unset") {
      args.forEach(function (key) {
        delete state.vars[key];
        state.exported = state.exported.filter(function (item) {
          return item !== key;
        });
      });
      return { stdout: "", stderr: "", exit: 0 };
    }
    if (name === "ls") {
      var lsParsed = splitCommandArgs(args);
      var includeHidden = Boolean(lsParsed.flags.a);
      var lsOut = "";
      var lsExit = 0;
      var listDirEntries = function (prefix) {
        var names = {};
        var base = prefix === "" ? "" : prefix.replace(/\/+$/, "") + "/";
        Object.keys(state.files).forEach(function (key) {
          if (base === "") {
            var first = key.split("/")[0];
            if (first) {
              names[first] = true;
            }
          } else if (key.indexOf(base) === 0) {
            var rest = key.slice(base.length);
            var seg = rest.split("/")[0];
            if (seg) {
              names[seg] = true;
            }
          }
        });
        return Object.keys(names).filter(function (item) {
          return includeHidden || item.charAt(0) !== ".";
        }).sort(compareStrings);
      };
      if (lsParsed.rest.length === 0) {
        listDirEntries("").forEach(function (item) {
          lsOut += item + "\n";
        });
      } else {
        lsParsed.rest.forEach(function (target) {
          var key = relPath(target);
          if (Object.prototype.hasOwnProperty.call(state.files, key)) {
            lsOut += target + "\n";
            return;
          }
          var entries = listDirEntries(key);
          if (entries.length === 0) {
            lsOut += "";
            lsExit = 1;
            return;
          }
          entries.forEach(function (item) {
            lsOut += item + "\n";
          });
        });
      }
      return { stdout: lsOut, stderr: "", exit: lsExit };
    }
    if (name === "cat") {
      if (args.length === 0) {
        return { stdout: stdin, stderr: "", exit: 0 };
      }
      var catOut = "";
      for (var ci = 0; ci < args.length; ci += 1) {
        var catRead = readFileText(state, args[ci]);
        if (!catRead.ok) {
          return fail("cat: " + args[ci] + ": No such file or directory", 1);
        }
        catOut += catRead.text;
      }
      return { stdout: catOut, stderr: "", exit: 0 };
    }
    if (name === "wc") {
      var wcParsed = splitCommandArgs(args);
      var wcFlags = ["l", "w", "c"].filter(function (flag) {
        return Boolean(wcParsed.flags[flag]);
      });
      if (wcFlags.length === 0) {
        wcFlags = ["l", "w", "c"];
      }
      var wcInputs = [];
      if (wcParsed.rest.length === 0) {
        wcInputs.push({ name: null, text: stdin });
      } else {
        for (var wi = 0; wi < wcParsed.rest.length; wi += 1) {
          var wcRead = readFileText(state, wcParsed.rest[wi]);
          if (!wcRead.ok) {
            return fail("wc: " + wcParsed.rest[wi] + ": No such file or directory", 1);
          }
          wcInputs.push({ name: wcParsed.rest[wi], text: wcRead.text });
        }
      }
      var wcOut = "";
      wcInputs.forEach(function (item) {
        var counts = {
          l: (item.text.match(/\n/g) || []).length,
          w: item.text.trim() === "" ? 0 : item.text.trim().split(/\s+/).length,
          c: typeof Buffer !== "undefined"
            ? Buffer.byteLength(item.text, "utf8")
            : new TextEncoder().encode(item.text).length
        };
        var parts = wcFlags.map(function (flag) {
          return String(counts[flag]);
        });
        if (item.name !== null) {
          parts.push(item.name);
        }
        wcOut += parts.join(" ") + "\n";
      });
      return { stdout: wcOut, stderr: "", exit: 0 };
    }
    if (name === "grep") {
      var grepParsed = { ignoreCase: false, invert: false, number: false, count: false };
      var grepIndex = 0;
      for (; grepIndex < args.length; grepIndex += 1) {
        var garg = args[grepIndex];
        if (garg.length > 1 && garg.charAt(0) === "-") {
          for (var gi = 1; gi < garg.length; gi += 1) {
            var gc = garg[gi];
            if (gc === "i") {
              grepParsed.ignoreCase = true;
            } else if (gc === "v") {
              grepParsed.invert = true;
            } else if (gc === "n") {
              grepParsed.number = true;
            } else if (gc === "c") {
              grepParsed.count = true;
            } else if (gc === "E") {
              // JS 正则即扩展正则风格
            } else {
              return fail("grep: invalid option -- '" + gc + "'", 2);
            }
          }
        } else {
          break;
        }
      }
      if (grepIndex >= args.length) {
        return fail("grep: missing pattern", 2);
      }
      var grepPattern = args[grepIndex];
      var grepFiles = args.slice(grepIndex + 1);
      var grepRe;
      try {
        grepRe = new RegExp(grepPattern, grepParsed.ignoreCase ? "i" : "");
      } catch (error) {
        return fail("grep: Invalid regular expression", 2);
      }
      var grepSources = [];
      if (grepFiles.length === 0) {
        grepSources.push({ name: null, text: stdin });
      } else {
        for (var gf = 0; gf < grepFiles.length; gf += 1) {
          var grepRead = readFileText(state, grepFiles[gf]);
          if (!grepRead.ok) {
            return fail("grep: " + grepFiles[gf] + ": No such file or directory", 1);
          }
          grepSources.push({ name: grepFiles[gf], text: grepRead.text });
        }
      }
      var grepOut = "";
      var anyMatched = false;
      grepSources.forEach(function (source) {
        var selected = [];
        inputLines(source.text).forEach(function (line, idx) {
          grepRe.lastIndex = 0;
          var base = grepRe.test(line);
          var hit = grepParsed.invert ? !base : base;
          if (hit) {
            selected.push({ line: line, no: idx + 1 });
          }
        });
        if (selected.length > 0) {
          anyMatched = true;
        }
        if (grepParsed.count) {
          var prefix = grepSources.length > 1 && source.name !== null ? source.name + ":" : "";
          grepOut += prefix + String(selected.length) + "\n";
        } else {
          selected.forEach(function (item) {
            var prefixText = grepSources.length > 1 && source.name !== null ? source.name + ":" : "";
            if (grepParsed.number) {
              prefixText += item.no + ":";
            }
            grepOut += prefixText + item.line + "\n";
          });
        }
      });
      return { stdout: grepOut, stderr: "", exit: anyMatched ? 0 : 1 };
    }
    if (name === "sort") {
      var sortParsed = splitCommandArgs(args);
      var sortReverse = Boolean(sortParsed.flags.r);
      var sortNumeric = Boolean(sortParsed.flags.n);
      var sortInput = "";
      if (sortParsed.rest.length === 0) {
        sortInput = stdin;
      } else {
        var sortRead = readFileText(state, sortParsed.rest[0]);
        if (!sortRead.ok) {
          return fail("sort: " + sortParsed.rest[0] + ": No such file or directory", 1);
        }
        sortInput = sortRead.text;
      }
      var sortLines = inputLines(sortInput);
      sortLines.sort(function (a, b) {
        var cmp;
        if (sortNumeric) {
          var na = parseFloat(a);
          var nb = parseFloat(b);
          cmp = (Number.isFinite(na) ? na : 0) - (Number.isFinite(nb) ? nb : 0);
        } else {
          cmp = compareStrings(a, b);
        }
        if (cmp === 0) {
          return 0;
        }
        return sortReverse ? -cmp : cmp;
      });
      return {
        stdout: sortLines.join("\n") + (sortLines.length > 0 ? "\n" : ""),
        stderr: "",
        exit: 0
      };
    }
    if (name === "uniq") {
      var uniqParsed = splitCommandArgs(args);
      var uniqCount = Boolean(uniqParsed.flags.c);
      var uniqInput = "";
      if (uniqParsed.rest.length === 0) {
        uniqInput = stdin;
      } else {
        var uniqRead = readFileText(state, uniqParsed.rest[0]);
        if (!uniqRead.ok) {
          return fail("uniq: " + uniqParsed.rest[0] + ": No such file or directory", 1);
        }
        uniqInput = uniqRead.text;
      }
      var uniqOut = "";
      var lastLine = null;
      var repeat = 0;
      var flush = function () {
        if (lastLine === null) {
          return;
        }
        uniqOut += (uniqCount ? repeat + " " : "") + lastLine + "\n";
      };
      inputLines(uniqInput).forEach(function (line) {
        if (line === lastLine) {
          repeat += 1;
          return;
        }
        flush();
        lastLine = line;
        repeat = 1;
      });
      flush();
      return { stdout: uniqOut, stderr: "", exit: 0 };
    }
    if (name === "head" || name === "tail") {
      var count = 10;
      var hp = 0;
      if (args[hp] === "-n") {
        count = parseInt(args[hp + 1], 10);
        hp += 2;
      } else if (args[hp] && args[hp].indexOf("-n") === 0) {
        count = parseInt(args[hp].slice(2), 10);
        hp += 1;
      }
      if (!Number.isFinite(count)) {
        count = 10;
      }
      var htFiles = args.slice(hp);
      var htInput = "";
      if (htFiles.length === 0) {
        htInput = stdin;
      } else {
        var htRead = readFileText(state, htFiles[0]);
        if (!htRead.ok) {
          return fail(name + ": " + htFiles[0] + ": No such file or directory", 1);
        }
        htInput = htRead.text;
      }
      var htLines = inputLines(htInput);
      var htSelected = name === "head" ? htLines.slice(0, Math.max(0, count)) : htLines.slice(-Math.max(0, count));
      if (name === "tail" && count === 0) {
        htSelected = [];
      }
      return {
        stdout: htSelected.join("\n") + (htSelected.length > 0 ? "\n" : ""),
        stderr: "",
        exit: 0
      };
    }
    if (name === "cut") {
      var delim = "\t";
      var fieldsSpec = "";
      var cp = 0;
      while (cp < args.length) {
        if (args[cp] === "-d") {
          delim = args[cp + 1] === undefined ? "\t" : args[cp + 1];
          cp += 2;
        } else if (args[cp] === "-f") {
          fieldsSpec = args[cp + 1] || "";
          cp += 2;
        } else {
          break;
        }
      }
      if (fieldsSpec === "") {
        return fail("cut: you must specify a list of fields", 1);
      }
      var fieldIndexes = [];
      fieldsSpec.split(",").forEach(function (part) {
        var range = part.split("-");
        if (range.length === 2) {
          var a = parseInt(range[0], 10);
          var b = parseInt(range[1], 10);
          for (var n = a; n <= b; n += 1) {
            if (Number.isFinite(n)) {
              fieldIndexes.push(n);
            }
          }
        } else {
          var single = parseInt(part, 10);
          if (Number.isFinite(single)) {
            fieldIndexes.push(single);
          }
        }
      });
      var cutFiles = args.slice(cp);
      var cutInput = "";
      if (cutFiles.length === 0) {
        cutInput = stdin;
      } else {
        var cutRead = readFileText(state, cutFiles[0]);
        if (!cutRead.ok) {
          return fail("cut: " + cutFiles[0] + ": No such file or directory", 1);
        }
        cutInput = cutRead.text;
      }
      var cutOut = "";
      inputLines(cutInput).forEach(function (line) {
        var fields = line.split(delim);
        cutOut += fieldIndexes.map(function (idx) {
          return fields[idx - 1] === undefined ? "" : fields[idx - 1];
        }).join(delim) + "\n";
      });
      return { stdout: cutOut, stderr: "", exit: 0 };
    }
    if (name === "tr") {
      var trArgs = args.slice();
      var deleteMode = false;
      if (trArgs[0] === "-d") {
        deleteMode = true;
        trArgs.shift();
      } else if (trArgs[0] === "-cd" || trArgs[0] === "-dc") {
        deleteMode = true;
        trArgs.shift();
      }
      if (trArgs.length === 0 || (!deleteMode && trArgs.length < 2)) {
        return fail("tr: missing operand", 1);
      }
      var set1 = expandCharSet(trArgs[0]);
      var inputChars = Array.from(stdin);
      var trOut = "";
      if (deleteMode) {
        var delSet = new Set(set1);
        inputChars.forEach(function (ch) {
          if (!delSet.has(ch)) {
            trOut += ch;
          }
        });
      } else {
        var set2 = expandCharSet(trArgs[1]);
        var map = {};
        set1.forEach(function (ch, idx) {
          if (!Object.prototype.hasOwnProperty.call(map, ch)) {
            map[ch] = set2.length === 0 ? ch : set2[Math.min(idx, set2.length - 1)];
          }
        });
        inputChars.forEach(function (ch) {
          trOut += Object.prototype.hasOwnProperty.call(map, ch) ? map[ch] : ch;
        });
      }
      return { stdout: trOut, stderr: "", exit: 0 };
    }
    return unsupported();
  }

  function runSandbox(state, commandLine) {
    var st = initialState(state);
    var line = String(commandLine == null ? "" : commandLine);
    var outStdout = "";
    var outStderr = "";
    var lastExit = st.lastExit;
    var segments = splitTopLevel(line);
    segments.forEach(function (segment) {
      if (segment.text.trim() === "") {
        return;
      }
      if (segment.joiner === "&&" && lastExit !== 0) {
        return;
      }
      if (segment.joiner === "||" && lastExit === 0) {
        return;
      }
      var tokens = tokenizeSegment(segment.text, st);
      var unsupportedToken = tokens.filter(function (token) {
        return token.type === "unsupported";
      })[0];
      if (unsupportedToken) {
        var commandName = segment.text.trim().split(/\s+/)[0] || unsupportedToken.value;
        outStderr += "sb: " + commandName + ": command not supported in lesson sandbox\n";
        lastExit = 127;
        st.lastExit = 127;
        return;
      }
      var groups = [[]];
      tokens.forEach(function (token) {
        if (token.type === "op" && token.value === "|") {
          groups.push([]);
        } else {
          groups[groups.length - 1].push(token);
        }
      });
      var stdin = "";
      var pipelineExit = 0;
      var syntaxError = false;
      for (var gi = 0; gi < groups.length; gi += 1) {
        var stage = groups[gi];
        var words = [];
        var redirOut = null;
        var redirErr = null;
        for (var ti = 0; ti < stage.length; ti += 1) {
          var tok = stage[ti];
          if (
            tok.type === "op" &&
            (tok.value === ">" || tok.value === ">>" || tok.value === "2>" || tok.value === "2>>")
          ) {
            var targetTok = stage[ti + 1];
            if (!targetTok || targetTok.type !== "word") {
              outStderr += "sb: : command not supported in lesson sandbox\n";
              syntaxError = true;
              pipelineExit = 127;
              break;
            }
            if (tok.value === "2>" || tok.value === "2>>") {
              redirErr = {
                mode: tok.value === "2>>" ? "append" : "overwrite",
                target: targetTok.value
              };
            } else {
              redirOut = {
                mode: tok.value === ">>" ? "append" : "overwrite",
                target: targetTok.value
              };
            }
            ti += 1;
          } else if (tok.type === "word") {
            words.push(tok);
          }
        }
        if (syntaxError) {
          break;
        }
        var argv = expandGlobs(words, st);
        var assignments = [];
        while (argv.length > 0 && /^[A-Za-z_][A-Za-z0-9_]*=/.test(argv[0])) {
          assignments.push(argv.shift());
        }
        assignments.forEach(function (assignment) {
          var eq = assignment.indexOf("=");
          st.vars[assignment.slice(0, eq)] = assignment.slice(eq + 1);
        });
        var resStdout = "";
        var resStderr = "";
        var exit = 0;
        if (argv.length > 0) {
          var env = buildEnv(st);
          var result = execCommand(argv[0], argv.slice(1), stdin, env, st);
          exit = result.exit;
          resStdout = result.stdout;
          resStderr = result.stderr;
          if (redirOut) {
            writeVirtualFile(st, redirOut.target, resStdout, redirOut.mode === "append");
            resStdout = "";
          }
          if (redirErr) {
            writeVirtualFile(st, redirErr.target, resStderr, redirErr.mode === "append");
            resStderr = "";
          }
        } else if (assignments.length === 0) {
          if (redirOut) {
            writeVirtualFile(st, redirOut.target, "", redirOut.mode === "append");
          }
          if (redirErr) {
            writeVirtualFile(st, redirErr.target, "", redirErr.mode === "append");
          }
        }
        if (gi < groups.length - 1) {
          stdin = redirOut ? "" : resStdout;
          outStderr += resStderr;
        } else {
          pipelineExit = exit;
          outStdout += resStdout;
          outStderr += resStderr;
        }
      }
      lastExit = pipelineExit;
      st.lastExit = pipelineExit;
    });
    return { stdout: outStdout, stderr: outStderr, exit: lastExit, state: st };
  }

  // ---------------------------------------------------------- DOM runtime

  function createKit() {
    function el(tag, className, text) {
      var node = document.createElement(tag);
      if (className) {
        String(className).split(/\s+/).forEach(function (name) {
          if (name) {
            node.classList.add(name);
          }
        });
      }
      if (text !== undefined && text !== null) {
        node.textContent = String(text);
      }
      return node;
    }

    function button(label, onClick) {
      var node = el("button", "wb-btn", label);
      node.type = "button";
      if (typeof onClick === "function") {
        node.addEventListener("click", onClick);
      }
      return node;
    }

    function field(opts) {
      var options = opts || {};
      var wrap = el("label", "wb-field");
      if (options.label !== undefined && options.label !== null && String(options.label) !== "") {
        wrap.append(el("span", "", String(options.label)));
      }
      var type = options.type || "text";
      var input;
      if (type === "select") {
        input = el("select");
        (options.options || []).forEach(function (option) {
          var node = el("option", "", option.label === undefined ? option.value : option.label);
          node.value = String(option.value);
          input.append(node);
        });
        if (options.value !== undefined) {
          input.value = String(options.value);
        }
      } else if (type === "checkbox") {
        input = el("input");
        input.type = "checkbox";
        input.checked = Boolean(options.value);
      } else if (type === "range") {
        input = el("input", "wb-range");
        input.type = "range";
        if (options.min !== undefined) {
          input.min = String(options.min);
        }
        if (options.max !== undefined) {
          input.max = String(options.max);
        }
        if (options.step !== undefined) {
          input.step = String(options.step);
        }
        if (options.value !== undefined) {
          input.value = String(options.value);
        }
      } else {
        input = el("input");
        input.type = "text";
        if (options.value !== undefined) {
          input.value = String(options.value);
        }
      }
      if (typeof options.onInput === "function") {
        var handler = function () {
          var value = input.type === "checkbox" ? input.checked : input.value;
          options.onInput(value, input);
        };
        if (type === "select") {
          input.addEventListener("change", handler);
        } else {
          input.addEventListener("input", handler);
        }
      }
      wrap.append(input);
      return { wrap: wrap, input: input };
    }

    function status(label) {
      var elNode = el("div", "wb-status");
      elNode.setAttribute("aria-live", "polite");
      if (label !== undefined && label !== null && String(label) !== "") {
        elNode.append(el("span", "wb-muted", String(label)));
      }
      var valueNode = el("span", "wb-status-text");
      elNode.append(valueNode);
      return {
        el: elNode,
        set: function (text, tone) {
          valueNode.textContent = String(text);
          valueNode.classList.remove("wb-state-ok", "wb-state-err");
          if (tone === "ok") {
            valueNode.classList.add("wb-state-ok");
          } else if (tone === "err") {
            valueNode.classList.add("wb-state-err");
          }
        }
      };
    }

    function log(label) {
      var elNode = el("div", "wb-log");
      elNode.setAttribute("role", "log");
      var addLabel = function () {
        if (label !== undefined && label !== null && String(label) !== "") {
          elNode.append(el("div", "wb-muted", String(label)));
        }
      };
      addLabel();
      return {
        el: elNode,
        push: function (text, tone) {
          var line = el("div", "wb-log-line", String(text));
          if (tone === "ok") {
            line.classList.add("wb-state-ok");
          } else if (tone === "err") {
            line.classList.add("wb-state-err");
          }
          elNode.append(line);
        },
        clear: function () {
          elNode.textContent = "";
          addLabel();
        }
      };
    }

    function state(obj) {
      var dl = el("dl", "wb-kv");
      Object.keys(obj || {}).forEach(function (key) {
        dl.append(el("dt", "", key), el("dd", "", obj[key]));
      });
      return dl;
    }

    return { el: el, button: button, field: field, status: status, log: log, state: state };
  }

  function renderKv(dl, obj) {
    dl.textContent = "";
    var keys = Object.keys(obj || {});
    if (keys.length === 0) {
      dl.append(document.createElement("dt"), document.createElement("dd"));
      dl.lastChild.textContent = "（无）";
      dl.firstChild.textContent = "状态";
      return;
    }
    keys.forEach(function (key) {
      var dt = document.createElement("dt");
      dt.textContent = key;
      var dd = document.createElement("dd");
      dd.textContent = String(obj[key]);
      dl.append(dt, dd);
    });
  }

  function appendTitle(root, data, type, kit) {
    var title = data && data.title ? String(data.title) : DEFAULT_TITLES[type] || "";
    if (title !== "") {
      root.append(kit.el("h3", "wb-block-title", title));
    }
  }

  function prefersReducedMotion() {
    return typeof window !== "undefined" && typeof window.matchMedia === "function" &&
      window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  }

  function configurePlay(play) {
    if (prefersReducedMotion()) {
      play.disabled = true;
      play.setAttribute("aria-label", "自动播放已禁用");
      play.title = "系统减少动态效果设置已禁用自动播放";
    }
  }

  function renderStep(root, data, kit) {
    appendTitle(root, data, "step", kit);
    var steps = data.steps || [];
    var index = 0;
    var timer = null;
    var controls = kit.el("div", "wb-controls");
    var prev = kit.button("上一步", function () {
      stop();
      update(index - 1);
    });
    var next = kit.button("下一步", function () {
      stop();
      update(index + 1);
    });
    var play = kit.button("播放", function () {
      if (prefersReducedMotion()) {
        return;
      }
      if (timer) {
        stop();
        return;
      }
      if (index >= steps.length - 1) {
        update(0);
      }
      play.textContent = "暂停";
      timer = setInterval(function () {
        if (index >= steps.length - 1) {
          stop();
          return;
        }
        update(index + 1);
      }, 900);
    });
    var reset = kit.button("重置", function () {
      stop();
      update(0);
    });
    configurePlay(play);
    var slider = kit.el("input", "wb-range");
    slider.type = "range";
    slider.min = "0";
    slider.max = String(Math.max(0, steps.length - 1));
    slider.step = "1";
    slider.setAttribute("aria-label", "步骤进度");
    slider.addEventListener("input", function () {
      stop();
      update(Number(slider.value));
    });
    controls.append(prev, next, play, reset, slider);
    var bar = kit.el("ol", "wb-step-bar");
    var chips = steps.map(function (step) {
      var chip = kit.el("li", "wb-step-chip", step.label);
      bar.append(chip);
      return chip;
    });
    var note = kit.el("p", "wb-step-note");
    var stateEl = kit.el("dl", "wb-kv");
    var status = kit.status("步骤");
    root.append(controls, bar, note, stateEl, status.el);

    function stop() {
      if (timer) {
        clearInterval(timer);
        timer = null;
      }
      play.textContent = "播放";
    }

    function update(nextIndex) {
      if (steps.length === 0) {
        return;
      }
      index = Math.max(0, Math.min(steps.length - 1, Number.isFinite(nextIndex) ? nextIndex : 0));
      var step = steps[index];
      chips.forEach(function (chip, chipIndex) {
        if (chipIndex === index) {
          chip.setAttribute("aria-current", "step");
        } else {
          chip.removeAttribute("aria-current");
        }
      });
      note.textContent = step.note ? String(step.note) : "";
      renderKv(stateEl, step.state || {});
      slider.value = String(index);
      prev.disabled = index === 0;
      next.disabled = index === steps.length - 1;
      status.set("第 " + (index + 1) + " / " + steps.length + " 步：" + step.label);
    }

    update(0);
  }

  function renderState(root, data, kit) {
    appendTitle(root, data, "state", kit);
    var controls = data.controls || [];
    var rules = data.rules || [];
    var controlMap = {};
    var values = {};
    controls.forEach(function (control) {
      controlMap[control.key] = control;
      values[control.key] = control.type === "range" ? Number(control.default) : control.default;
    });
    var grid = kit.el("div", "wb-grid");
    var uid = root.getAttribute("data-wb-id") || "wb";
    controls.forEach(function (control) {
      if (control.type === "radio") {
        var group = kit.el("fieldset", "wb-field");
        group.append(kit.el("legend", "", control.label));
        (control.options || []).forEach(function (option) {
          var optionLabel = kit.el("label", "wb-option");
          var input = kit.el("input");
          input.type = "radio";
          input.name = uid + "-" + control.key;
          input.value = String(option.value);
          if (option.value === control.default) {
            input.checked = true;
          }
          input.addEventListener("change", function () {
            if (input.checked) {
              values[control.key] = option.value;
              update();
            }
          });
          optionLabel.append(input, kit.el("span", "", String(option.label)));
          group.append(optionLabel);
        });
        grid.append(group);
        return;
      }
      var result = kit.field({
        label: control.label,
        type: control.type,
        value: control.default,
        options: control.options,
        min: control.min,
        max: control.max,
        step: control.step,
        onInput: function (value) {
          values[control.key] = control.type === "range" ? Number(value) : value;
          update();
        }
      });
      grid.append(result.wrap);
    });
    var stateEl = kit.el("dl", "wb-kv");
    var note = kit.el("p", "wb-step-note");
    var status = kit.status("当前状态");
    root.append(grid, stateEl, note, status.el);

    function matches(when) {
      var keys = Object.keys(when || {});
      for (var i = 0; i < keys.length; i += 1) {
        var key = keys[i];
        var condition = when[key];
        var control = controlMap[key];
        var actual = values[key];
        if (!control) {
          return false;
        }
        if (control.type === "range") {
          if (condition && typeof condition === "object") {
            if (condition.min !== undefined && !(Number(actual) >= Number(condition.min))) {
              return false;
            }
            if (condition.max !== undefined && !(Number(actual) <= Number(condition.max))) {
              return false;
            }
          } else if (Number(actual) !== Number(condition)) {
            return false;
          }
        } else if (control.type === "text" && condition && typeof condition === "object" && condition.regex !== undefined) {
          var re;
          try {
            re = new RegExp(String(condition.regex));
          } catch (error) {
            return false;
          }
          if (!re.test(String(actual == null ? "" : actual))) {
            return false;
          }
        } else if (actual !== condition) {
          return false;
        }
      }
      return true;
    }

    function update() {
      var matched = null;
      for (var i = 0; i < rules.length; i += 1) {
        if (matches(rules[i].when || {})) {
          matched = rules[i];
          break;
        }
      }
      var outcome = matched || data.fallback || { state: {}, note: "" };
      renderKv(stateEl, outcome.state || {});
      note.textContent = outcome.note ? String(outcome.note) : "";
      var summary = Object.keys(outcome.state || {}).map(function (key) {
        return key + "：" + outcome.state[key];
      }).join("，");
      status.set(summary === "" ? "（无状态）" : summary);
    }

    update();
  }

  function renderCompare(root, data, kit) {
    appendTitle(root, data, "compare", kit);
    var columns = data.columns || [];
    var rows = data.rows || [];
    var selected = columns.length > 0 ? columns[0].id : "";
    var controls = kit.el("div", "wb-controls");
    var buttons = {};
    columns.forEach(function (column) {
      var button = kit.button(column.label, function () {
        selected = column.id;
        update();
      });
      button.setAttribute("aria-pressed", column.id === selected ? "true" : "false");
      buttons[column.id] = button;
      controls.append(button);
    });
    var scroll = kit.el("div", "wb-table-scroll");
    var table = kit.el("table", "wb-compare");
    var thead = kit.el("thead");
    var headRow = kit.el("tr");
    headRow.append(kit.el("th", "", "项目"));
    columns.forEach(function (column) {
      var th = kit.el("th", "", column.label);
      th.setAttribute("data-col", column.id);
      headRow.append(th);
    });
    thead.append(headRow);
    table.append(thead);
    var tbody = kit.el("tbody");
    rows.forEach(function (row) {
      var tr = kit.el("tr");
      tr.tabIndex = 0;
      var labelCell = kit.el("th", "", row.label);
      if (row.note) {
        labelCell.append(kit.el("div", "wb-muted", row.note));
      }
      tr.append(labelCell);
      columns.forEach(function (column) {
        var td = kit.el("td", "", row.cells && row.cells[column.id] !== undefined ? row.cells[column.id] : "");
        td.setAttribute("data-col", column.id);
        tr.append(td);
      });
      var activate = function () {
        tr.classList.add("is-row-active");
      };
      var deactivate = function () {
        tr.classList.remove("is-row-active");
      };
      tr.addEventListener("mouseenter", activate);
      tr.addEventListener("mouseleave", deactivate);
      tr.addEventListener("focusin", activate);
      tr.addEventListener("focusout", deactivate);
      tbody.append(tr);
    });
    table.append(tbody);
    scroll.append(table);
    var status = kit.status("当前列");
    root.append(controls, scroll, status.el);

    function update() {
      Object.keys(buttons).forEach(function (id) {
        buttons[id].setAttribute("aria-pressed", id === selected ? "true" : "false");
      });
      table.querySelectorAll("[data-col]").forEach(function (cell) {
        cell.classList.toggle("is-selected", cell.getAttribute("data-col") === selected);
      });
      var active = columns.filter(function (column) {
        return column.id === selected;
      })[0];
      status.set(active ? active.label : "");
    }

    update();
  }

  function questionName(root, question, index) {
    var uid = root.getAttribute("data-wb-id") || "wb";
    return uid + "-" + index + "-" + String(question.id || "q");
  }

  function renderQuiz(root, data, kit) {
    appendTitle(root, data, "quiz", kit);
    (data.questions || []).forEach(function (question, qIndex) {
      var card = kit.el("div", "wb-card wb-question");
      var promptId = (root.getAttribute("data-wb-id") || "wb") + "-q" + qIndex + "-prompt";
      var promptNode = kit.el("p", "wb-question-prompt", question.prompt);
      promptNode.id = promptId;
      card.append(promptNode);
      var optionGroup = null;
      if (question.type === "single" || question.type === "multi") {
        optionGroup = kit.el("div", "wb-options");
        optionGroup.setAttribute("role", question.type === "single" ? "radiogroup" : "group");
        optionGroup.setAttribute("aria-labelledby", promptId);
        card.append(optionGroup);
      }
      var feedback = kit.el("div", "wb-feedback");
      feedback.setAttribute("aria-live", "polite");
      var actions = kit.el("div", "wb-controls wb-question-actions");
      var submit = kit.button("提交");
      var reset = kit.button("重做");
      actions.append(submit, reset);
      var solved = false;
      var resetFns = [];

      function clearMarks() {
        card.querySelectorAll(".wb-option").forEach(function (node) {
          node.classList.remove("wb-state-ok", "wb-state-err");
        });
        feedback.textContent = "";
      }

      function markOption(labelNode, tone) {
        labelNode.classList.remove("wb-state-ok", "wb-state-err");
        if (tone === "ok") {
          labelNode.classList.add("wb-state-ok");
        } else if (tone === "err") {
          labelNode.classList.add("wb-state-err");
        }
      }

      function showFeedback(text, tone) {
        feedback.textContent = text || "";
        feedback.classList.remove("wb-state-ok", "wb-state-err");
        if (tone === "ok") {
          feedback.classList.add("wb-state-ok");
        } else if (tone === "err") {
          feedback.classList.add("wb-state-err");
        }
      }

      if (question.type === "single") {
        var name = questionName(root, question, qIndex);
        var labels = [];
        (question.options || []).forEach(function (option, index) {
          var label = kit.el("label", "wb-option");
          var input = kit.el("input");
          input.type = "radio";
          input.name = name;
          input.value = String(index);
          input.addEventListener("change", function () {
            if (solved) {
              return;
            }
            clearMarks();
          });
          label.append(input, kit.el("span", "", String(option)));
          optionGroup.append(label);
          labels.push(label);
        });
        resetFns.push(function () {
          labels.forEach(function (label) {
            var input = label.querySelector("input");
            input.checked = false;
            input.disabled = false;
          });
          submit.disabled = false;
        });
        submit.addEventListener("click", function () {
          if (solved) {
            return;
          }
          var selectedIndex = -1;
          labels.forEach(function (label, index) {
            if (label.querySelector("input").checked) {
              selectedIndex = index;
            }
          });
          if (selectedIndex < 0) {
            showFeedback("请选择一个选项", "");
            return;
          }
          clearMarks();
          if (selectedIndex === question.answer) {
            markOption(labels[selectedIndex], "ok");
            solved = true;
            submit.disabled = true;
            labels.forEach(function (label) {
              label.querySelector("input").disabled = true;
            });
            showFeedback(question.explain, "ok");
          } else {
            markOption(labels[selectedIndex], "err");
            var reason = question.reasons && question.reasons[selectedIndex];
            showFeedback(reason || "答案不对，再想想。", "err");
          }
        });
      } else if (question.type === "multi") {
        var answerSet = new Set(question.answers || []);
        var optionLabels = [];
        var checkboxes = [];
        (question.options || []).forEach(function (option) {
          var label = kit.el("label", "wb-option");
          var input = kit.el("input");
          input.type = "checkbox";
          input.addEventListener("change", function () {
            if (solved) {
              return;
            }
            clearMarks();
          });
          label.append(input, kit.el("span", "", String(option)));
          optionGroup.append(label);
          optionLabels.push(label);
          checkboxes.push(input);
        });
        resetFns.push(function () {
          checkboxes.forEach(function (input) {
            input.checked = false;
            input.disabled = false;
          });
          submit.disabled = false;
        });
        submit.addEventListener("click", function () {
          if (solved) {
            return;
          }
          var selected = [];
          checkboxes.forEach(function (input, index) {
            if (input.checked) {
              selected.push(index);
            }
          });
          if (selected.length === 0) {
            showFeedback("请选择至少一项", "");
            return;
          }
          clearMarks();
          var wrongSelected = selected.filter(function (index) {
            return !answerSet.has(index);
          });
          var missing = (question.answers || []).filter(function (index) {
            return selected.indexOf(index) === -1;
          });
          if (wrongSelected.length === 0 && missing.length === 0) {
            selected.forEach(function (index) {
              markOption(optionLabels[index], "ok");
            });
            solved = true;
            submit.disabled = true;
            checkboxes.forEach(function (input) {
              input.disabled = true;
            });
            showFeedback(question.explain, "ok");
            return;
          }
          wrongSelected.forEach(function (index) {
            markOption(optionLabels[index], "err");
          });
          var parts = [];
          if (missing.length > 0) {
            parts.push("还缺选项");
          }
          selected.forEach(function (index) {
            if (question.reasons && question.reasons[index]) {
              parts.push(question.reasons[index]);
            }
          });
          showFeedback(parts.join(" ") || "答案不对，再想想。", "err");
        });
      } else if (question.type === "fill") {
        var input = kit.el("input", "wb-sandbox-input");
        input.type = "text";
        input.setAttribute("aria-label", question.prompt);
        card.append(input);
        resetFns.push(function () {
          input.value = "";
          input.disabled = false;
          input.classList.remove("wb-state-ok", "wb-state-err");
          submit.disabled = false;
        });
        submit.addEventListener("click", function () {
          if (solved) {
            return;
          }
          var value = input.value.trim();
          var ignoreCase = Boolean(question.ignoreCase);
          var expected = (question.answers || []).map(function (answer) {
            var text = String(answer).trim();
            return ignoreCase ? text.toLowerCase() : text;
          });
          var candidate = ignoreCase ? value.toLowerCase() : value;
          input.classList.remove("wb-state-ok", "wb-state-err");
          if (expected.indexOf(candidate) !== -1) {
            input.classList.add("wb-state-ok");
            solved = true;
            submit.disabled = true;
            input.disabled = true;
            showFeedback(question.explain, "ok");
          } else {
            input.classList.add("wb-state-err");
            showFeedback("答案不匹配，可重试", "err");
          }
        });
      } else if (question.type === "order") {
        var originalItems = question.items || [];
        var currentOrder = originalItems.map(function (_, index) {
          return index;
        });
        var list = kit.el("ol", "wb-order");
        card.append(list);
        var renderOrder = function (focus) {
          list.textContent = "";
          currentOrder.forEach(function (itemIndex, position) {
            var li = kit.el("li");
            li.append(kit.el("span", "", String(originalItems[itemIndex])));
            var up = kit.button("上移", function () {
              if (solved || position === 0) {
                return;
              }
              var temp = currentOrder[position - 1];
              currentOrder[position - 1] = currentOrder[position];
              currentOrder[position] = temp;
              renderOrder({ itemIndex: itemIndex, prefer: "up" });
            });
            up.disabled = solved || position === 0;
            up.setAttribute("aria-label", "上移：" + String(originalItems[itemIndex]));
            var down = kit.button("下移", function () {
              if (solved || position === currentOrder.length - 1) {
                return;
              }
              var temp = currentOrder[position + 1];
              currentOrder[position + 1] = currentOrder[position];
              currentOrder[position] = temp;
              renderOrder({ itemIndex: itemIndex, prefer: "down" });
            });
            down.disabled = solved || position === currentOrder.length - 1;
            down.setAttribute("aria-label", "下移：" + String(originalItems[itemIndex]));
            li.append(up, down);
            list.append(li);
            if (focus && focus.itemIndex === itemIndex) {
              var preferred = focus.prefer === "up" ? up : down;
              var fallback = focus.prefer === "up" ? down : up;
              (preferred.disabled ? fallback : preferred).focus();
            }
          });
        };
        renderOrder();
        resetFns.push(function () {
          currentOrder = originalItems.map(function (_, index) {
            return index;
          });
          list.classList.remove("wb-state-ok", "wb-state-err");
          submit.disabled = false;
          renderOrder();
        });
        submit.addEventListener("click", function () {
          if (solved) {
            return;
          }
          var correct = question.correct || [];
          var isRight = currentOrder.length === correct.length && currentOrder.every(function (value, idx) {
            return value === correct[idx];
          });
          list.classList.remove("wb-state-ok", "wb-state-err");
          if (isRight) {
            list.classList.add("wb-state-ok");
            solved = true;
            submit.disabled = true;
            renderOrder();
            showFeedback(question.explain, "ok");
          } else {
            list.classList.add("wb-state-err");
            showFeedback("答案不匹配，可重试", "err");
          }
        });
      }

      reset.addEventListener("click", function () {
        solved = false;
        clearMarks();
        resetFns.forEach(function (fn) {
          fn();
        });
      });
      card.append(feedback, actions);
      root.append(card);
    });
  }

  function renderMatcher(root, data, kit) {
    appendTitle(root, data, "matcher", kit);
    var flagsList = Array.isArray(data.flags) && data.flags.length > 0 ? data.flags : DEFAULT_MATCHER_FLAGS;
    var flagState = {};
    flagsList.forEach(function (flag) {
      flagState[flag.key] = Boolean(flag.default);
    });
    var patternField = kit.field({
      label: "模式",
      type: "text",
      value: data.pattern || "",
      onInput: function () {
        update();
      }
    });
    var controls = kit.el("div", "wb-row");
    controls.append(patternField.wrap);
    var flagsRow = kit.el("div", "wb-row");
    flagsList.forEach(function (flag) {
      var label = kit.el("label", "wb-option");
      var input = kit.el("input");
      input.type = "checkbox";
      input.checked = Boolean(flag.default);
      input.addEventListener("change", function () {
        flagState[flag.key] = input.checked;
        update();
      });
      label.append(input, kit.el("span", "", String(flag.label || flag.key)));
      flagsRow.append(label);
    });
    controls.append(flagsRow);
    root.append(controls);
    if (Array.isArray(data.presets) && data.presets.length > 0) {
      var presetRow = kit.el("div", "wb-controls");
      data.presets.forEach(function (preset) {
        presetRow.append(kit.button(preset.label, function () {
          patternField.input.value = preset.pattern;
          update();
        }));
      });
      root.append(presetRow);
    }
    var output = kit.el("div", "wb-matcher-output");
    output.setAttribute("aria-live", "polite");
    var status = kit.status("命中");
    root.append(output, status.el);

    function update() {
      var result = matchLessonPattern(
        { mode: data.mode, sample: data.sample, targets: data.targets },
        patternField.input.value,
        flagState
      );
      output.textContent = "";
      if (!result.ok) {
        status.set(result.error || "模式无效", "err");
        return;
      }
      status.set("命中 " + result.count + (data.mode === "glob" ? " 项" : " 行"));
      if (flagState.c) {
        output.textContent = String(result.count);
        return;
      }
      var source = data.mode === "glob" ? "glob" : "lines";
      if (source === "glob") {
        result.all.forEach(function (item) {
          var line = kit.el("div", "wb-matcher-line", item.text);
          if (item.hit) {
            line.classList.add("wb-hit");
          }
          output.append(line);
        });
      } else {
        result.all.forEach(function (item) {
          var text = flagState.n ? item.index + 1 + ": " + item.text : item.text;
          var line = kit.el("div", "wb-matcher-line", text);
          if (item.hit) {
            line.classList.add("wb-hit");
          }
          output.append(line);
        });
      }
    }

    update();
  }

  function renderFlow(root, data, kit) {
    appendTitle(root, data, "flow", kit);
    var stages = data.stages || [];
    var steps = data.steps || [];
    var index = 0;
    var timer = null;
    var stagesEl = kit.el("div", "wb-flow-stages");
    var stageNodes = {};
    stages.forEach(function (stage, stageIndex) {
      if (stageIndex > 0) {
        stagesEl.append(kit.el("span", "wb-stage-arrow", "→"));
      }
      var node = kit.el("div", "wb-stage", stage.label);
      node.setAttribute("data-stage-id", stage.id);
      stageNodes[stage.id] = node;
      stagesEl.append(node);
    });
    var controls = kit.el("div", "wb-controls");
    var prev = kit.button("上一步", function () {
      stop();
      update(index - 1);
    });
    var next = kit.button("下一步", function () {
      stop();
      update(index + 1);
    });
    var play = kit.button("播放", function () {
      if (prefersReducedMotion()) {
        return;
      }
      if (timer) {
        stop();
        return;
      }
      if (index >= steps.length - 1) {
        update(0);
      }
      play.textContent = "暂停";
      timer = setInterval(function () {
        if (index >= steps.length - 1) {
          stop();
          return;
        }
        update(index + 1);
      }, 900);
    });
    var reset = kit.button("重置", function () {
      stop();
      update(0);
    });
    configurePlay(play);
    controls.append(prev, next, play, reset);
    var note = kit.el("p", "wb-step-note");
    var status = kit.status("流程");
    root.append(stagesEl, controls, note, status.el);

    function stop() {
      if (timer) {
        clearInterval(timer);
        timer = null;
      }
      play.textContent = "播放";
    }

    function update(nextIndex) {
      if (steps.length === 0) {
        return;
      }
      index = Math.max(0, Math.min(steps.length - 1, Number.isFinite(nextIndex) ? nextIndex : 0));
      var step = steps[index];
      var active = new Set(step.active || []);
      Object.keys(stageNodes).forEach(function (stageId) {
        var node = stageNodes[stageId];
        var isActive = active.has(stageId);
        node.classList.toggle("is-active", isActive);
        if (isActive) {
          node.setAttribute("aria-current", "step");
        } else {
          node.removeAttribute("aria-current");
        }
      });
      note.textContent = step.note ? String(step.note) : "";
      prev.disabled = index === 0;
      next.disabled = index === steps.length - 1;
      status.set("第 " + (index + 1) + " / " + steps.length + " 步：" + step.label);
    }

    update(0);
  }

  function renderSandbox(root, data, kit) {
    appendTitle(root, data, "sandbox", kit);
    if (data.goal) {
      root.append(kit.el("p", "wb-muted", String(data.goal)));
    }
    var initial = {
      cwd: "/work",
      files: Object.assign({}, data.files || {}),
      vars: Object.assign({}, data.env || {}),
      exported: Object.keys(data.env || {}),
      lastExit: 0
    };
    var sandboxState = {
      cwd: "/work",
      files: Object.assign({}, initial.files),
      vars: Object.assign({}, initial.vars),
      exported: initial.exported.slice(),
      lastExit: 0
    };
    var form = kit.el("div", "wb-controls wb-sandbox-form");
    var input = kit.el("input", "wb-sandbox-input");
    input.type = "text";
    input.setAttribute("aria-label", "命令输入");
    input.placeholder = "输入命令";
    var run = kit.button("运行", function () {
      runOnce();
    });
    var reset = kit.button("重置", function () {
      sandboxState = {
        cwd: "/work",
        files: Object.assign({}, initial.files),
        vars: Object.assign({}, initial.vars),
        exported: initial.exported.slice(),
        lastExit: 0
      };
      output.textContent = "";
      status.set("已重置");
    });
    form.append(input, run, reset);
    root.append(form);
    if (Array.isArray(data.examples) && data.examples.length > 0) {
      var examplesRow = kit.el("div", "wb-controls");
      data.examples.forEach(function (example) {
        examplesRow.append(kit.button(example.label, function () {
          input.value = example.command;
          runOnce();
        }));
      });
      root.append(examplesRow);
    }
    var output = kit.el("div", "wb-sandbox-output");
    output.setAttribute("role", "log");
    output.setAttribute("aria-label", "沙箱输出");
    var status = kit.status("退出码");
    root.append(output, status.el);

    function runOnce() {
      var command = input.value;
      var result = runSandbox(sandboxState, command);
      sandboxState = result.state;
      var text = "$ " + command + "\n" + result.stdout + result.stderr;
      output.append(kit.el("div", "wb-sandbox-chunk", text));
      output.scrollTop = output.scrollHeight;
      status.set(String(result.exit), result.exit === 0 ? "ok" : "err");
    }
  }

  var RENDERERS = {
    step: renderStep,
    state: renderState,
    compare: renderCompare,
    quiz: renderQuiz,
    matcher: renderMatcher,
    flow: renderFlow,
    sandbox: renderSandbox
  };

  function initNav() {
    var nav = document.querySelector(".wb-lesson-nav");
    if (!nav) {
      return;
    }
    var toolbar = document.querySelector(".am-toolbar");
    var linksWrap = nav.querySelector(".wb-nav-links");
    var headings = Array.prototype.slice.call(document.querySelectorAll("main h2"));
    function navLabel(text) {
      var match = /^([^：:]{1,12})[：:]/.exec(text);
      var label = match && match[1].trim() ? match[1].trim() : text;
      return label.length > 6 ? label.slice(0, 6) + "…" : label;
    }
    headings.forEach(function (heading, index) {
      if (!heading.id) {
        heading.id = "wb-sec-" + (index + 1);
      }
      var fullLabel = (heading.textContent || "").trim() || "第 " + (index + 1) + " 节";
      var link = document.createElement("a");
      link.href = "#" + heading.id;
      link.textContent = navLabel(fullLabel);
      link.title = fullLabel;
      link.setAttribute("aria-label", fullLabel);
      link.addEventListener("click", function () {
        setActive(heading.id);
      });
      if (linksWrap) {
        linksWrap.append(link);
      }
    });
    var links = document.querySelectorAll(".wb-lesson-nav a");

    function setActive(id) {
      links.forEach(function (link) {
        var isActive = link.getAttribute("href") === "#" + id;
        link.classList.toggle("is-active", isActive);
        if (isActive) {
          link.setAttribute("aria-current", "true");
        } else {
          link.removeAttribute("aria-current");
        }
      });
    }

    function syncNavLayout() {
      var style = document.documentElement.style;
      if (toolbar && window.innerWidth > 1100) {
        var tr = toolbar.getBoundingClientRect();
        style.setProperty("--wb-nav-top", "0px");
        style.setProperty("--wb-nav-pad-end", Math.max(12, Math.ceil(window.innerWidth - tr.left + 12)) + "px");
        var align = Math.max(0, Math.round(tr.top + tr.height / 2 - 22));
        style.setProperty("--wb-nav-align", align + "px");
      } else if (toolbar) {
        var rect = toolbar.getBoundingClientRect();
        style.setProperty("--wb-nav-top", Math.max(0, Math.ceil(rect.bottom + 8)) + "px");
        style.setProperty("--wb-nav-pad-end", "12px");
        style.setProperty("--wb-nav-align", "0px");
      } else {
        style.setProperty("--wb-nav-top", "0px");
        style.setProperty("--wb-nav-pad-end", "12px");
        style.setProperty("--wb-nav-align", "0px");
      }
      var stickyTop = parseFloat(getComputedStyle(nav).top) || 0;
      var navHeight = nav.getBoundingClientRect().height || 49;
      style.setProperty("--wb-scroll-offset", Math.ceil(stickyTop + navHeight + 12) + "px");
    }

    function syncActiveFromScroll() {
      if (headings.length === 0) {
        return;
      }
      var threshold = nav.getBoundingClientRect().bottom + 24;
      var current = headings[0].id;
      headings.forEach(function (heading) {
        if (heading.getBoundingClientRect().top <= threshold) {
          current = heading.id;
        }
      });
      var doc = document.documentElement;
      if (window.innerHeight + (window.scrollY || doc.scrollTop || 0) >= doc.scrollHeight - 2) {
        current = headings[headings.length - 1].id;
      }
      setActive(current);
    }

    if (headings.length > 0) {
      setActive(headings[0].id);
    }
    syncNavLayout();
    syncActiveFromScroll();
    if (typeof IntersectionObserver !== "undefined") {
      var observer = new IntersectionObserver(
        function () {
          syncActiveFromScroll();
        },
        { rootMargin: "-15% 0px -70% 0px", threshold: 0 }
      );
      headings.forEach(function (heading) {
        observer.observe(heading);
      });
    }
    var progress = nav.querySelector(".wb-progress");
    var progressBar = progress ? progress.querySelector("span") : null;
    function updateProgress() {
      var doc = document.documentElement;
      var max = Math.max(1, doc.scrollHeight - window.innerHeight);
      var top = window.scrollY || doc.scrollTop || 0;
      var percent = Math.max(0, Math.min(100, Math.round((top / max) * 100)));
      if (progress) {
        progress.setAttribute("aria-valuenow", String(percent));
      }
      if (progressBar) {
        progressBar.style.width = percent + "%";
      }
    }
    function onScroll() {
      updateProgress();
      syncActiveFromScroll();
    }
    updateProgress();
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", function () {
      syncNavLayout();
      onScroll();
    });
    window.addEventListener("load", syncNavLayout);
    if (toolbar && typeof ResizeObserver !== "undefined") {
      new ResizeObserver(function () {
        syncNavLayout();
      }).observe(toolbar);
    }
  }

  function initDom() {
    initNav();
    var kit = createKit();
    var source = window.__WB_LESSONS__ && Array.isArray(window.__WB_LESSONS__.blocks)
      ? window.__WB_LESSONS__.blocks
      : [];
    var byId = {};
    source.forEach(function (block) {
      if (block && block.id) {
        byId[block.id] = block;
      }
    });
    var custom = window.__WB_CUSTOM__ || {};
    document.querySelectorAll("[data-wb-block]").forEach(function (root) {
      var type = root.getAttribute("data-wb-block");
      var id = root.getAttribute("data-wb-id");
      if (type === "custom") {
        if (root.getAttribute("data-wb-title")) {
          var heading = kit.el("h3", "wb-block-title", root.getAttribute("data-wb-title"));
          root.insertBefore(heading, root.firstChild);
        }
        if (root.getAttribute("data-wb-height")) {
          root.style.minHeight = root.getAttribute("data-wb-height") + "px";
        }
        var initFn = custom[id];
        if (typeof initFn === "function") {
          try {
            initFn(root, kit);
          } catch (error) {
            root.append(kit.el("p", "wb-muted", "自定义演示初始化失败"));
          }
        }
        return;
      }
      var data = byId[id];
      if (!data) {
        return;
      }
      var renderer = RENDERERS[type];
      if (renderer) {
        renderer(root, data, kit);
      }
    });
  }

  if (typeof module !== "undefined" && module.exports) {
    module.exports = {
      runSandbox: runSandbox,
      matchLessonPattern: matchLessonPattern,
      globToRegExp: globToRegExp
    };
  }
  if (typeof document !== "undefined") {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", initDom);
    } else {
      initDom();
    }
  }
})();
