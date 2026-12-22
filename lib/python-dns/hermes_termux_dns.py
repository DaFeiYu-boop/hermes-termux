"""Use a DNS resolver outside Android's broken Termux resolver path.

Some Termux installs fail every getaddrinfo() lookup (EAI_AGAIN), while direct
DNS queries still work. dnspython can replace Python's resolver with a small
explicit DNS client. This shim is opt-in: the Hermes manager creates the
``python-dns.enabled`` marker under its root when ``hermes-t dns-fix on`` is
run, and reapplies these files before switching Hermes versions.

The wrapper also covers two cases dnspython's resolver override does not:
hostnames passed as bytes (httpx/anyio) and the AI_ADDRCONFIG / AI_V4MAPPED
flags.
"""

from __future__ import annotations

import ipaddress
import os
import socket
import sys
from pathlib import Path

_FALLBACK_SERVERS = ("223.5.5.5", "119.29.29.29")
_INSTALLED = False
_SERVERS: tuple[str, ...] = ()
_ERROR: str | None = None


def _hermes_root() -> Path:
    configured = os.environ.get("HERMES_TERMUX_ROOT")
    if configured:
        return Path(configured).expanduser()
    return Path.home() / ".local" / "share" / "hermes-termux"


def _enabled() -> bool:
    return (_hermes_root() / "python-dns.enabled").is_file()


def _is_ip(value: str) -> bool:
    try:
        ipaddress.ip_address(value)
        return True
    except ValueError:
        return False


def _env_servers() -> list[str]:
    raw = os.environ.get("HERMES_TERMUX_DNS_SERVERS", "")
    return [value for value in (part.strip() for part in raw.split(",")) if value and _is_ip(value)]


def _servers_from_resolv_conf() -> list[str]:
    conf = Path(os.environ.get("PREFIX", "/data/data/com.termux/files/usr")) / "etc/resolv.conf"
    try:
        lines = conf.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return []
    out: list[str] = []
    for line in lines:
        fields = line.split("#", 1)[0].split(";", 1)[0].split()
        if len(fields) >= 2 and fields[0] == "nameserver" and _is_ip(fields[1]):
            out.append(fields[1])
    return out


def _dns_port() -> int:
    try:
        port = int(os.environ.get("HERMES_TERMUX_DNS_PORT", "53"))
    except ValueError:
        return 53
    return port if 0 < port < 65536 else 53


def _resolver_module():
    try:
        import dns.resolver

        return dns.resolver
    except ImportError:
        vendor = Path(__file__).resolve().parent / "hermes_termux_dns_vendor"
        if not vendor.is_dir():
            raise
        sys.path.insert(0, str(vendor))
        import dns.resolver

        return dns.resolver


def install() -> bool:
    """Install the resolver override when the manager marker is present."""
    global _INSTALLED, _SERVERS, _ERROR
    if _INSTALLED:
        return True
    if os.environ.get("HERMES_TERMUX_DNS_OFF") == "1":
        _ERROR = "disabled by HERMES_TERMUX_DNS_OFF"
        return False
    if not _enabled():
        _ERROR = "disabled (run: hermes-t dns-fix on)"
        return False

    try:
        resolver_module = _resolver_module()
        servers = list(
            dict.fromkeys([*_env_servers(), *_FALLBACK_SERVERS, *_servers_from_resolv_conf()])
        )
        resolver = resolver_module.Resolver(configure=False)
        resolver.nameservers = servers
        resolver.port = _dns_port()
        resolver.timeout = 3
        resolver.lifetime = 8
        resolver_module.override_system_resolver(resolver)

        # dnspython's override is string-only and rejects these two flags.
        inner_getaddrinfo = socket.getaddrinfo
        unsupported = getattr(socket, "AI_ADDRCONFIG", 0) | getattr(socket, "AI_V4MAPPED", 0)

        def getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):  # noqa: A002
            if isinstance(host, (bytes, bytearray)):
                host = bytes(host).decode("ascii")
            if unsupported:
                flags &= ~unsupported
            return inner_getaddrinfo(host, port, family, type, proto, flags)

        socket.getaddrinfo = getaddrinfo
        _SERVERS = tuple(servers)
        _ERROR = None
        _INSTALLED = True
        return True
    except Exception as exc:  # a DNS helper must never prevent Python startup
        _ERROR = f"{type(exc).__name__}: {exc}"
        return False


install()
