# hermes-termux

在标准 **Termux aarch64** 里安装和升级 [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) 的自维护打包仓库。

它不使用 proot、不分发第三方编译的二进制，也不添加第三方 APT 源：GitHub Actions 从官方 Hermes tag 用上游自己的 Termux 构建 action 生成 `.deb`，再作为本仓库的 Release 资产发布。手机只负责下载、校验和解包。

> 这不是 NousResearch 官方发行版。官方 Termux 原生支持目前仍标记为 broken；本仓库把“官方源码 + 官方构建脚本”的产物做成可版本化安装的 Termux 原生包，维护责任在本仓库。

## 环境

- 标准 Termux 应用（F-Droid 或 GitHub Releases，**不是 Google Play 版**）
- 标准前缀 `/data/data/com.termux/files/usr`
- Android `aarch64`
- 不需要 root，不需要 proot，不需要在手机上编译

## 安装

```sh
pkg install -y curl
curl -fsSL --retry 5 --retry-all-errors \
  https://raw.githubusercontent.com/DaFeiYu-boop/hermes-termux/main/install.sh | bash
```

脚本会：

1. 把管理器完整准备到 `~/.local/share/hermes-termux/managers/<版本>-<哈希>/`，再原子替换 `managers/current` 和 `hermes-t` 入口；中途失败会保留旧管理器；
2. 从本仓库的 Release 下载最新 Hermes 原生包和 `release.env`；
3. 校验 SHA-256；
4. 把包解压到 `versions/<版本>/`，把常用命令链接到 `$PREFIX/bin`；
5. 运行 `hermes --version` 验证。

安装指定版本：

```sh
curl -fsSL https://raw.githubusercontent.com/DaFeiYu-boop/hermes-termux/main/install.sh | bash -s -- --version 1.0.8
```

固定到某个源码修订并校验 GitHub 归档（把两个占位符换成实际值）：

```sh
ref=YOUR_COMMIT_OR_TAG
curl -fsSL "https://raw.githubusercontent.com/DaFeiYu-boop/hermes-termux/$ref/install.sh" \
  | bash -s -- --ref "$ref" --sha256 YOUR_ARCHIVE_SHA256
```

`--sha256` 是 GitHub 为该 `ref` 生成的源码 `tar.gz` 的 SHA-256；省略时仍可安装，但少了这层完整性校验。建议用 commit 固定来源。

安装完成后配置并启动：

```sh
hermes setup
hermes
```

`hermes setup` 会让你选择模型提供方并填入 API Key；数据保存在 `~/.hermes/`。

## 管理命令

```sh
hermes-t status              # 当前版本、路径、启动器
hermes-t update              # 安装本仓库 Release 中的最新版本
hermes-t update 1.0.8        # 安装指定版本
hermes-t versions            # 已安装的本地版本
hermes-t rollback            # 切回上一个版本
hermes-t gc                  # 清理临时目录和超出保留数的旧版本
hermes-t doctor              # 检查符号链接和启动器（--full 会运行 hermes doctor）
hermes-t path                # 打印路径
hermes-t self-update         # 从 GitHub main 更新管理器（不下载 Hermes 版本）
hermes-t self-update --ref <commit|tag> --sha256 <hex>
hermes-t uninstall           # 删除管理器、命令链接和已装版本，但保留 ~/.hermes
hermes-t dns-fix on|off|status  # 可选：启用/关闭 Hermes Python 的显式 DNS 解析
hermes-t webapp [args...]     # 启动 Hermes Webapp，并自动加载 Termux 的 Node execPath 修复
hermes-t service install|status|restart|logs|uninstall  # 可选：用 termux-services(runit) 托管网关
```

`hermes-t update` 只下载本仓库已经发布的 Release。新版本还没有 Release 时，需要先在本仓库 Actions 里触发 `Build Termux .deb`（输入官方 tag，例如 `v1.0.8`）。构建成功后工作流会创建 `termux-v<版本>` Release。

`update`、`use`、`rollback`、`gc`、安装（含 `self-update`）共用一把状态锁，同一时间只能运行一个变更操作。进程被强制结束时锁可能留下；错误信息会给出锁目录，确认没有 `hermes-t` 在运行后手动删除即可。

`hermes-t self-update` 会下载并校验管理器源码，再用同一个原子安装流程替换 `hermes-t`；不会切换 Hermes 版本。它支持 `--ref` 和 `--sha256`，也可以设置 `HERMES_TERMUX_REF`、`HERMES_TERMUX_SHA256`。`uninstall` 会直接删除管理器和已安装版本，但保留 `~/.hermes/`；`-y`/`--yes` 也接受以方便脚本。`doctor` 会检查 `current` 是否完整，以及 `hermes`、`hermes-agent`、`hermes-acp` 三个命令链接。

