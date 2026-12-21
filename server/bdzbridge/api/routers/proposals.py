"""Reservation proposals: a token holder proposes, the owner approves in the PWA (Ingress session).

Three-token separation: the proposal token creates proposals and reads their status but can never
execute one; approval/rejection require a Home Assistant Ingress session plus CSRF token and the
proposal's payload hash, and any bearer token presented there is refused. By the owner's decision
(2026-12-21) update and delete proposals may target only reservations Muse itself inserted
through an approved create, as recorded in the store's ledger; all others are view-only to Muse.
Ownership is checked when the proposal is created and again when it is approved, so a pending
proposal made before that rule (or against a since-renumbered id) cannot execute against
someone else's reservation. The same machinery and rule cover the television
(tv_create/tv_update/tv_delete, in ``proposals_tv.py`` with its own ledger);
recordings on either device are view-only.
"""
from __future__ import annotations

import hashlib
import json
import secrets

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials

from ...recorder import codes
from ...recorder.epg import JST
from ...recorder.xsrs import XsrsError, build_update_elements
from ...services import usb
from ...state import Bridge
from .. import schemas as S
from ..deps import bearer, bridge_of, check_csrf, csrf_token_for, ingress_auth, ingress_user, token_role
from ..serializers import reservation_out
from . import proposals_tv
from .reservations import _check_weekday, _elements, _why_not_changing

router = APIRouter(prefix="/api/v1", tags=["proposals"])

# Proposals record to the USB disk by default: the internal disk of the verified EW510 is nearly
# full, and the owner chose USB HDD as the standing destination for proposed reservations.
DEFAULT_DESTINATION = "USBHDD"

NOT_OWN = ("reservation was not created by Muse; only reservations Muse itself inserted "
           "can be proposed for update or delete, all others are view-only")


def _payload_hash(kind: str, payload: dict, target_snapshot: dict | None) -> str:
    canonical = json.dumps({"kind": kind, "payload": payload, "target": target_snapshot},
                           ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode()).hexdigest()


def _proposal_out(row: dict) -> S.Proposal:
    return S.Proposal(**row)


