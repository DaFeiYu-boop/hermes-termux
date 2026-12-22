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
  local version="$1" base name
  base="$HERMES_TERMUX_ROOT/versions/$version/lib/hermes-agent/bin"
  mkdir -p "$base"
  for name in hermes hermes-agent hermes-acp; do
    printf '#!/bin/sh\necho "fake-hermes %s"\n' "$version" > "$base/$name"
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
mkdir -p "$HERMES_TERMUX_ROOT/versions/.tmp-test/tree"
run_manager gc >/dev/null
if [ -e "$HERMES_TERMUX_ROOT/.tmp-update.test" ]; then
  fail 'gc did not remove root .tmp-update.*'
fi
if [ -e "$HERMES_TERMUX_ROOT/versions/.tmp-test" ]; then
  fail 'gc did not remove versions/.tmp-*'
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

printf 'All manager tests passed.\n'
