#!/usr/bin/env python3
"""Offline regression test for the Hermes Python DNS adapter."""

from __future__ import annotations

import os
import site
import socket
import struct
import subprocess
import sys
import threading
from pathlib import Path

TEST_NAME = "probe.hermes.test"
TEST_IP = "127.0.0.7"


def read_name(packet: bytes, offset: int) -> tuple[str, int]:
    labels: list[str] = []
    while True:
        length = packet[offset]
        offset += 1
        if length == 0:
            return ".".join(labels).lower(), offset
        labels.append(packet[offset : offset + length].decode("ascii"))
        offset += length


class FakeDNS(threading.Thread):
    def __init__(self) -> None:
        super().__init__(daemon=True)
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.settimeout(0.2)
        self.port = self.sock.getsockname()[1]
        self.stop = threading.Event()
        self.start()

    def run(self) -> None:
        while not self.stop.is_set():
            try:
                query, peer = self.sock.recvfrom(4096)
            except socket.timeout:
                continue
            except OSError:
                return
            try:
                self.sock.sendto(self.answer(query), peer)
            except OSError:
                return

    def answer(self, query: bytes) -> bytes:
        qname, offset = read_name(query, 12)
        qtype = struct.unpack("!H", query[offset : offset + 2])[0]
        question = query[12 : offset + 4]
        answer = b""
        rcode = 0
        if qname != TEST_NAME:
            rcode = 3
        elif qtype == 1:
            answer = (
                b"\xc0\x0c"
                + struct.pack("!HHIH", 1, 1, 30, 4)
                + socket.inet_aton(TEST_IP)
            )
        elif qtype != 28:
            rcode = 4
        header = query[:2] + struct.pack(
            "!HHHHH", 0x8180 | rcode, 1, 1 if answer else 0, 0, 0
        )
        return header + question + answer

    def close(self) -> None:
        self.stop.set()
        self.sock.close()
        self.join(timeout=2)


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("usage: python-dns.py <site-packages> <manager-root>")
    site_dir = Path(sys.argv[1])
    root = Path(sys.argv[2])
    marker = root / "python-dns.enabled"
    marker.write_text("enabled\n", encoding="utf-8")

    server = FakeDNS()
    try:
        os.environ["HERMES_TERMUX_ROOT"] = str(root)
        os.environ["HERMES_TERMUX_DNS_SERVERS"] = "127.0.0.1"
        os.environ["HERMES_TERMUX_DNS_PORT"] = str(server.port)
        os.environ.pop("HERMES_TERMUX_DNS_OFF", None)
        os.environ["PREFIX"] = str(root.parent / "empty-prefix")

        site.addsitedir(str(site_dir))
        import hermes_termux_dns as shim

        assert shim._INSTALLED, shim._ERROR
        assert shim._SERVERS[0] == "127.0.0.1"

        result = socket.getaddrinfo(TEST_NAME, 443)
        assert result[0][4][0] == TEST_IP, result
        result = socket.getaddrinfo(TEST_NAME.encode("ascii"), 443)
        assert result[0][4][0] == TEST_IP, result
        result = socket.getaddrinfo(
            TEST_NAME,
            443,
            socket.AF_UNSPEC,
            socket.SOCK_STREAM,
            0,
            socket.AI_ADDRCONFIG,
        )
        assert result[0][4][0] == TEST_IP, result
        assert socket.gethostbyname(TEST_NAME) == TEST_IP
    finally:
        server.close()

    marker.unlink()
    check = (
        "import site; "
        f"site.addsitedir({str(site_dir)!r}); "
        "import hermes_termux_dns as shim; "
        "assert not shim._INSTALLED; "
        "assert 'disabled' in (shim._ERROR or '')"
    )
    env = {k: v for k, v in os.environ.items() if k != "HERMES_TERMUX_DNS_PORT"}
    env["HERMES_TERMUX_ROOT"] = str(root)
    subprocess.run([sys.executable, "-c", check], env=env, check=True)


if __name__ == "__main__":
    main()
