#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANAGER="$REPO_ROOT/bin/hermes-t"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hermes-termux-test.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

# The manager requires curl/dpkg-deb/sha256sum for update, but these tests
# only exercise switching and locking. Stub the checks so they also run on
# machines that are not Linux.
mkdir -p "$WORK/stubs"
for command_name in curl dpkg-deb sha256sum; do
  printf '#!/bin/sh\nexit 99\n' > "$WORK/stubs/$command_name"
  chmod +x "$WORK/stubs/$command_name"
done

export PATH="$WORK/stubs:$PATH"
export HERMES_TERMUX_SKIP_PLATFORM_CHECK=1
export HERMES_TERMUX_ROOT="$WORK/root"
export HERMES_TERMUX_PREFIX="$WORK/prefix"
export HERMES_TERMUX_BIN_DIR="$HERMES_TERMUX_PREFIX/bin"
export HERMES_TERMUX_KEEP=1

mkdir -p "$HERMES_TERMUX_ROOT/versions" "$HERMES_TERMUX_PREFIX/bin"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_eq() {
  if [ "$1" != "$2" ]; then
    fail "$3: expected '$2', got '$1'"
  fi
}

make_version() {
  local version="$1"
  local rc="${2:-0}"
  local base name
  base="$HERMES_TERMUX_ROOT/versions/$version/lib/hermes-agent/bin"
  mkdir -p "$base"
  for name in hermes hermes-agent hermes-acp; do
    printf '#!/bin/sh\necho "fake-hermes %s"\nexit %s\n' "$version" "$rc" > "$base/$name"
    chmod +x "$base/$name"
  done
}

run_manager() {
  bash "$MANAGER" "$@"
}

printf '==> stable links and atomic current switch\n'
make_version 1.0.0
make_version 1.1.0
# Start from the 0.1.0 on-disk layout: a direct runtime link and a current
# symlink. This also catches migration of an already-installed manager.
ln -s "$HERMES_TERMUX_ROOT/versions/1.0.0" "$HERMES_TERMUX_ROOT/current"
mkdir -p "$HERMES_TERMUX_PREFIX/lib"
ln -s "$HERMES_TERMUX_ROOT/versions/1.0.0/lib/hermes-agent" \
  "$HERMES_TERMUX_PREFIX/lib/hermes-agent"
run_manager use 1.0.0 >/dev/null

assert_eq "$(readlink "$HERMES_TERMUX_ROOT/current")" "$HERMES_TERMUX_ROOT/versions/1.0.0" \
  'current should point at 1.0.0'
assert_eq "$(readlink "$HERMES_TERMUX_PREFIX/lib/hermes-agent")" \
  "$HERMES_TERMUX_ROOT/current/lib/hermes-agent" 'runtime link should use current'
assert_eq "$("$HERMES_TERMUX_BIN_DIR/hermes")" 'fake-hermes 1.0.0' 'launcher should use 1.0.0'

prefix_link_before="$(readlink "$HERMES_TERMUX_PREFIX/lib/hermes-agent")"
command_link_before="$(readlink "$HERMES_TERMUX_BIN_DIR/hermes")"
run_manager use 1.1.0 >/dev/null

assert_eq "$(readlink "$HERMES_TERMUX_ROOT/current")" "$HERMES_TERMUX_ROOT/versions/1.1.0" \
  'current should point at 1.1.0'
assert_eq "$(readlink "$HERMES_TERMUX_PREFIX/lib/hermes-agent")" "$prefix_link_before" \
  'runtime link must not change when switching versions'
assert_eq "$(readlink "$HERMES_TERMUX_BIN_DIR/hermes")" "$command_link_before" \
  'command link must not change when switching versions'
assert_eq "$("$HERMES_TERMUX_BIN_DIR/hermes")" 'fake-hermes 1.1.0' 'launcher should use 1.1.0'
if [ -e "$HERMES_TERMUX_ROOT/.lock" ]; then
  fail 'state lock leaked after use'
fi
case "$(run_manager status)" in
  *'install : ok'*) ;;
  *) fail 'status should accept the stable runtime link' ;;
esac
run_manager doctor >/dev/null

