# ADR 0012: 移除设计主题，工作区只选择 am 模板

## 背景

`answer-me-with-html` 生成的课程 HTML 自带主题与明暗切换工具栏，页面运行时可切换 `paper` / `blueprint` / `shadcn`。插件此前在 `.workbench/theme.json` 保存纸页 / 实验室 / 图谱台设计主题，并向课程提示词注入设计主题前缀，同时把 am 主题与模式作为构建默认值。运行时工具栏已承担配色与明暗切换，插件重复维护主题默认值会造成界面概念重复，且固定三套主题与 am 自身主题能力冲突。

## 决策

- 删除设计主题预设、提示词前缀与 `.workbench/theme.json` 状态；删除 `src/domain/theme.luau` 与 `prototypes/themes/`。
- 工作区改为选择 am 模板：文档 `doc` 与看板 `sheet`，状态存 `.workbench/template.json`；面板显示「课程模板」，切换后对新生成、重写、微调与新开追问生效，已有课程不变。
- 课程构建命令只传默认 `--template`；`theme` 与 `mode` 由 am 默认值或草稿 frontmatter 决定，页面运行时通过 am 工具栏切换主题与明暗。
- 课程提示词注入 `answer-me-with-html` Skill 提示词，并说明默认 am 模板；不再注入设计主题方向前缀。

## 替代方案

- 保留三套设计主题：与 am 工具栏主题切换重复，维护两套主题概念。
- 只在面板隐藏设计主题，继续向提示词注入：状态与提示词仍耦合已删除概念。
- 直接删除模板选择，完全交给草稿 frontmatter：教师无法在面板为新会话快速选择 `doc` 或 `sheet`。

## 后果

- 工作区状态与面板不再出现设计主题；旧 `.workbench/theme.json` 不再读取，新工作区写 `.workbench/template.json`。
- `lesson build` 仍接受 `--theme`、`--template`、`--mode` 及草稿 frontmatter 覆盖，构建器与 am 模板能力保持不变。
- 课程模板只有 `doc` / `sheet` 两个选项，默认 `doc`。

## 状态

已采纳（2026-12-24）。部分取代 ADR 0010 中工作区级设计主题与提示词前缀注入的决策。
