"""Television reservation proposals: tv_create/tv_update/tv_delete through the
same approval machinery as the recorder's, own-only for update/delete.

The television is the FakeTV from test_tv_api (an httpx MockTransport answering
as upstream measured a BRAVIA to answer, writes included). No real TV or
recorder is contacted. The guide cache holds the conftest programmes, so a
tv_create for service 1024 / event 14792 is Monday 2026-09-14 05:00 JST.
"""
from __future__ import annotations

import sqlite3
from datetime import datetime

import httpx
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from bdzbridge.api.app import create_app
from bdzbridge.api.routers import proposals
from bdzbridge.config import Settings
from bdzbridge.recorder.epg import JST
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from bdzbridge.tv import TVService, make_router
from tests.conftest import FakeRecorder, make_services
from tests.test_api_proposals import approve, propose, session
from tests.test_tv_api import HOST, INGRESS, SCHEDULE_ROW, FakeTV

FULL = {"Authorization": "Bearer full-token"}
READ = {"Authorization": "Bearer read-token"}
PROP = {"Authorization": "Bearer proposal-token"}
TV_CREATE = {"tv_create": {"service_id": 1024, "event_id": 14792,
                           "start": "2026-09-14T05:00:00+09:00", "duration_sec": 3600,
                           "title": None, "repeat": None, "quality": None}}


class Harness:
    def __init__(self, tmp_path, tv: FakeTV, register: bool = True):
        self.tv = tv
        tv.schedule_rows = []
        settings = Settings(recorder_host="127.0.0.1", api_token="full-token", read_token="read-token",
                            proposal_token="proposal-token", db_path=str(tmp_path / "tvp.sqlite3"),
                            epg_refresh_on_start=False)
        store = Store(settings.db_path)
        store.replace_services("td", make_services())
        self.bridge = Bridge(settings, FakeRecorder(), store)
        self.bridge.clock = lambda: datetime(2026, 9, 14, 4, 30, tzinfo=JST)
        self.service = TVService(data_dir=tmp_path / "data",
                                 transport=httpx.MockTransport(tv.handler))
        self.bridge.tv = self.service
        app = FastAPI()
        app.state.bridge = self.bridge
        app.state.tv = self.service
        app.include_router(proposals.router)
        app.include_router(make_router(self.service))
        self.client = TestClient(app, client=("172.30.32.1", 12345))
        self.register = register

    def __enter__(self):
        self.client.__enter__()
        if self.register:
            csrf = self.client.get("/api/v1/tv/status", headers=INGRESS).json()["csrf_token"]
            r = self.client.post("/api/v1/tv/register/start", headers=INGRESS,
                                 json={"host": HOST, "accept_plaintext_http_risk": True,
                                       "csrf_token": csrf})
            assert r.status_code == 200, r.text
            r = self.client.post("/api/v1/tv/register/confirm", headers=INGRESS,
                                 json={"pin": self.tv.pin, "csrf_token": csrf})
            assert r.status_code == 200, r.text
        return self

    def __exit__(self, *exc):
        self.client.__exit__(*exc)

    def requests(self, method: str) -> list[dict]:
        return [q for q in self.tv.requests if q["method"] == method]

    def make_own(self, body=TV_CREATE) -> dict:
        r = approve(self.client, propose(self.client, body))
        assert r.status_code == 200, r.text
        return r.json()["result"]["reservation"]

    def seed_row(self, **over) -> dict:
        row = dict(SCHEDULE_ROW, id="recording.5", startDateTime="2026-09-14T05:00:00+0900")
        row.update(over)
        self.tv.schedule_rows.append(row)
        return row


@pytest.fixture
def tv():
    return FakeTV()


@pytest.fixture
def harness(tmp_path, tv):
    with Harness(tmp_path, tv) as h:
        yield h


