"""Phase B TV module: Scalar registration, capability probe, read-only lists.

The television is an httpx MockTransport answering like the upstream Swift
client measured a BRAVIA to answer. No real TV is contacted. Titles, station
names, the MAC, the cookie and the client id are all distinctive strings so
tests can prove none of them leak into the capability report or any response.
"""
from __future__ import annotations

import base64
import json
import stat
from datetime import UTC, datetime, timedelta

import httpx
import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from bdzbridge.config import Settings
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from bdzbridge.tv import TVService, make_router
from bdzbridge.tv.client import CredentialFile, TVBadHost, channel_of, parse_time, validate_host
from tests.conftest import FakeRecorder

FULL_TOKEN, READ_TOKEN, PROP_TOKEN = "full-token", "read-token", "prop-token"
FULL = {"Authorization": f"Bearer {FULL_TOKEN}"}
READ = {"Authorization": f"Bearer {READ_TOKEN}"}
PROP = {"Authorization": f"Bearer {PROP_TOKEN}"}
INGRESS = {"X-Ingress-Path": "/api/hassio_ingress/test", "X-Remote-User-Name": "owner"}
HOST = "192.0.2.50"
SECRET_TITLE = "SECRET-PROGRAMME-TITLE"
SECRET_STATION = "SECRET-STATION-NAME"
SECRET_MAC = "AA:BB:CC:DD:EE:FF"

SCHEDULE_ROW = {
    "id": "recording.1", "type": "recording",
    "uri": f"tv:isdbt?trip=32736.32736.1024&srvName={SECRET_STATION}",
    "startDateTime": "2026-12-22T21:00:00+0900", "durationSec": 3600,
    "title": SECRET_TITLE, "channelName": SECRET_STATION, "repeatType": "1",
    "overlapStatus": "notOverlapped", "recordingStatus": "notStarted",
    "quality": "DR", "eventId": "14792",
}
CONTENT_ROW_15 = {
    "uri": "usb:recStorage?contentId=1", "title": SECRET_TITLE, "channelName": SECRET_STATION,
    "startDateTime": "2026-12-20T21:00:00+0900",
    "duration": {"durationSec": 3540}, "sizeMB": 624, "fileSizeByte": -1,
    "isProtected": "true", "isAlreadyPlayed": "false",
    "recordingInfo": {"isRecording": "false"},
    "broadcastGenreInfo": [{"genreId": 48}],
    "description": {"summary": "あらすじ", "detail": "詳細"},
}


