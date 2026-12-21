"""Reservations on the recorder."""
from __future__ import annotations

from datetime import datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException, Request

from ...recorder import codes
from ...recorder.epg import JST
from ...recorder.xsrs import (
    Reservation,
    XsrsError,
    build_create_elements,
    build_update_elements,
)
from ...services import usb
from ...state import Bridge
from .. import schemas as S
from ..deps import auth, bridge_of
from ..serializers import reservation_out

router = APIRouter(prefix="/api/v1", tags=["reservations"], dependencies=[Depends(auth)])


@router.get("/reservations", response_model=list[S.Reservation])
async def reservations(request: Request):
    """Every reservation on the recorder, with the programme's genres when the guide still has it.
    `muse_created` marks the ones Muse inserted through an approved proposal."""
    b = bridge_of(request)
    rec = b.require_recorder()
    try:
        async with rec.lock:
            items = await rec.xsrs.list_reservations()
    except XsrsError as e:
        # Standby refuses control SOAP (UPnP -301): a clean 502 the client can show, not a 500.
        raise HTTPException(502, e.explanation)
    # ownership is judged over the whole list, so a renumbered id is followed
    # only when its identity is unambiguous (see store/ledger.py)
    owned = b.store.muse_owned([reservation_out(r, b.store, muse_created=False).model_dump(mode="json")
                                 for r in items])
    return [reservation_out(r, b.store, muse_created=r.id in owned)
            for r in sorted(items, key=lambda r: r.start)]

def _check_weekday(repeat: str, start: datetime) -> None:
    """A weekly repeat (毎週(月) …) only makes sense on the programme's own weekday."""
    if repeat in codes.WEEKDAY_REPEAT and codes.WEEKDAY_REPEAT[start.astimezone(JST).weekday()] != repeat:
        raise HTTPException(422, f"repeat {repeat!r} does not match the programme's weekday "
                                 f"({codes.WEEKDAY_REPEAT[start.astimezone(JST).weekday()]})")


def _why_not_changing(r: Reservation, now: datetime) -> str | None:
    """Why a reservation cannot be changed now, as the app says it (`RecorderDriver.whyNot(changing:)`)."""
    if r.recording:
        return "録画中の予約は変更できません。"
    return "放送が終わった予約は変更できません。" if r.start + timedelta(seconds=r.duration_sec) <= now else None


def _elements(b: Bridge, req: S.ReservationCreate) -> tuple[str, str]:
    start, duration, title = req.start, req.duration_sec, req.title
    if req.event_id is not None:
        p = b.store.program(req.broadcasting, req.service_id, req.event_id)
        if p is None and (start is None or duration is None):
            raise HTTPException(404, "program not in the cached EPG; give start and duration_sec explicitly")
        if p is not None:
            start = start or p.start
            duration = duration or int((p.end - p.start).total_seconds())
            title = title or p.title
    if start is None or duration is None:
        raise HTTPException(422, "start and duration_sec are required without event_id")
    if start.tzinfo is None:
        start = start.replace(tzinfo=JST)
    quality = req.quality or b.settings.default_quality
    repeat = req.repeat or b.settings.default_repeat
    _check_weekday(repeat, start)
    el = build_create_elements(title=title or "録画", start=start, duration_sec=duration,
                               repeat_code=codes.REPEAT[repeat], broadcasting_type=codes.BROADCASTING[req.broadcasting],
                               service_id=req.service_id, quality_code=codes.QUALITY[quality], event_id=req.event_id,
                               destination=req.destination)
    return el, title or "録画"

@router.post("/reservations/check", response_model=S.ConflictReport)
async def reservation_check(request: Request, req: S.ReservationCreate):
    """Ask the recorder which existing reservations a new one would conflict with, without creating it."""
    b = bridge_of(request)
    rec = b.require_recorder()
    el, _ = _elements(b, req)
    await usb.require(b, req.destination)
    try:
        async with rec.lock:
            conflicts = await rec.xsrs.conflicts(el)
    except XsrsError as e:
        raise HTTPException(502, e.explanation)
    return S.ConflictReport(conflicts=[reservation_out(c, b.store) for c in conflicts], ok=not conflicts)