def test_tv_create_happy_path(harness):
    p = propose(harness.client, TV_CREATE)
    assert p["kind"] == "tv_create" and p["status"] == "pending"
    assert "tv_registration_id" not in p
    assert p["payload"]["target"] == "tv" and p["payload"]["service_name"]
    assert p["payload"]["title"]  # resolved from the recorder's EPG
    assert p["payload"]["repeat"] == "none" and p["payload"]["quality"] == "DR"
    assert p["payload"]["start"] == "2026-09-14T05:00:00+09:00"
    assert p["payload"]["duration_sec"] == 3600
    assert p["conflict_report"] == {"ok": True, "conflicts": [], "error": None}
    assert harness.tv.schedule_rows == []       # nothing written before approval

    r = approve(harness.client, p)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "executed" and body["decided_by"] == "owner"
    created = body["result"]["reservation"]
    assert created["id"] == "recording.1" and created["event_id"] == "14792"
    assert created["muse_created"] is True and created["channel_name"]

    adds = harness.requests("addSchedule")
    assert len(adds) == 1 and adds[0]["version"] == "1.1"
    sent = adds[0]["params"][0]
    assert set(sent) == {"uri", "title", "startDateTime", "durationSec", "repeatType", "type", "eventId"}
    assert sent["uri"] == SCHEDULE_ROW["uri"]   # the television's own station spelling
    assert sent["startDateTime"] == "2026-09-14T05:00:00+0900"
    assert sent["repeatType"] == "1" and sent["eventId"] == "14792" and sent["type"] == "recording"
    asked = harness.requests("getConflictScheduleList")
    assert asked and asked[0]["version"] == "1.0"
    assert set(asked[0]["params"][0]) == {"uri", "title", "startDateTime", "durationSec", "repeatType"}

    entries = harness.bridge.store.muse_tv_ledger_entries()
    assert [e["reservation_id"] for e in entries] == ["recording.1"]
    assert entries[0]["event_id"] == "14792" and entries[0]["source_proposal_id"] == p["id"]
    listed = harness.client.get("/api/v1/tv/reservations", headers=READ).json()["items"]
    assert [x["muse_created"] for x in listed] == [True]
    assert approve(harness.client, p).status_code == 409   # double approval


def test_tv_create_by_times_and_repeat_spellings(harness):
    own = harness.make_own({"tv_create": {"service_id": 1024, "event_id": None,
                                          "start": "2026-09-14T21:00:00+09:00", "duration_sec": 1800,
                                          "title": "時刻指定", "repeat": "daily", "quality": "DR"}})
    assert own["event_id"] is None and own["title"] == "時刻指定" and own["repeat_type"] == "d"
    adds = harness.requests("addSchedule")
    assert adds[0]["version"] == "1.0"
    assert set(adds[0]["params"][0]) == {"uri", "title", "startDateTime", "durationSec",
                                         "repeatType", "type"}


def test_tv_create_falls_back_to_by_times_without_1_1(harness, tv):
    tv.add_versions = {"1.0", "1.2"}    # an older set: no programme-following create
    own = harness.make_own()
    assert own["event_id"] is None and own["muse_created"] is True
    assert [q["version"] for q in harness.requests("addSchedule")] == ["1.1", "1.0"]
    # and the by-times row is Muse's own for a delete proposal
    p = propose(harness.client, {"tv_delete": {"reservation_id": own["id"]}})
    assert approve(harness.client, p).status_code == 200
    assert harness.bridge.store.muse_tv_ledger_entries() == []


def test_guide_full_token_can_propose_tv_create_but_read_token_cannot(harness, tv):
    # the PWA guide holds the full token; choosing KJテレビ there creates a
    # tv_create proposal (approval still separate), writing nothing to the TV
    r = harness.client.post("/api/v1/proposals", headers=FULL, json=TV_CREATE)
    assert r.status_code == 201 and r.json()["kind"] == "tv_create", r.text
    assert r.json()["status"] == "pending"
    assert not harness.requests("addSchedule")
    assert harness.client.post("/api/v1/proposals", headers=READ,
                               json=TV_CREATE).status_code in (401, 403)