async def _reader(request: Request, creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> None:
    """Proposal status: api/proposal token, or the Ingress session the approval tab runs in.
    The read-only token is refused — status belongs to the proposer and the approver."""
    if token_role(request, creds) in ("api", "proposal"):
        return
    if creds is None and ingress_user(request) is not None:
        return
    raise HTTPException(403, "proposal status requires the proposal token or an Ingress session")


async def _proposer(request: Request, creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> None:
    if token_role(request, creds) in ("api", "proposal"):
        return
    raise HTTPException(403, "creating proposals requires the proposal token")


async def _conflict_report(b: Bridge, elements: str) -> dict:
    """Ask the recorder what a create would conflict with. Standby refuses control SOAP, so a
    failure is recorded as ok=null and the check is redone at approval time."""
    rec = b.require_recorder()
    try:
        async with rec.lock:
            conflicts = await rec.xsrs.conflicts(elements)
    except XsrsError as e:
        return {"ok": None, "conflicts": [], "error": e.explanation}
    return {"ok": not conflicts,
            "conflicts": [reservation_out(c, b.store).model_dump(mode="json") for c in conflicts],
            "error": None}


def _owned_entry(b: Bridge, items: list, reservation_id: str) -> dict | None:
    """The ledger entry proving `reservation_id` is Muse's, judged over the whole
    current list so a renumbered id is followed only when unambiguous."""
    serialized = [reservation_out(r, b.store, muse_created=False).model_dump(mode="json") for r in items]
    return b.store.muse_owned(serialized).get(reservation_id)


@router.post("/proposals", response_model=S.Proposal, status_code=201, dependencies=[Depends(_proposer)])
async def proposal_create(request: Request, req: S.ProposalCreate):
    """Propose a reservation create, update or delete for the owner's approval, on the recorder
    (`create`/`update`/`delete`) or the television (`tv_create`/`tv_update`/`tv_delete`).
    Nothing is written to either device. Update/delete target only a reservation Muse itself
    inserted (403 otherwise). `force` is ignored: a conflicting proposal can be approved only
    once it no longer conflicts. Proposals expire after 24 hours."""
    b = bridge_of(request)
    if req.tv_create is not None:
        return _proposal_out(await proposals_tv.propose_tv_create(request, b, req.tv_create, _payload_hash))
    if req.tv_update is not None or req.tv_delete is not None:
        kind = "tv_update" if req.tv_update is not None else "tv_delete"
        return _proposal_out(await proposals_tv.propose_tv_change(
            request, b, kind, req.tv_update or req.tv_delete, _payload_hash))
    rec = b.require_recorder()
    warnings: list[str] = []
    if req.create is not None:
        create = req.create.model_copy(update={"force": False})
        if "destination" not in req.create.model_fields_set:
            create = create.model_copy(update={"destination": DEFAULT_DESTINATION})
        if create.destination == "HDD":
            warnings.append("録画先が内蔵HDDです（空き容量に注意）。")
        elements, title = _elements(b, create)
        payload = create.model_dump(mode="json", exclude={"force"})
        payload["title"] = title
        channel = next((c for c in b.store.channels(create.broadcasting)
                        if c["service_id"] == create.service_id), None)
        payload["service_name"] = channel["name"] if channel else None
        report = await _conflict_report(b, elements)
        row = b.store.create_proposal("create", payload, _payload_hash("create", payload, None),
                                      report, None, warnings, b.clock())
        return _proposal_out(row)
    # update/delete: snapshot the current reservation so approval can refuse a changed target,
    # and only ever against a reservation Muse itself inserted
    try:
        async with rec.lock:
            items = await rec.xsrs.list_reservations()
    except XsrsError as e:
        raise HTTPException(502, e.explanation)
    current = next((r for r in items if r.id == req.reservation_id), None)
    if current is None:
        raise HTTPException(404, "reservation not found")
    if _owned_entry(b, items, req.reservation_id) is None:
        raise HTTPException(403, NOT_OWN)
    if why := _why_not_changing(current, b.clock()):
        raise HTTPException(409, why)
    snapshot = reservation_out(current, b.store, muse_created=True).model_dump(mode="json")
    if req.delete:
        payload = {"reservation_id": req.reservation_id}
        row = b.store.create_proposal("delete", payload, _payload_hash("delete", payload, snapshot),
                                      None, snapshot, warnings, b.clock())
        return _proposal_out(row)
    payload = {"reservation_id": req.reservation_id, **req.update.model_dump(mode="json")}
    destination = payload.get("destination") or current.destination
    if destination == "HDD":
        warnings.append("録画先が内蔵HDDです（空き容量に注意）。")
    row = b.store.create_proposal("update", payload, _payload_hash("update", payload, snapshot),
                                  None, snapshot, warnings, b.clock())
    return _proposal_out(row)


@router.get("/proposals", response_model=list[S.Proposal], dependencies=[Depends(_reader)])
async def proposal_list(request: Request):
    """Proposals, pending first, then newest. Expired pending proposals are marked on read."""
    b = bridge_of(request)
    return [_proposal_out(r) for r in b.store.list_proposals(b.clock())]


@router.get("/proposals/approval-session", response_model=S.ApprovalSession)
async def approval_session(request: Request, user: str = Depends(ingress_auth)):
    """The Ingress user and the CSRF token the approval tab must send back with a decision."""
    return S.ApprovalSession(user=user, csrf_token=csrf_token_for(request, user))


@router.get("/proposals/{proposal_id}", response_model=S.Proposal, dependencies=[Depends(_reader)])
async def proposal_get(request: Request, proposal_id: str):
    b = bridge_of(request)
    row = b.store.get_proposal(proposal_id, b.clock())
    if row is None:
        raise HTTPException(404, "proposal not found")
    return _proposal_out(row)


def _decidable(b: Bridge, proposal_id: str, req: S.ProposalDecision) -> dict:
    row = b.store.get_proposal(proposal_id, b.clock())
    if row is None:
        raise HTTPException(404, "proposal not found")
    if not secrets.compare_digest(req.payload_hash.encode(), row["payload_hash"].encode()):
        raise HTTPException(409, "proposal changed since it was shown; reload and check again")
    if row["status"] != "pending":
        raise HTTPException(409, f"proposal is already {row['status']}")
    return row


@router.post("/proposals/{proposal_id}/reject", response_model=S.Proposal)
async def proposal_reject(request: Request, proposal_id: str, req: S.ProposalDecision,
                          user: str = Depends(ingress_auth)):
    check_csrf(request, user, req.csrf_token)
    b = bridge_of(request)
    _decidable(b, proposal_id, req)
    row = b.store.decide_proposal(proposal_id, "rejected", user, b.clock(),
                                  {"reason": req.reason} if req.reason else None)
    if row is None:
        raise HTTPException(409, "proposal is no longer pending")
    return _proposal_out(row)


async def _execute_create(b: Bridge, row: dict) -> dict:
    req = S.ReservationCreate(**{k: v for k, v in row["payload"].items() if k != "service_name"})
    elements, _ = _elements(b, req)
    await usb.require(b, req.destination)
    rec = b.require_recorder()
    try:
        async with rec.lock:
            conflicts = await rec.xsrs.conflicts(elements)
            if conflicts:
                report = {"ok": False,
                          "conflicts": [reservation_out(c, b.store).model_dump(mode="json") for c in conflicts],
                          "error": None}
                b.store.note_proposal_attempt(row["id"], report,
                                              {"error": "conflicts with existing reservations"})
                raise HTTPException(409, {"message": "conflicts with existing reservations; "
                                                     "the proposal stays pending until it no longer conflicts",
                                          "conflicts": report["conflicts"]})
            new_id = await rec.xsrs.create_reservation(elements)
            items = await rec.xsrs.list_reservations()
    except XsrsError as e:
        b.store.note_proposal_attempt(row["id"], None, {"error": e.explanation})
        raise HTTPException(502, e.explanation)
    created = next((r for r in items if r.id == new_id), None)
    if created is None:
        raise HTTPException(502, f"recorder returned id {new_id} but it is not in the list")
    serialized = reservation_out(created, b.store, muse_created=True).model_dump(mode="json")
    # the ledger follows the recorder, not the proposal record: Muse inserted
    # this reservation even if recording the decision afterwards were to fail
    b.store.muse_ledger_add(serialized, row["id"], b.clock())
    return {"reservation": serialized}


async def _verified_target(b: Bridge, row: dict):
    """An update/delete target re-verified at approval: still there under the proposed
    id, unchanged since the snapshot, still Muse's own in the ledger, and changeable
    now (not recording, not ended). Any failure records the attempt and leaves the
    proposal pending. A target renumbered since the proposal is not followed here —
    the owner approved that id — so it reads as gone and a fresh proposal is asked for.
    Returns (current reservation, ledger entry)."""
    payload = row["payload"]
    snapshot = row["target_snapshot"] or {}
    rec = b.require_recorder()
    try:
        async with rec.lock:
            items = await rec.xsrs.list_reservations()
    except XsrsError as e:
        b.store.note_proposal_attempt(row["id"], None, {"error": e.explanation})
        raise HTTPException(502, e.explanation)
    current = next((r for r in items if r.id == payload["reservation_id"]), None)
    if current is None:
        b.store.note_proposal_attempt(row["id"], None, {"error": "reservation no longer exists"})
        raise HTTPException(409, "reservation no longer exists; the proposal stays pending until it expires")
    now_out = reservation_out(current, b.store, muse_created=True).model_dump(mode="json")
    changed = [k for k in ("title", "start", "duration_sec", "broadcasting", "service_id",
                           "event_id", "repeat", "quality", "destination")
               if now_out.get(k) != snapshot.get(k)]
    if changed:
        b.store.note_proposal_attempt(row["id"], None,
                                      {"error": "reservation changed since the proposal", "changed": changed})
        raise HTTPException(409, f"reservation changed since the proposal ({', '.join(changed)}); "
                                 "ask for a fresh proposal")
    entry = _owned_entry(b, items, current.id)
    if entry is None:
        # also the fate of a pending non-own update proposed before the ledger rule
        b.store.note_proposal_attempt(row["id"], None, {"error": NOT_OWN})
        raise HTTPException(403, NOT_OWN + "; the proposal stays pending until it expires")
    if why := _why_not_changing(current, b.clock()):
        b.store.note_proposal_attempt(row["id"], None, {"error": why})
        raise HTTPException(409, why)
    return current, entry


async def _execute_update(b: Bridge, row: dict) -> dict:
    payload = row["payload"]
    current, entry = await _verified_target(b, row)
    rec = b.require_recorder()
    req = S.ReservationUpdate(**{k: v for k, v in payload.items() if k != "reservation_id"})
    destination = req.destination or current.destination
    await usb.require(b, destination)
    quality = req.quality or codes.QUALITY_BY_CODE.get(current.quality_code, b.settings.default_quality)
    repeat = req.repeat or codes.REPEAT_BY_CODE.get(current.repeat_code, "none")
    start = req.start or current.start
    if start.tzinfo is None:
        start = start.replace(tzinfo=JST)
    _check_weekday(repeat, start)
    elements = build_update_elements(payload["reservation_id"], title=req.title or current.title, start=start,
                                     duration_sec=req.duration_sec or current.duration_sec,
                                     repeat_code=codes.REPEAT[repeat],
                                     broadcasting_type=current.broadcasting_type,
                                     service_id=current.service_id,
                                     quality_code=codes.QUALITY_CODE[quality],
                                     event_id=current.event_id, destination=destination)
    try:
        async with rec.lock:
            await rec.xsrs.update_reservation(elements)
            updated = next((r for r in await rec.xsrs.list_reservations()
                            if r.id == payload["reservation_id"]), None)
    except XsrsError as e:
        b.store.note_proposal_attempt(row["id"], None, {"error": e.explanation})
        raise HTTPException(502, e.explanation)
    if updated is None:
        raise HTTPException(502, "reservation disappeared after update")
    serialized = reservation_out(updated, b.store, muse_created=True).model_dump(mode="json")
    b.store.muse_ledger_refresh(entry["reservation_id"], serialized, b.clock())
    return {"reservation": serialized}


async def _execute_delete(b: Bridge, row: dict) -> dict:
    current, entry = await _verified_target(b, row)
    rec = b.require_recorder()
    deleted = reservation_out(current, b.store, muse_created=True).model_dump(mode="json")
    try:
        async with rec.lock:
            await rec.xsrs.delete_reservation(current.id)
    except XsrsError as e:
        b.store.note_proposal_attempt(row["id"], None, {"error": e.explanation})
        raise HTTPException(502, e.explanation)
    b.store.muse_ledger_remove(entry["reservation_id"])
    return {"deleted_reservation": deleted}


@router.post("/proposals/{proposal_id}/approve", response_model=S.Proposal)
async def proposal_approve(request: Request, proposal_id: str, req: S.ProposalDecision,
                           user: str = Depends(ingress_auth)):
    """Approve and execute. Conflicts are rechecked and an update/delete target is re-verified
    against the proposal snapshot and the Muse ledger; on any failure nothing is written and
    the proposal stays pending."""
    check_csrf(request, user, req.csrf_token)
    b = bridge_of(request)
    _decidable(b, proposal_id, req)
    row = b.store.claim_proposal(proposal_id, b.clock())
    if row is None:
        raise HTTPException(409, "proposal is no longer pending or has expired")
    try:
        if row["kind"] == "create":
            result = await _execute_create(b, row)
        elif row["kind"] == "update":
            result = await _execute_update(b, row)
        elif row["kind"] == "delete":
            result = await _execute_delete(b, row)
        elif row["kind"] == "tv_create":
            result = await proposals_tv.execute_tv_create(request, b, row)
        elif row["kind"] in ("tv_update", "tv_delete"):
            result = await proposals_tv.execute_tv_change(request, b, row)
        else:
            b.store.note_proposal_attempt(row["id"], None,
                                          {"error": f"unknown proposal kind {row['kind']!r}"})
            raise HTTPException(409, f"unknown proposal kind {row['kind']!r}; refusing to execute")
    except Exception:
        b.store.release_proposal(proposal_id)
        raise
    decided = b.store.finish_proposal(proposal_id, user, b.clock(), result)
    if decided is None:
        raise HTTPException(409, "proposal execution completed but its decision could not be recorded")
    return _proposal_out(decided)
