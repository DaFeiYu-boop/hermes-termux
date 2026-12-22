# 变更记录

## 0.1.1 — 2026-12-22

- 版本切换改为稳定的命令链接加原子替换 `current`，避免分步切换时的半安装状态。
- `update`、`use`、`rollback`、`gc` 共用状态锁，拒绝并发写操作；遗留锁会给出显式恢复提示。
- `gc` 清理中断的 `update` 留在根目录的 `.tmp-update.*`。
- 新增 ShellCheck、Bash 语法检查和管理器回归测试的 CI。

## 0.1.0 — 2026-12-19

- 创建自维护仓库：GitHub Actions 使用官方 Hermes Source 和上游 Termux 构建 action 生成 aarch64 `.deb`。
- 引入 `hermes-t` 版本管理器：`status`、`update`、`versions`、`use`、`rollback`、`gc`、`doctor`、`path`。
- 支持按版本目录安装、`current` 切换、SHA-256 校验、安装后 `--version` 验证与失败回滚。
- 安装过程不依赖第三方 APT 源、不经过 proot、不在手机上编译。