printf '==> gc removes leftover update trees and temporary versions\n'
mkdir -p "$HERMES_TERMUX_ROOT/.tmp-update.test/tree"
mkdir -p "$HERMES_TERMUX_ROOT/.tmp-install.test/tree"
mkdir -p "$HERMES_TERMUX_ROOT/.tmp-self-update.test/tree"
mkdir -p "$HERMES_TERMUX_ROOT/versions/.tmp-test/tree"
ln -s /nonexistent "$HERMES_TERMUX_ROOT/current.hermes-termux.999"
ln -s /nonexistent "$HERMES_TERMUX_PREFIX/lib/hermes-agent.hermes-termux.999"
run_manager gc >/dev/null
if [ -e "$HERMES_TERMUX_ROOT/.tmp-update.test" ]; then
  fail 'gc did not remove root .tmp-update.*'
fi
if [ -e "$HERMES_TERMUX_ROOT/.tmp-install.test" ]; then
  fail 'gc did not remove root .tmp-install.*'
fi
if [ -e "$HERMES_TERMUX_ROOT/.tmp-self-update.test" ]; then
  fail 'gc did not remove root .tmp-self-update.*'
fi
if [ -e "$HERMES_TERMUX_ROOT/versions/.tmp-test" ]; then
  fail 'gc did not remove versions/.tmp-*'
fi
if [ -L "$HERMES_TERMUX_ROOT/current.hermes-termux.999" ] \
  || [ -L "$HERMES_TERMUX_PREFIX/lib/hermes-agent.hermes-termux.999" ]; then
  fail 'gc did not remove temporary symlinks'
fi
assert_eq "$("$HERMES_TERMUX_BIN_DIR/hermes")" 'fake-hermes 1.1.0' 'gc should keep the current version'
if [ -e "$HERMES_TERMUX_ROOT/.lock" ]; then
  fail 'state lock leaked after gc'
fi

printf '==> active state lock blocks mutations\n'
mkdir -p "$HERMES_TERMUX_ROOT/.lock"
printf '%s\n' "$$" > "$HERMES_TERMUX_ROOT/.lock/pid"
if bash "$MANAGER" gc >"$WORK/lock-active.out" 2>&1; then
  fail 'gc should refuse to run while another operation owns the lock'
fi
grep -q 'another hermes-t operation is running' "$WORK/lock-active.out" \
  || fail 'active lock should produce a clear error'
if [ ! -f "$HERMES_TERMUX_ROOT/.lock/pid" ]; then
  fail 'a blocked command removed another process lock'
fi
rm -rf -- "$HERMES_TERMUX_ROOT/.lock"

printf '==> stale state lock is not stolen automatically\n'
mkdir -p "$HERMES_TERMUX_ROOT/.lock"
printf '%s\n' 999999 > "$HERMES_TERMUX_ROOT/.lock/pid"
if bash "$MANAGER" gc >"$WORK/lock-stale.out" 2>&1; then
  fail 'gc should refuse to steal a stale lock without the user checking'
fi
grep -q 'state lock left by exited process' "$WORK/lock-stale.out" \
  || fail 'stale lock should explain how to recover'
rm -rf -- "$HERMES_TERMUX_ROOT/.lock"

printf '==> cached version that fails verification is rolled back and removed\n'
make_version 1.2.0 1
cat > "$WORK/stubs/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then out="$2"; shift 2; else shift; fi
done
[ -n "$out" ] || exit 2
printf 'HERMES_VERSION=%s\n' "${FAKE_HERMES_VERSION:-1.2.0}" > "$out"
EOF
chmod +x "$WORK/stubs/curl"

if FAKE_HERMES_VERSION=1.2.0 bash "$MANAGER" update 1.2.0 >"$WORK/update-cached-broken.out" 2>&1; then
  fail 'update should not report success for a cached version that fails verification'
fi
assert_eq "$(basename "$(readlink "$HERMES_TERMUX_ROOT/current")")" 1.1.0 \
  'failed cached version should leave the previous version current'
if [ -e "$HERMES_TERMUX_ROOT/versions/1.2.0" ]; then
  fail 'failed cached version was not removed'
fi
if [ -e "$HERMES_TERMUX_ROOT/.lock" ]; then
  fail 'state lock leaked after failed cached update'
fi

printf '==> failed freshly installed version is rolled back and removed\n'
fake_sha="$(printf 'a%.0s' {1..64})"
export FAKE_HERMES_VERSION=1.3.0
export FAKE_HERMES_SHA="$fake_sha"
export FAKE_INSTALLED_RC=1
cat > "$WORK/stubs/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then out="$2"; shift 2; else shift; fi
done
[ -n "$out" ] || exit 2
version="${FAKE_HERMES_VERSION:?}"
printf 'HERMES_VERSION=%s\nHERMES_DEB_NAME=fake_%s.deb\nHERMES_DEB_SHA256=%s\n' \
  "$version" "$version" "${FAKE_HERMES_SHA:?}" > "$out"
