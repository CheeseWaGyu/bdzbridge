"""Playback token: may read, and start/pause/stop playback of a recorded title, nothing else."""
from __future__ import annotations

from datetime import datetime

import pytest
from fastapi.testclient import TestClient

from bdzbridge.api.app import create_app
from bdzbridge.config import Settings
from bdzbridge.recorder import wol
from bdzbridge.recorder.epg import JST
from bdzbridge.services import session
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from tests.conftest import FakeRecorder, make_services, usb_disk

FULL = {"Authorization": "Bearer full-token"}
PLAY = {"Authorization": "Bearer playback-token"}
TITLE = "0x0000010000034d78"


@pytest.fixture
def play_client(tmp_path, monkeypatch):
    async def _reachable(host, port, timeout=2.0):
        return True

    monkeypatch.setattr(wol, "port_open", _reachable)
    settings = Settings(recorder_host="127.0.0.1", api_token="full-token", read_token="read-token",
                        proposal_token="proposal-token", playback_token="playback-token",
                        db_path=str(tmp_path / "play.sqlite3"), epg_refresh_on_start=False)
    store = Store(settings.db_path)
    store.replace_services("td", make_services())
    bridge = Bridge(settings, FakeRecorder(), store)
    bridge.clock = lambda: datetime(2026, 9, 14, 4, 30, tzinfo=JST)
    bridge.recorder.xsrs.usb = usb_disk()
    with TestClient(create_app(settings, bridge)) as c:
        c.bridge = bridge
        yield c


def test_playback_token_plays_pauses_and_stops(play_client):
    r = play_client.post(f"/api/v1/titles/{TITLE}/play", headers=PLAY)
    assert r.status_code == 200, r.text
    assert r.json()["play"] == "Playing" and r.json()["title_id"] == TITLE
    assert play_client.post("/api/v1/recorder/playback", headers=PLAY,
                            json={"operation": "pause"}).json()["play"] == "Paused"
    assert play_client.post("/api/v1/recorder/playback", headers=PLAY,
                            json={"operation": "resume"}).json()["play"] == "Playing"
    r = play_client.post("/api/v1/recorder/playback", headers=PLAY, json={"operation": "stop"})
    assert r.status_code == 200 and r.json()["play"] == "Stopped"
    # A trailing slash never plays: FastAPI answers 307 (redirect) or 405 depending on version.
    assert play_client.post(f"/api/v1/titles/{TITLE}/play/", headers=PLAY,
                            follow_redirects=False).status_code in (307, 405)
    assert play_client.post(f"/api/v1/titles/{TITLE}/play/", headers=FULL,
                            follow_redirects=False).status_code in (307, 405)


def test_playback_token_does_not_power_on_recorder(play_client):
    xsrs = play_client.bridge.recorder.xsrs
    xsrs._play = {"powerstatus": "PowerStandby", "playstatus": "Stopped"}

    r = play_client.post(f"/api/v1/titles/{TITLE}/play", headers=PLAY)

    assert r.status_code == 409
    assert getattr(xsrs, "powered", 0) == 0
    assert getattr(xsrs, "plays", []) == []


def test_playback_token_does_not_wake_unreachable_recorder(play_client, monkeypatch):
    async def _unreachable(host, port, timeout=2.0):
        return False

    async def _wake(bridge):
        pytest.fail("playback token must not send Wake-on-LAN")

    monkeypatch.setattr(wol, "port_open", _unreachable)
    monkeypatch.setattr(session, "wake", _wake)

    r = play_client.post(f"/api/v1/titles/{TITLE}/play", headers=PLAY)

    assert r.status_code == 503
    assert getattr(play_client.bridge.recorder.xsrs, "plays", []) == []


def test_playback_token_reads(play_client):
    assert play_client.get("/api/v1/titles", headers=PLAY).status_code == 200
    assert play_client.get("/api/v1/recorder/playback", headers=PLAY).status_code == 200
    assert play_client.get("/api/v1/reservations", headers=PLAY).status_code == 200
    # proposal status stays the proposal role's: the playback token is refused there
    assert play_client.get("/api/v1/proposals", headers=PLAY).status_code == 403


def test_playback_token_cannot_write_anything_else(play_client):
    assert play_client.post("/api/v1/proposals", headers=PLAY,
                            json={"create": {"broadcasting": "td", "service_id": 1024,
                                             "event_id": 14792}}).status_code == 403
    assert play_client.post("/api/v1/reservations", headers=PLAY,
                            json={"broadcasting": "td", "service_id": 1024,
                                  "event_id": 14792}).status_code == 403
    assert play_client.patch(f"/api/v1/titles/{TITLE}", headers=PLAY,
                             json={"protected": True}).status_code == 403
    assert play_client.delete(f"/api/v1/titles/{TITLE}", headers=PLAY).status_code == 403
    assert play_client.post("/api/v1/titles/delete", headers=PLAY,
                            json={"ids": [TITLE]}).status_code == 403
    assert play_client.post("/api/v1/recorder/power", headers=PLAY).status_code == 403
    # nothing nested under the play endpoint either (no such route, and never a play)
    r = play_client.post(f"/api/v1/titles/{TITLE}/play/extra", headers=PLAY)
    assert r.status_code in (403, 404, 405)
    assert getattr(play_client.bridge.recorder.xsrs, "plays", []) == []


def test_playback_token_must_differ():
    with pytest.raises(ValueError):
        Settings(api_token="a", playback_token="a").ensure_token()
    with pytest.raises(ValueError):
        Settings(api_token="a", read_token="b", playback_token="b").ensure_token()
    with pytest.raises(ValueError):
        Settings(api_token="a", proposal_token="b", playback_token="b").ensure_token()
    # the example's placeholder is not a credential, playback or otherwise
    settings = Settings(api_token="a", playback_token="change-me")
    settings.ensure_token()
    assert settings.playback_token == ""