### Termux 的 DNS 解析失败（可选修复）

某些 Android/Termux 环境里，bionic 的 `getaddrinfo()` 对 Termux UID 直接失败，表现为 `curl`、`apt`、`git` 等所有域名解析都报 `Could not resolve host`，但直接向 `223.5.5.5` 等 DNS 服务器查询正常（同一命令用 root 执行也可能正常）。这不是 `$PREFIX/etc/resolv.conf` 缺失的问题：bionic 不读取它。

`hermes-t dns-fix on` 会启用一个**只作用于 Hermes 自带 Python** 的适配：仓库内置的 dnspython 2.9.2（ISC 许可）直接向 `223.5.5.5`、`119.29.29.29`（以及额外的 nameserver）查询，替换 Python 的 `socket.getaddrinfo`。它兼容 httpx/anyio 使用的 bytes 主机名和 `AI_ADDRCONFIG` 标志。

- 默认关闭；只有执行过 `hermes-t dns-fix on` 才会生效；
- 状态保存在 `~/.local/share/hermes-termux/python-dns.enabled`。启用后，`hermes-t update`、`use`、`rollback` 会在切换前自动把适配装进目标版本，升级不会丢；
- `hermes-t dns-fix status` 查看状态，`hermes-t dns-fix off` 关闭，`HERMES_TERMUX_DNS_OFF=1` 可临时关闭；可用逗号分隔的 `HERMES_TERMUX_DNS_SERVERS` 指定优选的 DNS 服务器地址；
- 它**不修 `curl`、`apt`、`git` 或 Hermes 启动的子进程**，也不会改 Android 系统 DNS。如果 `curl` 同样解析失败，`hermes-t update` / `self-update` 的下载仍会受影响，需要先恢复全局 DNS、给 curl 配置代理，或用已下载的文件本地安装。

### Hermes Webapp 首次构建失败：`bad ELF magic`

Hermes 1.0.8 的 Webapp 第一次启动时会在本机构建 renderer。Termux/Android 下 Hermes 自带的 Node 可能把 `process.execPath` 报成动态链接器 `/apex/com.android.runtime/bin/linker64`，而不是 Node 的实际路径。构建脚本用 `process.execPath` 启动 `node-deps-relay.mjs` 等脚本，于是失败并报类似：

```text
node-deps-relay.mjs has bad ELF magic: 2f2f2054
```

用 `hermes-t webapp` 代替直接运行 `hermes webapp`：

```sh
hermes-t webapp --no-open               # 首次构建并启动
hermes-t webapp --no-open --skip-build  # 已经构建过，直接启动
```

这个包装只会在运行 Hermes 前设置 `NODE_OPTIONS=--require=<管理器>/lib/node-execpath-fix.cjs`，然后原样转发参数。preload 在 Hermes launcher 导出了 `HERMES_NODE` 且它与 `process.execPath` 不同时，才把 `process.execPath` 改回真实 Node 路径；不改 Hermes 源码，也不影响其他 Node 程序。升级 Hermes 或重新构建时继续通过 `hermes-t webapp` 启动即可。

Webapp 首次构建还要下载 Node/pnpm 依赖。`hermes-t dns-fix` 只作用于 Hermes 的 Python 进程，不覆盖构建子进程；如果此时报 `No address associated with hostname`，先给命令设置可用的 `HTTP_PROXY` / `HTTPS_PROXY`，例如：

```sh
HTTPS_PROXY=http://127.0.0.1:7890 HTTP_PROXY=http://127.0.0.1:7890 hermes-t webapp --no-open
```

Webapp 的登录链接默认 60 秒内有效、只能用一次；需要重新登录时再运行一次 `hermes-t webapp --no-open`（或按上游 `hermes webapp --help` 的提示操作）。

## 它是怎么运行的

Hermes 官方 Termux 包内部使用固定的 `$PREFIX/lib/hermes-agent` 路径（venv 和解释器都按这个路径生成）。为了像 DSH 一样保留多个版本，本仓库：

1. 把每个版本解压到 `~/.local/share/hermes-termux/versions/<版本>/lib/hermes-agent`；
2. 让 `$PREFIX/lib/hermes-agent` 固定指向 `~/.local/share/hermes-termux/current/lib/hermes-agent`；
3. 让 `$PREFIX/bin/hermes`、`hermes-agent`、`hermes-acp` 固定指向 `../lib/hermes-agent/bin/*`；
4. 让 `current` 指向 `versions/<版本>`。切换时先创建临时链接，再用 `mv -Tf` 原子替换 `current`；命令链接完全不动，`~/.hermes` 配置和会话也不动。

