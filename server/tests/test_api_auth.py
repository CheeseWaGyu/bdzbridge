"""Read-only token (Phase 1): GET/HEAD only, enforced server-side in api/deps.py."""
from __future__ import annotations

from datetime import datetime

import pytest
from fastapi.testclient import TestClient

from bdzbridge.api.app import create_app
from bdzbridge.config import PLACEHOLDER_TOKEN, Settings
from bdzbridge.recorder.epg import JST
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from tests.conftest import FakeRecorder, make_services

FULL = {"Authorization": "Bearer full-token"}
READ = {"Authorization": "Bearer read-token"}
CHECK = {"broadcasting": "td", "service_id": 1024, "event_id": 14792}


@pytest.fixture
def auth_client(tmp_path):
    settings = Settings(recorder_host="127.0.0.1", api_token="full-token", read_token="read-token",
                        db_path=str(tmp_path / "auth.sqlite3"), epg_refresh_on_start=False)
    store = Store(settings.db_path)
    store.replace_services("td", make_services())
    bridge = Bridge(settings, FakeRecorder(), store)
    bridge.clock = lambda: datetime(2026, 9, 14, 4, 30, tzinfo=JST)  # before the guide's programmes
    with TestClient(create_app(settings, bridge)) as c:
        yield c


def test_read_token_can_read(auth_client):
    assert auth_client.get("/api/v1/channels", headers=READ).status_code == 200
    assert auth_client.get("/api/v1/programs", headers=READ).status_code == 200
    assert auth_client.get("/api/v1/reservations", headers=READ).status_code == 200
    # HEAD passes auth too (the route itself may answer 405; it must not be the read role's 403)
    assert auth_client.head("/api/v1/channels", headers=READ).status_code != 403


def test_read_token_cannot_write(auth_client):
    assert auth_client.post("/api/v1/reservations/check", headers=READ, json=CHECK).status_code == 403
    assert auth_client.post("/api/v1/reservations", headers=READ, json=CHECK).status_code == 403
    assert auth_client.patch("/api/v1/reservations/0x1", headers=READ, json={"quality": "SR"}).status_code == 403
    assert auth_client.delete("/api/v1/reservations/0x1", headers=READ).status_code == 403
    assert auth_client.put("/api/v1/channels/td/prefs", headers=READ, json={}).status_code == 403
    assert auth_client.post("/api/v1/recorder/power", headers=READ).status_code == 403
    # nothing was created by the refused writes
    assert auth_client.get("/api/v1/reservations", headers=READ).json() == []


def test_full_token_still_works(auth_client):
    assert auth_client.get("/api/v1/channels", headers=FULL).status_code == 200
    r = auth_client.post("/api/v1/reservations", headers=FULL, json=CHECK)
    assert r.status_code == 201, r.text
    rid = r.json()["reservation"]["id"]
    assert auth_client.patch(f"/api/v1/reservations/{rid}", headers=FULL,
                             json={"quality": "SR"}).status_code == 200
    assert auth_client.delete(f"/api/v1/reservations/{rid}", headers=FULL).status_code == 204


def test_invalid_and_missing_tokens_are_401(auth_client):
    assert auth_client.get("/api/v1/channels").status_code == 401
    assert auth_client.get("/api/v1/channels", headers={"Authorization": "Bearer nope"}).status_code == 401
    # an unknown token on a write is 401, not the read role's 403
    assert auth_client.post("/api/v1/reservations", headers={"Authorization": "Bearer nope"},
                            json=CHECK).status_code == 401


def test_read_token_equal_to_api_token_refuses_to_start(tmp_path):
    settings = Settings(recorder_host="", api_token="same-token", read_token="same-token",
                        db_path=str(tmp_path / "eq.sqlite3"), epg_refresh_on_start=False)
    with pytest.raises(ValueError, match="READ_TOKEN"):
        create_app(settings, Bridge(settings, None, Store(settings.db_path)))


def test_read_token_placeholder_and_unset_grant_nothing(tmp_path):
    for read_token in (PLACEHOLDER_TOKEN, ""):
        settings = Settings(recorder_host="", api_token="full-token", read_token=read_token,
                            db_path=str(tmp_path / "ph.sqlite3"), epg_refresh_on_start=False)
        with TestClient(create_app(settings, Bridge(settings, None, Store(settings.db_path)))) as c:
            assert settings.read_token == ""
            assert c.get("/api/v1/channels",
                         headers={"Authorization": f"Bearer {PLACEHOLDER_TOKEN}"}).status_code == 401
            assert c.get("/api/v1/channels", headers=FULL).status_code == 200
