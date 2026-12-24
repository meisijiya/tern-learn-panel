# ADR 0011: 课程页以 answer-me-with-html 为设计基础并由课程构建器生成

## 背景

旧课程页是单文件手写 HTML，每课自带整套 CSS 与字体栈。手写自由度导致版式与字体不一致，设计质量偏低，阅读体验差。依赖技能 `answer-me-with-html`（>= 0.6.4）已能通过 `am render` 把 Markdown 草稿渲染成统一的页面设计、主题与工具栏。但它的 CSP 只允许 am 自身脚本，草稿中的 `html`/`svg` 原始块里的 `<script>` 不会运行，无法直接承载课程需要动态交互。

## 决策

- 引入课程构建器：教师写 `answer-me-with-html` 风格 Markdown 课程草稿，并用 `lesson-*` 围栏块声明互动组件；`tools/lesson/lesson_builder.mjs` 与 `wb.mjs lesson build` 预处理草稿、调用已安装的 `am render` 生成设计基础，再注入仓库自带的互动样式与运行时、课程导航、内嵌课程草稿，重算 CSP script-src hash，最后交给现有 `lesson check` / `lesson publish` 检查与发布。课程生成提示词通过 `/skill:answer-me-with-html` 注入 am Skill 提示词，替代在提示词中要求模型自行读取 `SKILL.md`。
- 接入方式采用外呼 am CLI 的包装层，不复制 am 源码；依赖继续锁定 `answer-me-with-html` >= 0.6.4，需要其 `--template/--theme/--mode`、CSP meta、`#am-source` 与 `<main class="am-doc">` / `<main class="am-sheet">` 结构。
- 课程即发布的单个 HTML，内嵌原始课程草稿（`#wb-lesson-source`）与构建器标记（`data-wb-lesson="1"`）；追问与微调修改草稿后重建，不手改生成后的 DOM。
- 固定组件库为主：`lesson-step`、`lesson-state`、`lesson-compare`、`lesson-quiz`、`lesson-matcher`、`lesson-flow`、`lesson-sandbox`，正文为严格校验的 JSON；`lesson-custom` 保留单页内联的受限自定义演示槽（受限 HTML 骨架加 `init(root, kit)`）。
- 命令沙箱是纯前端教学模拟器，只覆盖课程常用 bash 子集，不执行真实 bash。
- am 工具栏（回复/批注/主题/字号）原样保留；课程导航另加在页面顶部。
- 旧格式课程文件保留在列表、阅读、批注与查看中，只读；旧 HTML 微调路径已删除，`lesson prepare` 对其返回 `not_built_lesson`，整节重写按课纲写新草稿并覆盖同一目标文件。

## 替代方案

- 手写整页 HTML：设计自由度大，但字体、版式与可达性基线难以稳定，已证明会产出不一致且粗糙的页面。
- 内置 am 渲染器：避免外部调用，但要复制并维护 am 源码，升级与设计改进无法同步。
- iframe 隔离自定义槽：能把任意脚本隔离在独立文档，但 CSP 与单文件自包含（≤ 2 MiB）约束下体验割裂、样式主题无法共享，改用同页受限校验与 `kit` API。

## 后果

- 所有课程统一走 `lesson build`，检查器始终严格，手写整页 HTML 被识别为 `not_built_lesson` 并阻断；不再提供 `--strict` 开关或兼容降级。
- 课程草稿成为追问与微调的编辑对象；`lesson prepare` 对构建器产物抽出草稿，对不存在课程初始化空草稿，对旧格式课程返回 `not_built_lesson`；构建产物为 `.workbench/lesson-<id>.built.html`。
- 课程模板只提供 `template` 的默认值（`doc` / `sheet`）；页面配色与明暗由生成页 am 工具栏切换，教师可在草稿 frontmatter 覆盖 `template`、`theme`、`mode`。
- 构建器依赖 `answer-me-with-html` 的输出锚点（含 0.6.5 的 `am-sheet`）；缺少锚点时报 `am_output_invalid`，不猜测解析。
- 未声明 `lang` 的中文课程草稿由构建器按正文中文字符（排除代码围栏）自动补 `lang: zh-CN`，避免 am 将中文课程误判为英文界面。
- 课程生成提示词通过 `/skill:answer-me-with-html` 注入 `answer-me-with-html` Skill 提示词；真实课程分支会话中的宿主展开尚未验证，提示词保留未展开时读取 `SKILL.md` 的兜底要求。

## 状态

已采纳（2026-12-24）。部分被本文取代：ADR 0010 中关于课程页自由手写单文件 HTML 与主题只作方向指导的部分。
