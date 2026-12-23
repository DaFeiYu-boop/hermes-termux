#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANAGER="$REPO_ROOT/bin/hermes-t"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hermes-termux-service-test.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

mkdir -p "$WORK/stubs"
for command_name in curl dpkg-deb sha256sum; do
  printf '#!/bin/sh\nexit 99\n' > "$WORK/stubs/$command_name"
  chmod +x "$WORK/stubs/$command_name"
done
cat > "$WORK/stubs/sv" <<'EOF'
#!/bin/sh
printf '%s\n' "sv $*" >> "${SV_LOG:?}"
if [ "$1" = status ]; then
  printf 'run: hermes-gateway: (pid 1234) 0s; run: log: (pid 1235) 0s\n'
fi
exit 0
EOF
for command_name in runsvdir svlogd service-daemon; do
  printf '#!/bin/sh\nexit 0\n' > "$WORK/stubs/$command_name"
  chmod +x "$WORK/stubs/$command_name"
done
chmod +x "$WORK/stubs/sv"

export PATH="$WORK/stubs:$PATH"
export HERMES_TERMUX_SKIP_PLATFORM_CHECK=1
export HERMES_TERMUX_ROOT="$WORK/root"
export HERMES_TERMUX_PREFIX="$WORK/prefix"
export HERMES_TERMUX_BIN_DIR="$HERMES_TERMUX_PREFIX/bin"
export HERMES_TERMUX_SVDIR="$WORK/svdir"
export HERMES_TERMUX_LOGDIR="$WORK/svlog"
export HERMES_TERMUX_BOOT_DIR="$WORK/boot"
export HOME="$WORK/home"
export SV_LOG="$WORK/sv.log"
unset SVDIR LOGDIR HERMES_HOME

mkdir -p "$HERMES_TERMUX_ROOT/versions" "$HERMES_TERMUX_PREFIX/bin" "$HOME"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
assert_eq() { if [ "$1" != "$2" ]; then fail "$3: expected '$2', got '$1'"; fi; }
assert_contains() { case "$1" in *"$2"*) ;; *) fail "$3: missing '$2' in: $1" ;; esac; }
run_manager() { bash "$MANAGER" "$@"; }

printf '#!/bin/sh\necho fake-hermes\n' > "$HERMES_TERMUX_BIN_DIR/hermes"
chmod +x "$HERMES_TERMUX_BIN_DIR/hermes"

svc="$HERMES_TERMUX_SVDIR/hermes-gateway"
boot="$HERMES_TERMUX_BOOT_DIR/10-hermes-gateway.sh"

printf '==> service install writes runit service and boot script\n'
run_manager service install >/dev/null
[ -x "$svc/run" ] || fail 'service run script missing or not executable'
[ -x "$svc/log/run" ] || fail 'service log/run missing or not executable'
assert_contains "$(cat "$svc/run")" 'hermes --profile default gateway run --external-supervisor' 'run script should exec gateway with --external-supervisor'
assert_contains "$(cat "$svc/run")" "export PATH=\"$HERMES_TERMUX_PREFIX/bin:" 'run script should prepend the prefix bin to PATH'
assert_contains "$(cat "$svc/run")" "export HERMES_HOME=\"$HOME/.hermes\"" 'run script should set HERMES_HOME'
[ ! -e "$svc/down" ] || fail 'install must not leave a down file'
assert_contains "$(cat "$svc/log/run")" "svlogd -tt \"$HOME/.hermes/logs/sv\"" 'log/run should use svlogd'
[ -x "$boot" ] || fail 'boot script missing or not executable'
assert_contains "$(cat "$boot")" "SVDIR=\"$HERMES_TERMUX_SVDIR\"" 'boot script should embed SVDIR'
assert_contains "$(cat "$boot")" 'sv up hermes-gateway' 'boot script should up the service'
assert_contains "$(cat "$boot")" 'service-daemon start' 'boot script should start runit'
if [ -e "$HERMES_TERMUX_ROOT/.lock" ]; then fail 'state lock leaked after service install'; fi

printf '==> service install is idempotent and respects a foreign boot script\n'
printf '#!/bin/sh\n# user-owned boot script\necho mine\n' > "$boot"
run_manager service install >/dev/null
assert_contains "$(cat "$boot")" 'user-owned boot script' 'install without --force must leave a foreign boot script untouched'
run_manager service install --force >/dev/null
assert_contains "$(cat "$boot")" 'hermes-t service install' 'install --force should replace the boot script'

printf '==> service status shows runit state\n'
out="$(run_manager service status)"
assert_contains "$out" 'installed  : yes' 'status should report the installed service'
assert_contains "$out" 'run: hermes-gateway' 'status should include sv status output'
assert_contains "$(cat "$SV_LOG")" 'sv status hermes-gateway' 'status should call sv status'

printf '==> service restart uses sv restart\n'
: > "$SV_LOG"
run_manager service restart >/dev/null
assert_contains "$(cat "$SV_LOG")" 'sv status hermes-gateway' 'restart should probe service state first'
assert_contains "$(cat "$SV_LOG")" 'sv restart hermes-gateway' 'restart should call sv restart'

printf '==> service logs tails svlogd current\n'
mkdir -p "$HOME/.hermes/logs/sv"
printf 'line-1\nline-2\nline-3\n' > "$HOME/.hermes/logs/sv/current"
out="$(run_manager service logs 2)"
assert_eq "$out" 'line-2
line-3' 'logs 2 should print the last two lines'

printf '==> service uninstall removes managed files and keeps foreign boot scripts\n'
run_manager service uninstall >/dev/null
[ ! -e "$svc" ] || fail 'uninstall should remove the service directory'
[ ! -e "$boot" ] || fail 'uninstall should remove the managed boot script'
printf '#!/bin/sh\n# user-owned\n' > "$boot"
run_manager service install >/dev/null
run_manager service uninstall >/dev/null
assert_contains "$(cat "$boot")" 'user-owned' 'uninstall must leave a foreign boot script untouched'

printf '==> service install fails cleanly without termux-services\n'
# A minimal PATH that has the manager's prerequisites but no runit tools (the
# host running the tests may itself have termux-services installed).
mkdir -p "$WORK/norunit"
for helper in readlink dirname tr; do
  ln -sf "$(command -v "$helper")" "$WORK/norunit/$helper"
done
for command_name in curl dpkg-deb sha256sum; do
  cp "$WORK/stubs/$command_name" "$WORK/norunit/$command_name"
done
if out="$(PATH="$WORK/norunit" "$BASH" "$MANAGER" service install 2>&1)"; then
  fail 'install should fail without runit tools'
fi
assert_contains "$out" 'termux-services' 'error should mention termux-services'

printf 'service tests passed\n'
