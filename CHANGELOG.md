# 变更记录

## 0.2.0 — 2026-12-22

- 管理器改为按内容寻址的完整 release 目录（`managers/<版本>-<哈希>/`），安装时先在临时目录准备，再用符号链接原子切换；安装过程也遵守状态锁，失败不会覆盖旧管理器。
- `install.sh` 支持 `--ref` / `--sha256` 固定源码版本并校验 GitHub 归档；新增 `hermes-t self-update`，无需重跑整条 `curl | bash` 命令即可更新管理器。
- `doctor` 现在检查 `current` 目录的完整性以及 `hermes`、`hermes-agent`、`hermes-acp` 三个启动器链接。
- 新增 `hermes-t uninstall`，清理管理器、版本、状态和托管链接，同时保留 `~/.hermes/`。
- 切换后检测仍在运行的 Hermes 进程；发现时 `prune/gc` 暂缓删除旧版本，并提示停止后执行 `hermes-t gc`。
- `gc` 还会清理失败安装/自更新留下的 staging 目录和 `*.hermes-termux.*` 临时链接；补充安装、自更新、卸载和进程保护回归测试。
- 构建工作流兼容 CPython 3.14.11 的 Android `libpython3.so` 依赖，并把构建默认值及 README 示例更新到 `v1.0.8`。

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