EOF
cat > "$WORK/stubs/sha256sum" <<'EOF'
#!/usr/bin/env bash
printf '%s  %s\n' "${FAKE_HERMES_SHA:?}" "$1"
EOF
cat > "$WORK/stubs/dpkg-deb" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "-f" ]; then
  printf '1024\n'
  exit 0
fi
if [ "$1" = "-x" ]; then
  mkdir -p "$3/pkg/lib/hermes-agent/bin"
  for name in hermes hermes-agent hermes-acp; do
    printf '#!/bin/sh\necho fake-hermes %s\nexit %s\n' "${FAKE_HERMES_VERSION:?}" "${FAKE_INSTALLED_RC:-1}" > "$3/pkg/lib/hermes-agent/bin/$name"
    chmod +x "$3/pkg/lib/hermes-agent/bin/$name"
  done
  exit 0
fi
exit 99
EOF
chmod +x "$WORK/stubs/curl" "$WORK/stubs/sha256sum" "$WORK/stubs/dpkg-deb"

if bash "$MANAGER" update 1.3.0 >"$WORK/update-fresh-broken.out" 2>&1; then
  fail 'update should fail when the new Hermes cannot start'
fi
assert_eq "$(basename "$(readlink "$HERMES_TERMUX_ROOT/current")")" 1.1.0 \
  'failed fresh install should restore the previous version'
if [ -e "$HERMES_TERMUX_ROOT/versions/1.3.0" ]; then
  fail 'failed fresh install left the version directory behind'
fi
if [ -e "$HERMES_TERMUX_ROOT/.lock" ]; then
  fail 'state lock leaked after failed update'
fi
unset FAKE_HERMES_VERSION FAKE_HERMES_SHA FAKE_INSTALLED_RC

printf '==> rollback skips incomplete versions\n'
mkdir -p "$HERMES_TERMUX_ROOT/versions/1.4.0/lib/hermes-agent"
run_manager rollback >"$WORK/rollback-incomplete.out" 2>&1
assert_eq "$(basename "$(readlink "$HERMES_TERMUX_ROOT/current")")" 1.0.0 \
  'rollback should skip an incomplete version'

printf '==> use and rollback verify that the target starts\n'
make_version 1.5.0 1
if run_manager use 1.5.0 >"$WORK/use-broken.out" 2>&1; then
  fail 'use should fail when the target Hermes cannot start'
fi
assert_eq "$(basename "$(readlink "$HERMES_TERMUX_ROOT/current")")" 1.0.0 \
  'failed use should restore the previous version'
if run_manager rollback >"$WORK/rollback-broken.out" 2>&1; then
  fail 'rollback should fail when the selected Hermes cannot start'
fi
assert_eq "$(basename "$(readlink "$HERMES_TERMUX_ROOT/current")")" 1.0.0 \
  'failed rollback should restore the version that was current'

printf '==> successful update still switches and prunes invalid versions\n'
export FAKE_HERMES_VERSION=1.6.0
export FAKE_HERMES_SHA="$fake_sha"
export FAKE_INSTALLED_RC=0
run_manager update 1.6.0 >"$WORK/update-success.out" 2>&1
assert_eq "$(basename "$(readlink "$HERMES_TERMUX_ROOT/current")")" 1.6.0 \
  'successful update should switch to the new version'
if [ -e "$HERMES_TERMUX_ROOT/versions/1.4.0" ]; then
  fail 'prune should remove an incomplete version directory'
fi
assert_eq "$("$HERMES_TERMUX_BIN_DIR/hermes")" 'fake-hermes 1.6.0' \
  'successful update should expose the new launcher'

printf '==> gc defers old-version cleanup while Hermes is running\n'
make_version 1.7.0 0
bash -c 'exec -a "$1" sleep 60' _ \
  "$HERMES_TERMUX_ROOT/versions/1.7.0/lib/hermes-agent/keepalive" &
holder_pid=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if grep -qa 'hermes-agent' "/proc/$holder_pid/cmdline" 2>/dev/null; then
    break
  fi
  sleep 0.05
done
if ! run_manager gc >"$WORK/gc-running.out" 2>&1; then
  kill "$holder_pid" 2>/dev/null || true
  wait "$holder_pid" 2>/dev/null || true
  fail 'gc should still succeed while deferring old-version cleanup'