def test_tv_create_refusals(harness):
    c = harness.client
    base = TV_CREATE["tv_create"]
    for body, why in (
            ({"tv_create": {**base, "quality": "SR"}}, "DR"),
            ({"tv_create": {**base, "repeat": "tue"}}, "repeat"),     # Monday's programme
            ({"tv_create": {**base, "service_id": 9999, "event_id": None, "title": "x"}}, "station"),
            ({"tv_create": {**base, "start": "2026-09-13T05:00:00+09:00"}}, "ended")):
        r = c.post("/api/v1/proposals", headers=PROP, json=body)
        assert r.status_code == 422 and why in r.json()["detail"], (body, r.text)
    # shape: exactly one kind, tv_update carries only repeat/quality, no stray ids
    for body in ({"tv_create": base, "create": {"broadcasting": "td", "service_id": 1024}},
                 {"tv_update": {"reservation_id": "recording.1"}},
                 {"tv_update": {"reservation_id": "recording.1", "title": "x"}},
                 {"tv_delete": {"reservation_id": "recording.1"}, "reservation_id": "recording.1"},
                 {"tv_delete": {"reservation_id": "recording.1", "force": True}}):
        assert c.post("/api/v1/proposals", headers=PROP, json=body).status_code == 422, body
    assert c.get("/api/v1/proposals", headers=PROP).json() == []


def test_tv_create_unknown_programme_warns_but_proposes(harness):
    p = propose(harness.client, {"tv_create": {"service_id": 1024, "event_id": 424242,
                                               "start": "2026-09-14T21:00:00+09:00",
                                               "duration_sec": 3600, "title": "番組表にない番組"}})
    assert p["warnings"] and p["conflict_report"]["ok"] is True


def test_tv_conflict_at_proposal_and_approval(harness, tv):
    tv.conflict_rows = [dict(SCHEDULE_ROW, id="recording.9", eventId="99999")]
    p = propose(harness.client, TV_CREATE)
    assert p["conflict_report"]["ok"] is False
    conflict = p["conflict_report"]["conflicts"][0]
    assert conflict["id"] == "recording.9" and conflict["title"]
    assert conflict["start"] and conflict["duration_sec"] == 3600 and conflict["channel_name"]
    r = approve(harness.client, p)
    assert r.status_code == 409 and "conflicts" in r.json()["detail"]
    after = harness.client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()
    assert after["status"] == "pending" and after["conflict_report"]["ok"] is False
    assert harness.requests("addSchedule") == []
    tv.conflict_rows = []
    assert approve(harness.client, p).status_code == 200


def test_tv_create_duplicate_existing_is_not_adopted(harness):
    harness.seed_row()      # the owner's own reservation of the same programme
    p = propose(harness.client, TV_CREATE)
    assert p["warnings"]
    r = approve(harness.client, p)
    assert r.status_code == 409 and "already holds" in r.json()["detail"]
    after = harness.client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()
    assert after["status"] == "pending"
    assert after["conflict_report"]["conflicts"][0]["id"] == "recording.5"
    assert harness.requests("addSchedule") == []
    assert harness.bridge.store.muse_tv_ledger_entries() == []
    listed = harness.client.get("/api/v1/tv/reservations", headers=READ).json()["items"]
    assert [x["muse_created"] for x in listed] == [False]


def test_tv_update_repeat_happy_path(harness):
    own = harness.make_own()
    p = propose(harness.client, {"tv_update": {"reservation_id": own["id"], "repeat": "mon"}})
    assert p["kind"] == "tv_update" and p["payload"]["target"] == "tv"
    assert p["payload"]["repeat"] == "mon" and p["payload"]["title"] == own["title"]
    assert p["payload"]["service_name"] == own["channel_name"]
    assert p["target_snapshot"]["id"] == own["id"] and p["target_snapshot"]["muse_created"] is True
    r = approve(harness.client, p)
    assert r.status_code == 200, r.text
    updated = r.json()["result"]["reservation"]
    assert updated["repeat_type"] == "w1" and updated["muse_created"] is True
    change = harness.requests("addSchedule")[-1]
    assert change["version"] == "1.2"
    sent = change["params"][0]
    assert sent["id"] == own["id"] and sent["repeatType"] == "w1" and sent["eventId"] == "14792"
    assert set(sent) == {"id", "type", "uri", "title", "startDateTime", "durationSec",
                         "repeatType", "eventId"}      # no quality, no station name, no statuses
    # a quality-only DR update is already satisfied: approved, nothing sent
    adds = len(harness.requests("addSchedule"))
    p2 = propose(harness.client, {"tv_update": {"reservation_id": own["id"], "quality": "DR"}})
    assert approve(harness.client, p2).status_code == 200
    assert len(harness.requests("addSchedule")) == adds
    # another quality is refused when proposed
    r = harness.client.post("/api/v1/proposals", headers=PROP,
                            json={"tv_update": {"reservation_id": own["id"], "quality": "SR"}})
    assert r.status_code == 422 and "DR" in r.json()["detail"]


