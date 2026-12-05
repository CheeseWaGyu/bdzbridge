from __future__ import annotations

import asyncio
import time
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta

import httpx
import pytest
from fastapi.testclient import TestClient

from bdzbridge.api.app import create_app
from bdzbridge.config import Settings
from bdzbridge.recorder import wol, xsrs
from bdzbridge.recorder.epg import JST, Program, Service
from bdzbridge.recorder.logo import Logo, with_palette
from bdzbridge.recorder.xsrs import (
    Disk,
    RecordedTitle,
    RecorderRule,
    Reservation,
    XsrsClient,
    XsrsError,
    parse_recorder_rule,
    parse_reservation,
)
from bdzbridge.state import Bridge
from bdzbridge.store import Store
from tests.test_logo import make_png

TOKEN = "t"
H = {"Authorization": f"Bearer {TOKEN}"}
# what the fake recorder says a recording is about, unless a test says otherwise: as long as a real one, since a
# text under twenty characters is not taken to tell one broadcast from another
SUMMARY = "録画したドラマのあらすじ。主人公が架空の町で起きた事件を追う。"


def make_services() -> list[Service]:
    day = datetime(2026, 9, 14, 5, 0, tzinfo=JST)
    nhk = Service(1024, "ＮＨＫ総合１・東京", [
        Program(1024, 14792, day, day + timedelta(hours=1), "サンプルニュース　あさの放送", "朝のニュース", "詳細テキスト",
                genres=[(0, 0), (0, 1)], copy_control=2, parental_rating=0),
        Program(1024, 14793, day + timedelta(hours=1), day + timedelta(hours=1, minutes=15), "あさのサンプル", "生活情報", "",
                genres=[(2, 4)]),
        Program(1024, 14800, day + timedelta(days=1, hours=15), day + timedelta(days=1, hours=16), "翌日の番組", "", "x"),
        Program(1024, 14794, day + timedelta(hours=16), day + timedelta(hours=17), "日曜劇場「ＳＡＭＰＬＥ」", "", ""),
    ])
    sub = Service(1025, "ＮＨＫ総合２・東京", [
        Program(1025, 14792, day, day + timedelta(hours=1), ref_service_id=1024, ref_event_id=14792),
    ])
    return [nhk, sub]


@pytest.fixture
def services():
    return make_services()


# --- a recorder that answers like a BDZ but lives in memory, and the API client around it ---