class FakeTV:
    """A BRAVIA as upstream measured one: HTTP 200 with result/error, 401 for the
    PIN, 403 for a cookie it no longer takes, error 12 for a version it lacks."""

    def __init__(self):
        self.pin = "1234"
        self.power = "active"
        self.category = "tv"
        self.model = "KJ-49X8500C"
        self.max_age = 30 * 24 * 3600
        self.registered_ids: set[str] = set()
        self.valid_cookies: set[str] = set()
        self.cookie_seq = 0
        self.deregistered = False
        self.schedule_versions = {"1.1", "1.0"}
        self.content_versions = {"1.5", "1.2", "1.0"}
        self.unsupported_code = 12   # KJ-49X8500C answers 14 to getContentList 1.5
        self.storage_supported = True
        self.storage_versions = {"1.1", "1.0"}
        self.schedule_rows = [dict(SCHEDULE_ROW)]
        self.content_rows = [CONTENT_ROW_15]
        self.station_rows = [{"uri": SCHEDULE_ROW["uri"], "tripletStr": "32736.32736.1024",
                              "title": SECRET_STATION}]
        self.conflict_rows: list[dict] = []
        self.add_versions = {"1.2", "1.1", "1.0"}
        self.down = False               # transport failure: nothing answers
        self.add_transport_failures = 0  # adds that arrive (row made) but whose answer is lost
        self.delete_transport_failures = 0  # deletes that arrive but whose answer is lost
        self.schedule_list_failures = 0  # getScheduleList transport failures, then it answers
        self.requests: list[dict] = []

    def deregister(self):
        """The owner removed this client on the TV: cookie refused, PIN wanted."""
        self.deregistered = True
        self.valid_cookies.clear()
        self.registered_ids.clear()

    def _issue_cookie(self) -> httpx.Response:
        self.cookie_seq += 1
        cookie = f"SECRET-COOKIE-{self.cookie_seq}"
        self.valid_cookies.add(cookie)
        return httpx.Response(200, json={"result": [[]], "id": 1},
                              headers={"Set-Cookie": f"auth={cookie}; Max-Age={self.max_age}; Path=/"})

    @staticmethod
    def _error(code: int, message: str = "") -> httpx.Response:
        return httpx.Response(200, json={"error": [code, message], "id": 1})

    def _authorised(self, request: httpx.Request) -> bool:
        cookie = request.headers.get("cookie", "")
        return cookie.startswith("auth=") and cookie[5:] in self.valid_cookies

    def handler(self, request: httpx.Request) -> httpx.Response:
        if self.down:
            raise httpx.ConnectError("television unreachable", request=request)
        service = request.url.path.rsplit("/", 1)[-1]
        body = json.loads(request.content)
        method, version, params = body["method"], body["version"], body.get("params") or []
        self.requests.append({"service": service, "method": method, "version": version,
                              "params": params, "headers": dict(request.headers)})

        if method == "actRegister":
            client_id = params[0]["clientid"]
            auth = request.headers.get("authorization", "")
            pin = base64.b64decode(auth[6:]).decode().lstrip(":") if auth.startswith("Basic ") else None
            if self.deregistered:
                return httpx.Response(401, json={"error": [401, "Unauthorized"], "id": 1})
            if pin is not None:
                if pin != self.pin:
                    return httpx.Response(401, json={"error": [401, "Unauthorized"], "id": 1})
                self.registered_ids.add(client_id)
                return self._issue_cookie()
            if client_id in self.registered_ids:
                return self._issue_cookie()
            if self.power == "standby":
                return self._error(40005, "Illegal State")
            return httpx.Response(401, json={"error": [401, "Unauthorized"], "id": 1})

        if method == "getPowerStatus":
            return httpx.Response(200, json={"result": [{"status": self.power}], "id": 1})
        if method == "getInterfaceInformation":
            return httpx.Response(200, json={"result": [{
                "productCategory": self.category, "productName": "BRAVIA",
                "modelName": self.model, "interfaceVersion": "4.0.0"}], "id": 1})
        if method == "getSystemSupportedFunction":
            return httpx.Response(200, json={"result": [[{"option": "WOL", "value": SECRET_MAC}]], "id": 1})
        if method == "getRecordingStatus":
            return httpx.Response(200, json={"result": [{"status": "notStarted"}], "id": 1})
        if method == "getVersions":
            return httpx.Response(200, json={"result": [["1.0", "1.1"]], "id": 1})
        if method == "getMethodTypes":
            return httpx.Response(200, json={"results": [
                ["getScheduleList", ["stIdx", "cnt"], ["scheduleList"], "1.1"],
                ["actRegister", ["clientid"], [], "1.0"]], "id": 1})

        if not self._authorised(request):
            return httpx.Response(403, json={"error": [403, "Forbidden"], "id": 1})
        if method == "getStorageList":
            if not self.storage_supported or version not in self.storage_versions:
                return self._error(self.unsupported_code, "No such method")
            return httpx.Response(200, json={"result": [[{
                "mounted": "mounted", "freeCapacityMB": 500_000, "wholeCapacityMB": 2_000_000}]], "id": 1})
        if method == "getScheduleList":
            if self.schedule_list_failures:
                self.schedule_list_failures -= 1
                raise httpx.ConnectError("answer lost", request=request)
            if version not in self.schedule_versions:
                return self._error(self.unsupported_code, "No such method")
            rows = self.schedule_rows
            if version == "1.0":
                rows = [{k: v for k, v in r.items() if k != "eventId"} for r in rows]
            return httpx.Response(200, json={"result": [rows], "id": 1})
        if method == "getContentList":
            if version not in self.content_versions:
                return self._error(self.unsupported_code, "No such method")
            start, count = params[0]["stIdx"], params[0]["cnt"]
            source = params[0].get("source") or params[0].get("uri") or ""
            rows = self.station_rows if source.startswith("tv:") else self.content_rows
            return httpx.Response(200, json={"result": [rows[start:start + count]], "id": 1})
        if method == "getConflictScheduleList":
            return httpx.Response(200, json={"result": [self.conflict_rows], "id": 1})
        if method == "addSchedule":
            if version not in self.add_versions:
                return self._error(self.unsupported_code, "No such method")
            body = params[0]
            if "id" in body:      # 1.2 repeat change of a held row
                row = next((r for r in self.schedule_rows if r["id"] == body["id"]), None)
                if row is None:
                    return self._error(41200, "No such schedule")
                row["repeatType"] = body["repeatType"]
                if self.add_transport_failures:
                    self.add_transport_failures -= 1
                    raise httpx.ConnectError("answer lost", request=request)
                return httpx.Response(200, json={"result": [{"annotation": 0}], "id": 1})
            if any(r.get("eventId") == body.get("eventId") and body.get("eventId") is not None
                   and r["uri"] == body["uri"] for r in self.schedule_rows):
                return self._error(41222, "Already reserved")
            numbers = [int(r["id"].rsplit(".", 1)[1]) for r in self.schedule_rows
                       if r["id"].rsplit(".", 1)[-1].isdigit()]
            row = {"id": f"recording.{max(numbers, default=0) + 1}", "type": "recording",
                   "uri": body["uri"], "startDateTime": body["startDateTime"],
                   "durationSec": body["durationSec"], "title": body["title"],
                   "channelName": SECRET_STATION, "repeatType": body["repeatType"],
                   "overlapStatus": "notOverlapped", "recordingStatus": "notStarted",
                   "quality": "DR"}
            if body.get("eventId") is not None:
                row["eventId"] = body["eventId"]
            self.schedule_rows.append(row)
            if self.add_transport_failures:
                self.add_transport_failures -= 1
                raise httpx.ConnectError("answer lost", request=request)
            return httpx.Response(200, json={"result": [{"annotation": 0}], "id": 1})
        if method == "deleteSchedule":
            body = params[0][0] if isinstance(params[0], list) else params[0]
            if version != "1.0":
                return self._error(self.unsupported_code, "No such method")
            if not any(r["id"] == body["id"] for r in self.schedule_rows):
                return self._error(41200, "No such schedule")
            self.schedule_rows = [r for r in self.schedule_rows if r["id"] != body["id"]]
            if self.delete_transport_failures:
                self.delete_transport_failures -= 1
                raise httpx.ConnectError("answer lost", request=request)
            return httpx.Response(200, json={"result": [[]], "id": 1})
        return self._error(self.unsupported_code, "No such method")


