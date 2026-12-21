"""Television reservation proposals: tv_create / tv_update / tv_delete.

The television half of ``proposals.py``, under the same rules and machinery:
the proposal token creates, the Ingress session approves with CSRF + payload
hash, and by the owner's decision (2026-12-21) update/delete may target only
reservations Muse itself inserted through an approved tv_create, as recorded
in the store's TV ledger (``store/tv_ledger.py``); everything else on the
television is view-only, recordings included (no recording write exists).

Differences from the recorder, each measured upstream or on the KJ set:

- A create is addSchedule 1.1 with the programme id, or 1.0 by its times when
  there is no event_id; 1.2 is only the repeat change of a held row, never a
  create. No quality is ever sent (upstream never sent one; the television
  records in DR), so asking for a quality other than DR is refused with 422
  when the proposal is made, for create and update alike, rather than being
  silently dropped. Quality "DR" is accepted as already satisfied.
- The channel uri comes from the television's own station list, as upstream
  takes it; the recorder's guide store has no onid/tsid to build one from.
  tv_create is terrestrial only (the contract names a service_id, no
  broadcasting), validated against the recorder's terrestrial EPG cache when
  the programme is in it -- a mismatch or a cache miss warns, it does not
  refuse, because the cache may simply be stale or empty.
- A repeat a television is not sent (weekly code on another weekday,
  weekday-bearing repeat before 04:00, ...) is refused with 422 at proposal
  time, as upstream never sends one.
- tv_update/tv_delete proposal creation refuses cleanly when the television
  cannot be asked (409 unregistered, 502 unreachable): ownership cannot be
  verified, so no proposal is made. A tv_create proposal is still made then,
  with conflict_report ok=null, like a recorder proposal in standby; approval
  rechecks everything and likewise stays pending (409/502, attempt recorded)
  while the television is unregistered, in standby, or unreachable.
- Duplicate guard: an approval that finds a matching reservation already on
  the television does not adopt it (it may be the owner's) and does not add a
  second; it stays pending with the duplicate named. The one exception is a
  retry of an approval whose own add may already have arrived (transport
  failure, or accepted but not yet listed): the attempt is recorded before
  the add is sent, with the ids that already matched, so a matching row that
  was not there before that attempt is recognised as this proposal's own and
  adopted into the ledger instead of being created twice. A by-times create
  whose outcome is unknown is never resent; a programme create may be, the
  television itself answering 41222 to the same programme twice.
"""
from __future__ import annotations

from datetime import datetime, timedelta
from pathlib import Path

from fastapi import HTTPException, Request

from ...recorder.epg import JST
from ...state import Bridge
from ...tv.client import (
    REPEAT_BY_TV_CODE,
    TVError,
    TVNotRegistered,
    TVRpcError,
    asking_body,
    creating_body,
    tv_repeat_type,
)
from ...tv.models import TVReservation
from ...tv.service import TVService
from .. import schemas as S

NOT_OWN_TV = ("television reservation was not created by Muse; only reservations Muse itself "
              "inserted can be proposed for update or delete, all others are view-only")
QUALITY_UNSUPPORTED = ("the television records in DR and a quality change cannot be sent to it; "
                       "only quality DR (or none) can be proposed")


def tv_service(request: Request, b: Bridge) -> TVService:
    """The one TV service: the instance create_app wired (app.state.tv), else one
    a test hung on the bridge, else built beside the database and cached --
    the tv router's own fallback, so both routers share the credential file."""
    service = getattr(request.app.state, "tv", None) or getattr(b, "tv", None)
    if service is None:
        data_dir = Path(b.settings.db_path).parent if b.settings.db_path != ":memory:" else Path("data")
        service = TVService(data_dir=data_dir)
        request.app.state.tv = service
    return service


def _status(error: TVError) -> int:
    return 409 if isinstance(error, TVNotRegistered) else 502


def _dict(row: TVReservation, muse_created: bool = False) -> dict:
    out = row.model_dump(mode="json")
    out["muse_created"] = muse_created
    return out


def _dicts(b: Bridge, rows: list[TVReservation], tv_registration_id: str | None,
           judged_over: list[TVReservation] | None = None) -> list[dict]:
    owned = b.store.muse_tv_owned(
        [_dict(r) for r in (judged_over if judged_over is not None else rows)], tv_registration_id)
    return [_dict(r, muse_created=r.id in owned) for r in rows]


