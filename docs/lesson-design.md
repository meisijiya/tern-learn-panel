# 课程页设计指南

课程页由课程构建器从**课程草稿**生成：教师写 `answer-me-with-html` 风格 Markdown 草稿，并用 `lesson-*` 围栏块声明互动组件；`lesson build` 调用已安装的 `am render` 生成设计基础，再注入课程导航、阅读进度、互动运行时与内嵌草稿。课程页最终是单个自包含动态 HTML，带 am 工具栏（主题、模式、字号、回复/批注）与课程导航。

不要手写整页 HTML、自由 CSS 或脚本；不要使用 `html` 或 `svg` 围栏；追问与微调修改课程草稿后重建，不手改生成后的 DOM。

## 草稿格式

课程草稿保存为 `.workbench/lesson-<课程id>.draft.md`，结构为 `answer-me-with-html` Markdown 草稿：

```markdown
---
title: 课程标题
subtitle: 一句话说明
template: doc        # doc | sheet，省略时取课程模板默认值
theme: paper         # paper | blueprint | shadcn，省略时由 am 默认（页面工具栏可切换）
mode: auto           # auto | light | dark，省略时由 am 默认（页面工具栏可切换）
lang: zh-CN          # 省略时正文含中文自动使用 zh-CN
---

开头一段导读。

## 演示：交互实验

正文、列表、表格与 `lesson-*` 互动块。

## 检索练习

`lesson-quiz` 互动块。
```

规则：

- frontmatter 支持 `title`、`subtitle`、`template`、`theme`、`mode`、`lang` 以及其他 am 草稿字段；`template` 只取 `doc` 或 `sheet`，`theme` 只取 `paper`、`blueprint`、`shadcn`，`mode` 只取 `auto`、`light`、`dark`。frontmatter 值优先于工作区课程模板默认值，课程模板只通过 `--template` 传入默认模板。未声明 `lang` 时，构建器按正文中文字符自动补 `lang: zh-CN`（代码围栏不计入），避免中文课程被 am 误判为英文。
- 正文用 `##` 面板组织；至少一个面板标题含「演示/实验/演算/推演/模拟/探索/可视化/互动」，至少一个含「练习/自测/检索/测验/检查点」。
- 固定组件正文为严格校验的 JSON，未知字段、缺必填、非法 JSON 都会返回 `invalid_block` 并指出块类型与字段路径。
- 草稿中的 `html` 或 `svg` 围栏（反引号或波浪号围栏、大小写不限）会被拒绝（`raw_fence_forbidden`）；未知 `lesson-*` 围栏报 `unknown_lesson_block`。
- 构建器按出现顺序为互动块分配 `wb-b1`、`wb-b2`……；生成页内嵌原始草稿（`#wb-lesson-source`）与构建器标记（`data-wb-lesson="1"`）。

## 课程模板

| 课程模板 | am 模板 `template` | 适用内容 |
| --- | --- | --- |
| 文档 `doc` | `doc` | 概念、命令与流程类分节讲解 |
| 看板 `sheet` | `sheet` | 对照、速查与操作清单类并排内容 |

课程模板只决定构建时的默认 am 模板；页面配色与明暗由生成页的 am 工具栏切换，不改变教学契约与写入范围。可按知识形态在草稿 frontmatter 覆盖 `template/theme/mode`。

## 五个阶段设计流程

完成前一阶段再进入下一阶段；不要先把正文写完再补演示。

### 阶段 1：确定核心关系与视觉表征

从课程目标提炼读者要形成的一个心智模型，以及一两个必须看清的关键关系（作用域、执行顺序、展开结果、状态转移、因果链等）。为关键关系选择可直接观察的表征，对应到固定组件：