class Harness:
    def __init__(self, tmp_path, tv: FakeTV, now_cell=None):
        self.tv = tv
        self.data_dir = tmp_path / "data"
        kwargs = {"transport": httpx.MockTransport(tv.handler)}
        if now_cell is not None:
            kwargs["now_fn"] = lambda: now_cell[0]
        self.service = TVService(data_dir=self.data_dir, **kwargs)
        settings = Settings(recorder_host="127.0.0.1", api_token=FULL_TOKEN, read_token=READ_TOKEN, proposal_token=PROP_TOKEN, db_path=str(tmp_path / "t.sqlite3"),
                            epg_refresh_on_start=False)
        bridge = Bridge(settings, FakeRecorder(), Store(settings.db_path))
        # A bare app with the bridge on state, as create_app leaves it: including the
        # router into create_app's app after the fact would put it behind the PWA
        # static mount. The coordinator includes it in create_app, before the mount.
        app = FastAPI()
        app.state.bridge = bridge
        app.include_router(make_router(self.service))
        self.app = app
        self.client = TestClient(app, client=("172.30.32.1", 12345))

    def __enter__(self):
        self.client.__enter__()
        return self

    def __exit__(self, *exc):
        self.client.__exit__(*exc)

    @property
    def credentials_path(self):
        return self.data_dir / "tv_credentials.json"

    def csrf(self) -> str:
        r = self.client.get("/api/v1/tv/status", headers=INGRESS)
        assert r.status_code == 200, r.text
        return r.json()["csrf_token"]

    def register(self):
        csrf = self.csrf()
        r = self.client.post("/api/v1/tv/register/start", headers=INGRESS,
                             json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf})
        assert r.status_code == 200 and r.json()["status"] == "pin_needed", r.text
        r = self.client.post("/api/v1/tv/register/confirm", headers=INGRESS,
                             json={"pin": self.tv.pin, "csrf_token": csrf})
        assert r.status_code == 200 and r.json()["status"] == "registered", r.text
        return r


@pytest.fixture
def tv():
    return FakeTV()


@pytest.fixture
def harness(tmp_path, tv):
    with Harness(tmp_path, tv) as h:
        yield h