def test_tv_delete_happy_path(harness):
    own = harness.make_own()
    p = propose(harness.client, {"tv_delete": {"reservation_id": own["id"]}})
    assert p["kind"] == "tv_delete" and p["payload"]["reservation_id"] == own["id"]
    assert p["payload"]["title"] == own["title"] and p["payload"]["repeat"] == "none"
    assert len(harness.tv.schedule_rows) == 1       # nothing deleted before approval
    r = approve(harness.client, p)
    assert r.status_code == 200, r.text
    deleted = r.json()["result"]["deleted"]
    assert deleted["id"] == own["id"] and deleted["title"] == own["title"]
    assert deleted["muse_created"] is True
    deletes = harness.requests("deleteSchedule")
    assert len(deletes) == 1 and deletes[0]["version"] == "1.0"
    assert deletes[0]["params"] == [{"id": own["id"],
                                     "startDateTime": own["start_date_time_raw"],
                                     "title": own["title"], "durationSec": 3600,
                                     "type": "recording", "uri": own["uri"]}]
    assert harness.tv.schedule_rows == []
    assert harness.bridge.store.muse_tv_ledger_entries() == []
    assert approve(harness.client, p).status_code == 409


def test_repairing_to_another_tv_invalidates_pending_delete(harness, tv):
    own = harness.make_own()
    old_registration_id = harness.service.registration_id
    proposal = propose(harness.client, {"tv_delete": {"reservation_id": own["id"]}})

    # A different television at the same address does not know this client id.
    # It reports the same reservation id and identity, which used to transfer
    # the old TV's ledger authority to the new set.
    tv.registered_ids.clear()
    tv.valid_cookies.clear()
    csrf = harness.client.get("/api/v1/tv/status", headers=INGRESS).json()["csrf_token"]
    started = harness.client.post(
        "/api/v1/tv/register/start", headers=INGRESS,
        json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf},
    )
    assert started.status_code == 200 and started.json()["status"] == "pin_needed"
    confirmed = harness.client.post(
        "/api/v1/tv/register/confirm", headers=INGRESS, json={"pin": tv.pin, "csrf_token": csrf})
    assert confirmed.status_code == 200
    assert harness.service.registration_id != old_registration_id

    result = approve(harness.client, proposal)
    assert result.status_code == 409 and "registration changed" in result.json()["detail"]
    assert harness.tv.schedule_rows[0]["id"] == own["id"]
    assert harness.requests("deleteSchedule") == []
    assert harness.bridge.store.muse_tv_ledger_entry(own["id"])["tv_registration_id"] == old_registration_id
    listed = harness.client.get("/api/v1/tv/reservations", headers=READ).json()["items"]
    assert listed[0]["muse_created"] is False
    assert harness.client.post(
        "/api/v1/proposals", headers=PROP,
        json={"tv_delete": {"reservation_id": own["id"]}},
    ).status_code == 403


def test_tv_update_delete_refused_for_non_own(harness):
    harness.seed_row()
    for body in ({"tv_update": {"reservation_id": "recording.5", "repeat": "mon"}},
                 {"tv_delete": {"reservation_id": "recording.5"}}):
        r = harness.client.post("/api/v1/proposals", headers=PROP, json=body)
        assert r.status_code == 403 and "not created by Muse" in r.json()["detail"], r.text
    assert harness.client.get("/api/v1/proposals", headers=PROP).json() == []
    listed = harness.client.get("/api/v1/tv/reservations", headers=READ).json()["items"]
    assert [x["muse_created"] for x in listed] == [False]


