#!/usr/bin/env bash
# Shared helpers for hermes-termux. Sourced by bin/hermes-t and install.sh.
set -euo pipefail

APP_NAME="hermes-termux"
APP_VERSION="$(tr -d '[:space:]' < "${ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/VERSION" 2>/dev/null || echo dev)"

: "${HERMES_TERMUX_ROOT:=$HOME/.local/share/hermes-termux}"
: "${HERMES_TERMUX_PREFIX:=${PREFIX:-/data/data/com.termux/files/usr}}"
: "${HERMES_TERMUX_BIN_DIR:=$HERMES_TERMUX_PREFIX/bin}"
: "${HERMES_TERMUX_GH_REPO:=DaFeiYu-boop/hermes-termux}"
# Number of previous versions to keep for rollback (current is always kept).
: "${HERMES_TERMUX_KEEP:=1}"

if [ -t 1 ]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YEL=$'\033[33m'
  C_BLU=$'\033[34m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
  C_RED=''; C_GRN=''; C_YEL=''; C_BLU=''; C_DIM=''; C_OFF=''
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
  printf '%s' "$1" | grep -Eq '^[0-9a-f]{64}$'
}