class FakeXsrs:
    def __init__(self):
        self.reservations: list[Reservation] = []
        self.conflict_with: list[Reservation] = []
        self.created: list[str] = []
        self.recorder_rules: list[RecorderRule] = []

    async def list_reservations(self, count=200):
        return list(self.reservations)

    async def conflicts(self, elements):
        return list(self.conflict_with)

    async def create_reservation(self, elements):
        item = ET.fromstring(elements).find("{urn:schemas-xsrs-org:metadata-1-0/x_srs/}item")
        item.set("id", f"0x{len(self.created) + 1:016x}")
        r = parse_reservation(item)
        r.creator = "2200"
        self.reservations.append(r)
        self.created.append(elements)
        return r.id

    async def update_reservation(self, elements):
        item = ET.fromstring(elements).find("{urn:schemas-xsrs-org:metadata-1-0/x_srs/}item")
        r = parse_reservation(item)
        r.creator = "2200"
        self.reservations = [r if x.id == r.id else x for x in self.reservations]
        self.created.append(elements)

    async def delete_reservation(self, rid):
        self.reservations = [r for r in self.reservations if r.id != rid]

    # the recorder's own keyword conditions: it assigns the id and composes the name itself
    async def list_recorder_rules(self):
        return list(self.recorder_rules)

    async def create_recorder_rule(self, elements):
        obj = ET.fromstring(elements).find("{urn:schemas-xsrs-org:metadata-1-0/x_srs/}object")
        obj.set("id", f"0x{0x1702 + 0x1000 * len(self.recorder_rules):08x}")
        rule = parse_recorder_rule(obj)
        rule.name = "/".join(rule.keywords)
        self.recorder_rules.append(rule)
        self.created.append(elements)
        return rule.id

    async def delete_recorder_rule(self, rid):
        self.recorder_rules = [r for r in self.recorder_rules if r.id != rid]

    def _titles(self):
        deleted = getattr(self, "deleted", set())
        extra = getattr(self, "extra_titles", [])
        all_ = extra + [RecordedTitle("0x0000010000034d78", "録画したドラマ", datetime(2026, 9, 13, 21, 0, tzinfo=JST), 4148, 2, 1048, 230,
                              False, True, "HDD", 4376, genre_code=48),
                RecordedTitle("0x0000010000034d79", "録画したドラマ　第２話[字]", datetime(2026, 9, 12, 21, 0, tzinfo=JST), 3600, 2, 1048, 230,
                              True, False, "HDD", 4000, genre_code=48, last_played=datetime(2026, 9, 13, 1, 0, tzinfo=JST), resume_sec=754),
                RecordedTitle("0x0000010000034d7a", "別の番組[字]", datetime(2026, 9, 11, 21, 0, tzinfo=JST), 1800, 2, 1024, 240,
                              False, False, "HDD", 900, genre_code=0),
                RecordedTitle("0x0000010000034d7b", "録画したドラマ[再]", datetime(2026, 9, 10, 15, 0, tzinfo=JST), 4150, 2, 1049, 230,
                              False, False, "HDD", 4300, genre_code=48, resume_sec=0)]
        return [t for t in all_ if t.id not in deleted]

    async def list_titles_all(self, page=200, destination=None):
        if destination == "USBHDD":
            if error := getattr(self, "usb_titles_error", None):
                raise error
            return list(getattr(self, "usb_titles", []))
        return self._titles()

    async def title_detail(self, title_id):
        if error := getattr(self, "detail_errors", {}).get(title_id):
            raise error
        summaries = getattr(self, "summaries", {})
        return {"summary": summaries.get(title_id, SUMMARY), "details": ["番組内容 本文"]}

    async def power_on(self):
        self.powered = getattr(self, "powered", 0) + 1
        return "PowerOn"

    def __init_playback__(self):
        pass

    async def play_status(self):
        st = getattr(self, "_play", None)
        return st or {"powerstatus": "PowerOn", "playstatus": "Stopped"}

    async def play_control(self, title_id, operation, position=0):
        self.plays = getattr(self, "plays", []) + [(title_id, operation, position)]
        if operation == "play":
            self._play = {"powerstatus": "PowerOn", "playstatus": "Playing", "item": title_id, "position": "7", "chapterNumber": "2"}
        elif operation == "pause":
            self._play = dict(self._play, playstatus="Paused" if self._play["playstatus"] == "Playing" else "Playing")
        else:
            self._play = {"powerstatus": "PowerOn", "playstatus": "Stopped"}

    async def firmware_version(self):
        return "35.003.1"

    async def delete_title(self, title_id):
        await asyncio.sleep(getattr(self, "delay", 0))
        if title_id not in {t.id for t in self._titles()}:
            raise XsrsError("X_DeleteTitle", 500, "701")
        self.deleted = getattr(self, "deleted", set()) | {title_id}

    async def update_title(self, elements):
        item = ET.fromstring(elements).find("{urn:schemas-xsrs-org:metadata-1-0/x_srs/}item")
        self.title_updates = getattr(self, "title_updates", []) + [(item.get("id"), {c.tag.split("}")[-1]: c.text for c in item})]

    async def record_destination_info(self, destination="HDD"):
        return {"total_bytes": 4_294_967_296_000, "free_bytes": 8_556_380_160}

    async def internal_disk(self):
        """The internal disk as a 4 TB recorder describes it, or what a test set (`internal`: a Disk, None, or an
        exception to raise)."""
        internal = getattr(self, "internal", xsrs.Disk("HDD", "", True, 8_556, 4_000_000, ""))
        if isinstance(internal, Exception):
            raise internal
        return internal

    async def usb_disk(self):
        if error := getattr(self, "usb_error", None):
            raise error
        return getattr(self, "usb", None)


