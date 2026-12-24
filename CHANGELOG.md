# 变更记录

## 0.5.5 — 2026-12-24

- `hermes-t update` / `use` / `rollback` 切换版本后自动检查 Webapp 前端产物（`app/apps/desktop/dist-webapp/index.html`）：缺失就自动运行 `hermes webapp --build-only`（带 `NODE_OPTIONS` 的 execPath 修复预载），存在则跳过；构建失败只警告并提示手动 `hermes-t webapp --build-only`。解决升级 1.1.0 后电脑浏览器打开 Web 界面报 “The Webapp is not built” 的问题。

## 0.5.4 — 2026-12-24

- 开机自启脚本再提速：Wi-Fi 等待从最多 15 秒缩到 5 秒（一次检查 + 等 5 秒），`service-daemon start` 前的 `sleep 2` 改 `sleep 1`。实测开机到网关可用约 81 秒（重启 16:25:50 → 16:27:11），其中主要是解锁后 Termux:Boot 才触发（约 40 秒）+ Python 启动（约 20 秒），这两项不是脚本能省的。

## 0.5.3 — 2026-12-24

- 开机自启脚本（`termux-boot-gateway.tmpl`）提速：原来固定最多等 2 分钟 Wi-Fi（HyperOS 上 Wi-Fi 常要解锁后才来，开机要 3 分多钟才上线）；现改为最多等 15 秒，没有网络时交给 Hermes 自带的断线重连（30s 起退避）。并修掉与 runsvdir 的抢跑（`service-daemon start` 后先等 runsvdir 就绪再拉起服务，不再报 `runsv not running`）。

## 0.5.2 — 2026-12-24

- 构建工作流新增「Parallelize source wheel builds」步骤：在调用上游 Termux 构建 action 前，把上游 `scripts/termux/build_wheels.py` 的串行编译循环改成 3 线程并行（`HERMES_WHEEL_JOBS` 可调；已存在 wheel 的包仍跳过），产物不变、只缩短壁钟时间。v1.1.0 构建的 37 分钟里约 25 分钟是依次编译 cryptography（14 分钟）、firecrawl-anydoc（7.6 分钟）、pydantic-core、resvg-py 等，并行后约 15 分钟。上游脚本结构改变时该步骤会直接报错退出（与 libpython 补丁一致），不会静默跳过。

## 0.5.1 — 2026-12-23

- 修复 `hermes-t service install` 和启动脚本在 Termux 上用 `pgrep -x runsvdir` 检测不到 runit 进程的问题（procps-ng 的 `-x` 在 Android 上对部分进程名不匹配），改用 `pgrep -f '[r]unsvdir'`。

## 0.5.0 — 2026-12-23

- 新增 `hermes-t service install|status|restart|logs|uninstall`：把网关注册为 termux-services（runit）服务并写入 Termux:Boot 启动脚本。不自动安装 `termux-services`（缺少时给出 `pkg install` 提示）；已有非本工具生成的启动脚本默认不覆盖，`--force` 才替换；`restart` 走 `sv restart hermes-gateway`，绕开 `hermes gateway restart` 在 pid 记录缺失时不停旧进程的问题。
- 新增 `lib/gateway-service-run.tmpl`、`lib/gateway-service-log-run.tmpl`、`lib/termux-boot-gateway.tmpl` 模板和 `tests/service.sh` 回归测试；CI 增加对应语法、ShellCheck 和测试步骤。
- README 的「把网关托管到 runit（可选）」补充 `hermes-t service install` 用法，并保留手工配置说明。

## 0.4.1 — 2026-12-23

- README 新增「常见问题（FAQ）」：插件 `enable` 卡在 `uv sync`、`gateway restart` 不停旧进程、KernelSU 下 `su` 与 Termux:Boot 签名要求、`gh auth setup-git` 凭据路径错误。
- README 新增「把网关托管到 runit（可选）」：`termux-services` 服务定义、Termux:Boot 启动片段与 `sv restart` 用法；FAQ 的网关重启条目关联该节。

## 0.4.0 — 2026-12-23

- 新增 `hermes-t webapp [args...]`：通过 `NODE_OPTIONS` 加载 `lib/node-execpath-fix.cjs`，修复 Termux 下 Hermes 自带 Node 把 `process.execPath` 报成 `linker64`、导致 Webapp 首次构建报 `bad ELF magic` 的问题。包装会保留已有 `NODE_OPTIONS` 并原样转发参数。
- 为 Node execPath preload 和 `webapp` 包装补充回归测试；在 README 中记录故障现象、`hermes-t webapp` 用法及首次构建所需的代理说明。

## 0.3.0 — 2026-12-23

- 新增可选的 Python DNS 适配：`hermes-t dns-fix on|off|status`。它用仓库内 vendored 的 dnspython 2.9.2（ISC 许可）直接查询 DNS，修复 Termux 的 bionic `getaddrinfo` 失败时 Hermes Python 无法解析域名的问题。
- 适配默认关闭，状态记在 `~/.local/share/hermes-termux/python-dns.enabled`；启用后 `update`、`use`、`rollback` 在切换前自动把适配装到目标版本，升级和回滚不会丢失。
- 适配兼容 httpx/anyio 传入的 bytes 主机名和 `AI_ADDRCONFIG` 标志；只作用于 Hermes 的 Python 进程，不改 Android 系统 DNS，也不修 `curl`/`apt`/`git` 等子进程。
- 补充 README 的故障说明和 `dns-fix` 用法。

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