def test_registration_flow_and_cookie_kept_server_side(harness):
    r = harness.register()
    assert "SECRET-COOKIE" not in r.text
    # persisted 0600, with the secrets inside the file and nowhere else
    mode = stat.S_IMODE(harness.credentials_path.stat().st_mode)
    assert mode == 0o600, oct(mode)
    saved = json.loads(harness.credentials_path.read_text())
    assert saved["host"] == HOST and saved["cookie"] == "SECRET-COOKIE-1" and saved["client_id"]
    status = harness.client.get("/api/v1/tv/status", headers=INGRESS)
    assert status.status_code == 200
    body = status.json()
    assert body["registered"] is True and body["host"] == HOST and body["model"] == "KJ-49X8500C"
    assert body["power"] == "active" and body["reachable"] is True
    assert body["needs_reregistration"] is False and body["cookie_expires_at"]
    assert "SECRET-COOKIE" not in status.text and saved["client_id"] not in status.text
    # the PIN went as Basic with an empty user, under the same client id as the start
    registers = [q for q in harness.tv.requests if q["method"] == "actRegister"]
    assert len(registers) == 2
    assert registers[0]["params"][0]["clientid"] == registers[1]["params"][0]["clientid"]
    assert "authorization" not in registers[0]["headers"]
    assert base64.b64decode(registers[1]["headers"]["authorization"][6:]) == b":1234"


def test_registration_requires_plaintext_http_risk_acknowledgement(harness):
    csrf = harness.csrf()
    r = harness.client.post(
        "/api/v1/tv/register/start", headers=INGRESS,
        json={"host": HOST, "csrf_token": csrf},
    )
    assert r.status_code == 400
    assert "暗号化されない HTTP" in r.json()["detail"]
    assert harness.tv.requests == []


def test_wrong_pin_can_be_retried_and_confirm_needs_start(harness):
    csrf = harness.csrf()
    r = harness.client.post("/api/v1/tv/register/confirm", headers=INGRESS,
                            json={"pin": "1234", "csrf_token": csrf})
    assert r.status_code == 409
    harness.client.post("/api/v1/tv/register/start", headers=INGRESS,
                        json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf})
    r = harness.client.post("/api/v1/tv/register/confirm", headers=INGRESS,
                            json={"pin": "9999", "csrf_token": csrf})
    assert r.status_code == 422
    assert harness.client.get("/api/v1/tv/status", headers=INGRESS).json()["pending_pin"] is True
    r = harness.client.post("/api/v1/tv/register/confirm", headers=INGRESS,
                            json={"pin": "123", "csrf_token": csrf})
    assert r.status_code == 422  # not four digits
    r = harness.client.post("/api/v1/tv/register/confirm", headers=INGRESS,
                            json={"pin": "1234", "csrf_token": csrf})
    assert r.status_code == 200


def test_registration_is_ingress_only_with_csrf(harness):
    for headers in (FULL, READ, PROP, {**PROP, **INGRESS}, {**FULL, **INGRESS}, {}):
        r = harness.client.post("/api/v1/tv/register/start", headers=headers,
                                json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": "x"})
        assert r.status_code == 403, (headers, r.text)
        r = harness.client.post("/api/v1/tv/register/confirm", headers=headers,
                                json={"pin": "1234", "csrf_token": "x"})
        assert r.status_code == 403
        assert harness.client.get("/api/v1/tv/status", headers=headers).status_code == 403
    # Ingress without / with a wrong CSRF token is refused too
    for csrf in ("", "wrong"):
        r = harness.client.post("/api/v1/tv/register/start", headers=INGRESS,
                                json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf})
        assert r.status_code == 403
    assert not [q for q in harness.tv.requests if q["method"] == "actRegister"]


def test_unregistered_is_a_clean_409(harness):
    status = harness.client.get("/api/v1/tv/status", headers=INGRESS).json()
    assert status["registered"] is False and status["host"] is None
    for path in ("/api/v1/tv/reservations", "/api/v1/tv/recordings", "/api/v1/tv/storage"):
        r = harness.client.get(path, headers=READ)
        assert r.status_code == 409 and "登録" in r.json()["detail"], (path, r.text)
    r = harness.client.get("/api/v1/tv/capabilities", headers=READ)
    assert r.status_code == 409