class FakeRecorder:
    def __init__(self):
        self.xsrs = FakeXsrs()
        self.lock = asyncio.Lock()
        self.info = None
        self.host = "127.0.0.1"

    async def discover(self):
        from bdzbridge.recorder.client import RecorderInfo
        self.info = RecorderInfo("127.0.0.1", "BDR - TEST", "BDZ-TEST", "BDZ-TEST", True, "uuid:x")
        return self.info

    async def fetch_epg(self, bt):
        return make_services() if bt == "td" else None

    async def fetch_logos(self, bt):
        return [Logo(11, 1024, with_palette(make_png()))] if bt == "td" else None


    async def close(self):
        pass


@pytest.fixture(autouse=True)
def no_wait_after_a_busy_recorder(monkeypatch):
    monkeypatch.setattr(xsrs, "BUSY_DELAY", (0, 0))


@pytest.fixture
def client(tmp_path, monkeypatch):

    async def _reachable(host, port, timeout=2.0):  # nothing listens on 64220 in tests: pretend the recorder answers
        return True

    monkeypatch.setattr(wol, "port_open", _reachable)
    settings = Settings(recorder_host="127.0.0.1", api_token=TOKEN, db_path=str(tmp_path / "t.sqlite3"),
                       epg_refresh_on_start=False)
    store = Store(settings.db_path)
    store.replace_services("td", make_services())
    bridge = Bridge(settings, FakeRecorder(), store)
    bridge.clock = lambda: datetime(2026, 9, 14, 4, 30, tzinfo=JST)  # the morning of the guide in make_services
    app = create_app(settings, bridge)
    with TestClient(app) as c:
        c.bridge = bridge
        yield c


class FakeNotifier:
    configured = email_configured = True
    webhook_configured = False

    def __init__(self):
        self.sent = []
        self.s = type("S", (), {"notify_to": "me@example.com", "notify_free_gb": 50.0})()

    async def send(self, subject, body):
        self.sent.append((subject, body))
        return ["email"]


def usb_disk(name="ＵＳＢ ＨＤＤ１", free_mb=500_000, total_mb=2_000_000, registered="2026-01-02T03:04:05+0900", mounted=True):
    return Disk("USBHDD", name, mounted, free_mb, total_mb, registered)


def autorec_client(client):
    client.bridge.notifier = FakeNotifier()
    return client


def wait_job(client, job_id):
    for _ in range(200):
        r = client.get(f"/api/v1/jobs/{job_id}", headers=H).json()
        if r["finished"]:
            return r
        time.sleep(0.02)
    raise AssertionError("job did not finish")


def make_title(tid, title, start, duration=1800, **kw):

    args = {"id": tid, "title": title, "start": start, "duration_sec": duration, "broadcasting_type": 2, "service_id": 1024,
            "quality_code": 230, "protected": False, "is_new": True, "destination": "HDD", "size_mb": 1000, "genre_code": 48}
    args.update(kw)
    return RecordedTitle(**args)


async def free_space(free_bytes):
    return {"total_bytes": 4_000_000_000_000, "free_bytes": int(free_bytes)}


# --- the real SOAP client, answered in the process ---

def soap_answer(action: str, inner: str = "") -> str:
    """A SOAP answer shaped as the recorder's services give one, with `inner` in the action's response element."""
    return ('<?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">'
            f'<s:Body><u:{action}Response xmlns:u="urn:schemas-xsrs-org:service:X_ScheduledRecording:2">{inner}'
            f"</u:{action}Response></s:Body></s:Envelope>")


def recorder_answering(answer) -> XsrsClient:
    """An XsrsClient whose requests go to `answer(action)`, which returns the (status, body) to reply with."""
    def handler(request: httpx.Request) -> httpx.Response:
        status, body = answer(request.headers["SOAPACTION"].strip('"').split("#")[1])
        return httpx.Response(status, text=body)
    return XsrsClient("192.0.2.10", httpx.AsyncClient(transport=httpx.MockTransport(handler)))
