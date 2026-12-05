"""Which recorder we talk to: discovery, selection and re-discovery, reachability, Wake-on-LAN."""
from __future__ import annotations

import logging
from typing import TYPE_CHECKING

from fastapi import HTTPException

from ..recorder import discovery, wol
from ..recorder.client import RecorderClient

if TYPE_CHECKING:
    from ..state import Bridge

log = logging.getLogger("bdzbridge.session")


async def discover(bridge) -> list[discovery.Candidate]:
    return await discovery.discover(bridge.http, networks=bridge.settings.scan_networks)


async def set_recorder(bridge, host: str, persist: bool = True) -> RecorderClient:
    client = RecorderClient(host)
    try:
        info = await client.discover()
    except Exception as e:
        await client.close()
        raise HTTPException(400, f"no recorder answered at {host}: {e}")
    saved_udn = bridge.store.get_meta("recorder_udn")
    another = bool(saved_udn and info.udn and saved_udn != info.udn)  # a recorder that moved keeps its UDN
    old, bridge.recorder = bridge.recorder, client
    if old is not None:
        await old.close()
    if another:
        bridge.titles_cache = bridge.titles_disk = bridge.last_error = bridge.last_autorec = bridge.usb_none_since = None
        bridge.usb_titles_held = []
        bridge.store.forget_recorder()
    if persist or another:
        bridge.store.set_meta("recorder_udn", info.udn)
    if persist:
        bridge.store.set_meta("recorder_host", host)
        bridge.store.set_meta("recorder_name", info.friendly_name)
    if not bridge.settings.recorder_mac and (found := await _discover_macs(client, host)):
        bridge.store.set_meta("recorder_mac", found[0])  # for Wake-on-LAN later
        if len(found) > 1:
            bridge.store.set_meta("recorder_wireless_mac", found[1])
        else:  # a recorder replaced by a wired-only one leaves no stale address
            bridge.store.delete_meta("recorder_wireless_mac")
    return client


async def _discover_macs(client, host: str) -> list[str]:
    """The recorder hands out its own MACs, which beats hoping the OS has one in ARP: that needs the host to
    have talked to the recorder recently and to be on the same segment. It answers both the wired and the
    Wi-Fi one and does not say which is in use, so both are kept and both are woken. ARP stays as the fallback
    for a recorder too old to answer (or one that gives neither)."""
    found: list[str] = []
    try:
        async with client.lock:
            settings = await client.xsrs.private_ip()
    except Exception as e:  # any recorder that does not answer this leaves ARP to try
        log.debug("X_GetPrivateIp did not answer: %s", e)
    else:
        for key in ("macAddress", "wirelessMacAddress"):
            mac = wol.normalize_mac(settings.get(key) or "")
            if mac and mac not in ("00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff") and mac not in found:
                found.append(mac)
    if not found and (mac := await wol.mac_for(host)):
        found.append(mac)
    return found


def macs(bridge: Bridge) -> list[str]:
    """Every address to wake the recorder at: the override alone when it is set, in any shape a MAC is written in
    (macOS's `arp` drops leading zeros), else what was saved."""
    if bridge.settings.recorder_mac:
        override = wol.normalize_mac(bridge.settings.recorder_mac)
        return [override] if override else []
    saved = (bridge.store.get_meta("recorder_mac"), bridge.store.get_meta("recorder_wireless_mac"))
    return [m for m in saved if m]


def mac(bridge: Bridge) -> str | None:
    return next(iter(macs(bridge)), None)


async def reachable(bridge) -> bool:
    return bridge.recorder is not None and await wol.port_open(bridge.recorder.host, 64220)


async def wake(bridge) -> bool:
    """Wake-on-LAN, then wait for the reservation service to answer. False when it stays silent."""
    rec = bridge.require_recorder()
    if not mac(bridge):
        raise HTTPException(409, "the recorder's MAC address is not known; set BDZBRIDGE_RECORDER_MAC")
    if await wol.port_open(rec.host, 64220):
        return True
    return await wol.wake(rec.host, macs(bridge))


async def find_moved(bridge) -> bool:
    """The recorder has stopped answering where it was: a new DHCP lease may have moved it. It is looked for by its
    UDN and followed, unless the address is fixed in the settings. True when it was found somewhere else."""
    udn = bridge.store.get_meta("recorder_udn")
    if bridge.settings.recorder_host or not udn or bridge.recorder is None:
        return False
    for c in await discover(bridge):
        if c.udn == udn and c.host != bridge.recorder.host:
            log.info("recorder %s moved to %s", udn, c.host)
            await set_recorder(bridge, c.host)
            return True
    return False


async def resolve_recorder(bridge) -> None:
    """Startup: env var wins; else the saved host; if it moved, find it again by UDN."""
    if bridge.settings.recorder_host:
        try:
            await set_recorder(bridge, bridge.settings.recorder_host, persist=False)
        except HTTPException as e:
            log.warning("configured recorder unreachable: %s", e.detail)
        return
    saved_host, saved_udn = bridge.store.get_meta("recorder_host"), bridge.store.get_meta("recorder_udn")
    if saved_host:
        c = await discovery.probe(saved_host, bridge.http)
        if c and (not saved_udn or c.udn == saved_udn):
            await set_recorder(bridge, saved_host, persist=False)
            return
        log.warning("saved recorder %s not answering (or a different device); re-discovering", saved_host)
    if saved_udn:
        for c in await discover(bridge):
            if c.udn == saved_udn:
                log.info("recorder %s moved to %s", saved_udn, c.host)
                await set_recorder(bridge, c.host)
                return
    log.warning("no recorder configured; discovery endpoints are available")