def test_read_roles_and_lists(harness):
    harness.register()
    for headers in (READ, FULL, PROP, INGRESS):
        r = harness.client.get("/api/v1/tv/reservations", headers=headers)
        assert r.status_code == 200, (headers, r.text)
        body = r.json()
        assert body["api_version"] == "1.1" and body["count"] == 1
        row = body["items"][0]
        assert row["title"] == SECRET_TITLE and row["event_id"] == "14792"
        assert row["broadcasting"] == "td" and row["service_id"] == 1024
        assert row["start_date_time_raw"] == "2026-12-22T21:00:00+0900"
        assert row["listed_by_times"] is False
        assert "SECRET-COOKIE" not in r.text
    assert harness.client.get("/api/v1/tv/reservations").status_code == 401
    assert harness.client.get("/api/v1/tv/reservations",
                              headers={"Authorization": "Bearer " + "nope"}).status_code == 401
    storage = harness.client.get("/api/v1/tv/storage", headers=READ).json()
    assert storage["supported"] is True and storage["mounted"] is True
    assert storage["free_mb"] == 500_000 and storage["free_bytes"] == 500_000 * 1_048_576
    recordings = harness.client.get("/api/v1/tv/recordings", headers=READ).json()
    assert recordings["api_version"] == "1.5"
    row = recordings["items"][0]
    assert row["duration_sec"] == 3540 and row["size_mb"] == 624
    assert row["is_protected"] is True and row["is_already_played"] is False
    assert row["genre_code"] == 48 and row["summary"] == "あらすじ"