def test_tv_pending_non_own_proposals_do_not_execute(harness):
    """Proposals inserted bypassing creation checks are re-checked at approval."""
    harness.seed_row()
    store = harness.bridge.store
    snapshot = harness.client.get("/api/v1/tv/reservations", headers=READ).json()["items"][0]
    snapshot["muse_created"] = True
    base = {"target": "tv", "reservation_id": "recording.5", "title": snapshot["title"],
            "start": snapshot["start"], "duration_sec": 3600,
            "service_name": snapshot["channel_name"], "repeat": "mon", "quality": "DR"}
    for kind, payload in (("tv_update", {**base, "changes": {"repeat": "mon", "quality": None}}),
                          ("tv_delete", base)):
        row = store.create_proposal(kind, payload, "hash-" + kind, None, snapshot, [],
                                    harness.bridge.clock(),
                                    tv_registration_id=harness.service.registration_id)
        r = approve(harness.client, row)
        assert r.status_code == 403 and "not created by Muse" in r.json()["detail"], r.text
        after = harness.client.get(f"/api/v1/proposals/{row['id']}", headers=PROP).json()
        assert after["status"] == "pending" and "not created by Muse" in after["result"]["error"]
    assert harness.tv.schedule_rows[0]["repeatType"] == "1"     # untouched


def test_tv_snapshot_change_stays_pending(harness):
    own = harness.make_own()
    p = propose(harness.client, {"tv_delete": {"reservation_id": own["id"]}})
    harness.tv.schedule_rows[0]["title"] = "テレビ側で変わった題名"
    r = approve(harness.client, p)
    assert r.status_code == 409 and "changed" in r.json()["detail"]
    after = harness.client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()
    assert after["status"] == "pending" and after["result"]["changed"] == ["title"]
    assert len(harness.tv.schedule_rows) == 1
    # the row vanishing is likewise pending, not executed
    harness.tv.schedule_rows = []
    r = approve(harness.client, p)
    assert r.status_code == 409 and "no longer exists" in r.json()["detail"]
    assert harness.client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()["status"] == "pending"


def test_tv_unreachable_at_approval_stays_pending(harness, tv):
    p = propose(harness.client, TV_CREATE)
    tv.down = True
    r = approve(harness.client, p)
    assert r.status_code == 502
    after = harness.client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()
    assert after["status"] == "pending" and after["result"]["error"]
    # update/delete proposals cannot even be made while it cannot be asked
    r = harness.client.post("/api/v1/proposals", headers=PROP,
                            json={"tv_delete": {"reservation_id": "recording.1"}})
    assert r.status_code == 502
    tv.down = False
    assert approve(harness.client, p).status_code == 200


def test_tv_unregistered_create_proposes_but_cannot_execute(tmp_path, tv):
    with Harness(tmp_path, tv, register=False) as harness:
        p = propose(harness.client, TV_CREATE)
        assert p["conflict_report"]["ok"] is None and p["conflict_report"]["error"]
        r = approve(harness.client, p)
        assert r.status_code == 409
        after = harness.client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()
        assert after["status"] == "pending" and after["result"]["error"]
        r = harness.client.post("/api/v1/proposals", headers=PROP,
                                json={"tv_delete": {"reservation_id": "recording.1"}})
        assert r.status_code == 409


def test_tv_create_retry_adopts_its_own_lost_answer(harness, tv):
    """The add arrived but its answer was lost: approving again finds the row
    this proposal made and adopts it, instead of creating a second."""
    p = propose(harness.client, TV_CREATE)
    tv.add_transport_failures = 1
    r = approve(harness.client, p)
    assert r.status_code == 502
    assert len(tv.schedule_rows) == 1                       # it did arrive
    assert harness.bridge.store.muse_tv_ledger_entries() == []
    r = approve(harness.client, p)
    assert r.status_code == 200, r.text
    assert r.json()["result"]["reservation"]["id"] == tv.schedule_rows[0]["id"]
    assert len(harness.requests("addSchedule")) == 1        # never resent
    assert len(harness.bridge.store.muse_tv_ledger_entries()) == 1