def _quality_or_refuse(quality: str | None) -> None:
    if quality is not None and quality != "DR":
        raise HTTPException(422, QUALITY_UNSUPPORTED)


def _repeat_code_or_refuse(repeat: str, start: datetime) -> str:
    code = tv_repeat_type(repeat, start)
    if code is None:
        raise HTTPException(422, f"repeat {repeat!r} cannot be sent to the television "
                                 "for a programme starting then")
    return code


def _why_not_changing(row: TVReservation, now: datetime) -> str | None:
    if row.type != "recording":
        return "録画予約ではないため変更できません。"
    if row.recording_status not in (None, "notStarted") and row.start <= now < row.end:
        return "録画中の予約は変更できません。"
    if (row.repeat_type or "1") == "1" and row.end <= now:
        return "放送が終わった予約は変更できません。"
    return None


def _matches(rows: list[TVReservation], payload: dict) -> list[TVReservation]:
    """Rows that already hold what a tv_create asks for: same service, and the
    same programme id, or (a by-times row, or a by-times request) the same
    start and length on that service. Title and repeat are not judged: the
    television lists a reservation under its own title, and a repeat beside a
    single reservation of the programme is still that programme held."""
    start = datetime.fromisoformat(payload["start"])
    found = []
    for row in rows:
        if row.type != "recording" or row.service_id != payload["service_id"]:
            continue
        if payload.get("event_id") is not None and row.event_id is not None:
            if row.event_id == str(payload["event_id"]):
                found.append(row)
        elif row.start == start and row.duration_sec == payload["duration_sec"]:
            found.append(row)
    return found


# --- proposal creation ---------------------------------------------------------

async def propose_tv_create(request: Request, b: Bridge, req: S.TvCreateProposal, payload_hash) -> dict:
    _quality_or_refuse(req.quality)
    start = req.start if req.start.tzinfo else req.start.replace(tzinfo=JST)
    start = start.astimezone(JST)
    if start + timedelta(seconds=req.duration_sec) <= b.clock():
        raise HTTPException(422, "the programme has already ended")
    repeat = req.repeat or "none"
    repeat_code = _repeat_code_or_refuse(repeat, start)

    warnings: list[str] = []
    service = tv_service(request, b)
    registration_id = service.registration_id
    title = req.title
    channel = next((c for c in b.store.channels("td", include_hidden=True)
                    if c["service_id"] == req.service_id), None)
    service_name = channel["name"] if channel else None
    if req.event_id is not None:
        program = b.store.program("td", req.service_id, req.event_id)
        if program is None:
            warnings.append("レコーダーの番組表でこの番組を確認できませんでした。")
        else:
            title = title or program.title
            service_name = service_name or program.service_name or None
            if program.start != start or int((program.end - program.start).total_seconds()) != req.duration_sec:
                warnings.append("レコーダーの番組表の放送時刻と、提案の開始時刻・長さが異なります。")
    payload = {"target": "tv", "broadcasting": "td", "service_id": req.service_id,
               "event_id": req.event_id, "start": start.isoformat(),
               "duration_sec": req.duration_sec, "title": title or "録画",
               "service_name": service_name, "repeat": repeat, "quality": "DR"}

    report: dict
    try:
        async with service.session() as client:
            registration_id = service.registration_id
            uri = await client.station_uri(req.service_id)
            if uri is None:
                raise HTTPException(422, "the television's channel list has no such terrestrial station")
            rows = (await client.reservations()).items
            if _matches(rows, payload):
                warnings.append("同じ番組の予約がすでにテレビにあります。"
                                "重複のため、承認しても実行されません。")
            conflicts = await client.conflicts(
                asking_body(uri, payload["title"], start, req.duration_sec, repeat_code))
            report = {"ok": not conflicts,
                      "conflicts": _dicts(b, conflicts, registration_id, rows), "error": None}
    except HTTPException:
        raise
    except TVError as e:
        # unregistered / standby / unreachable: the proposal is still made and
        # the check is redone at approval, as with the recorder in standby
        report = {"ok": None, "conflicts": [], "error": e.explanation}
    return b.store.create_proposal("tv_create", payload, payload_hash("tv_create", payload, None),
                                   report, None, warnings, b.clock(),
                                   tv_registration_id=registration_id)


