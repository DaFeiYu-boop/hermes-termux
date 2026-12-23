#!/usr/bin/env bash
# Shared helpers for hermes-termux. Sourced by bin/hermes-t and install.sh.
set -euo pipefail

# shellcheck disable=SC2034  # shared with scripts that source this file
APP_NAME="hermes-termux"
# shellcheck disable=SC2034  # shared with install.sh
APP_VERSION="$(tr -d '[:space:]' < "${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/VERSION" 2>/dev/null || echo dev)"

: "${HERMES_TERMUX_ROOT:=$HOME/.local/share/hermes-termux}"
: "${HERMES_TERMUX_PREFIX:=${PREFIX:-/data/data/com.termux/files/usr}}"
: "${HERMES_TERMUX_BIN_DIR:=$HERMES_TERMUX_PREFIX/bin}"
: "${HERMES_TERMUX_GH_REPO:=DaFeiYu-boop/hermes-termux}"
# Number of previous versions to keep for rollback (current is always kept).
: "${HERMES_TERMUX_KEEP:=1}"
: "${HERMES_TERMUX_SVDIR:=${SVDIR:-$HERMES_TERMUX_PREFIX/var/service}}"
: "${HERMES_TERMUX_LOGDIR:=${LOGDIR:-$HERMES_TERMUX_PREFIX/var/log}}"
: "${HERMES_TERMUX_BOOT_DIR:=$HOME/.termux/boot}"

if [ -t 1 ]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
  C_BLU=$'\033[34m'; C_OFF=$'\033[0m'
else
  C_RED=''; C_GRN=''; C_YEL=''; C_BLU=''; C_OFF=''
fi

log()  { printf '%s==>%s %s\n' "$C_BLU" "$C_OFF" "$*"; }
ok()   { printf '%s  ok%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
warn() { printf '%s[!]%s %s\n' "$C_YEL" "$C_OFF" "$*" >&2; }
die()  { printf '%s[!!]%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; exit 1; }

require_standard_termux() {
  [ -d "$HERMES_TERMUX_PREFIX" ] || die "prefix not found: $HERMES_TERMUX_PREFIX"
  if [ "${HERMES_TERMUX_SKIP_PLATFORM_CHECK:-0}" != 1 ]; then
    [ "$HERMES_TERMUX_PREFIX" = "/data/data/com.termux/files/usr" ] \
      || die "Hermes native packages require the standard Termux prefix: /data/data/com.termux/files/usr"
    [ "$(uname -m)" = "aarch64" ] || die "native Hermes packages are aarch64 only (found $(uname -m))"
  fi
  command -v curl >/dev/null 2>&1 || die "curl is required (pkg install curl)"
  command -v dpkg-deb >/dev/null 2>&1 || die "dpkg-deb is required (part of dpkg)"
  command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required (coreutils)"
}

require_runit_tools() {
  local missing="" c
  for c in sv runsvdir svlogd service-daemon; do
    command -v "$c" >/dev/null 2>&1 || missing="$missing $c"
  done
  [ -z "$missing" ] || die "termux-services (runit) is required — missing:$missing. Install with: pkg install -y termux-services"
}

render_service_template() {
  local src="$1" dst="$2" tmp
  [ -f "$src" ] || die "missing service template: $src"
  tmp="$dst.hermes-termux.$$"
  sed -e "s|@PREFIX@|$HERMES_TERMUX_PREFIX|g" \
      -e "s|@HOME@|$HOME|g" \
      -e "s|@SVDIR@|$HERMES_TERMUX_SVDIR|g" \
      -e "s|@LOGDIR@|$HERMES_TERMUX_LOGDIR|g" \
      -e "s|@HERMES_HOME@|${HERMES_HOME:-$HOME/.hermes}|g" \
      "$src" > "$tmp"
  chmod 755 "$tmp"
  mv -f -- "$tmp" "$dst"
}

version_dir() {
  printf '%s/versions/%s' "$HERMES_TERMUX_ROOT" "$1"
}

current_version() {
  if [ -L "$HERMES_TERMUX_ROOT/current" ]; then
    basename "$(readlink "$HERMES_TERMUX_ROOT/current")"
    return 0
  fi
  return 1
}

version_present() {
  local dir
  dir="$(version_dir "$1")"
  [ -f "$dir/lib/hermes-agent/bin/hermes" ]
}

python_dns_asset_dir() {
  printf '%s/python-dns' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
}

python_dns_enabled_file() {
  printf '%s/python-dns.enabled' "$HERMES_TERMUX_ROOT"
}

python_dns_enabled() {
  [ -f "$(python_dns_enabled_file)" ]
}

python_dns_site_dir() {
  local base path
  base="$(version_dir "$1")/lib/hermes-agent/venv/lib"
  for path in "$base"/python*/site-packages; do
    if [ -d "$path" ]; then
      printf '%s\n' "$path"
      return 0
    fi
  done
  return 1
}

# Copy the opt-in Hermes Python DNS adapter into one version. dnspython lives
# under a private directory so an upstream/user-installed dns package is never
# overwritten. The module itself stays dormant unless the root marker exists.
install_python_dns_assets() {
  local ver="$1" site asset vendor
  site="$(python_dns_site_dir "$ver")" || return 1
  asset="$(python_dns_asset_dir)"
  [ -d "$asset/dns" ] && [ -f "$asset/hermes_termux_dns.py" ] || return 1
  vendor="$site/hermes_termux_dns_vendor"
  mkdir -p "$site" || return 1
  rm -rf -- "$vendor" || return 1
  mkdir -p "$vendor" || return 1
  cp -R -- "$asset/dns" "$vendor/dns" || return 1
  cp -- "$asset/hermes_termux_dns.py" "$site/hermes_termux_dns.py" || return 1
  printf 'import hermes_termux_dns\n' > "$site/hermes_termux_dns.pth" || return 1
}

latest_release_env_url() {
  printf 'https://github.com/%s/releases/latest/download/release.env' "$HERMES_TERMUX_GH_REPO"
}

release_env_url_for() {
  local ver="$1"
  case "$ver" in
    v*) ver="${ver#v}" ;;
  esac
  printf 'https://github.com/%s/releases/download/termux-v%s/release.env' "$HERMES_TERMUX_GH_REPO" "$ver"
}

release_asset_url() {
  local ver="$1" asset="$2"
  case "$ver" in
    v*) ver="${ver#v}" ;;
  esac
  printf 'https://github.com/%s/releases/download/termux-v%s/%s' "$HERMES_TERMUX_GH_REPO" "$ver" "$asset"
}

release_env_value() {
  local file="$1" key="$2"
  sed -n "s/^${key}=//p" "$file" | head -n 1
}

normalize_version() {
  local ver="$1"
  case "$ver" in
    v*) ver="${ver#v}" ;;
  esac
  [ -n "$ver" ] || die "empty version"
  case "$ver" in
    *[!0-9A-Za-z.+~-]*) die "invalid version: $1" ;;
  esac
  printf '%s' "$ver"
}

