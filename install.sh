#!/data/data/com.termux/files/usr/bin/bash
# hermes-termux installer.
#
#   bash install.sh                 install/update the manager and latest Hermes release
#   bash install.sh --version 1.0.7 install/update the manager and a specific Hermes release
#   bash install.sh --no-hermes     only stage the manager and hermes-t command
#
# Native Termux only: standard aarch64 Termux, standard $PREFIX.
set -euo pipefail

# Running from a curl pipe: fetch the repository tarball, then run this file.
if [ -z "${BASH_SOURCE[0]:-}" ] || [ ! -f "${BASH_SOURCE[0]}" ]; then
  tmp="$(mktemp -d "${TMPDIR:-${PREFIX:-/data/data/com.termux/files/usr}/tmp}/hermes-termux.XXXXXX")"
  trap 'rm -rf -- "$tmp"' EXIT
  curl -fsSL --retry 5 --retry-all-errors \
    https://github.com/DaFeiYu-boop/hermes-termux/archive/refs/heads/main.tar.gz \
    -o "$tmp/repo.tar.gz"
  tar -xzf "$tmp/repo.tar.gz" -C "$tmp"
  bash "$tmp/hermes-termux-main/install.sh" "$@"
  exit $?
fi

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
ROOT_DIR="$(cd "$(dirname "$SELF")" && pwd)"
export ROOT_DIR
# shellcheck source=lib/common.sh
. "$ROOT_DIR/lib/common.sh"

WANT=""
NO_HERMES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --version) WANT="${2:?--version needs a value}"; shift 2 ;;
    --version=*) WANT="${1#*=}"; shift ;;
    --no-hermes) NO_HERMES=1; shift ;;
    -y|--yes) shift ;;
    -h|--help) sed -n '4,8p' "$SELF" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option: $1" ;;
    *) [ -z "$WANT" ] || die "only one version can be given"; WANT="$1"; shift ;;
  esac
done

require_standard_termux
mkdir -p "$HERMES_TERMUX_ROOT"/{bin,lib,versions}
log "Staging hermes-termux $APP_VERSION"
cp -R "$ROOT_DIR/lib/." "$HERMES_TERMUX_ROOT/lib/"
cp "$ROOT_DIR/bin/hermes-t" "$HERMES_TERMUX_ROOT/bin/hermes-t"
cp "$ROOT_DIR/VERSION" "$HERMES_TERMUX_ROOT/VERSION"
chmod +x "$HERMES_TERMUX_ROOT/bin/hermes-t"

link="$HERMES_TERMUX_BIN_DIR/hermes-t"
mkdir -p "$HERMES_TERMUX_BIN_DIR"
if [ -e "$link" ] && [ ! -L "$link" ]; then
  warn "$link exists and is not a symlink; leaving it alone"
else
  ln -sfn "$HERMES_TERMUX_ROOT/bin/hermes-t" "$link"
  ok "hermes-t -> $HERMES_TERMUX_ROOT/bin/hermes-t"
fi

if [ "$NO_HERMES" = "1" ]; then
  ok "manager staged; run: hermes-t update"
  exit 0
fi

if [ -n "$WANT" ]; then
  "$HERMES_TERMUX_ROOT/bin/hermes-t" update "$WANT"
else
  "$HERMES_TERMUX_ROOT/bin/hermes-t" update
fi

printf '\nNext:\n'
printf '  hermes setup\n'
printf '  hermes\n'
