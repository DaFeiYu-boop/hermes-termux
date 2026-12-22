#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALLER="$REPO_ROOT/install.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hermes-install-test.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT
# GitHub's Ubuntu runner does not set TMPDIR; exercise the /tmp fallback.
unset TMPDIR

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_eq() {
  if [ "$1" != "$2" ]; then
    fail "$3: expected '$2', got '$1'"
  fi
}

assert_link() {
  [ -L "$1" ] || fail "$3: $1 is not a symlink"
  assert_eq "$(readlink "$1")" "$2" "$3"
}

mkdir -p "$WORK/stubs"
cat > "$WORK/stubs/curl" <<'EOF'
#!/usr/bin/env bash
out=""
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift 2 ;;
    http*) url="$1"; shift ;;
    *) shift ;;
  esac
done
[ -n "$url" ] && printf '%s\n' "$url" >> "${CURL_LOG:?}"
[ -n "$out" ] || exit 2
cp "${FAKE_SOURCE_ARCHIVE:?}" "$out"
EOF
printf '#!/bin/sh\nexit 0\n' > "$WORK/stubs/dpkg-deb"
chmod +x "$WORK/stubs/curl" "$WORK/stubs/dpkg-deb"

export PATH="$WORK/stubs:$PATH"
export HERMES_TERMUX_SKIP_PLATFORM_CHECK=1
export HERMES_TERMUX_KEEP=1
unset HERMES_TERMUX_REF HERMES_TERMUX_SHA256 || true

CURL_LOG="$WORK/curl.log"
export CURL_LOG
: > "$CURL_LOG"

prepare_env() {
  local name="$1"
  export HOME="$WORK/$name/home"
  export HERMES_TERMUX_ROOT="$WORK/$name/root"
  export HERMES_TERMUX_PREFIX="$WORK/$name/prefix"
  export HERMES_TERMUX_BIN_DIR="$HERMES_TERMUX_PREFIX/bin"
  mkdir -p "$HERMES_TERMUX_ROOT/versions" "$HERMES_TERMUX_ROOT/bin" "$HERMES_TERMUX_ROOT/lib" \
    "$HERMES_TERMUX_PREFIX/bin" "$HERMES_TERMUX_PREFIX/lib" "$HOME/.hermes"
  printf 'keep\n' > "$HOME/.hermes/sentinel"
}

make_source_archive() {
  local parent="$1" out="$2" marker="${3:-}"
  local source="$parent/hermes-termux-testref"
  rm -rf -- "$parent"
  mkdir -p "$parent"
  cp -R "$REPO_ROOT" "$source"
  rm -rf -- "$source/.git"
  if [ -n "$marker" ]; then
    printf '\n# %s\n' "$marker" >> "$source/bin/hermes-t"
  fi
  tar -czf "$out" -C "$parent" hermes-termux-testref
}

printf '==> migrate the flat manager layout to an atomic manager release\n'
prepare_env flat
printf '#!/bin/sh\necho old-manager\n' > "$HERMES_TERMUX_ROOT/bin/hermes-t"
chmod +x "$HERMES_TERMUX_ROOT/bin/hermes-t"
printf '# old common\n' > "$HERMES_TERMUX_ROOT/lib/common.sh"
printf '0.0.0\n' > "$HERMES_TERMUX_ROOT/VERSION"
ln -s "$HERMES_TERMUX_ROOT/bin/hermes-t" "$HERMES_TERMUX_BIN_DIR/hermes-t"

if ! bash "$INSTALLER" --no-hermes >"$WORK/flat-install.out" 2>&1; then
  cat "$WORK/flat-install.out" >&2
  fail 'flat-layout migration should succeed'
fi
assert_link "$HERMES_TERMUX_ROOT/bin/hermes-t" '../managers/current/bin/hermes-t' \
  'root hermes-t should use the manager release'
assert_link "$HERMES_TERMUX_ROOT/lib/common.sh" '../managers/current/lib/common.sh' \
  'legacy common.sh should follow the manager release'
assert_link "$HERMES_TERMUX_ROOT/VERSION" 'managers/current/VERSION' \
  'legacy VERSION should follow the manager release'
assert_link "$HERMES_TERMUX_BIN_DIR/hermes-t" "$HERMES_TERMUX_ROOT/bin/hermes-t" \
  'prefix hermes-t should keep pointing at the root entry'
manager_first="$(readlink -f "$HERMES_TERMUX_ROOT/managers/current")"
[ -x "$manager_first/bin/hermes-t" ] || fail 'manager release should contain a launcher'
if ! help_out="$(bash "$HERMES_TERMUX_BIN_DIR/hermes-t" help 2>&1)"; then
  fail 'installed hermes-t help should run'