def test_tv_reads_accept_ingress_session_and_refuse_spoofing(harness):
    """The PWA's TV tab in HA sidebar (Ingress, tokenless) reads the same lists
    a token does; nobody else does. A presented bearer is judged as a token
    even beside Ingress headers, and forged Ingress headers from a source
    outside the proxy allowlist grant nothing."""
    harness.register()
    reads = ("/api/v1/tv/reservations", "/api/v1/tv/recordings",
             "/api/v1/tv/storage", "/api/v1/tv/capabilities", "/api/v1/tv/status")
    for path in reads:
        assert harness.client.get(path, headers=INGRESS).status_code == 200, path
        assert harness.client.get(path).status_code in (401, 403), path
        # half an Ingress session is none: path without a user, user without a path
        assert harness.client.get(
            path, headers={"X-Ingress-Path": "/api/hassio_ingress/test"}).status_code in (401, 403), path
        assert harness.client.get(
            path, headers={"X-Remote-User-Name": "owner"}).status_code in (401, 403), path
        # an invalid bearer beside valid Ingress headers is still refused
        assert harness.client.get(
            path, headers={**INGRESS, "Authorization": "Bearer nope"}).status_code in (401, 403), path
    # the read token still reads every list; the proposal token reads the lists
    # but not the capability report, Ingress headers beside it notwithstanding
    for path in reads[:3]:
        assert harness.client.get(path, headers=READ).status_code == 200, path
        assert harness.client.get(path, headers=PROP).status_code == 200, path
    assert harness.client.get("/api/v1/tv/capabilities",
                              headers={**INGRESS, **PROP}).status_code == 403
    assert harness.client.get("/api/v1/tv/capabilities",
                              headers={**INGRESS, **READ}).status_code == 200
    # forged Ingress headers from a non-allowlisted source IP grant nothing
    with TestClient(harness.app, client=("192.168.1.99", 12345)) as direct:
        for path in reads:
            assert direct.get(path, headers=INGRESS).status_code in (401, 403), path
        # ...while a real read token from that same source still reads
        assert direct.get("/api/v1/tv/reservations", headers=READ).status_code == 200
    # writes stay closed to the read token: registration is Ingress-only (403),
    # and no list write endpoint exists at all (405)
    r = harness.client.post("/api/v1/tv/register/start", headers=READ,
                            json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": "x"})
    assert r.status_code == 403
    assert harness.client.post("/api/v1/tv/reservations", headers=READ, json={}).status_code == 405
    assert harness.client.post("/api/v1/tv/recordings", headers=READ, json={}).status_code == 405

    # the fields the TV tab renders, read the tokenless way
    row = harness.client.get("/api/v1/tv/reservations", headers=INGRESS).json()["items"][0]
    assert row["muse_created"] is False and row["repeat_type"] == "1"
    assert row["quality"] == "DR" and row["overlap_status"] == "notOverlapped"
    assert row["channel_name"] == SECRET_STATION
    assert row["start"] == "2026-12-22T21:00:00+09:00"
    assert row["end"] == "2026-12-22T22:00:00+09:00"
    rec = harness.client.get("/api/v1/tv/recordings", headers=INGRESS).json()["items"][0]
    assert rec["is_protected"] is True and rec["is_already_played"] is False
    assert rec["size_mb"] == 624 and rec["duration_sec"] == 3540
    assert rec["channel_name"] == SECRET_STATION
    assert rec["start"] == "2026-12-20T21:00:00+09:00"
    storage = harness.client.get("/api/v1/tv/storage", headers=INGRESS).json()
    assert storage == {"supported": True, "mounted": True,
                       "free_mb": 500_000, "total_mb": 2_000_000,
                       "free_bytes": 500_000 * 1_048_576, "total_bytes": 2_000_000 * 1_048_576}


def test_recordings_are_view_only(harness):
    harness.register()
    assert harness.client.delete("/api/v1/tv/recordings/x", headers=FULL).status_code in (404, 405)
    assert harness.client.post("/api/v1/tv/recordings", headers=FULL, json={}).status_code == 405
    assert harness.client.post("/api/v1/tv/reservations", headers=FULL, json={}).status_code == 405
    assert harness.client.delete("/api/v1/tv/reservations/recording.1",
                                 headers=FULL).status_code in (404, 405)


def test_capabilities_contain_no_titles_or_secrets(harness):
    harness.register()
    saved = json.loads(harness.credentials_path.read_text())
    for headers in (READ, FULL, INGRESS):
        r = harness.client.get("/api/v1/tv/capabilities", headers=headers)
        assert r.status_code == 200, r.text
        for secret in (SECRET_TITLE, SECRET_STATION, SECRET_MAC, "SECRET-COOKIE", saved["client_id"]):
            assert secret not in r.text, secret
        assert HOST not in r.text
        assert "host" not in r.json()
    assert harness.client.get("/api/v1/tv/capabilities", headers=PROP).status_code == 403
    body = harness.client.get("/api/v1/tv/capabilities", headers=READ).json()
    assert body["model"] == "KJ-49X8500C" and body["registered"] is True
    assert body["wake_on_lan"] == "present" and body["power"] == "active"
    assert [s["name"] for s in body["services"]] == ["system", "recording", "avContent", "accessControl"]
    labels = [t["label"] for t in body["trials"]]
    assert labels[0] == "getStorageList 1.1" and "getScheduleList 1.1" in labels
    assert "getContentList 1.5（録画）" in labels
    schedule = next(t for t in body["trials"] if t["label"] == "getScheduleList 1.1")
    assert schedule["rows"] == 1 and schedule["taken"] == 1
    assert "title:string" in schedule["fields"] and "eventId:string" in schedule["fields"]
    assert "uri: tv:isdbt?trip&srvName" in schedule["forms"]
    assert any(f.startswith("startDateTime: 9999-99-99T99:99:99+9999") for f in schedule["forms"])
    assert "type: recording" in schedule["forms"]


def test_capabilities_before_registration_has_no_trials(harness):
    csrf = harness.csrf()
    harness.client.post("/api/v1/tv/register/start", headers=INGRESS,
                        json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf})
    body = harness.client.get("/api/v1/tv/capabilities", headers=READ).json()
    assert body["registered"] is False and body["trials"] is None
    assert body["services"] and SECRET_TITLE not in json.dumps(body)


def test_schedule_list_falls_back_to_1_0(harness, tv):
    tv.schedule_versions = {"1.0"}
    harness.register()
    body = harness.client.get("/api/v1/tv/reservations", headers=READ).json()
    assert body["api_version"] == "1.0"
    row = body["items"][0]
    assert row["event_id"] is None and row["listed_by_times"] is True
    versions = [q["version"] for q in tv.requests if q["method"] == "getScheduleList"]
    assert versions == ["1.1", "1.0"]
    # the answering version is cached: the next read goes straight to 1.0
    harness.client.get("/api/v1/tv/reservations", headers=READ)
    versions = [q["version"] for q in tv.requests if q["method"] == "getScheduleList"]
    assert versions == ["1.1", "1.0", "1.0"]


