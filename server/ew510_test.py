#!/usr/bin/env python3
"""Standalone EW510 test using bdzbridge's real recorder code (read-only).
Put this file in the cloned repo's server/ directory and run:
    python3 test_recorder.py [recorder-ip]     (default 192.168.0.11)
Needs only httpx beyond the stdlib. No reservations/titles are created or deleted.
MAC addresses from X_GetPrivateIp are deliberately not printed.
"""
import asyncio, os, sys
# The recorder is a direct LAN target: never let a proxy env var reroute or break the connection.
for _k in ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "ALL_PROXY", "all_proxy", "NO_PROXY", "no_proxy"):
    os.environ.pop(_k, None)
sys.path.insert(0, ".")
from bdzbridge.recorder.client import RecorderClient

HOST = sys.argv[1] if len(sys.argv) > 1 else "192.168.0.11"

async def main():
    c = RecorderClient(HOST)
    try:
        info = await c.discover()
        print(f"discover: name={info.friendly_name} product={info.product} model={info.model} "
              f"epg_capable={info.epg_capable} stream_port={c.stream_port}")
        res = await c.xsrs.list_reservations()
        print(f"reservations: {len(res)}")
        if res:
            r = res[0]
            print(f"  newest: {r.title!r} start={r.start}")
        titles = await c.xsrs.list_titles_all()
        print(f"titles: {len(titles)}")
        if titles:
            print(f"  newest: {titles[0].title!r}")
        disk = await c.xsrs.record_destination_info("HDD")
        print(f"HDD: total={disk['total_bytes']/1e9:.1f} GB free={disk['free_bytes']/1e9:.1f} GB")
        usb = await c.xsrs.usb_disk()
        if usb is None:
            print("USB HDD: not registered / not connected")
        else:
            print(f"USB HDD: name={usb.name!r} mounted={usb.mounted} "
                  f"total={(usb.total_bytes or 0)/1e9:.1f} GB free={(usb.free_bytes or 0)/1e9:.1f} GB")
            usb_titles = await c.xsrs.list_titles_all(destination="USBHDD")
            print(f"USB titles: {len(usb_titles)}")
            if usb_titles:
                print(f"  newest: {usb_titles[0].title!r}")
        for bt in ("td", "bs", "cs"):
            try:
                services = await c.fetch_epg(bt)
            except Exception as e:
                print(f"EPG {bt}: ERROR {type(e).__name__}: {e}")
                continue
            if services is None:
                print(f"EPG {bt}: none (404/416)")
            else:
                programs = sum(len(s.programs) for s in services)
                print(f"EPG {bt}: {len(services)} services, {programs} programs")
                if services and services[0].programs:
                    p = services[0].programs[0]
                    print(f"  sample: [{services[0].name}] {p.start} {p.title!r}")
        logos = await c.fetch_logos("td")
        print(f"logos td: {len(logos) if logos else 0}")
    finally:
        await c.close()

asyncio.run(main())
