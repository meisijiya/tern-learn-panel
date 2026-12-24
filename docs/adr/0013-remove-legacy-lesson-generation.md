# ADR 0013: 移除旧课程生成兼容路径

## 背景

课程页已改由课程草稿经 `lesson build` 生成；工作台仍保留旧的手写整页 HTML 生成、微调与发布分支，包括提示词 `format=html`、`lesson prepare` 复制 HTML、`--strict` 与兼容降级模式，以及旧外链样式表检查分支。这些路径增加提示词、命令和检查器分叉，且旧格式课程不再获得同等质量保障。

## 决策

- 删除旧手写 HTML 课程生成、微调与兼容发布路径；所有 `lesson check` / `lesson publish` 始终按新基线严格校验，移除 `--strict` 参数与兼容 warnings。
- 旧格式课程文件保留列表、阅读、批注与查看能力，但不支持微调：`lesson prepare` 返回 `not_built_lesson`，宿主微调按钮提示“旧格式课程不支持微调，请整节重写”。
- 整节重写按课纲重新写草稿并构建覆盖同一目标文件，不读取旧 HTML 内容作为草稿来源。
- 中间构建产物统一为 `.workbench/lesson-<id>.built.html`，草稿为 `.workbench/lesson-<id>.draft.md`。

## 后果

- 课程生成只有草稿 → build → check/publish 一条路径，提示词、规则与文档不再包含 `format` 分支或兼容说明。
- 旧手写课程的页面仍可打开和批注，但所有修改都必须走整节重写。
- 删除旧兼容测试，新增旧格式拒绝、`--strict` 拒绝与 built.html 生命周期回归测试。