def test_content_list_falls_back_and_size_may_be_missing(harness, tv):
    tv.content_versions = {"1.0"}
    tv.content_rows = [
        {"uri": "usb:recStorage?contentId=1", "title": "a", "startDateTime": "2026-12-20T21:00:00+0900",
         "durationSec": 3600, "fileSizeByte": -1, "isProtected": False, "isAlreadyPlayed": True},
        {"uri": "usb:recStorage?contentId=2", "title": "b", "startDateTime": "2026-12-20T22:00:00+0900",
         "durationSec": 1800, "isProtected": True, "isAlreadyPlayed": False},
        {"uri": "usb:recStorage?contentId=3", "title": "c", "startDateTime": "2026-12-20T23:00:00+0900",
         "durationSec": 1800, "fileSizeByte": 654_213_120, "isProtected": False, "isAlreadyPlayed": False},
        {"title": "no uri, left out", "startDateTime": "2026-12-20T23:00:00+0900"},
    ]
    harness.register()
    body = harness.client.get("/api/v1/tv/recordings", headers=READ).json()
    assert body["api_version"] == "1.0" and body["count"] == 3
    assert [r["size_mb"] for r in body["items"]] == [None, None, 624]
    assert body["items"][0]["is_already_played"] is True
    assert body["items"][1]["is_protected"] is True
    versions = [q["version"] for q in tv.requests if q["method"] == "getContentList"]
    assert versions == ["1.5", "1.2", "1.0"]
    # 1.2/1.0 ask by source, 1.5 by uri
    asked = [q["params"][0] for q in tv.requests if q["method"] == "getContentList"]
    assert "uri" in asked[0] and "source" in asked[1] and "source" in asked[2]



def test_content_list_error14_falls_back_like_the_kj(harness, tv):
    # KJ-49X8500C measured 2026-12-21: getContentList 1.5 -> error 14 (unsupported
    # version), 1.2 -> rows. Falling back only on 12 left its recordings unreadable.
    tv.unsupported_code = 14
    tv.content_versions = {"1.2", "1.0"}
    harness.register()
    body = harness.client.get("/api/v1/tv/recordings", headers=READ).json()
    assert body["api_version"] == "1.2" and body["count"] == 1
    versions = [q["version"] for q in tv.requests if q["method"] == "getContentList"]
    assert versions == ["1.5", "1.2"]


def test_content_list_all_versions_unsupported_is_a_clean_error(harness, tv):
    tv.unsupported_code = 14
    tv.content_versions = set()
    harness.register()
    r = harness.client.get("/api/v1/tv/recordings", headers=READ)
    assert r.status_code == 502 and "getContentList" in r.json()["detail"]
    versions = [q["version"] for q in tv.requests if q["method"] == "getContentList"]
    assert versions == ["1.5", "1.2", "1.0"]


def test_real_tv_errors_do_not_fall_through_versions(harness, tv):
    # error 7 (illegal state) is a real failure, not a missing version: it must
    # surface at once, never be masked by trying older versions into an empty list
    tv.unsupported_code = 7
    tv.content_versions = set()
    tv.schedule_versions = set()
    harness.register()
    for path, method in (("/api/v1/tv/recordings", "getContentList"),
                         ("/api/v1/tv/reservations", "getScheduleList")):
        r = harness.client.get(path, headers=READ)
        assert r.status_code == 502 and "7" in r.json()["detail"], (path, r.text)
        asked = [q["version"] for q in tv.requests if q["method"] == method]
        assert len(asked) == 1, (path, asked)

def test_recordings_are_paged(harness, tv):
    tv.content_rows = [dict(CONTENT_ROW_15, uri=f"usb:recStorage?contentId={i}") for i in range(51)]
    harness.register()
    body = harness.client.get("/api/v1/tv/recordings", headers=READ).json()
    assert body["count"] == 51
    starts = [q["params"][0]["stIdx"] for q in tv.requests if q["method"] == "getContentList"]
    assert starts == [0, 50]


def test_storage_unsupported_is_not_an_error(harness, tv):
    tv.storage_supported = False
    harness.register()
    body = harness.client.get("/api/v1/tv/storage", headers=READ).json()
    assert body == {"supported": False, "mounted": False, "free_mb": None, "total_mb": None,
                    "free_bytes": None, "total_bytes": None}


