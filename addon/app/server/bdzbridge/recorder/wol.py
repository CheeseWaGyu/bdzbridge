"""Wake-on-LAN for a recorder that has dropped off the network (deep standby, after a firmware update, ...).

The recorder's MAC addresses are asked of the recorder itself (X_GetPrivateIp, wired and Wi-Fi), and the host's
ARP/neighbour table is the fallback, so nothing needs configuring; BDZBRIDGE_RECORDER_MAC overrides them.
"""
from __future__ import annotations

import asyncio
import ipaddress
import logging
import os
import re
import shutil
import socket
from collections.abc import Sequence

log = logging.getLogger("bdzbridge.wol")

_MAC = re.compile(r"\b([0-9a-f]{1,2})[:-]([0-9a-f]{1,2})[:-]([0-9a-f]{1,2})[:-]([0-9a-f]{1,2})[:-]([0-9a-f]{1,2})[:-]([0-9a-f]{1,2})\b", re.IGNORECASE)


def normalize_mac(text: str) -> str | None:
    m = _MAC.search(text)
    return ":".join(p.lower().zfill(2) for p in m.groups()) if m else None


_NOT_A_HOST = ("ff:ff:ff:ff:ff:ff", "00:00:00:00:00:00")


def mac_in_neighbour_table(text: str, host: str) -> str | None:
    """The MAC on the line of `text` (the output of arp / ip neigh) that is about `host`, or None.

    Only a line holding the host as a whole address counts: `192.0.2.6` is not `192.0.2.63`, and the help a
    command prints when it does not know a flag has example MACs that are nobody's."""
    own = re.compile(rf"(?<![\d.]){re.escape(host)}(?![\d.])")
    for line in text.splitlines():
        if own.search(line) and (mac := normalize_mac(line)) and mac not in _NOT_A_HOST:
            return mac
    return None


async def mac_for(host: str) -> str | None:
    """The MAC the OS currently has for `host` (`arp -n` on macOS, `ip neigh` on Linux, `arp -a` on Windows), or None.
    A host given by name is looked up first: the tables are by address."""
    host = await _address_of(host)
    if host is None:
        return None
    if os.name == "nt":  # Windows' arp has no -n and answers a flag it does not know with its help
        commands = [["arp", "-a", host]]
    else:
        commands = [["/usr/sbin/arp", "-n", host], ["arp", "-n", host], ["ip", "neigh", "show", host]]
    for cmd in commands:
        if not (cmd[0].startswith("/") or shutil.which(cmd[0])):
            continue
        try:
            proc = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL)
            out, _ = await asyncio.wait_for(proc.communicate(), 5)
        except (TimeoutError, OSError):
            continue
        if mac := mac_in_neighbour_table(out.decode(errors="replace"), host):
            return mac
    return None


async def _address_of(host: str) -> str | None:
    """`host` as the IPv4 address the neighbour table lists it by, or None when a name does not resolve."""
    try:
        ipaddress.IPv4Address(host)
        return host
    except ValueError:
        pass
    try:
        found = await asyncio.get_running_loop().getaddrinfo(host, None, family=socket.AF_INET)
    except OSError:
        return None
    return found[0][4][0] if found else None


def magic_packet(mac: str) -> bytes:
    raw = bytes.fromhex(mac.replace(":", "").replace("-", ""))
    if len(raw) != 6:
        raise ValueError(f"bad MAC address: {mac}")
    return b"\xff" * 6 + raw * 16


def send_magic(mac: str, broadcasts: tuple[str, ...] = ("255.255.255.255",), ports: tuple[int, ...] = (9, 7)) -> int:
    """Sends the packet for `mac` to every address and port, and says how many sends the system took. One that fails
    does not stop the rest: the one to the host itself can be refused ("Host is down" on macOS, once the host has
    left the ARP table), and the broadcasts are what wakes a recorder then."""
    pkt = magic_packet(mac)
    sent = 0
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for addr in broadcasts:
            for port in ports:
                try:
                    s.sendto(pkt, (addr, port))
                    sent += 1
                except OSError as e:
                    log.debug("magic packet to %s:%s not sent: %s", addr, port, e)
    return sent


async def port_open(host: str, port: int, timeout: float = 2.0) -> bool:
    try:
        _, w = await asyncio.wait_for(asyncio.open_connection(host, port), timeout)
    except (TimeoutError, OSError):
        return False
    w.close()
    return True


async def wake(host: str, macs: Sequence[str], port: int = 64220, wait: float = 25.0) -> bool:
    """Send magic packets, one set for each of `macs`, and wait until `port` answers.

    A recorder has a wired and a Wi-Fi MAC and does not say which one it is on, so every one is tried.

    They go to the limited broadcast, the host's own /24 broadcast, and the host itself: a directed packet
    wakes the recorder too (measured), and is the one that survives a router when the gateway still knows
    the MAC.
    """
    subnet = ".".join(host.split(".")[:3]) + ".255" if host.count(".") == 3 else "255.255.255.255"
    for mac in macs:
        send_magic(mac, ("255.255.255.255", subnet, host))
    deadline = asyncio.get_running_loop().time() + wait
    while asyncio.get_running_loop().time() < deadline:
        if await port_open(host, port):
            return True
        await asyncio.sleep(2)
    return await port_open(host, port)