| 关键关系 | 首选组件 | 典型用法 |
| --- | --- | --- |
| 对比与边界 | `lesson-compare` | 并置 BRE 与 ERE、调用前后、父进程与子进程 |
| 时序与调度 | `lesson-flow` | 管道阶段逐步高亮 |
| 状态与转移 | `lesson-state` | 参数与规则命中即时联动 |
| 分步推演 | `lesson-step` | 状态快照逐步前进、可回退 |
| 规则与判决 | `lesson-matcher` | 正则/通配符匹配样例高亮与计数 |
| 命令与输出 | `lesson-sandbox` | 教学命令子集模拟终端 |
| 检索与练习 | `lesson-quiz` | 单选、多选、填空、排序 |

验收点：能用一句话说出主演示展示的关系；默认状态就能看出结果差异。

### 阶段 2：版式骨架

- 首屏给出课名、一句「学完能做什么」，并让读者一眼找到主演示入口。
- 顶部常驻粘性导航栏与阅读进度条由构建器注入（章节链接取冒号前的短标签，完整标题保留在提示与无障碍名称中；宽屏与 am 工具栏同高对齐，窄屏移到工具栏下方，不出现横向滚动），不要在草稿中手写。
- 上下文里有相邻课程时，在课尾用相对链接提供上一课与下一课。
- 每个 `##` 面板只放一个视觉焦点；正文与演示交替出现；面板标题清楚说明本面板回答的问题。
- 用 `tr` 布局的自然宽度与 am 主题变量控制密度，不在草稿中写样式或颜色。

验收点：缩放到缩略图尺寸时，标题、演示、练习三个层级仍然可辨；窄屏没有横向滚动。

### 阶段 3：主演示

每课至少一个可操作的演示块，放在演示小节内。

- 固定组件优先：`lesson-step`、`lesson-state`、`lesson-compare`、`lesson-matcher`、`lesson-flow`、`lesson-sandbox`。
- 仅当固定组件覆盖不了时使用 `lesson-custom`：受限 HTML 骨架 + `init(root, kit)`，只使用 `wb-*` 工具类与主题变量。
- 演示状态变化通过组件自带的状态区反馈；覆盖真实边界（空值、未设置、转义、失败分支）。
- 播放间隔固定 900ms；`prefers-reduced-motion: reduce` 下停用过渡与自动播放，手动步骤仍可用。

验收点：不看正文，只操作演示也能说出规则。

### 阶段 4：检索练习

每课至少 2 题，由 `lesson-quiz` 承载，每题独立提交与重做。

- 提交后立即显示对错与原因；每题必须有非空 `explain`。
- 答对后显示解析并标记正确项。
- 答错只标记所选错误项并只显示所选项对应 `reasons`，不显示其他正确项、原因或解析；`multi` 部分正确但漏选时只提示「还缺选项」，不标出漏选项；`fill`/`order` 答错只提示「答案不匹配，可重试」，不显示标准答案。
- 错答后可重试，答对后可点「重做」清空。

验收点：可选、可填、可排序，键盘可完成，错答不泄露答案。

### 阶段 5：视觉与可达性打磨

- 只使用 am 主题变量（`--paper --bg --ink --ink-2 --ink-3 --line --line-2 --fill --accent --accent-bg --ok --ok-bg --err --err-bg --warn --warn-bg --font-sans --font-mono --radius`），不硬编码颜色与字体。
- 标题、正文、图注、代码形成清楚层级；焦点样式、≤390px 窄屏单列、`prefers-reduced-motion`、`@media print` 隐藏交互控件由课程运行时的 `tools/lesson/lesson_runtime.css` 统一提供。
- `lesson-custom` 的 HTML 不得出现 `<script`、`<style`、`<iframe`、`<object`、`<embed`、`<meta`、`<base`、`<link`、`<form`、内联事件属性 `on*=`、`style=` 与硬编码颜色；`href`/`src` 等 URL 属性不得使用 `http:`、`https:`、`data:`、协议相对地址等外部或脚本 URL（实体编码同样拦截）。脚本段不得使用 `eval(`、`Function(`、`fetch(`、`XMLHttpRequest`、`WebSocket`、`EventSource`、`import(`、外部 URL 或协议相对 URL 字面量、原型链访问（`constructor`、`__proto__`、`prototype`）以及 `window`、`document`、`location`、`navigator`、`globalThis` 等宿主全局对象，必须定义 `function init(`。