async def propose_tv_change(request: Request, b: Bridge, kind: str,
                            req: S.TvUpdateProposal | S.TvDeleteProposal, payload_hash) -> dict:
    if kind == "tv_update":
        _quality_or_refuse(req.quality)
    try:
        service = tv_service(request, b)
        async with service.session() as client:
            rows = (await client.reservations()).items
            registration_id = service.registration_id
    except TVError as e:
        # ownership cannot be verified without the television's list, so no
        # proposal is made at all (documented in the module docstring)
        raise HTTPException(_status(e), e.explanation) from None
    same_id = [r for r in rows if r.id == req.reservation_id]
    if not same_id:
        raise HTTPException(404, "television reservation not found")
    if len(same_id) > 1:
        raise HTTPException(409, "the television lists this reservation id more than once; refusing")
    row = same_id[0]
    if row.id not in b.store.muse_tv_owned([_dict(r) for r in rows], registration_id):
        raise HTTPException(403, NOT_OWN_TV)
    if why := _why_not_changing(row, b.clock()):
        raise HTTPException(409, why)
    snapshot = _dict(row, muse_created=True)
    payload = {"target": "tv", "reservation_id": row.id, "title": row.title,
               "start": snapshot["start"], "duration_sec": row.duration_sec,
               "service_name": row.channel_name,
               "repeat": REPEAT_BY_TV_CODE.get(row.repeat_type or "1", row.repeat_type),
               "quality": row.quality}
    if kind == "tv_update":
        if req.repeat is not None:
            _repeat_code_or_refuse(req.repeat, row.start)
            payload["repeat"] = req.repeat
        if req.quality is not None:
            if row.quality not in (None, "DR"):
                raise HTTPException(422, QUALITY_UNSUPPORTED)
            payload["quality"] = req.quality
        payload["changes"] = {"repeat": req.repeat, "quality": req.quality}
    return b.store.create_proposal(kind, payload, payload_hash(kind, payload, snapshot),
                                   None, snapshot, [], b.clock(),
                                   tv_registration_id=registration_id)


# --- approval execution ----------------------------------------------------------

_KEEP = object()


def _fail(b: Bridge, row: dict, status: int, message: str, *, report: dict | None = None,
          changed: list[str] | None = None, marker=_KEEP):
    """Record why an approval attempt did not execute (the proposal stays
    pending; the caller releases the claim) and raise it as the answer. The
    tv_create attempt marker is kept unless explicitly replaced or cleared."""
    result: dict = {"error": message}
    if changed:
        result["changed"] = changed
    if marker is _KEEP:
        marker = (row.get("result") or {}).get("tv_create_attempt")
    if marker:
        result["tv_create_attempt"] = marker
    if (row.get("result") or {}).get("tv_delete_attempt"):
        result["tv_delete_attempt"] = True
    b.store.note_proposal_attempt(row["id"], report, result)
    raise HTTPException(status, message)


def _adopt(b: Bridge, row: dict, created: TVReservation) -> dict:
    """Ledger first, as with the recorder: Muse inserted this reservation even
    if recording the decision afterwards were to fail."""
    out = _dict(created, muse_created=True)
    registration_id = row.get("tv_registration_id")
    if registration_id is None:
        raise RuntimeError("television proposal has no registration binding")
    b.store.muse_tv_ledger_add(out, row["id"], b.clock(), registration_id)
    return {"reservation": out}


