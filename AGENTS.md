# 仓库说明

## Agent skills

### Issue tracker

Issue 和 spec 存放在 GitHub Issues（`meisijiya/tern-learn-panel-skill`），使用 `gh` CLI。见 `docs/agents/issue-tracker.md`。

### Triage labels

五个规范分类角色映射到同名标签。见 `docs/agents/triage-labels.md`。

### Domain docs

单上下文：根目录 `GLOSSARY.md` + `docs/adr/`。见 `docs/agents/domain.md`。

### Verification

改代码后运行 `bash test/build.sh` 与 `bash test/smoke.sh`；需要 Tern 窗口或状态迁移回归时见 `docs/testing.md`。架构边界见 `docs/adr/0001-platform-runtime.md` 至 `0008-manifest-command-state-plan.md`。
