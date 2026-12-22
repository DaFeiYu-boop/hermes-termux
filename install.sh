#!/data/data/com.termux/files/usr/bin/bash
# hermes-termux installer.
#
#   bash install.sh                    install/update the manager and latest Hermes release
#   bash install.sh --version 1.0.7    install/update the manager and a specific Hermes release
#   bash install.sh --no-hermes        only stage the manager and hermes-t command
#   bash install.sh --ref <rev>        curl-pipe bootstrap: source branch, tag, or commit
#   bash install.sh --sha256 <digest>  curl-pipe bootstrap: verify the source tarball
#
# Native Termux only: standard aarch64 Termux, standard $PREFIX.
set -euo pipefail

REPO="${HERMES_TERMUX_GH_REPO:-DaFeiYu-boop/hermes-termux}"
SOURCE_REF="${HERMES_TERMUX_REF:-main}"
SOURCE_SHA="${HERMES_TERMUX_SHA256:-}"

# Running from a curl pipe: fetch the repository tarball, then run this file.
if [ -z "${BASH_SOURCE[0]:-}" ] || [ ! -f "${BASH_SOURCE[0]}" ]; then
  args=("$@")
  forward=()
  i=0
  while [ "$i" -lt "${#args[@]}" ]; do
    case "${args[$i]}" in
      --ref)
        i=$((i + 1))
        [ "$i" -lt "${#args[@]}" ] || { printf '[!!] --ref needs a value\n' >&2; exit 2; }
        SOURCE_REF="${args[$i]}"
        ;;
      --ref=*) SOURCE_REF="${args[$i]#*=}" ;;
      --sha256)
        i=$((i + 1))
        [ "$i" -lt "${#args[@]}" ] || { printf '[!!] --sha256 needs a value\n' >&2; exit 2; }
        SOURCE_SHA="${args[$i]}"
        ;;
      --sha256=*) SOURCE_SHA="${args[$i]#*=}" ;;
      *) forward+=("${args[$i]}") ;;
    esac
    i=$((i + 1))
  done
  case "$SOURCE_REF" in
    ''|-*|*..*|*//*|*[!0-9A-Za-z._/-]*)
      printf '[!!] invalid source ref: %s\n' "$SOURCE_REF" >&2
      exit 2
      ;;
  esac
  SOURCE_SHA="$(printf '%s' "$SOURCE_SHA" | tr 'A-F' 'a-f')"
  if [ -n "$SOURCE_SHA" ]; then
    case "$SOURCE_SHA" in *[!0-9a-f]*) printf '[!!] invalid SHA-256: %s\n' "$SOURCE_SHA" >&2; exit 2 ;; esac
    [ "${#SOURCE_SHA}" -eq 64 ] || { printf '[!!] invalid SHA-256: %s\n' "$SOURCE_SHA" >&2; exit 2; }
    command -v sha256sum >/dev/null 2>&1 || { printf '[!!] sha256sum is required to verify --sha256\n' >&2; exit 1; }
  fi
  tmp_base="${TMPDIR:-}"
  if [ -z "$tmp_base" ] || [ ! -d "$tmp_base" ]; then
    tmp_base="${PREFIX:-/data/data/com.termux/files/usr}/tmp"
  fi
  if [ ! -d "$tmp_base" ]; then
    tmp_base=/tmp
  fi
  tmp="$(mktemp -d "$tmp_base/hermes-termux.XXXXXX")"
  trap 'rm -rf -- "$tmp"' EXIT
  curl -fsSL --retry 5 --retry-all-errors \
    "https://github.com/${REPO}/archive/${SOURCE_REF}.tar.gz" \
    -o "$tmp/repo.tar.gz"
  if [ -n "$SOURCE_SHA" ]; then
    actual="$(sha256sum "$tmp/repo.tar.gz" | awk '{print $1}')"
    [ "$actual" = "$SOURCE_SHA" ] || { printf '[!!] SHA-256 mismatch for source archive\n' >&2; exit 1; }
  fi
  tar -xzf "$tmp/repo.tar.gz" -C "$tmp"
  src="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d -name 'hermes-termux-*' -print -quit)"
  [ -n "$src" ] && [ -f "$src/install.sh" ] || { printf '[!!] source archive has no installer\n' >&2; exit 1; }
  bash "$src/install.sh" ${forward[@]+"${forward[@]}"}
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
mkdir -p "$HERMES_TERMUX_ROOT"/{bin,lib,managers,versions}

INSTALL_TMP=""
cleanup_install_tmp() {
  if [ -n "${INSTALL_TMP:-}" ] && [ -e "$INSTALL_TMP" ]; then
    rm -rf -- "$INSTALL_TMP" || true
  fi
  INSTALL_TMP=""
  release_state_lock
}
trap cleanup_install_tmp EXIT

acquire_state_lock
log "Staging hermes-termux $APP_VERSION"
digest="$(cd "$ROOT_DIR" && find VERSION bin lib -type f -print0 | LC_ALL=C sort -z \
  | xargs -0 sha256sum | sha256sum | awk '{print substr($1, 1, 12)}')"
[ -n "$digest" ] || die "cannot compute manager digest"
manager_id="$(printf '%s' "$APP_VERSION" | tr -cd '0-9A-Za-z._-')-$digest"
manager_dir="$HERMES_TERMUX_ROOT/managers/$manager_id"
INSTALL_TMP="$(mktemp -d "$HERMES_TERMUX_ROOT/.tmp-install.XXXXXX")"
mkdir -p "$INSTALL_TMP/release/lib" "$INSTALL_TMP/release/bin"
cp -R "$ROOT_DIR/lib/." "$INSTALL_TMP/release/lib/"
cp "$ROOT_DIR/bin/hermes-t" "$INSTALL_TMP/release/bin/hermes-t"
cp "$ROOT_DIR/VERSION" "$INSTALL_TMP/release/VERSION"
chmod +x "$INSTALL_TMP/release/bin/hermes-t"
if [ -d "$manager_dir" ]; then
  rm -rf -- "$INSTALL_TMP/release"
else
  mv "$INSTALL_TMP/release" "$manager_dir"
fi
replace_symlink_atomic "$manager_dir" "$HERMES_TERMUX_ROOT/managers/current"
replace_symlink_atomic "../managers/current/bin/hermes-t" "$HERMES_TERMUX_ROOT/bin/hermes-t"
replace_symlink_atomic "../managers/current/lib/common.sh" "$HERMES_TERMUX_ROOT/lib/common.sh"
replace_symlink_atomic "managers/current/VERSION" "$HERMES_TERMUX_ROOT/VERSION"
rm -rf -- "$INSTALL_TMP"
INSTALL_TMP=""
release_state_lock

link="$HERMES_TERMUX_BIN_DIR/hermes-t"
mkdir -p "$HERMES_TERMUX_BIN_DIR"
if [ -e "$link" ] && [ ! -L "$link" ]; then
  warn "$link exists and is not a symlink; leaving it alone"
else
  replace_symlink_atomic "$HERMES_TERMUX_ROOT/bin/hermes-t" "$link"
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