async def execute_tv_create(request: Request, b: Bridge, row: dict) -> dict:
    payload = row["payload"]
    start = datetime.fromisoformat(payload["start"])
    repeat_code = tv_repeat_type(payload.get("repeat") or "none", start)
    if repeat_code is None:
        _fail(b, row, 409, "the proposed repeat cannot be sent to the television")
    marker = (row.get("result") or {}).get("tv_create_attempt")
    resent = marker is not None     # an earlier approval's add may already have arrived
    try:
        service = tv_service(request, b)
        async with service.session() as client:
            registration_id = service.registration_id
            expected_registration_id = row.get("tv_registration_id")
            if expected_registration_id is not None and expected_registration_id != registration_id:
                _fail(b, row, 409, "the television registration changed since this proposal was made")
            if expected_registration_id is None:
                if marker is not None:
                    _fail(b, row, 409, "an older television create attempt has no device binding; "
                                       "make a fresh proposal")
                if registration_id is None:
                    _fail(b, row, 409, "the television registration could not be identified")
                b.store.bind_tv_proposal(row["id"], registration_id)
                row["tv_registration_id"] = registration_id
            uri = await client.station_uri(payload["service_id"])
            if uri is None:
                _fail(b, row, 409, "the television's channel list has no such terrestrial station; "
                                   "the proposal stays pending until it expires")
            rows = (await client.reservations()).items
            matches = _matches(rows, payload)
            pre_existing: list[str] = []
            if marker:
                pre_existing = list(marker.get("pre_existing_ids") or [])
                new = [m for m in matches if m.id not in pre_existing]
                if len(new) == 1:
                    return _adopt(b, row, new[0])
                if len(new) > 1:
                    _fail(b, row, 409, "more than one matching reservation appeared on the "
                                       "television; refusing to guess which this proposal made")
                if payload.get("event_id") is None:
                    _fail(b, row, 409, "a previous approval may already have sent this by-times "
                                       "reservation and it is not listed; not sending it again")
                # a programme create may be resent: the television answers 41222
                # to the same programme twice, so it cannot be made twice
            elif matches:
                report = {"ok": False,
                          "conflicts": _dicts(b, matches, registration_id, rows), "error": None}
                _fail(b, row, 409, "the television already holds a reservation for this programme; "
                                   "it was not made by this proposal, so it is not adopted",
                      report=report)
            conflicts = await client.conflicts(
                asking_body(uri, payload["title"], start, payload["duration_sec"], repeat_code))
            if conflicts:
                report = {"ok": False,
                          "conflicts": _dicts(b, conflicts, registration_id, rows), "error": None}
                _fail(b, row, 409, "conflicts with existing television reservations; "
                                   "the proposal stays pending until it no longer conflicts",
                      report=report)
            # record the attempt before sending, so a retry can tell this
            # proposal's own row from one that was already there
            marker = {"pre_existing_ids": pre_existing, "outcome": "sent"}
            b.store.note_proposal_attempt(
                row["id"], {"ok": True, "conflicts": [], "error": None},
                {"tv_create_attempt": marker})
            row["result"] = {"tv_create_attempt": marker}
            body, version = creating_body(uri, payload["title"], start, payload["duration_sec"],
                                          repeat_code, payload.get("event_id"))
            try:
                await client.add_schedule(body, version)
            except TVRpcError as e:
                if e.code in (12, 14) and version == "1.1":
                    # an older set without the programme-following version: by
                    # its times in 1.0, as upstream sends such a television
                    body, _ = creating_body(uri, payload["title"], start, payload["duration_sec"],
                                            repeat_code, None)
                    await client.add_schedule(body, "1.0")
                elif e.code == 41222 and resent:
                    # only a resend's 41222 may be this proposal's own earlier
                    # add answering; a first attempt's is somebody else's row
                    rows = (await client.reservations()).items
                    new = [m for m in _matches(rows, payload) if m.id not in pre_existing]
                    if len(new) == 1:
                        return _adopt(b, row, new[0])
                    _fail(b, row, 409, "the television says this programme is already reserved, "
                                       "but the reservation cannot be identified in its list")
                else:
                    # a definite refusal: nothing was made, so the marker goes
                    # and a later approval starts clean
                    _fail(b, row, 409 if e.code == 41222 else 502, e.explanation, marker=None)
            rows = (await client.reservations()).items
            new = [m for m in _matches(rows, payload) if m.id not in pre_existing]
            if len(new) == 1:
                return _adopt(b, row, new[0])
            if len(new) > 1:
                _fail(b, row, 409, "more than one matching reservation appeared on the "
                                   "television; refusing to guess which this proposal made")
            _fail(b, row, 502, "the television accepted the reservation but it is not in its "
                               "list yet; approving again will look for it before sending anything")
    except HTTPException:
        raise
    except TVError as e:
        _fail(b, row, _status(e), e.explanation)


