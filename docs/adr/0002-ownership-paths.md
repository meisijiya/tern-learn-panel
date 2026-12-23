# ADR 0002: 数据归属、目录布局与脚手架

> 本条相关约定已被 ADR 0010 取代。

## 背景

上游把课纲、批注、会话与规则放在学习目录的 `.workbench/`。在 Tern 中插件数据有独立目录，且学习目录应只保留用户可见产物。

## 决策

- 机器状态放在 `<plugin-data>/tern-learn-workbench/`：
  - `registry.json`：`{schemaVersion:1, workspaces:[{id,root,name,createdAt,lastOpenedAt}]}`，最多 100 项；
  - `workspaces/<ws_id>/workspace.json`：主题、时间戳、`resetAt`、主/配置会话 ID、`mainSeededAt`；
  - `workspaces/<ws_id>/curriculum.json` 与 `curriculum.backup.json`、`annotations.json`、`notes.json`、`sessions.json`、`teacher.json`、`rules/teach.md`、`views/`、`snapshots/`。
- 学习目录只保留：`MISSION.md`、`RESOURCES.md`、`GLOSSARY.md`、`NOTES.md`、`CURRICULUM.md`、`lessons/`、`reference/`、`learning-records/`、`notes/`、`assets/course.css`；不创建 `.workbench/`。
- 工作区 ID 为规范路径的 sha256 前 16 位加 `ws_` 前缀；Windows 下路径比较忽略大小写。
- 脚手架只补充缺失文件，不覆盖已有内容；`assets/course.css` 按 `/* 学习工作台组件库 v1 */` 标记更新托管段，保留用户前缀。
- 拒绝把主目录或磁盘根目录作为学习目录（`home_not_allowed` / `drive_root_not_allowed`）。
- 所有 JSON 写入先复制旧文件为 `.bak`，再写新内容；主文件损坏时旧内容另存 `.corrupt`，不覆盖最后有效的 `.bak`；读取失败时尝试 `.bak`，两者都坏才报告 `invalid_json` 且不覆盖。单 JSON 上限 2 MiB。实现见 ADR 0008 与 `src/domain/state_io.luau`。

## 后果

- 学习目录对用户透明、可版本控制；删除学习目录不会留下状态文件。
- 插件数据可单独清理或移除，不影响学习目录文件。
- 重命名/移动学习目录会被视为新工作区，旧状态保留在注册表中。

## 状态

已被 ADR 0005（2026-12-20）取代状态存放部分：工作区持久状态改为学习目录内 `.workbench/`，插件数据仅保留注册表与临时缓存。