fi
case "$help_out" in
  *self-update*uninstall*) ;;
  *) fail 'help should list self-update and uninstall' ;;
esac

if ! bash "$INSTALLER" --no-hermes >"$WORK/flat-reinstall.out" 2>&1; then
  fail 're-running install with unchanged files should succeed'
fi
assert_eq "$(readlink -f "$HERMES_TERMUX_ROOT/managers/current")" "$manager_first" \
  'unchanged manager files should reuse the same release'

printf '==> active state lock blocks installer changes\n'
mkdir -p "$HERMES_TERMUX_ROOT/.lock"
printf '%s\n' "$$" > "$HERMES_TERMUX_ROOT/.lock/pid"
if bash "$INSTALLER" --no-hermes >"$WORK/install-locked.out" 2>&1; then
  fail 'installer should refuse to run while another operation owns the lock'
fi
assert_eq "$(readlink -f "$HERMES_TERMUX_ROOT/managers/current")" "$manager_first" \
  'blocked installer should not change the manager release'
if [ ! -f "$HERMES_TERMUX_ROOT/.lock/pid" ]; then
  fail 'blocked installer removed another process lock'
fi
rm -rf -- "$HERMES_TERMUX_ROOT/.lock"

printf '==> failed staging leaves the old manager intact\n'
mkdir -p "$WORK/fail-stubs"
printf '#!/bin/sh\nexit 99\n' > "$WORK/fail-stubs/sha256sum"
chmod +x "$WORK/fail-stubs/sha256sum"
if PATH="$WORK/fail-stubs:$PATH" bash "$INSTALLER" --no-hermes \
  >"$WORK/install-staging-failed.out" 2>&1; then
  fail 'installer should fail when it cannot compute the manager digest'
fi
assert_eq "$(readlink -f "$HERMES_TERMUX_ROOT/managers/current")" "$manager_first" \
  'failed staging should keep the previous manager release'
assert_link "$HERMES_TERMUX_BIN_DIR/hermes-t" "$HERMES_TERMUX_ROOT/bin/hermes-t" \
  'failed staging should keep the hermes-t entry'
if [ -n "$(find "$HERMES_TERMUX_ROOT" -maxdepth 1 -name '.tmp-install.*' -print -quit)" ]; then
  fail 'failed staging left a temporary install directory behind'
fi

printf '==> curl-pipe bootstrap verifies --ref and --sha256\n'
make_source_archive "$WORK/source-a" "$WORK/source-a.tar.gz"
source_a_sha="$(sha256sum "$WORK/source-a.tar.gz" | awk '{print $1}')"
export FAKE_SOURCE_ARCHIVE="$WORK/source-a.tar.gz"
prepare_env bootstrap
: > "$CURL_LOG"
if ! (cd "$REPO_ROOT" && bash -s -- --no-hermes --ref testref --sha256 "$source_a_sha" \
  < "$INSTALLER") >"$WORK/bootstrap.out" 2>&1; then
  cat "$WORK/bootstrap.out" >&2
  fail 'curl-pipe bootstrap with a valid checksum should succeed'
fi
grep -qxF 'https://github.com/DaFeiYu-boop/hermes-termux/archive/testref.tar.gz' "$CURL_LOG" \
  || fail 'bootstrap should download the requested ref'
assert_link "$HERMES_TERMUX_ROOT/bin/hermes-t" '../managers/current/bin/hermes-t' \
  'bootstrap should install the atomic manager entry'

printf '==> bad bootstrap checksum stops before installing\n'
prepare_env bad-sha
zero_sha="$(printf '0%.0s' {1..64})"
if (cd "$REPO_ROOT" && bash -s -- --no-hermes --ref testref --sha256 "$zero_sha" \
  < "$INSTALLER") >"$WORK/bootstrap-bad-sha.out" 2>&1; then
  fail 'bootstrap should reject a mismatched checksum'
fi
grep -q 'SHA-256 mismatch' "$WORK/bootstrap-bad-sha.out" \
  || fail 'bad checksum should produce a clear error'
if [ -e "$HERMES_TERMUX_ROOT/bin/hermes-t" ] || [ -e "$HERMES_TERMUX_ROOT/managers/current" ]; then
  fail 'a rejected bootstrap should not install the manager'
fi

printf '==> self-update replaces the manager from a verified archive\n'
prepare_env bootstrap
FAKE_SOURCE_ARCHIVE="$WORK/source-a.tar.gz" \
  bash -s -- --no-hermes --ref testref --sha256 "$source_a_sha" \
  < "$INSTALLER" >"$WORK/bootstrap-before-self-update.out" 2>&1