def test_tv_by_times_unknown_outcome_is_not_resent(harness, tv):
    p = propose(harness.client, {"tv_create": {"service_id": 1024, "event_id": None,
                                               "start": "2026-09-14T21:00:00+09:00",
                                               "duration_sec": 1800, "title": "時刻指定"}})
    tv.add_transport_failures = 1
    assert approve(harness.client, p).status_code == 502
    tv.schedule_rows = []       # as if it never arrived after all
    r = approve(harness.client, p)
    assert r.status_code == 409 and "not sending it again" in r.json()["detail"]
    assert len(harness.requests("addSchedule")) == 1
    assert harness.client.get(f"/api/v1/proposals/{p['id']}", headers=PROP).json()["status"] == "pending"


def test_tv_delete_and_update_lost_answers_complete_on_retry(harness, tv):
    own = harness.make_own()
    p = propose(harness.client, {"tv_update": {"reservation_id": own["id"], "repeat": "mon"}})
    tv.add_transport_failures = 1       # the change lands, its answer is lost
    assert approve(harness.client, p).status_code == 502
    assert tv.schedule_rows[0]["repeatType"] == "w1"
    r = approve(harness.client, p)      # snapshot allows the requested repeat already applied
    assert r.status_code == 200 and r.json()["result"]["reservation"]["repeat_type"] == "w1"
    assert len([q for q in harness.requests("addSchedule") if q["version"] == "1.2"]) == 1

    p = propose(harness.client, {"tv_delete": {"reservation_id": own["id"]}})
    tv.delete_transport_failures = 1    # the delete lands, its answer is lost
    assert approve(harness.client, p).status_code == 502
    assert tv.schedule_rows == []
    r = approve(harness.client, p)
    assert r.status_code == 200 and r.json()["result"]["deleted"]["id"] == own["id"]
    assert len(harness.requests("deleteSchedule")) == 1
    assert harness.bridge.store.muse_tv_ledger_entries() == []


def test_storage_falls_back_to_1_0(harness, tv):
    tv.storage_versions = {"1.0"}       # the KJ set: 1.1 answered error 12
    body = harness.client.get("/api/v1/tv/storage", headers=READ).json()
    assert body["supported"] is True and body["mounted"] is True and body["free_mb"] == 500_000
    assert [q["version"] for q in harness.requests("getStorageList")] == ["1.1", "1.0"]
    # the answering version is cached
    harness.client.get("/api/v1/tv/storage", headers=READ)
    assert [q["version"] for q in harness.requests("getStorageList")] == ["1.1", "1.0", "1.0"]
    trials = harness.client.get("/api/v1/tv/capabilities", headers=READ).json()["trials"]
    labels = [t["label"] for t in trials]
    assert labels[:2] == ["getStorageList 1.1", "getStorageList 1.0"]
    trial = next(t for t in trials if t["label"] == "getStorageList 1.0")
    assert trial["rows"] == 1 and trial["failure"] is None
    tv.storage_versions = set()
    harness.service._speaks.clear()
    body = harness.client.get("/api/v1/tv/storage", headers=READ).json()
    assert body["supported"] is False and body["free_mb"] is None


def test_legacy_tv_change_proposal_without_binding_stays_pending(harness):
    own = harness.make_own()
    snapshot = harness.client.get("/api/v1/tv/reservations", headers=READ).json()["items"][0]
    legacy = harness.bridge.store.create_proposal(
        "tv_delete",
        {"target": "tv", "reservation_id": own["id"]},
        "legacy-hash",
        None,
        snapshot,
        [],
        harness.bridge.clock(),
    )
    result = approve(harness.client, legacy)
    assert result.status_code == 409 and "registration changed" in result.json()["detail"]
    assert harness.tv.schedule_rows[0]["id"] == own["id"]
    assert harness.requests("deleteSchedule") == []