sha_is_valid() {
  local value="$1"
  [ "${#value}" -eq 64 ] || return 1
  case "$value" in
    *[!0-9a-f]*) return 1 ;;
  esac
  return 0
}

state_lock_dir() {
  printf '%s/.lock' "$HERMES_TERMUX_ROOT"
}

acquire_state_lock() {
  local dir pid
  dir="$(state_lock_dir)"
  mkdir -p "$HERMES_TERMUX_ROOT"
  if mkdir "$dir" 2>/dev/null; then
    if ! printf '%s\n' "$$" > "$dir/pid"; then
      rmdir "$dir" 2>/dev/null || true
      die "cannot write state lock: $dir"
    fi
    return 0
  fi
  pid="$(cat "$dir/pid" 2>/dev/null || true)"
  case "$pid" in
    ''|*[!0-9]*)
      die "state lock exists without a readable PID: $dir. If no hermes-t is running, remove that directory and retry."
      ;;
  esac
  if kill -0 "$pid" 2>/dev/null; then
    die "another hermes-t operation is running (pid $pid): $dir"
  fi
  die "state lock left by exited process $pid: $dir. If no hermes-t is running, remove that directory and retry."
}

release_state_lock() {
  local dir pid
  dir="$(state_lock_dir)"
  pid="$(cat "$dir/pid" 2>/dev/null || true)"
  if [ "$pid" = "$$" ]; then
    rm -rf -- "$dir" || true
  fi
}

running_hermes_pids() {
  local p pid cmd found=0
  [ -d /proc ] || return 1
  for p in /proc/[0-9]*; do
    pid="${p##*/}"
    [ "$pid" = "$$" ] && continue
    [ -r "$p/cmdline" ] || continue
    cmd="$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null || true)"
    case " $cmd " in
      *hermes-agent*|*"/bin/hermes "*)
        printf '%s\n' "$pid"
        found=1
        ;;
    esac
  done
  [ "$found" = 1 ]
}

warn_if_running_hermes() {
  local pids
  pids="$(running_hermes_pids 2>/dev/null | tr '\n' ' ' || true)"
  [ -n "${pids% }" ] || return 1
  warn "Hermes appears to be running (pid: ${pids% }); restart it after switching versions."
  return 0
}

replace_symlink_atomic() {
  local target="$1" link="$2" tmp
  tmp="$link.hermes-termux.$$"
  mkdir -p "$(dirname "$link")"
  ln -sfn "$target" "$tmp"
  if ! mv -Tf "$tmp" "$link"; then
    rm -f -- "$tmp" || true
    die "cannot replace symlink: $link"
  fi
}
