#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/hermes-dns-test.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

export HERMES_TERMUX_ROOT="$WORK/root"
export HERMES_TERMUX_PREFIX="$WORK/prefix"
export HERMES_TERMUX_BIN_DIR="$HERMES_TERMUX_PREFIX/bin"
export HERMES_TERMUX_SKIP_PLATFORM_CHECK=1
export PREFIX="$HERMES_TERMUX_PREFIX"
unset HERMES_TERMUX_DNS_OFF HERMES_TERMUX_DNS_SERVERS HERMES_TERMUX_DNS_PORT || true

mkdir -p "$HERMES_TERMUX_ROOT/versions/1.0.0/lib/hermes-agent/venv/lib/python3.12/site-packages"
mkdir -p "$HERMES_TERMUX_PREFIX"
. "$REPO_ROOT/lib/common.sh"

site="$(python_dns_site_dir 1.0.0)"
install_python_dns_assets 1.0.0
[ -f "$site/hermes_termux_dns.pth" ] || die 'DNS .pth was not installed'
[ -f "$site/hermes_termux_dns.py" ] || die 'DNS module was not installed'
[ -f "$site/hermes_termux_dns_vendor/dns/resolver.py" ] || die 'vendored dnspython is missing'

python_bin="${PYTHON:-python3}"
"$python_bin" "$REPO_ROOT/tests/python-dns.py" "$site" "$HERMES_TERMUX_ROOT"

printf 'All Python DNS tests passed.\n'