def test_tv_ledger_matching_fails_closed(harness):
    own = harness.make_own()
    store = harness.bridge.store
    registration_id = harness.service.registration_id
    row = dict(own)
    assert list(store.muse_tv_owned([row], registration_id)) == [own["id"]]
    # a duplicated id claims neither row
    assert store.muse_tv_owned([row, dict(row)], registration_id) == {}
    # the id reused for another channel/programme is not Muse's
    assert store.muse_tv_owned([dict(row, uri="tv:isdbt?trip=1.2.1025&srvName=x")], registration_id) == {}
    assert store.muse_tv_owned([dict(row, event_id="99999")], registration_id) == {}
    assert store.muse_tv_owned([dict(row, event_id=None)], registration_id) == {}
    # a programme-tracking row may drift in title and start
    drifted = dict(row, title="題名が変わった", start="2026-09-14T05:30:00+09:00")
    assert list(store.muse_tv_owned([drifted], registration_id)) == [own["id"]]
    # no id-less adoption: the same programme under a new id is not Muse's
    assert store.muse_tv_owned([dict(row, id="recording.99")], registration_id) == {}
    assert store.muse_tv_owned([row], "different-registration") == {}


def test_old_database_adds_registration_binding_columns(tmp_path):
    path = str(tmp_path / "old.sqlite3")
    db = sqlite3.connect(path)
    db.executescript("""
        CREATE TABLE proposals (
          id TEXT PRIMARY KEY, kind TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending',
          payload TEXT NOT NULL, payload_hash TEXT NOT NULL, conflict_report TEXT, target_snapshot TEXT,
          warnings TEXT, created_at TEXT NOT NULL, expires_at TEXT NOT NULL,
          decided_by TEXT, decided_at TEXT, result TEXT);
        CREATE TABLE muse_tv_reservations (
          reservation_id TEXT PRIMARY KEY, uri TEXT NOT NULL, event_id TEXT, title TEXT,
          start TEXT NOT NULL, source_proposal_id TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
        INSERT INTO muse_tv_reservations VALUES
          ('recording.1', 'tv:isdbt?trip=1.2.1024', '14792', 'old', '2026-09-14T05:00:00+09:00',
           'old-proposal', '2026-09-14T04:00:00+09:00', '2026-09-14T04:00:00+09:00');
    """)
    db.close()
    store = Store(path)
    assert "tv_registration_id" in {
        row["name"] for row in store.db.execute("PRAGMA table_info(proposals)")}
    assert "tv_registration_id" in {
        row["name"] for row in store.db.execute("PRAGMA table_info(muse_tv_reservations)")}
    old_entry = store.muse_tv_ledger_entry("recording.1")
    assert old_entry["tv_registration_id"] is None
    old_row = {"id": "recording.1", "uri": old_entry["uri"], "event_id": old_entry["event_id"],
               "title": old_entry["title"], "start": old_entry["start"]}
    assert store.muse_tv_owned([old_row], "new-registration") == {}


def test_create_app_wires_one_tv_service(tmp_path, monkeypatch):
    from bdzbridge.recorder import wol

    async def _reachable(host, port, timeout=2.0):
        return True

    monkeypatch.setattr(wol, "port_open", _reachable)
    settings = Settings(recorder_host="127.0.0.1", api_token="full-token",
                        proposal_token="proposal-token", db_path=str(tmp_path / "app.sqlite3"),
                        epg_refresh_on_start=False)
    store = Store(settings.db_path)
    store.replace_services("td", make_services())
    bridge = Bridge(settings, FakeRecorder(), store)
    bridge.clock = lambda: datetime(2026, 9, 14, 4, 30, tzinfo=JST)
    app = create_app(settings, bridge)
    assert app.state.tv is not None
    with TestClient(app, client=("172.30.32.1", 12345)) as client:
        # unregistered television: the proposal is made, conflict unknown
        p = propose(client, TV_CREATE)
        assert p["conflict_report"]["ok"] is None
        assert session(client)["user"] == "owner"
