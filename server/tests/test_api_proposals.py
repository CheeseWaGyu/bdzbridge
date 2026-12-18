"""Reservation proposals (Phase 2): proposal token proposes, Ingress session approves.

The proposer can never execute: approval refuses every bearer token, and a direct
(non-Ingress) request has no session to approve with.
"""
from __future__ import annotations

from datetime import datetime

import pytest
from fastapi.testclient import TestClient

from bdzbridge.api.app import create_app
from bdzbridge.config import Settings
from bdzbridge.recorder import wol
from bdzbridge.recorder.epg import JST
from bdzbridge.recorder.xsrs import XsrsError
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from tests.conftest import FakeRecorder, make_services, usb_disk

FULL = {"Authorization": "Bearer full-token"}
READ = {"Authorization": "Bearer read-token"}
PROP = {"Authorization": "Bearer proposal-token"}
INGRESS = {"X-Ingress-Path": "/api/hassio_ingress/test", "X-Remote-User-Name": "owner"}
CREATE = {"create": {"broadcasting": "td", "service_id": 1024, "event_id": 14792}}


@pytest.fixture
def prop_client(tmp_path, monkeypatch):
    async def _reachable(host, port, timeout=2.0):
        return True

    monkeypatch.setattr(wol, "port_open", _reachable)
    settings = Settings(recorder_host="127.0.0.1", api_token="full-token", read_token="read-token",
                        proposal_token="proposal-token", db_path=str(tmp_path / "prop.sqlite3"),
                        epg_refresh_on_start=False)
    store = Store(settings.db_path)
    store.replace_services("td", make_services())
    bridge = Bridge(settings, FakeRecorder(), store)
    bridge.clock = lambda: datetime(2026, 9, 14, 4, 30, tzinfo=JST)
    bridge.recorder.xsrs.usb = usb_disk()
    with TestClient(create_app(settings, bridge), client=("172.30.32.1", 12345)) as c:
        c.bridge = bridge
        yield c


def propose(client, body=CREATE, headers=PROP):
    r = client.post("/api/v1/proposals", headers=headers, json=body)
    assert r.status_code == 201, r.text
    return r.json()


def session(client):
    r = client.get("/api/v1/proposals/approval-session", headers=INGRESS)
    assert r.status_code == 200, r.text
    return r.json()


def approve(client, proposal, headers=INGRESS, csrf=None, payload_hash=None):
    csrf = csrf if csrf is not None else session(client)["csrf_token"]
    return client.post(f"/api/v1/proposals/{proposal['id']}/approve", headers=headers,
                       json={"payload_hash": payload_hash or proposal["payload_hash"], "csrf_token": csrf})


def test_proposal_token_creates_and_reads_status(prop_client):
    p = propose(prop_client)
    assert p["status"] == "pending" and p["kind"] == "create"
    assert p["payload"]["destination"] == "USBHDD"  # standing default for proposals
    assert p["payload"]["title"]  # resolved from the EPG for the approval screen
    assert p["conflict_report"]["ok"] is True
    assert prop_client.get("/api/v1/proposals", headers=PROP).json()[0]["id"] == p["id"]
    assert prop_client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).status_code == 200
    # nothing reached the recorder
    assert prop_client.get("/api/v1/reservations", headers=FULL).json() == []


def test_proposal_token_cannot_execute_anything(prop_client):
    p = propose(prop_client)
    assert prop_client.post("/api/v1/reservations", headers=PROP,
                            json=CREATE["create"]).status_code == 403
    assert prop_client.patch("/api/v1/reservations/0x1", headers=PROP,
                             json={"quality": "SR"}).status_code == 403
    assert prop_client.delete("/api/v1/reservations/0x1", headers=PROP).status_code == 403
    assert prop_client.post("/api/v1/recorder/power", headers=PROP).status_code == 403
    # not even its own proposal, with or without forged Ingress headers
    assert approve(prop_client, p, headers=PROP).status_code == 403
    assert approve(prop_client, p, headers={**PROP, **INGRESS}).status_code == 403
    # the full token cannot approve either: approval is the Ingress session's alone
    assert approve(prop_client, p, headers={**FULL, **INGRESS}).status_code == 403
    # and a direct request without Ingress headers has no session
    assert approve(prop_client, p, headers={}).status_code == 403
    assert prop_client.get("/api/v1/proposals/approval-session", headers=PROP).status_code == 403


def test_read_token_cannot_propose(prop_client):
    assert prop_client.post("/api/v1/proposals", headers=READ, json=CREATE).status_code == 403
    assert prop_client.get("/api/v1/proposals", headers=READ).status_code == 403


def test_approve_executes_create(prop_client):
    p = propose(prop_client)
    r = approve(prop_client, p)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "executed" and body["decided_by"] == "owner"
    assert body["result"]["reservation"]["destination"] == "USBHDD"
    assert len(prop_client.get("/api/v1/reservations", headers=FULL).json()) == 1
    # double approval is refused
    assert approve(prop_client, p).status_code == 409


def test_approve_requires_csrf_and_hash(prop_client):
    p = propose(prop_client)
    assert approve(prop_client, p, csrf="wrong").status_code == 403
    assert approve(prop_client, p, payload_hash="0" * 64).status_code == 409
    assert prop_client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()["status"] == "pending"


