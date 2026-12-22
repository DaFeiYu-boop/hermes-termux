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

1. 把管理器和 `hermes-t` 安装到 `~/.local/share/hermes-termux/`；
2. 从本仓库的 Release 下载最新 Hermes 原生包和 `release.env`；
3. 校验 SHA-256；
4. 把包解压到 `versions/<版本>/`，把常用命令链接到 `$PREFIX/bin`；
5. 运行 `hermes --version` 验证。

安装指定版本：

```sh
curl -fsSL https://raw.githubusercontent.com/DaFeiYu-boop/hermes-termux/main/install.sh | bash -s -- --version 1.0.7
```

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
```

`hermes-t update` 只下载本仓库已经发布的 Release。新版本还没有 Release 时，需要先在本仓库 Actions 里触发 `Build Termux .deb`（输入官方 tag，例如 `v1.0.8`）。构建成功后工作流会创建 `termux-v<版本>` Release。

`update`、`use`、`rollback`、`gc` 共用一把状态锁，同一时间只能运行一个。进程被强制结束时锁可能留下；错误信息会给出锁目录，确认没有 `hermes-t` 在运行后手动删除即可。

## 它是怎么运行的

Hermes 官方 Termux 包内部使用固定的 `$PREFIX/lib/hermes-agent` 路径（venv 和解释器都按这个路径生成）。为了像 DSH 一样保留多个版本，本仓库：

1. 把每个版本解压到 `~/.local/share/hermes-termux/versions/<版本>/lib/hermes-agent`；
2. 让 `$PREFIX/lib/hermes-agent` 固定指向 `~/.local/share/hermes-termux/current/lib/hermes-agent`；
3. 让 `$PREFIX/bin/hermes`、`hermes-agent`、`hermes-acp` 固定指向 `../lib/hermes-agent/bin/*`；
4. 让 `current` 指向 `versions/<版本>`。切换时先创建临时链接，再用 `mv -Tf` 原子替换 `current`；命令链接完全不动，`~/.hermes` 配置和会话也不动。

运行 `hermes update` 不会更新这套安装：包被标记为由包管理器管理。请用 `hermes-t update`。

## 仓库结构

```text
.github/workflows/build-termux-deb.yml   # 从官方 tag 构建并发布原生 .deb
.github/workflows/ci.yml                 # Shell 语法、ShellCheck 和管理器测试
bin/hermes-t                             # 版本管理器
lib/common.sh                            # 共用路径和校验函数
install.sh                               # 安装/引导脚本
VERSION                                  # 本仓库自身版本
tests/manager.sh                         # 切换、锁和 gc 的回归测试
```

## 构建

在 GitHub Actions 手动运行 `Build Termux .deb`，填入官方 tag，例如 `v1.0.7`。工作流会：

- checkout `NousResearch/hermes-agent` 指定 tag；
- 使用上游的 `setup-pm` 和 `build-termux-deb` action；
- 生成 `hermes-agent_<版本>-1_aarch64.deb` 和 `SHA256SUMS`；
- 发布 `termux-v<版本>` Release，包含 `.deb`、`release.env`、`SHA256SUMS`。

需要 `ubuntu-24.04-arm` ARM64 runner，首次构建可能较久。

## 已知限制

- 原生 Termux 不是官方支持级别；上游未来改变构建方式或包布局时，本仓库的打包/路径适配需要跟着维护。
- 不包含 Electron Desktop、playwright 浏览器或语音等需要额外原生依赖的功能；浏览器使用系统 `chromium`（如安装）。
- 切换版本时如果有 Hermes 网关在运行，需要重启网关。
- 该方案保留了官方包里的 `.install_method=apt` 标记，因此 `hermes update` 会提示用包管理器；实际升级请用 `hermes-t update`。
