/* 学习工作台课程页脚本：高亮批注、代码复制、清单、翻转卡与本地阅读状态。
   改编自 MIT 许可的 learn-workbench-miniapp。 */
(function () {
  'use strict';

  const cfg = window.__LEARN__ || { annotations: [] };
  const storageKey = 'wb:reading:' + String(cfg.wsId || '') + ':' + String(cfg.rel || '');
  const memory = {};
  function loadState() {
    try {
      const raw = window.localStorage && window.localStorage.getItem(storageKey);
      return raw ? JSON.parse(raw) || {} : {};
    } catch (_e) {
      return memory;
    }
  }
  function saveState(patch) {
    const next = Object.assign(loadState(), patch || {});
    Object.keys(next).forEach((k) => { memory[k] = next[k]; });
    try {
      if (window.localStorage) window.localStorage.setItem(storageKey, JSON.stringify(next));
    } catch (_e) { /* file pages may refuse localStorage */ }
  }
  let state = loadState();

  const style = document.createElement('style');
  style.textContent = `
    mark.wb-hl {
      background: color-mix(in srgb, #f59e0b 26%, transparent);
      border-bottom: 1px solid color-mix(in srgb, #f59e0b 70%, transparent);
      border-radius: 2px; padding: 0 1px; color: inherit;
    }
    pre.wb-has-copy { position: relative; }
    .wb-copy {
      position: absolute; top: 6px; right: 6px;
      border: 1px solid rgb(255 255 255 / 28%); background: rgb(0 0 0 / 28%); color: #fff;
      border-radius: 6px; padding: 2px 8px; font: 11px/1.6 ui-sans-serif, sans-serif;
      cursor: pointer; opacity: 0; transition: opacity .12s ease;
    }
    pre.wb-has-copy:hover .wb-copy, .wb-copy:focus-visible { opacity: 1; }
    ul.checklist li { cursor: pointer; }
    ul.checklist li.wb-done { color: var(--muted, #6b6a66); text-decoration: line-through; }
    ul.checklist li.wb-done::before { background: var(--ok, #0f7a3d); border-color: var(--ok, #0f7a3d); }
    .wb-check-count { color: var(--muted, #6b6a66); font-size: 12px; margin: 2px 0 10px; }
    .wb-check-count.all { color: var(--ok, #0f7a3d); }
    .flip-cards { display: grid; gap: 10px; grid-template-columns: repeat(auto-fit, minmax(180px, 1fr)); }
    .flip { perspective: 900px; cursor: pointer; min-height: 120px; outline: none; border-radius: 10px; }
    .flip:focus-visible { box-shadow: 0 0 0 2px var(--accent, #0b6bcb); }
    .flip .face {
      position: relative; min-height: 120px; border-radius: 10px; padding: 12px 14px;
      border: 1px solid var(--line, #0a0a0a14); background: var(--surface, #fff);
      display: flex; flex-direction: column; gap: 6px; justify-content: center;
      transition: transform .32s ease, opacity .32s ease;
    }
    .flip .back { display: none; }
    .flip.wb-flipped .front { display: none; }
    .flip.wb-flipped .back { display: flex; border-color: var(--accent, #0b6bcb); }
    .flip .back { background: color-mix(in srgb, var(--accent, #0b6bcb) 7%, transparent); }
    @media print { .wb-copy, .wb-check-count { display: none !important; } }
  `;
  document.head.appendChild(style);

  function normalize(value) {
    return String(value || '').replace(/\s+/g, ' ').trim();
  }

  const BLOCK_SELECTOR =
    'p, li, h1, h2, h3, h4, h5, h6, blockquote, td, th, dd, dt, figcaption, caption, pre';

  function textNodesIn(root) {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        const parent = node.parentElement;
        if (!parent) return NodeFilter.FILTER_REJECT;
        const tag = parent.tagName;
        if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'MARK' || tag === 'NOSCRIPT') {
          return NodeFilter.FILTER_REJECT;
        }
        if (!node.nodeValue || !node.nodeValue.trim()) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
      },
    });
    const nodes = [];
    let current = walker.nextNode();
    while (current) {
      nodes.push(current);
      current = walker.nextNode();
    }
    return nodes;
  }

  function buildIndex(nodes) {
    let text = '';
    const map = [];
    for (const node of nodes) {
      const value = node.nodeValue;
      for (let i = 0; i < value.length; i += 1) {
        const char = value[i];
        if (/\s/.test(char)) {
          if (text.endsWith(' ')) continue;
          map.push({ node, offset: i });
          text += ' ';
        } else {
          map.push({ node, offset: i });
          text += char;
        }
      }
    }
    return { text, map };
  }

  function markFor(annotation) {
    const mark = document.createElement('mark');
    mark.className = 'wb-hl';
    mark.dataset.wb = annotation.id;
    mark.title = annotation.note ? String(annotation.note).slice(0, 200) : '查看批注';
    return mark;
  }

  function wrapNode(node, start, end, annotation) {
    if (start >= end) return false;
    try {
      const range = document.createRange();
      range.setStart(node, start);
      range.setEnd(node, end);
      range.surroundContents(markFor(annotation));
      return true;
    } catch (_e) {
      return false;
    }
  }

  function locate(index, target) {
    if (target.length < 2) return null;
    let at = index.text.indexOf(target);
    let length = target.length;
    if (at < 0 && target.length > 12) {
      const head = target.slice(0, 12);
      at = index.text.indexOf(head);
      length = head.length;
    }
    if (at < 0) return null;
    const start = index.map[at];
    const end = index.map[Math.min(index.map.length - 1, at + length - 1)];
    if (!start || !end) return null;
    return { start, end, at, length };
  }

  function highlightIn(block, quote, annotation) {
    const nodes = textNodesIn(block);
    if (!nodes.length) return false;
    const found = locate(buildIndex(nodes), normalize(quote));
    if (!found) return false;
    const { start, end } = found;
    const range = document.createRange();
    range.setStart(start.node, start.offset);
    range.setEnd(end.node, end.offset + 1);
    try {
      range.surroundContents(markFor(annotation));
      return true;
    } catch (_e) { /* range crosses elements */ }
    const from = nodes.indexOf(start.node);
    const to = nodes.indexOf(end.node);
    if (from < 0 || to < from) return false;
    let touched = false;
    for (let i = from; i <= to; i += 1) {
      const node = nodes[i];
      const startOffset = node === start.node ? start.offset : 0;
      const endOffset = node === end.node ? end.offset + 1 : node.nodeValue.length;
      touched = wrapNode(node, startOffset, endOffset, annotation) || touched;
    }
    return touched;
  }

  function highlightSingleNode(quote, annotation) {
    const target = normalize(quote);
    if (target.length < 2) return false;
    for (const node of textNodesIn(document.body)) {
      const flat = normalize(node.nodeValue);
      if (flat.length < target.length) continue;
      let at = flat.indexOf(target);
      let length = target.length;
      if (at < 0 && target.length > 12) {
        at = flat.indexOf(target.slice(0, 12));
        length = Math.min(12, target.length);
      }
      if (at < 0) continue;
      let rawStart = -1;
      let seen = 0;
      let cursor = 0;
      while (cursor < node.nodeValue.length) {
        const char = node.nodeValue[cursor];
        if (/\s/.test(char)) {
          if (seen > 0) {
            let lookahead = cursor;
            while (lookahead < node.nodeValue.length && /\s/.test(node.nodeValue[lookahead])) lookahead += 1;
            if (lookahead < node.nodeValue.length && seen === at) {
              rawStart = lookahead;
              break;
            }
            cursor = lookahead;
            continue;
          }
          cursor += 1;
          continue;
        }
        if (seen === at) {
          rawStart = cursor;
          break;
        }
        seen += 1;
        cursor += 1;
      }
      if (rawStart < 0) return false;
      let rawEnd = rawStart;
      let counted = 0;
      while (rawEnd < node.nodeValue.length && counted < length) {
        const char = node.nodeValue[rawEnd];
        if (!/\s/.test(char) || !/\s/.test(node.nodeValue[rawEnd - 1] || '')) counted += 1;
        rawEnd += 1;
      }
      return wrapNode(node, rawStart, rawEnd, annotation);
    }
    return false;
  }

  function applyHighlights() {
    for (const annotation of cfg.annotations || []) {
      if (!annotation || !annotation.quote) continue;
      if (document.querySelector(`mark.wb-hl[data-wb="${annotation.id}"]`)) continue;
      let done = false;
      for (const block of document.body.querySelectorAll(BLOCK_SELECTOR)) {
        if (highlightIn(block, annotation.quote, annotation)) {
          done = true;
          break;
        }
      }
      if (!done) highlightSingleNode(annotation.quote, annotation);
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', applyHighlights, { once: true });
  } else {
    applyHighlights();
  }

  // Mark clicks only make sense with the route bridge.
  document.addEventListener('click', (event) => {
    const mark = event.target && event.target.closest ? event.target.closest('mark.wb-hl') : null;
    if (!mark || !cfg.routeEnabled) return;
    event.preventDefault();
  });

  function resolveTarget(href) {
    let rel = href;
    const hash = rel.indexOf('#');
    if (hash >= 0) rel = rel.slice(0, hash);
    const query = rel.indexOf('?');
    if (query >= 0) rel = rel.slice(0, query);
    try {
      rel = decodeURI(rel);
    } catch (_e) {
      /* malformed escapes: keep the raw path */
    }
    const rooted = rel.startsWith('/');
    const base = rooted ? [] : String(cfg.rel || '').split('/').slice(0, -1);
    for (const part of rel.split('/')) {
      if (!part || part === '.') continue;
      if (part === '..') base.pop();
      else base.push(part);
    }
    return base.join('/');
  }

  function mappedHref(href) {
    const target = resolveTarget(href);
    if (!target) return '';
    const mapped = cfg.linkMap && cfg.linkMap[target];
    if (!mapped) return '';
    const suffixAt = href.search(/[?#]/);
    const suffix = suffixAt >= 0 ? href.slice(suffixAt) : '';
    return mapped + suffix;
  }

  function rewriteCourseLinks() {
    if (!cfg.linkMap) return;
    for (const anchor of document.querySelectorAll('a[href]')) {
      const raw = anchor.getAttribute('href') || '';
      if (!raw || raw.startsWith('#')) continue;
      if (/^https?:/i.test(raw) || raw.startsWith('//')) continue;
      if (raw.startsWith('mailto:') || /^[a-z][a-z0-9+.-]*:/i.test(raw)) continue;
      const mapped = mappedHref(raw);
      if (!mapped) continue;
      anchor.setAttribute('href', mapped);
    }
  }
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', rewriteCourseLinks, { once: true });
  } else {
    rewriteCourseLinks();
  }

  // File links inside the lesson view: route to the panel's document viewer.
  // The route bridge uses a custom scheme; browser blocks do not route custom
  // schemes, so the hash marker is observed by the window half and cleared
  // after handling so the lesson page stays open.
  document.addEventListener(
    'click',
    (event) => {
      const link = event.target && event.target.closest ? event.target.closest('a[href]') : null;
      if (!link) return;
      const href = link.getAttribute('href') || '';
      if (!href || href.startsWith('#')) return;
      if (/^https?:/i.test(href) || href.startsWith('//')) return;
      if (href.startsWith('mailto:') || /^[a-z][a-z0-9+.-]*:/i.test(href)) return;
      let line = '';
      const hash = href.indexOf('#');
      if (hash >= 0) {
        const m = href.slice(hash + 1).match(/^L?(\d+)$/i);
        if (m) line = m[1];
      }
      const mapped = mappedHref(href);
      if (mapped) {
        event.preventDefault();
        window.location.href = mapped;
        return;
      }
      const target = resolveTarget(href);
      if (!target) return;
      if (!cfg.routeEnabled && /\.html?$/i.test(target)) return;
      event.preventDefault();
      if (cfg.routeEnabled) {
        window.location.href =
          (cfg.routeBase || 'tern-learn-workbench://') +
          'open?rel=' + encodeURIComponent(target) +
          (line ? '&line=' + encodeURIComponent(line) : '');
        return;
      }
      const token = String(Date.now()) + String(Math.floor(Math.random() * 100000));
      const marker =
        'tlw-open=1&rel=' + encodeURIComponent(target) +
        (line ? '&line=' + encodeURIComponent(line) : '') +
        '&t=' + encodeURIComponent(token);
      window.location.hash = marker;
      window.setTimeout(() => {
        if (window.location.hash.indexOf('#tlw-open=') === 0 && window.location.hash.indexOf(token) >= 0) {
          window.history.replaceState(null, '', window.location.pathname + window.location.search);
        }
      }, 1500);
    },
    true,
  );

  // ---------------------------------------------------- rich blocks + state
  const blockValues = Object.assign({}, state.blocks || {});
  const pageKey = cfg.rel || '';

  function persistBlocks() {
    state = Object.assign({}, state, { blocks: blockValues });
    saveState({ blocks: blockValues });
  }

  function reportBlock(key, value) {
    blockValues[key] = value;
    persistBlocks();
  }

  function forEachNode(list, fn) {
    Array.prototype.forEach.call(list, fn);
  }

  function enhanceCopy() {
    forEachNode(document.querySelectorAll('pre'), (pre) => {
      if (pre.querySelector('.wb-copy')) return;
      const code = pre.textContent || '';
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'wb-copy';
      button.textContent = '复制';
      button.addEventListener('click', (event) => {
        event.preventDefault();
        event.stopPropagation();
        const done = () => {
          button.textContent = '已复制';
          window.setTimeout(() => { button.textContent = '复制'; }, 1400);
        };
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(code).then(done, () => undefined);
          return;
        }
        const area = document.createElement('textarea');
        area.value = code;
        document.body.appendChild(area);
        area.select();
        try {
          document.execCommand('copy');
          done();
        } catch (_e) { /* clipboard refused */ }
        area.remove();
      });
      pre.classList.add('wb-has-copy');
      pre.appendChild(button);
    });
  }

  let blockSeq = 0;

  function enhanceChecklists() {
    forEachNode(document.querySelectorAll('ul.checklist'), (list) => {
      const items = Array.prototype.slice
        .call(list.children)
        .filter((node) => node.tagName === 'LI');
      if (!items.length || list.dataset.wbBlock) return;
      blockSeq += 1;
      const key = `wb:${pageKey}#check${blockSeq}`;
      list.dataset.wbBlock = key;
      list.dataset.wbKind = 'check';
      const count = document.createElement('div');
      count.className = 'wb-check-count';
      if (list.parentNode) list.parentNode.insertBefore(count, list.nextSibling);
      list.wbPaint = () => {
        const on = items.filter((node) => node.classList.contains('wb-done')).length;
        count.textContent = `${on}/${items.length} 完成`;
        count.classList.toggle('all', on === items.length);
      };
      const saved = blockValues[key];
      if (Array.isArray(saved)) {
        items.forEach((item, i) => item.classList.toggle('wb-done', Boolean(saved[i])));
      }
      items.forEach((item) => {
        item.addEventListener('click', () => {
          item.classList.toggle('wb-done');
          list.wbPaint();
          reportBlock(key, items.map((node) => node.classList.contains('wb-done')));
        });
      });
      list.wbPaint();
    });
  }

  function enhanceFlips() {
    forEachNode(document.querySelectorAll('.flip-cards .flip'), (card) => {
      if (card.dataset.wbBlock) return;
      blockSeq += 1;
      const key = `wb:${pageKey}#flip${blockSeq}`;
      card.dataset.wbBlock = key;
      card.dataset.wbKind = 'flip';
      card.setAttribute('role', 'button');
      card.setAttribute('tabindex', '0');
      if (blockValues[key] === true) card.classList.add('wb-flipped');
      const flip = () => {
        card.classList.toggle('wb-flipped');
        reportBlock(key, card.classList.contains('wb-flipped'));
      };
      card.addEventListener('click', flip);
      card.addEventListener('keydown', (event) => {
        if (event.key !== 'Enter' && event.key !== ' ') return;
        event.preventDefault();
        flip();
      });
    });
  }

  function enhanceBlocks() {
    enhanceCopy();
    enhanceChecklists();
    enhanceFlips();
  }

  // ------------------------------------------------------------ scroll save
  let scrollTimer = 0;
  let userTookOver = false;
  for (const evt of ['wheel', 'touchstart', 'keydown']) {
    document.addEventListener(evt, () => { userTookOver = true; }, { passive: true, once: true });
  }
  function restoreScroll() {
    const y = Math.max(0, Math.round(Number(state.scrollY) || 0));
    if (!y) return;
    const apply = () => { if (!userTookOver) window.scrollTo(0, y); };
    apply();
    window.requestAnimationFrame(apply);
    window.setTimeout(apply, 260);
  }
  document.addEventListener(
    'scroll',
    () => {
      if (scrollTimer) return;
      scrollTimer = window.setTimeout(() => {
        scrollTimer = 0;
        state = Object.assign({}, state, { scrollY: Math.round(window.scrollY || 0) });
        saveState({ scrollY: state.scrollY });
      }, 320);
    },
    { passive: true },
  );

  enhanceBlocks();
  restoreScroll();
})();