def test_reject(prop_client):
    p = propose(prop_client)
    csrf = session(prop_client)["csrf_token"]
    r = prop_client.post(f"/api/v1/proposals/{p['id']}/reject", headers=INGRESS,
                         json={"payload_hash": p["payload_hash"], "csrf_token": csrf, "reason": "不要"})
    assert r.status_code == 200 and r.json()["status"] == "rejected"
    assert approve(prop_client, p).status_code == 409
    assert prop_client.get("/api/v1/reservations", headers=FULL).json() == []


def test_conflict_at_approval_stays_pending(prop_client):
    p = propose(prop_client)
    fx = prop_client.bridge.recorder.xsrs
    # a conflicting reservation appears between proposal and approval
    r = prop_client.post("/api/v1/reservations", headers=FULL, json=CREATE["create"])
    assert r.status_code == 201
    fx.conflict_with = list(fx.reservations)
    r = approve(prop_client, p)
    assert r.status_code == 409
    assert r.json()["detail"]["conflicts"]
    after = prop_client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()
    assert after["status"] == "pending" and after["conflict_report"]["ok"] is False
    # once the conflict clears, the same proposal can be approved
    fx.conflict_with = []
    assert approve(prop_client, p).status_code == 200


def test_update_proposal_and_changed_target(prop_client):
    created = prop_client.post("/api/v1/reservations", headers=FULL, json=CREATE["create"]).json()
    rid = created["reservation"]["id"]
    p = propose(prop_client, {"update": {"quality": "SR"}, "reservation_id": rid})
    assert p["kind"] == "update" and p["target_snapshot"]["id"] == rid
    # the reservation changes on the recorder before approval
    assert prop_client.patch(f"/api/v1/reservations/{rid}", headers=FULL,
                             json={"quality": "XR"}).status_code == 200
    r = approve(prop_client, p)
    assert r.status_code == 409 and "changed" in r.json()["detail"]
    # a fresh proposal against the new state approves cleanly
    p2 = propose(prop_client, {"update": {"quality": "SR"}, "reservation_id": rid})
    r = approve(prop_client, p2)
    assert r.status_code == 200, r.text
    assert r.json()["result"]["reservation"]["quality"] == "SR"


def test_expired_proposal_cannot_be_approved(prop_client):
    p = propose(prop_client)
    later = datetime(2026, 9, 15, 5, 0, tzinfo=JST)  # past the 24h TTL
    prop_client.bridge.clock = lambda: later
    assert prop_client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()["status"] == "expired"
    assert approve(prop_client, p).status_code == 409


def test_proposal_while_recorder_asleep(prop_client):
    fx = prop_client.bridge.recorder.xsrs

    async def asleep(elements):
        raise XsrsError("X_ConflictCheck", 500, "-301")

    fx.conflicts = asleep
    p = propose(prop_client)
    assert p["conflict_report"]["ok"] is None and p["conflict_report"]["error"]
    # approval while still asleep: 502, stays pending
    assert approve(prop_client, p).status_code == 502
    assert prop_client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()["status"] == "pending"


def test_hdd_destination_warns(prop_client):
    p = propose(prop_client, {"create": {**CREATE["create"], "destination": "HDD"}})
    assert p["payload"]["destination"] == "HDD" and p["warnings"]


def test_proposal_token_must_differ():
    with pytest.raises(ValueError):
        Settings(api_token="a", proposal_token="a").ensure_token()
    with pytest.raises(ValueError):
        Settings(api_token="a", read_token="b", proposal_token="b").ensure_token()


def test_forged_ingress_headers_from_untrusted_source_are_rejected(prop_client):
    p = propose(prop_client)
    with TestClient(create_app(prop_client.bridge.settings, prop_client.bridge),
                    client=("192.168.1.99", 12345)) as direct:
        assert direct.get("/api/v1/proposals/approval-session", headers=INGRESS).status_code == 403
        assert approve(direct, p, csrf=session(prop_client)["csrf_token"]).status_code == 403


def test_approval_rejects_unrecognized_authorization_header(prop_client):
    p = propose(prop_client)
    headers = {**INGRESS, "Authorization": "Bearer not-a-configured-token"}
    assert prop_client.get("/api/v1/proposals/approval-session", headers=headers).status_code == 403
    assert approve(prop_client, p, headers=headers).status_code == 403


def test_proposal_claim_blocks_competing_decisions_and_can_be_released(prop_client):
    store = prop_client.bridge.store
    now = prop_client.bridge.clock()
    proposal = store.create_proposal("create", {}, "hash", None, None, [], now)

    claimed = store.claim_proposal(proposal["id"], now)
    assert claimed["status"] == "approving"
    assert store.claim_proposal(proposal["id"], now) is None
    assert store.decide_proposal(proposal["id"], "rejected", "owner", now) is None

    store.release_proposal(proposal["id"])
    assert store.get_proposal(proposal["id"], now)["status"] == "pending"
    assert store.claim_proposal(proposal["id"], now)["status"] == "approving"


def test_reservations_list_standby_is_clean_502(prop_client):
    fx = prop_client.bridge.recorder.xsrs

    async def asleep(count=200):
        raise XsrsError("X_ListReservations", 500, "-301")

    fx.list_reservations = asleep
    r = prop_client.get("/api/v1/reservations", headers=READ)
    assert r.status_code == 502