## 固定组件协议

所有固定组件公共字段：`title` 为可选字符串（缺省用默认标题）。字段严格校验；未知字段报 `invalid_block`。

### `lesson-step`（分步推演）

```json
{"title":"导出与子进程","steps":[
  {"label":"父 Shell","note":"设置变量","state":{"app":"/srv"}},
  {"label":"子进程","note":"只继承导出变量","state":{"app":"(空)"}}
]}
```

- `steps` 至少 2 项；`state` 为 `string -> string` 对象，可省略。
- 界面：步骤条、上一步/下一步/播放/重置、进度滑块、当前说明与状态键值列表。

### `lesson-state`（参数状态机）

```json
{"title":"变量导出","controls":[
  {"key":"export","label":"导出变量","type":"checkbox","default":false},
  {"key":"stage","label":"阶段","type":"select","options":[{"value":"parent","label":"父 Shell"},{"value":"child","label":"子进程"}],"default":"parent"},
  {"key":"offset","label":"偏移","type":"range","min":0,"max":10,"step":1,"default":0},
  {"key":"pattern","label":"模式","type":"text","default":".txt"}
],"rules":[
  {"when":{"export":true,"stage":"child","offset":{"min":2}},"state":{"可见":"是"},"note":"..."}
],"fallback":{"state":{"可见":"否"},"note":""}}
```

- `controls` 支持 `checkbox`、`select`、`radio`、`text`、`range`，`default` 必填且类型匹配。
- `rules` 按顺序匹配，首条命中生效；`when` 值规则：字符串/布尔精确匹配，range 用 `{"min":N,"max":N}`，text 用 `{"regex":"..."}`（也接受字符串精确匹配）。
- `fallback` 必填。输入即时更新状态，不使用提交按钮。

### `lesson-compare`（对照切换）

```json
{"title":"BRE 与 ERE","columns":[{"id":"bre","label":"BRE"},{"id":"ere","label":"ERE"}],
 "rows":[{"label":"分组","cells":{"bre":"\\(...\\)","ere":"(...)"},"note":""}]}
```

- 提供列切换按钮（`aria-pressed`），选中列高亮；行悬停/聚焦跨列同步高亮；窄屏横向滚动。

### `lesson-quiz`（即时练习）

```json
{"title":"检索练习","questions":[
  {"id":"q1","type":"single","prompt":"...","options":["...","..."],"answer":1,"reasons":["...","..."],"explain":"..."},
  {"id":"q2","type":"multi","prompt":"...","options":["..."],"answers":[0,2],"reasons":["..."],"explain":"..."},
  {"id":"q3","type":"fill","prompt":"...","answers":["grep -c"],"ignoreCase":false,"explain":"..."},
  {"id":"q4","type":"order","prompt":"...","items":["..."],"correct":[2,0,1],"explain":"..."}
]}
```

- `questions` 至少 2 题；每题必须有非空 `explain`；`single` 与 `multi` 的 `reasons` 与 `options` 等长；`single.answer` 为选项下标，`multi.answers` 为非空下标数组；`fill` 比较前仅 trim，`ignoreCase` 默认 `false`；`order.correct` 是 `0..items.length-1` 的排列。
- 每题独立提交与重做；`order` 用上移/下移按钮调整顺序。

### `lesson-matcher`（模式匹配器）

```json
{"title":"grep -E 匹配","mode":"regex","sample":"deploy\nerror\ndeploy ok","pattern":"^deploy",
 "flags":[{"key":"i","label":"忽略大小写","default":false},{"key":"v","label":"反选","default":false},{"key":"n","label":"显示行号","default":true},{"key":"c","label":"计数","default":false}],
 "presets":[{"label":"行首 deploy","pattern":"^deploy"}]}
```

