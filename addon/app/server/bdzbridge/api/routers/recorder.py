"""Recorder selection, status, power, defaults, EPG refresh."""
from __future__ import annotations

import asyncio
import logging

from fastapi import APIRouter, Depends, HTTPException, Request

from ...recorder import codes
from ...services import epg as epg_service
from ...services import session, usb
from ...state import Bridge
from .. import schemas as S
from ..deps import auth, bridge_of
from ..serializers import usb_out

log = logging.getLogger("bdzbridge")
router = APIRouter(prefix="/api/v1", tags=["recorder"], dependencies=[Depends(auth)])


@router.get("/recorders/discover", response_model=list[S.RecorderCandidate])
async def recorders_discover(request: Request):
    """Sony recorders answering on the LAN (SSDP, then a port scan of the local /24)."""
    b = bridge_of(request)
    return [S.RecorderCandidate(**c.__dict__, selected=bool(b.recorder and b.recorder.host == c.host))
            for c in await session.discover(b)]

@router.put("/recorder", response_model=S.RecorderStatus)
async def recorder_select(request: Request, req: S.RecorderSelect):
    """Use this recorder from now on; the choice is saved and the guide is refreshed in the background."""
    b = bridge_of(request)
    if b.settings.recorder_host and req.host != b.settings.recorder_host:
        # A pinned recorder (the HA add-on sets one) must not be repointable through the API:
        # otherwise a token holder could make the server connect to arbitrary LAN hosts.
        raise HTTPException(403, "recorder host is pinned by configuration")
    await session.set_recorder(b, req.host)
    asyncio.get_running_loop().create_task(_safe_refresh(b))
    return await recorder_status(request)

async def _safe_refresh(b: Bridge) -> None:
    try:
        await epg_service.refresh_epg(b)
    except Exception as e:
        log.warning("EPG refresh after selecting recorder failed: %s", e)

# Each status SOAP gets its own short budget: in standby the recorder can take the client's full
# 30s to refuse, and three of those in series outlasted HA's REST polling timeout.
_STATUS_SOAP_TIMEOUT = 6.0


@router.get("/recorder", response_model=S.RecorderStatus)
async def recorder_status(request: Request):
    """The selected recorder: model, power and playback state, HDD space, guide cache summary. `reachable` is false while it is off the network."""
    b = bridge_of(request)
    if b.status_task is not None and not b.status_task.done():
        return await asyncio.shield(b.status_task)
    task = asyncio.ensure_future(_recorder_status(b))
    b.status_task = task
    try:
        return await asyncio.shield(task)
    finally:
        if b.status_task is task and task.done():
            b.status_task = None


async def _recorder_status(b: Bridge) -> S.RecorderStatus:
    epg = b.store.summary()
    epg["last_error"] = b.last_error
    if b.recorder is None:
        return S.RecorderStatus(configured=False, host=b.store.get_meta("recorder_host"), epg=epg)
    reachable = await session.reachable(b)
    if not reachable:
        return S.RecorderStatus(configured=True, host=b.recorder.host, reachable=False, mac=session.mac(b), epg=epg,
                                friendly_name=b.store.get_meta("recorder_name"), udn=b.store.get_meta("recorder_udn"),
                                usb=usb_out(usb.known(b), False))
    info = b.recorder.info or await b.recorder.discover()
    fw = power = play = storage = None
    if b.firmware_cache and b.firmware_cache[0] == b.recorder.host:
        fw = b.firmware_cache[1]
    try:
        async with b.recorder.lock:
            st = await asyncio.wait_for(b.recorder.xsrs.play_status(), _STATUS_SOAP_TIMEOUT)
            if fw is None:
                fw = await asyncio.wait_for(b.recorder.xsrs.firmware_version(), _STATUS_SOAP_TIMEOUT)
                b.firmware_cache = (b.recorder.host, fw)
            try:
                storage = S.Storage(**await asyncio.wait_for(usb.internal_storage(b.recorder),
                                                             _STATUS_SOAP_TIMEOUT))
            except Exception as e:  # not every model has the DLNA record-destination extension
                log.debug("no capacity info: %s", e)
        power, play = st.get("powerstatus"), st.get("playstatus")
    except Exception as e:
        log.warning("status query failed: %s", e)
    try:
        disk, answered = await asyncio.wait_for(usb.read(b), _STATUS_SOAP_TIMEOUT)
    except Exception as e:
        log.warning("usb status query failed: %s", e)
        disk, answered = usb.known(b), False
    return S.RecorderStatus(configured=True, host=info.host, friendly_name=info.friendly_name, model=info.model,
                            product=info.product, epg_capable=info.epg_capable, udn=info.udn, firmware=fw, storage=storage,
                            usb=usb_out(disk, answered),
                            power=power, play=play, epg=epg, reachable=True, mac=session.mac(b))

@router.post("/recorder/wake", response_model=S.WakeResult)
async def recorder_wake(request: Request):
    """Wake-on-LAN for a recorder that has dropped off the network."""
    b = bridge_of(request)
    return {"awake": await session.wake(b), "mac": session.mac(b)}

@router.post("/recorder/power", response_model=S.PowerResult)
async def recorder_power(request: Request):
    """Switch the recorder fully on (Wake-on-LAN first when it does not answer)."""
    b = bridge_of(request)
    rec = b.require_recorder()
    if session.mac(b) and not await session.reachable(b) and not await session.wake(b):
        raise HTTPException(503, "the recorder does not answer, even after Wake-on-LAN")
    async with rec.lock:
        return {"power": await rec.xsrs.power_on()}

@router.get("/defaults", response_model=S.Defaults)
async def defaults(request: Request):
    """Default quality and repeat plus the label tables the web app uses (qualities, repeats, broadcasting types, genres)."""
    s = bridge_of(request).settings
    return S.Defaults(quality=s.default_quality, repeat=s.default_repeat, qualities={k: codes.QUALITY_LABEL[k] for k in codes.QUALITY},
                      repeats=codes.REPEAT_LABEL, broadcastings=codes.BROADCASTING_LABEL, genres=codes.GENRE_LABEL,
                      sub_genres=codes.GENRE_LABEL2)

@router.post("/epg/refresh", response_model=dict)
async def epg_refresh(request: Request):
    """Re-download the guide from the recorder now; the auto-reservation rules and the monitor run afterwards. A recorder that has left the network is woken first when its MAC is known, and 503 means it did not answer even then."""
    return await epg_service.refresh_epg(bridge_of(request))