管理器自身也按同样方式更新：`bin/hermes-t` 是 `managers/current` 后面的稳定入口，每个管理器 release 都包含完整的 `bin/hermes-t`、`lib/common.sh` 和 `VERSION`。安装脚本先在临时目录准备完整内容，再切换 `managers/current`，不会把半写好的文件当成新管理器。

运行 `hermes update` 不会更新这套安装：包被标记为由包管理器管理。请用 `hermes-t update`。

## 仓库结构

```text
.github/workflows/build-termux-deb.yml   # 从官方 tag 构建并发布原生 .deb
.github/workflows/ci.yml                 # Shell 语法、ShellCheck、管理器和安装测试
bin/hermes-t                             # 版本管理器
lib/common.sh                            # 共用路径和校验函数
lib/node-execpath-fix.cjs                # `hermes-t webapp` 加载的 Termux Node execPath preload
lib/gateway-service-run.tmpl             # runit 服务 `run` 模板（`hermes-t service install`）
lib/gateway-service-log-run.tmpl         # runit `log/run` 模板
lib/termux-boot-gateway.tmpl             # Termux:Boot 启动脚本模板
lib/python-dns/                          # 可选 Hermes Python DNS 适配；内含 vendored dnspython 2.9.2
install.sh                               # 安装/引导脚本
VERSION                                  # 本仓库自身版本
tests/manager.sh                         # 切换、锁和 gc 的回归测试
tests/node-execpath.cjs                  # Node execPath preload 单元测试
tests/install.sh                         # 原子安装、自更新、doctor 和卸载测试
tests/service.sh                         # `hermes-t service` 模板渲染、幂等、卸载和缺依赖测试
```

## 构建

在 GitHub Actions 手动运行 `Build Termux .deb`，填入官方 tag，例如 `v1.0.8`。工作流会：

- checkout `NousResearch/hermes-agent` 指定 tag；
- 使用上游的 `setup-pm` 和 `build-termux-deb` action；
- 生成 `hermes-agent_<版本>-1_aarch64.deb` 和 `SHA256SUMS`；
- 发布 `termux-v<版本>` Release，包含 `.deb`、`release.env`、`SHA256SUMS`。

> v1.0.8 构建时加入了一个窄范围兼容补丁：CPython 3.14.11 的 Android abi3 wheel 会声明 `libpython3.so`，而上游 wheel 修复脚本只接受 payload 带版本号的 SONAME。工作流会把它规范化成 payload 自己的 SONAME，并继续运行上游的离线 import gate；上游修复后可移除。

需要 `ubuntu-24.04-arm` ARM64 runner，首次构建可能较久。

## 常见问题（FAQ）

- **`hermes plugins enable <插件>` 失败，报 `venv: uv sync exited 1` / `aarch64-linux-android-clang: Permission denied`**：Termux 没装 C 编译器，PM 的依赖校验过不去。若插件所需依赖已在 Hermes 自带 venv 里（看插件 `plugin.yaml`/`pyproject.toml`，再查 `versions/<版本>/lib/hermes-agent/venv/lib/python3.14/site-packages`），可绕过 gate：`hermes config set plugins.enabled '["插件名"]'`，再让运行中的网关重载（`hermes_cli.plugins_activation.reload_running_gateway()`）或重启网关。
- **`hermes gateway restart --detach -y` 只打印 "Starting gateway... ✓ Started the gateway in the background"，没有 "✓ Stopped gateway for this profile"，旧网关还在**：`gateway.pid` 记录缺失时 restart 找不到旧进程。先 `hermes gateway status` 确认 PID 是否变了；没变就 `kill <旧PID>`（同一 Termux UID 可直接 kill）后 `hermes gateway ensure --timeout 90`。`gateway.pid` 缺了还可从 `gateway_state.json` 的 `pid/kind/argv/start_time/hermes_home/pidns` 字段重建。如果网关由 termux-services 托管，直接用 `sv restart hermes-gateway` 即可（见下节）。
- **KernelSU Next 下 Termux 里 `su -c id` 正常，但 Hermes 里执行 `su` 报 "No su program found"**：内核只拦截从 zygote 进程树（Termux App 及其子进程）继承标记的 `execve("/system/bin/su")`。网关若是由电脑 adb/`run-as` 等后台拉起，就没有该标记。用 Termux:Boot 在开机后从 Termux 进程树里执行 `hermes gateway ensure --timeout 90`；脚本放 `~/.termux/boot/`。注意 Termux:Boot 必须与已装 Termux 同签名：Termux 来自 GitHub releases 时用 Termux:Boot 的 `+github.debug` APK（F-Droid 版会 `INSTALL_FAILED_SHARED_USER_INCOMPATIBLE`）。
- **`gh auth setup-git` 之后 git 认证仍失败**：Termux 下它写进 `~/.gitconfig` 的 helper 是 `/apex/com.android.runtime/bin/linker64 auth git-credential`（Android 上 `gh` 取自身路径异常）。改成 `git config --global credential.https://github.com.helper '!gh auth git-credential'`，gist 同理。