- `mode` 为 `regex|glob|literal`。regex/literal 使用 `sample` 按行匹配；glob 使用 `targets`（文件名数组）匹配，支持 `*`、`?`、`[...]`，`*` 不匹配点开头，无花括号。
- `flags` 可选，支持 `i`（忽略大小写）、`v`（反选）、`n`（显示行号）、`c`（计数）；省略时四种都可用（默认 `n=true`，其余 `false`）。
- `presets` 可选。使用 JS 正则语法，不模拟 BRE/ERE 方言差异（方言差异用沙箱或自定义槽）。
- 展示命中高亮与计数，模式与开关即时联动。

### `lesson-flow`（流程图逐步高亮）

```json
{"title":"管道执行","stages":[{"id":"in","label":"输入"},{"id":"grep","label":"grep"},{"id":"wc","label":"wc"}],
 "steps":[{"label":"开始","active":["in"],"note":"..."},{"label":"过滤","active":["grep"],"note":"..."}]}
```

- `stages` 顺序横向排列（窄屏纵向/折行）；`steps` 至少 2 项，`active` 引用的 id 必须存在；激活阶段标记 `aria-current="step"`。
- 控件为上一步/下一步/播放/重置；播放间隔 900ms，reduced-motion 下不自动计时。

### `lesson-sandbox`（教学命令沙箱）

```json
{"title":"统计行数","files":{"notes.txt":"alpha\nbeta\n"},"env":{"NAME":"learner"},
 "examples":[{"label":"统计行数","command":"cat notes.txt | wc -l"}],"goal":"用管道统计行数"}
```

- 纯前端教学模拟器，不执行真实 bash；虚拟文件默认工作目录 `/work`，`env` 为初始导出环境变量。
- 词法与展开：单/双引号、反斜杠转义、`|`、`>`、`>>`、`2>`、`;`、`&&`、`||`；`$VAR`、`${VAR}`、`${VAR:-default}`、`${VAR:offset:length}`、`${VAR#prefix}`、`${VAR%suffix}`、`$(( + - * / % 与括号 ))`、`$?`；参数中的 glob 展开（`*`、`?`、`[...]`，按字典序，`*` 不匹配点开头）。
- 变量：`NAME=value` 设置 shell 变量，`export NAME[=value]` 标记导出，`unset NAME`；命令看到的环境只包含已导出变量。
- 命令：`echo`（`-n`）、`printf`（`%s %d \n`）、`env`、`printenv`、`true`、`false`、`pwd`（固定 `/work`）、`ls`（`-a`）、`cat`、`wc`（`-l -w -c`）、`grep`（`-i -v -n -c -E`）、`sort`（`-r -n`）、`uniq`（`-c`）、`head`/`tail`（`-n N`）、`cut`（`-d`、`-f`）、`tr`（`-d` 与 `SET1 SET2` 简单位移）。
- 不支持的语法或命令返回退出码 127，并输出 `sb: <command>: command not supported in lesson sandbox`；文件不存在退出码 1；`$?` 更新为最后一条命令/管道的退出码。
- 界面含输出区（`aria-live`）、命令输入、运行、示例按钮与重置。

## 自定义演示槽 `lesson-custom`

固定组件覆盖不了时使用。单页内联，受限 HTML 骨架 + `init(root, kit)` 脚本：

````markdown
```lesson-custom title="字符串区间标尺" height="420"
<div class="wb-stack"><p class="wb-muted">调整区间观察结果</p></div>
---script---
function init(root, kit) {
  const btn = kit.button("运行", () => kit.status("结果").set("完成", "ok"));
  root.append(btn);
}
```
````

- 头部参数只允许 `title` 与 `height`（纯数字，作为最小高度，内容超出时自动撑开；省略为自动高度）；正文按第一行精确等于 `---script---` 分为 HTML 段与脚本段。
- 可用工具类仅：`wb-block`、`wb-stack`、`wb-row`、`wb-grid`、`wb-card`、`wb-muted`、`wb-mono`、`wb-pill`、`wb-btn`、`wb-kv`、`wb-state-ok`、`wb-state-err`、`wb-sr-only`。
- 违反约束报 `invalid_custom_block` 并说明具体匹配。