def test_cookie_renewed_past_half_its_life(tmp_path, tv):
    tv.max_age = 100
    now = [datetime(2026, 12, 21, tzinfo=UTC)]
    with Harness(tmp_path, tv, now_cell=now) as harness:
        harness.register()
        assert json.loads(harness.credentials_path.read_text())["cookie"] == "SECRET-COOKIE-1"
        now[0] += timedelta(seconds=60)     # past half of Max-Age 100
        r = harness.client.get("/api/v1/tv/reservations", headers=READ)
        assert r.status_code == 200 and "SECRET-COOKIE" not in r.text
        assert json.loads(harness.credentials_path.read_text())["cookie"] == "SECRET-COOKIE-2"
        registers = [q for q in tv.requests if q["method"] == "actRegister"]
        assert len(registers) == 3 and "authorization" not in registers[-1]["headers"]
        schedule = [q for q in tv.requests if q["method"] == "getScheduleList"][-1]
        assert schedule["headers"]["cookie"] == "auth=SECRET-COOKIE-2"


def test_refused_cookie_surfaces_needs_reregistration(harness, tv):
    harness.register()
    tv.deregister()
    r = harness.client.get("/api/v1/tv/reservations", headers=READ)
    assert r.status_code == 409 and "もう一度登録" in r.json()["detail"]
    status = harness.client.get("/api/v1/tv/status", headers=INGRESS).json()
    assert status["needs_reregistration"] is True and status["registered"] is True


def test_standby_and_non_television_and_bad_host(harness, tv):
    csrf = harness.csrf()
    tv.power = "standby"
    r = harness.client.post("/api/v1/tv/register/start", headers=INGRESS,
                            json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf})
    assert r.status_code == 409 and "画面が消えている" in r.json()["detail"]
    tv.power, tv.category = "active", "recorder"
    r = harness.client.post("/api/v1/tv/register/start", headers=INGRESS,
                            json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf})
    assert r.status_code == 422
    tv.category = "tv"
    for host in ("http://192.0.2.50/", "192.0.2.50/path", "user@192.0.2.50", "", "a b"):
        r = harness.client.post("/api/v1/tv/register/start", headers=INGRESS,
                                json={"host": host, "accept_plaintext_http_risk": True, "csrf_token": csrf})
        assert r.status_code == 422, host


def test_reregistering_same_television_needs_no_pin(harness, tv):
    harness.register()
    tv.power = "standby"     # a registered client renews even in standby
    csrf = harness.csrf()
    r = harness.client.post("/api/v1/tv/register/start", headers=INGRESS,
                            json={"host": HOST, "accept_plaintext_http_risk": True, "csrf_token": csrf})
    assert r.status_code == 200 and r.json()["status"] == "registered"


def test_host_time_and_channel_parsing():
    assert validate_host(" Bravia.local ") == "bravia.local"
    assert validate_host("192.0.2.50:8080") == "192.0.2.50:8080"
    assert validate_host("[2001:db8::1]:80") == "[2001:db8::1]:80"
    for bad in ("http://x", "x/y", "x:99999", "2001:db8::1", "-bad-", ""):
        with pytest.raises(TVBadHost):
            validate_host(bad)
    assert parse_time("2026-12-22T21:00:00+0900").utcoffset() == timedelta(hours=9)
    assert parse_time("2026-12-22T21:00:00+09:00").hour == 21
    assert parse_time("2026-12-22T21:00:00").utcoffset() == timedelta(hours=9)
    assert parse_time("not a time") is None and parse_time(None) is None
    assert channel_of("tv:isdbbs?trip=4.16625.101&srvName=x&y") == ("bs", 101)
    assert channel_of("tv:isdbt?trip=1.2.70000") == (None, None)
    assert channel_of("usb:recStorage?contentId=1") == (None, None)


def test_credential_file_mode_and_round_trip(tmp_path):
    from bdzbridge.tv.client import TVCredentials
    store = CredentialFile(tmp_path / "sub" / "tv_credentials.json")
    assert store.load() is None
    store.save(TVCredentials(host=HOST, client_id="id", cookie="c",
                             cookie_received=datetime(2026, 12, 21, tzinfo=UTC),
                             cookie_max_age=100))
    assert stat.S_IMODE(store.path.stat().st_mode) == 0o600
    loaded = store.load()
    assert loaded.host == HOST and loaded.cookie == "c"
    assert loaded.renewal_due(datetime(2026, 12, 21, tzinfo=UTC) + timedelta(seconds=51))
    assert not loaded.renewal_due(datetime(2026, 12, 21, tzinfo=UTC) + timedelta(seconds=49))