@router.post("/reservations", response_model=S.ReservationCreated, status_code=201)
async def reservation_create(request: Request, req: S.ReservationCreate):
    """Create a reservation. With `event_id` the recorder follows schedule changes and uses its own title; without it give `start`, `duration_sec` and `title`. Answers 409 with the conflicts unless `force` is set, and 422 when a weekly repeat names a weekday other than the programme's."""
    b = bridge_of(request)
    rec = b.require_recorder()
    el, _ = _elements(b, req)
    await usb.require(b, req.destination)
    try:
        async with rec.lock:
            conflicts = await rec.xsrs.conflicts(el)
            if conflicts and not req.force:
                raise HTTPException(409, {"message": "conflicts with existing reservations",
                                          "conflicts": [reservation_out(c, b.store).model_dump(mode="json") for c in conflicts]})
            new_id = await rec.xsrs.create_reservation(el)
            items = await rec.xsrs.list_reservations()
    except XsrsError as e:
        raise HTTPException(502, e.explanation)
    created = next((r for r in items if r.id == new_id), None)
    if created is None:
        raise HTTPException(502, f"recorder returned id {new_id} but it is not in the list")
    return S.ReservationCreated(reservation=reservation_out(created, b.store),
                                conflicts=[reservation_out(c, b.store) for c in conflicts])

@router.patch("/reservations/{reservation_id}", response_model=S.Reservation)
async def reservation_update(request: Request, reservation_id: str, req: S.ReservationUpdate):
    """Change quality or repeat (and, for time-based reservations, title, start and duration), or move it to another disk. 409 while it records, once it has ended, or when the USB disk cannot be had."""
    b = bridge_of(request)
    rec = b.require_recorder()
    try:
        async with rec.lock:
            current = next((r for r in await rec.xsrs.list_reservations() if r.id == reservation_id), None)
        if current is None:
            raise HTTPException(404, "reservation not found")
        if why := _why_not_changing(current, b.clock()):
            raise HTTPException(409, why)
        destination = req.destination or current.destination
        await usb.require(b, destination)
        quality = req.quality or codes.QUALITY_BY_CODE.get(current.quality_code, b.settings.default_quality)
        repeat = req.repeat or codes.REPEAT_BY_CODE.get(current.repeat_code, "none")
        start = req.start or current.start
        if start.tzinfo is None:
            start = start.replace(tzinfo=JST)
        _check_weekday(repeat, start)
        el = build_update_elements(reservation_id, title=req.title or current.title, start=start,
                                   duration_sec=req.duration_sec or current.duration_sec,
                                   repeat_code=codes.REPEAT[repeat], broadcasting_type=current.broadcasting_type,
                                   service_id=current.service_id, quality_code=codes.QUALITY_CODE[quality],
                                   event_id=current.event_id, destination=destination)
        async with rec.lock:
            await rec.xsrs.update_reservation(el)
            updated = next((r for r in await rec.xsrs.list_reservations() if r.id == reservation_id), None)
    except XsrsError as e:
        raise HTTPException(502, e.explanation)
    if updated is None:
        raise HTTPException(502, "reservation disappeared after update")
    return reservation_out(updated, b.store)

@router.delete("/reservations/{reservation_id}", status_code=204)
async def reservation_delete(request: Request, reservation_id: str):
    """Delete a reservation."""
    rec = bridge_of(request).require_recorder()
    try:
        async with rec.lock:
            await rec.xsrs.delete_reservation(reservation_id)
    except XsrsError as e:
        # 804 is the recorder saying it has no such reservation, which happens on its own: it renumbers the
        # ones its automatic recording made, all of them at once (docs/xsrs-api.md). The id a client is
        # holding goes stale without anything looking different, so this is a 404, not a bad gateway.
        raise HTTPException(502 if e.code not in ("701", "801", "804") else 404, e.explanation)

# --- keyword auto-reservation ---
