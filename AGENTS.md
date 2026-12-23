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
