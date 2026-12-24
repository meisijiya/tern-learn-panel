# 仓库说明

## Agent skills

### Issue tracker

Issue 和 spec 存放在 GitHub Issues（`meisijiya/tern-learn-workbench`），使用 `gh` CLI。见 `docs/agents/issue-tracker.md`。

### Triage labels

五个规范分类角色映射到同名标签。见 `docs/agents/triage-labels.md`。

### Domain docs

单上下文：根目录 `GLOSSARY.md` + `docs/adr/`。见 `docs/agents/domain.md`。

### Verification

改代码后运行 `bash test/build.sh` 与 `bash test/smoke.sh`；需要 Tern 窗口或状态迁移回归时见 `docs/testing.md`。架构边界见 `docs/adr/0001-platform-runtime.md` 至 `0008-manifest-command-state-plan.md`。

## 开发约定（oil-dev）

- 快测：`bash test/build.sh`（L1，约 6 秒：模块清单、domain 协议、writer 与 bridge 测试；定向可分别运行 `luau test/run_tests.luau`、`node test/run_writer_tests.mjs`、`node test/run_bridge_tests.mjs`）
- 重测：`tern plugin test .`（无头 Tern 场景：面板挂载与选区批注）
- 门禁：`bash test/smoke.sh`（L2：构建与纯逻辑测试、全量 Luau 静态编译、`tern plugin link/reload` 确认 `ready`）
- 验收：按 `docs/testing.md` 第 3–5 节执行受控 Tern 窗口、会话路由、状态迁移与浏览器课程页验证（L3）
- 高风险：`host.luau`、`window.luau`、`src/adapters/`、`src/domain/policy.luau`、`src/domain/clean.luau`、`src/domain/state_io.luau`、`src/domain/agent_resolver.luau`、`test/build.sh`、`test/smoke.sh`
- 禁改：`tern.d.luau`

## 规则与执行

| 规则 | 执行方式 |
| --- | --- |
| 新课程必须包含顶部粘性导航、阅读进度、章节高亮、演示区可操作控件、练习区与唯一 `id` | `tools/wb.mjs lesson check` / `lesson publish` 对新课程按 errors 阻断；`test/run_writer_tests.mjs` 覆盖 |
| 已有课程的最小修改不被新基线阻断 | `lesson publish` 对已存在的课程目标按兼容模式把质量项降级为 warnings；`lesson check --lesson-id` 识别已有课程；`test/run_writer_tests.mjs` 覆盖 |
| 整节重写按新课程基线执行，不得沿用旧课兼容降级 | 重写提示词中的检查与发布命令带 `--strict`；`lesson publish --strict` 强制 errors 阻断；`test/run_writer_tests.mjs` 与 `test/run_tests.luau` 覆盖 |
| 旧课程外链本地样式表保持可发布，无法核查的打印与导航规则明确标出 | `tools/wb.mjs` 输出 `local_stylesheet`、`print_rules_unverified`、`nav_unverified` |
| 检查器必须基于源课程脚本判断章节高亮，排除工作台桥接脚本 | `tools/wb.mjs` 过滤 `window.__LEARN__` / `wb:reading:` 脚本，且要求滚动监听、导航选择器与状态切换同时存在；`test/run_writer_tests.mjs` 的 bridged 用例 |
| 课程页交互由文件自身脚本实现、可直接打开、练习可重做、错答不提前展示全部正确项 | `src/domain/rules.luau` 契约与 `src/domain/prompts.luau` 课程提示词（判断类规范） |
| 课程页检查规则变化时同步更新测试与设计指南 | `test/run_writer_tests.mjs`、`docs/lesson-design.md` |
|新课程与整节重写只能通过 `lesson build` 生成，不手写整页 HTML|`tools/wb.mjs lesson build` 由课程草稿调用 `am render` 与课程运行时生成；检查器在严格模式按 `not_built_lesson` 阻断无构建器标记的页面；`test/run_writer_tests.mjs` 覆盖|
|`lesson build` 拒绝原始 `html`/`svg` 围栏与非法组件，不写 `.input.html`|草稿预处理与字段校验返回 `lesson_build_failed` 及错误列表；`test/run_writer_tests.mjs` 覆盖|
|改代码后运行 `bash test/build.sh` 与 `bash test/smoke.sh`|测试脚本与本文件验证约定|