## 把网关托管到 runit（可选）

网关默认是手动进程；想让它在崩溃后自动重启、开机自启，可以用 Termux 官方的 `termux-services`（runit）。它比轮询式的 watchdog 更可靠，此时重启网关也用 `sv restart hermes-gateway`，绕开上面的 `gateway restart` 不停止旧进程的问题。

最简单的方式是用管理器一键写入服务定义和 Termux:Boot 启动脚本（不会自动安装 `termux-services`，已有非本工具生成的启动脚本默认不覆盖，`--force` 强制替换）：

```sh
pkg install -y termux-services
hermes-t service install    # 之后可用: hermes-t service status|restart|logs|uninstall
```

`hermes-t service restart` 等价于 `sv restart hermes-gateway`；注意它会在会话进行中立即重启网关（当前回合会被中断），交互式会话里建议稍后再执行。下面是 `service install` 手工等价的做法，便于理解或自行调整：

```sh
pkg install -y termux-services
mkdir -p "$PREFIX/var/service/hermes-gateway/log"
cat > "$PREFIX/var/service/hermes-gateway/run" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
export PATH="/data/data/com.termux/files/usr/bin:$PATH"
export HERMES_HOME="$HOME/.hermes"
exec 2>&1
exec hermes --profile default gateway run --external-supervisor
EOF
cat > "$PREFIX/var/service/hermes-gateway/log/run" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
mkdir -p "$HOME/.hermes/logs/sv"
exec svlogd -tt "$HOME/.hermes/logs/sv"
EOF
chmod +x "$PREFIX/var/service/hermes-gateway/run" "$PREFIX/var/service/hermes-gateway/log/run"
```

`--external-supervisor` 让会话内的重启退出并交给 runit 重新拉起，而不是另起一个脱离监督的进程；`log/run` 把 stdout/stderr 交给 `svlogd`，日志在 `~/.hermes/logs/sv/`。

没有 systemd 的 Termux 需要在 Termux:Boot 脚本（`~/.termux/boot/`）里启动 `runsvdir` 并启用服务：

```sh
export SVDIR="$PREFIX/var/service" LOGDIR="$PREFIX/var/log"
export PATH="/data/data/com.termux/files/usr/bin:$PATH"
# 等 Wi-Fi 就绪（最多约 2 分钟）
i=0; while [ "$i" -lt 24 ]; do /system/bin/ip -4 addr show wlan0 2>/dev/null | grep -q 'inet ' && break; i=$((i+1)); sleep 5; done
pgrep -x runsvdir >/dev/null 2>&1 || service-daemon start
rm -f "$SVDIR/hermes-gateway/down"
sv up hermes-gateway
```

常用命令：`sv status hermes-gateway`（状态/PID）、`sv restart hermes-gateway`（重启）、`sv down hermes-gateway`（停止）。`hermes gateway status` 里仍会显示 “Running manually, not as a system service”，这是 Hermes 不识别 runit 的固定提示，不影响监督。注意 Termux:Boot 的进程树来自 Termux App（KernelSU 标记会继承），所以 `su` 仍可用。

## 已知限制

- 原生 Termux 不是官方支持级别；上游未来改变构建方式或包布局时，本仓库的打包/路径适配需要跟着维护。
- 不包含 Electron Desktop、playwright 浏览器或语音等需要额外原生依赖的功能；浏览器使用系统 `chromium`（如安装）。
- 切换版本时如果有 Hermes 网关在运行，需要重启网关；检测到 Hermes 进程时，`prune/gc` 会保留旧版本，避免删除可能仍在使用的文件。
- 该方案保留了官方包里的 `.install_method=apt` 标记，因此 `hermes update` 会提示用包管理器；实际升级请用 `hermes-t update`。