async def execute_tv_change(request: Request, b: Bridge, row: dict) -> dict:
    payload, snapshot = row["payload"], row["target_snapshot"] or {}
    kind = row["kind"]
    changes = payload.get("changes") or {}
    requested_code = None
    try:
        service = tv_service(request, b)
        async with service.session() as client:
            registration_id = service.registration_id
            if row.get("tv_registration_id") is None \
                    or row["tv_registration_id"] != registration_id:
                _fail(b, row, 409, "the television registration changed since this proposal was made; "
                                   "make a fresh proposal")
            rows = (await client.reservations()).items
            same_id = [r for r in rows if r.id == payload["reservation_id"]]
            if not same_id:
                if kind == "tv_delete" and (row.get("result") or {}).get("tv_delete_attempt") \
                        and (entry := b.store.muse_tv_ledger_entry(payload["reservation_id"])) is not None \
                        and entry["tv_registration_id"] == registration_id:
                    # an earlier approval's delete arrived but its answer was
                    # lost; the row is gone and it was Muse's own, so this
                    # proposal is what removed it
                    b.store.muse_tv_ledger_remove(payload["reservation_id"], registration_id)
                    return {"deleted": {**snapshot, "muse_created": True}}
                _fail(b, row, 409, "television reservation no longer exists; "
                                   "the proposal stays pending until it expires")
            if len(same_id) > 1:
                _fail(b, row, 409, "the television lists this reservation id more than once; refusing")
            current = same_id[0]
            if changes.get("repeat") is not None:
                requested_code = tv_repeat_type(changes["repeat"], current.start)
                if requested_code is None:
                    _fail(b, row, 409, "the proposed repeat cannot be sent to the television")
            now_out = _dict(current, muse_created=True)
            changed = []
            for key in ("id", "type", "uri", "title", "channel_name", "broadcasting", "service_id",
                        "start", "start_date_time_raw", "duration_sec", "repeat_type", "quality",
                        "event_id", "listed_by_times"):
                if now_out.get(key) == snapshot.get(key):
                    continue
                # a repeat already changed to the requested one is this
                # proposal's own earlier approval landing, not a changed target
                if key == "repeat_type" and requested_code is not None \
                        and now_out.get(key) == requested_code:
                    continue
                changed.append(key)
            if changed:
                _fail(b, row, 409, f"television reservation changed since the proposal "
                                   f"({', '.join(changed)}); ask for a fresh proposal",
                      changed=changed)
            entry = b.store.muse_tv_owned(
                [_dict(r) for r in rows], registration_id).get(current.id)
            if entry is None:
                _fail(b, row, 403, NOT_OWN_TV + "; the proposal stays pending until it expires")
            if why := _why_not_changing(current, b.clock()):
                _fail(b, row, 409, why)
            if kind == "tv_delete":
                deleted = _dict(current, muse_created=True)
                # recorded before sending, so a lost answer is recognised on
                # the next approval instead of reading as a vanished target
                b.store.note_proposal_attempt(row["id"], None, {"tv_delete_attempt": True})
                row["result"] = {"tv_delete_attempt": True}
                try:
                    await client.delete_schedule(current)
                except TVRpcError as e:
                    if e.code == 41200:
                        _fail(b, row, 409, "the television no longer has this reservation; "
                                           "the proposal stays pending until it expires")
                    raise
                try:
                    after = (await client.reservations()).items
                except TVError:
                    after = []      # the delete was confirmed; verification is best-effort
                if any(r.id == current.id and r.uri == current.uri
                       and r.event_id == current.event_id for r in after):
                    _fail(b, row, 409, "the television accepted the delete but still lists "
                                       "the reservation; the proposal stays pending")
                b.store.muse_tv_ledger_remove(entry["reservation_id"], registration_id)
                return {"deleted": deleted}
            # tv_update: only the repeat can move; quality DR is already satisfied
            if changes.get("quality") is not None and current.quality not in (None, "DR"):
                _fail(b, row, 409, QUALITY_UNSUPPORTED)
            final = current
            if requested_code is not None and requested_code != (current.repeat_type or "1"):
                try:
                    await client.change_repeat(current, requested_code)
                except TVRpcError as e:
                    if e.code == 41200:
                        _fail(b, row, 409, "the television no longer has this reservation; "
                                           "the proposal stays pending until it expires")
                    raise
                after = [r for r in (await client.reservations()).items if r.id == current.id]
                if len(after) != 1:
                    _fail(b, row, 502, "television reservation could not be read back after the change")
                final = after[0]
                if (final.repeat_type or "1") != requested_code:
                    _fail(b, row, 502, "the television did not apply the repeat change")
            out = _dict(final, muse_created=True)
            b.store.muse_tv_ledger_refresh(entry["reservation_id"], out, b.clock(), registration_id)
            return {"reservation": out}
    except HTTPException:
        raise
    except TVError as e:
        _fail(b, row, _status(e), e.explanation)
