import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const here = dirname(fileURLToPath(import.meta.url));
const source = readFileSync(resolve(here, "../assets/lesson-bridge.js"), "utf8");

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

function makeAnchor(href) {
  return {
    attrs: { href },
    getAttribute(name) {
      return Object.prototype.hasOwnProperty.call(this.attrs, name) ? this.attrs[name] : null;
    },
    setAttribute(name, value) {
      this.attrs[name] = String(value);
    },
    closest(selector) {
      return selector === "a[href]" ? this : null;
    },
  };
}

function boot(cfg, hrefs) {
  const anchors = hrefs.map(makeAnchor);
  const listeners = new Map();
  const document = {
    readyState: "complete",
    head: { appendChild() {} },
    body: { appendChild() {} },
    createElement() {
      return {
        textContent: "",
        className: "",
        dataset: {},
        setAttribute() {},
        classList: { add() {}, toggle() {}, contains() { return false; } },
        appendChild() {},
      };
    },
    querySelectorAll(selector) {
      return selector === "a[href]" ? anchors : [];
    },
    querySelector() {
      return null;
    },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
  };
  const location = {
    href: "file:///ws/.workbench/views/lesson_x.html",
    hash: "",
    pathname: "/ws/.workbench/views/lesson_x.html",
    search: "",
  };
  const window = {
    __LEARN__: cfg,
    localStorage: { getItem() { return null; }, setItem() {} },
    location,
    history: { replaceState() { location.hash = ""; } },
    setTimeout() { return 0; },
    requestAnimationFrame() {},
    scrollTo() {},
    scrollY: 0,
  };
  vm.runInContext(source, vm.createContext({
    window,
    document,
    NodeFilter: { SHOW_TEXT: 4, FILTER_REJECT: 2, FILTER_ACCEPT: 1 },
    console,
  }));
  return { anchors, listeners, window };
}

function click(listeners, anchor) {
  const event = {
    target: anchor,
    defaultPrevented: false,
    preventDefault() { this.defaultPrevented = true; },
  };
  for (const handler of listeners.get("click") || []) handler(event);
  return event;
}

const baseCfg = {
  wsId: "ws",
  rel: "lessons/c1-0004-a.html",
  annotations: [],
  routeEnabled: false,
  linkMap: { "lessons/c1-0005-用法.html": "file:///ws/.workbench/views/lesson_5.html" },
};

check("bridge: query-only href is not intercepted", () => {
  const { anchors, listeners, window } = boot(baseCfg, ["?print=1"]);
  assert.equal(anchors[0].getAttribute("href"), "?print=1");
  const event = click(listeners, anchors[0]);
  assert.equal(event.defaultPrevented, false);
  assert.equal(window.location.hash, "");
});

check("bridge: linkMap prototype names are ignored", () => {
  const { anchors } = boot({ ...baseCfg, linkMap: {} }, ["../../constructor"]);
  assert.equal(anchors[0].getAttribute("href"), "../../constructor");
});

check("bridge: highlight fallback maps spaces correctly", () => {
  const marks = [];
  let created = null;
  function textNode(value) {
    return { nodeValue: value, parentElement: { tagName: "DIV" } };
  }
  const document = {
    readyState: "complete",
    head: { appendChild() {} },
    body: {
      querySelectorAll() {
        return [];
      },
    },
    createElement() {
      created = { className: "", dataset: {}, title: "" };
      return created;
    },
    createTreeWalker() {
      const nodes = [textNode("alpha beta gamma")];
      let index = 0;
      return {
        nextNode() {
          return nodes[index++] || null;
        },
      };
    },
    querySelectorAll() {
      return [];
    },
    querySelector() {
      return null;
    },
    createRange() {
      let start = 0;
      let end = 0;
      return {
        setStart(_node, offset) {
          start = offset;
        },
        setEnd(_node, offset) {
          end = offset;
        },
        surroundContents(mark) {
          marks.push({ start, end, mark });
        },
      };
    },
    addEventListener() {},
  };
  const window = {
    __LEARN__: {
      wsId: "ws",
      rel: "lessons/c1-0001-a.html",
      annotations: [{ id: "a1", quote: "beta gamma" }],
      linkMap: {},
    },
    localStorage: { getItem() { return null; }, setItem() {} },
    location: { href: "", hash: "", pathname: "", search: "" },
    history: { replaceState() {} },
    setTimeout() { return 0; },
    requestAnimationFrame() {},
    scrollTo() {},
    scrollY: 0,
  };
  vm.runInContext(
    source,
    vm.createContext({
      window,
      document,
      NodeFilter: { SHOW_TEXT: 4, FILTER_REJECT: 2, FILTER_ACCEPT: 1 },
      console,
    }),
  );
  assert.equal(marks.length, 1);
  assert.equal(marks[0].start, 6);
  assert.equal(marks[0].end, 16);
  assert.equal(created.dataset.wb, "a1");
});

check("bridge: percent-encoded course href maps to view copy with suffix", () => {
  const { anchors, listeners, window } = boot(baseCfg, [
    "./c1-0005-%E7%94%A8%E6%B3%95.html#part-2",
    "https://example.com/doc",
    "../docs/%E5%8F%82%E8%80%83.md",
  ]);
  assert.equal(anchors[0].getAttribute("href"), "file:///ws/.workbench/views/lesson_5.html#part-2");
  assert.equal(anchors[1].getAttribute("href"), "https://example.com/doc");
  assert.equal(anchors[2].getAttribute("href"), "../docs/%E5%8F%82%E8%80%83.md");

  const fileEvent = click(listeners, anchors[2]);
  assert.equal(fileEvent.defaultPrevented, true);
  const rel = decodeURIComponent(window.location.hash.match(/rel=([^&]+)/)[1]);
  assert.equal(rel, "docs/参考.md");

  const externalEvent = click(listeners, anchors[1]);
  assert.equal(externalEvent.defaultPrevented, false);

  const dynamic = makeAnchor("./c1-0005-%E7%94%A8%E6%B3%95.html");
  const courseEvent = click(listeners, dynamic);
  assert.equal(courseEvent.defaultPrevented, true);
  assert.equal(window.location.href, "file:///ws/.workbench/views/lesson_5.html");
});

console.log(`${passed} passed, ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