fi
grep -q 'Hermes is running; leaving old versions in place' "$WORK/gc-running.out" \
  || fail 'gc should explain why old versions were kept'
if [ ! -d "$HERMES_TERMUX_ROOT/versions/1.0.0" ]; then
  fail 'gc removed an old version while Hermes was running'
fi
kill "$holder_pid" 2>/dev/null || true
wait "$holder_pid" 2>/dev/null || true
run_manager gc >"$WORK/gc-after-running.out" 2>&1
if [ -e "$HERMES_TERMUX_ROOT/versions/1.0.0" ]; then
  fail 'gc should resume removing old versions after Hermes stops'
fi

printf '==> dns-fix opt-in persists when switching versions\n'
mkdir -p "$HERMES_TERMUX_ROOT/versions/1.6.0/lib/hermes-agent/venv/lib/python3.14/site-packages"
run_manager dns-fix on >"$WORK/dns-on.out" 2>&1
[ -f "$HERMES_TERMUX_ROOT/python-dns.enabled" ] || fail 'dns-fix on did not create its marker'
site="$HERMES_TERMUX_ROOT/versions/1.6.0/lib/hermes-agent/venv/lib/python3.14/site-packages"
[ -f "$site/hermes_termux_dns.pth" ] || fail 'dns-fix on did not install the .pth'
[ -f "$site/hermes_termux_dns.py" ] || fail 'dns-fix on did not install the module'
[ -f "$site/hermes_termux_dns_vendor/dns/resolver.py" ] \
  || fail 'dns-fix on did not install the vendored dnspython'
status_out="$(run_manager dns-fix status)"
case "$status_out" in
  *'python-dns: enabled'*'current adapter: installed (1.6.0)'*) ;;
  *) fail "dns-fix status should report the installed adapter: $status_out" ;;
esac

make_version 1.8.0 0
mkdir -p "$HERMES_TERMUX_ROOT/versions/1.8.0/lib/hermes-agent/venv/lib/python3.14/site-packages"
run_manager use 1.8.0 >/dev/null
[ -f "$HERMES_TERMUX_ROOT/versions/1.8.0/lib/hermes-agent/venv/lib/python3.14/site-packages/hermes_termux_dns.pth" ] \
  || fail 'switching versions should reinstall the enabled Python DNS adapter'

run_manager dns-fix off >"$WORK/dns-off.out" 2>&1
[ ! -e "$HERMES_TERMUX_ROOT/python-dns.enabled" ] || fail 'dns-fix off did not remove its marker'
make_version 1.9.0 0
mkdir -p "$HERMES_TERMUX_ROOT/versions/1.9.0/lib/hermes-agent/venv/lib/python3.14/site-packages"
run_manager use 1.9.0 >/dev/null
[ ! -e "$HERMES_TERMUX_ROOT/versions/1.9.0/lib/hermes-agent/venv/lib/python3.14/site-packages/hermes_termux_dns.pth" ] \
  || fail 'a disabled Python DNS adapter should not be installed'

printf '==> webapp wrapper injects the Termux Node execPath preload\n'
webapp_launcher="$HERMES_TERMUX_ROOT/versions/1.9.0/lib/hermes-agent/bin/hermes"
cat > "$webapp_launcher" <<'EOF'
#!/bin/sh
printf 'NODE_OPTIONS=%s\n' "${NODE_OPTIONS:-}"
printf 'ARGV=%s\n' "$*"
EOF
chmod +x "$webapp_launcher"

run_manager webapp --no-open --skip-build >"$WORK/webapp-wrap.out" 2>&1
grep -F "NODE_OPTIONS=--require=$REPO_ROOT/lib/node-execpath-fix.cjs" "$WORK/webapp-wrap.out" >/dev/null \
  || fail "webapp should load the Node execPath preload: $(cat "$WORK/webapp-wrap.out")"
grep -F 'ARGV=webapp --no-open --skip-build' "$WORK/webapp-wrap.out" >/dev/null \
  || fail 'webapp should forward its arguments to hermes webapp'

env NODE_OPTIONS=--max-old-space-size=8192 bash "$MANAGER" webapp --no-open >"$WORK/webapp-wrap-existing.out" 2>&1
grep -F "NODE_OPTIONS=--max-old-space-size=8192 --require=$REPO_ROOT/lib/node-execpath-fix.cjs" \
  "$WORK/webapp-wrap-existing.out" >/dev/null \
  || fail 'webapp should preserve an existing NODE_OPTIONS value'

printf 'All manager tests passed.\n'