运行时 `kit` API：

- `kit.el(tag, className?, text?) -> HTMLElement`
- `kit.button(label, onClick) -> HTMLButtonElement`
- `kit.field({label, type, value?, options?, min?, max?, step?, onInput?}) -> {wrap, input}`：`type` 为 `text|range|select|checkbox`；`options` 为 `[{value,label}]`；`onInput(value, input)` 在输入时触发（checkbox 传布尔值，range/select/text 传字符串）
- `kit.status(label?) -> {el, set(text, tone?)}`：`tone` 为 `ok|err|""`，`el` 带 `aria-live="polite"`
- `kit.log(label?) -> {el, push(text, tone?), clear()}`：`el` 带 `role="log"`
- `kit.state(obj) -> HTMLElement`：返回 `dl.wb-kv`

## 常见失败模式

- 手写完整 HTML、使用 `html`/`svg` 围栏或直接改生成后的 DOM，构建与严格检查会拒绝。
- 草稿缺少演示或练习小节标题，检查器无法识别演示区与练习区。
- 互动块 JSON 缺必填字段、未知字段、非法 JSON、未知 `lesson-*` 块或非法自定义槽。
- 练习一次作答即锁定，或错答时显示全部正确项与解析。
- `lesson-custom` 中出现脚本、样式、危险标签、内联事件、外部/脚本 URL、硬编码颜色、宿主全局对象或缺少 `function init(`。
- 只用文字说明而没有可操作演示，或演示没有可见状态差异。
- 默认 am 模板与内容形态不匹配（对照、速查类内容使用 `sheet`，分节讲解类内容使用 `doc`）；am 工具栏切换主题后骨架与交互保持一致。
- 构建产物缺失顶部导航、阅读进度、内嵌草稿或构建器标记：检查器报 `missing_top_nav`、`missing_read_progress`、`not_built_lesson`。
- 构建产物 CSP 被改动或脚本 hash 不匹配：检查器报 `csp_count`（必须恰好 1 条 CSP meta）、`weak_csp`（`script-src` 不得含 `unsafe-inline`、`unsafe-eval`、通配符、`data:` 或 `blob:`）、`script_csp_mismatch`（每个非空内联脚本先把 CRLF 与孤立 CR 归一化为 LF，再计算并核对 CSP sha256，与浏览器解析一致）；所有课程始终阻断。

## 自检与参考

写草稿并构建后运行检查脚本（工作区规则文件中有完整命令），查看分阶段报告：

- `lesson build --lesson-id <课程id> --input <草稿路径> [--theme ...] [--template ...] [--mode ...]` 生成 `.workbench/lesson-<课程id>.built.html`。
- `lesson check --input <built.html>` 自检；`errors` 必须清零后才能发布，`warnings` 逐条处理或说明不适用原因。
- `lesson publish --lesson-id <课程id> --input <built.html>` 发布并清理构建产物与草稿。
- 报告中的 `metrics` 用于判断视觉与交互是否单薄，例如控件数量、演示区控件 `demoControls`、图示元素、状态反馈区域、顶部导航 `topNav`、阅读进度 `readProgress`、章节高亮 `activeSection`、重复 id `duplicateIds` 与构建器标记 `built`。
- 所有检查与发布固定按新基线执行，无 `--strict` 开关；无构建器标记的旧手写 HTML 会报 `not_built_lesson` 并阻止发布。旧格式课程保留列表、阅读、批注与查看能力；微调时 `lesson prepare` 返回 `not_built_lesson`，提示整节重写；整节重写按课纲写新草稿并覆盖同一目标文件。

需要成品质量参照时，可查看已生成的课程 HTML，关注信息层级、版面密度与交互状态反馈。