before_manager="$(readlink -f "$HERMES_TERMUX_ROOT/managers/current")"
if bash "$HERMES_TERMUX_BIN_DIR/hermes-t" self-update --ref testref \
  --sha256 "$zero_sha" >"$WORK/self-update-bad-sha.out" 2>&1; then
  fail 'self-update should reject a mismatched checksum'
fi
assert_eq "$(readlink -f "$HERMES_TERMUX_ROOT/managers/current")" "$before_manager" \
  'a rejected self-update should not replace the manager'
grep -q 'SHA-256 mismatch' "$WORK/self-update-bad-sha.out" \
  || fail 'bad self-update checksum should produce a clear error'
make_source_archive "$WORK/source-b" "$WORK/source-b.tar.gz" 'self-update test marker'
source_b_sha="$(sha256sum "$WORK/source-b.tar.gz" | awk '{print $1}')"
export FAKE_SOURCE_ARCHIVE="$WORK/source-b.tar.gz"
: > "$CURL_LOG"
if ! bash "$HERMES_TERMUX_BIN_DIR/hermes-t" self-update --ref testref \
  --sha256 "$source_b_sha" >"$WORK/self-update.out" 2>&1; then
  cat "$WORK/self-update.out" >&2
  fail 'self-update with a valid checksum should succeed'
fi
after_manager="$(readlink -f "$HERMES_TERMUX_ROOT/managers/current")"
if [ "$before_manager" = "$after_manager" ]; then
  fail 'self-update should activate the new manager release'
fi
grep -q 'self-update test marker' "$after_manager/bin/hermes-t" \
  || fail 'self-update should install the downloaded manager source'
grep -qxF 'https://github.com/DaFeiYu-boop/hermes-termux/archive/testref.tar.gz' "$CURL_LOG" \
  || fail 'self-update should download the requested ref'

printf '==> doctor verifies launcher links; uninstall cleans managed state\n'
version=1.0.0
mkdir -p "$HERMES_TERMUX_ROOT/versions/$version/lib/hermes-agent/bin"
for name in hermes hermes-agent hermes-acp; do
  printf '#!/bin/sh\necho "fake-hermes %s"\n' "$version" \
    > "$HERMES_TERMUX_ROOT/versions/$version/lib/hermes-agent/bin/$name"
  chmod +x "$HERMES_TERMUX_ROOT/versions/$version/lib/hermes-agent/bin/$name"
done
ln -s "$HERMES_TERMUX_ROOT/versions/$version" "$HERMES_TERMUX_ROOT/current"
ln -s "$HERMES_TERMUX_ROOT/current/lib/hermes-agent" "$HERMES_TERMUX_PREFIX/lib/hermes-agent"
for name in hermes hermes-agent hermes-acp; do
  ln -s "../lib/hermes-agent/bin/$name" "$HERMES_TERMUX_BIN_DIR/$name"
done
if ! bash "$HERMES_TERMUX_BIN_DIR/hermes-t" doctor >"$WORK/doctor.out" 2>&1; then
  cat "$WORK/doctor.out" >&2
  fail 'doctor should accept all managed launcher links'
fi
rm -f "$HERMES_TERMUX_BIN_DIR/hermes-acp"
if bash "$HERMES_TERMUX_BIN_DIR/hermes-t" doctor >"$WORK/doctor-missing.out" 2>&1; then
  fail 'doctor should reject a missing hermes-acp link'
fi
ln -s '../lib/hermes-agent/bin/hermes-acp' "$HERMES_TERMUX_BIN_DIR/hermes-acp"

if ! bash "$HERMES_TERMUX_BIN_DIR/hermes-t" uninstall --yes >"$WORK/uninstall.out" 2>&1; then
  cat "$WORK/uninstall.out" >&2
  fail 'uninstall should succeed'
fi
if [ -e "$HERMES_TERMUX_ROOT" ]; then
  fail 'uninstall should remove the manager state directory'
fi
for path in "$HERMES_TERMUX_BIN_DIR/hermes-t" "$HERMES_TERMUX_BIN_DIR/hermes" \
  "$HERMES_TERMUX_BIN_DIR/hermes-agent" "$HERMES_TERMUX_BIN_DIR/hermes-acp" \
  "$HERMES_TERMUX_PREFIX/lib/hermes-agent"; do
  if [ -e "$path" ] || [ -L "$path" ]; then
    fail "uninstall left managed link: $path"
  fi
done
if [ ! -f "$HOME/.hermes/sentinel" ]; then
  fail 'uninstall should keep user configuration'
fi

printf 'All install tests passed.\n'
