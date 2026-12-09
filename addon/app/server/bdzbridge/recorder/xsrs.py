"""SOAP client for the recorder's X_ScheduledRecording (XSRS) and X_PvrControl UPnP services (port 64220).

Request shapes verified on BDZ-FBT4100 (docs/xsrs-api.md).
No authentication is required on the LAN.
"""
from __future__ import annotations

import asyncio
import html
import random
import xml.etree.ElementTree as ET
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from datetime import datetime, timedelta

import httpx

from .epg import JST

XSRS_TYPE = "urn:schemas-xsrs-org:service:X_ScheduledRecording:2"
PVR_TYPE = "urn:schemas-s-bras-org:service:X_PvrControl:1"
CDS_TYPE = "urn:schemas-upnp-org:service:ContentDirectory:1"
XSRS_NS = "urn:schemas-xsrs-org:metadata-1-0/x_srs/"
_CLIENT_HEADERS = {
    "Content-Type": 'text/xml; charset="utf-8"',
    "Accept-Language": "ja",
}


# The official client sends no SearchCriteria for the internal disk, and `recordDestinationID="USBHDD"`
# (no spaces, quoted) only when listing a USB one. A value the recorder cannot parse silently matches
# everything rather than failing (docs/upnp/service-sweep.md), so an HDD filter was never observable.
_DESTINATION_HDD = ""


# Codes seen on a BDZ-FBT4100. The full list with what produces each one is in docs/xsrs-api.md.
_ERROR_TEXT = {
    "402": "レコーダーがこの要求を受け付けませんでした",
    "804": "レコーダーにこの予約がありません",
    "820": "レコーダーにこの録画がありません",
    "831": "このチャンネルは受信できないため、番組を選んだ予約ができません。"
           "契約やアンテナの設定を確かめてください",
    "877": "保護されているため削除できません。先に保護を解除してください",
    "880": "レコーダーが待機状態です。先に電源を入れてください",
    "892": "レコーダーにこの条件がありません",
}


# A 503 is the recorder busy with another client, the app or a phone among them, and says nothing about this
# request, so it is sent again: twice, 0.5 to 1 second apart, as the app does (docs/porting.md).
BUSY_RETRIES = 2
BUSY_DELAY = (0.5, 1.0)


async def past_busy(send: Callable[[], Awaitable[httpx.Response]]) -> httpx.Response:
    """The answer to a request, sent again while the recorder says it is busy. The caller holds the recorder's lock."""
    r = await send()
    for _ in range(BUSY_RETRIES):
        if r.status_code != 503:
            break
        await asyncio.sleep(random.uniform(*BUSY_DELAY))
        r = await send()
    return r


class XsrsError(Exception):
    def __init__(self, action: str, status: int, code: str | None, body: str = ""):
        super().__init__(f"{action} failed: HTTP {status} UPnP error {code}")
        self.action, self.status, self.code, self.body = action, status, code, body

    @property
    def explanation(self) -> str:
        """What to put in front of the reader; the web app shows this. Japanese, with the code and the
        action kept in it so that a report of it can be looked up in docs/xsrs-api.md."""
        if text := _ERROR_TEXT.get(self.code or ""):
            return f"{text} ({self.code}: {self.action})"
        if self.code:
            return f"レコーダーがエラーを返しました ({self.code}: {self.action}, HTTP {self.status})"
        if self.busy:
            return ("レコーダーがほかの要求を処理していて、応答できませんでした。"
                    f"しばらくしてから、もう一度お試しください (503: {self.action})")
        if self.status == 200:  # a 200 with no code in it is one whose body could not be read
            return f"レコーダーの応答を読み取れませんでした ({self.action})"
        return f"レコーダーが HTTP {self.status} を返しました ({self.action})"

    @property
    def busy(self) -> bool:
        """The recorder answered 503: it serves one request at a time, and this one arrived while it was busy with
        somebody else's -- the official app, the iOS app. It said nothing about the request itself."""
        return self.status == 503


@dataclass
class Reservation:
    id: str
    title: str
    start: datetime
    duration_sec: int
    repeat_code: str
    broadcasting_type: int
    service_id: int
    event_id: int | None
    quality_code: int
    recording: bool
    conflict: bool
    destination: str
    size_mb: int | None
    creator: str | None
    genre_code: int | None = None  # genreID: ARIB content nibbles as level1 * 16 + level2


@dataclass
class RecordedTitle:
    id: str
    title: str
    start: datetime
    duration_sec: int
    broadcasting_type: int
    service_id: int
    quality_code: int
    protected: bool
    is_new: bool
    destination: str
    size_mb: int | None
    # The recorder is writing to this one now. It lists a recording from the moment it starts, and refuses to
    # delete one in progress -- with a bare HTTP 500, which says nothing to anybody.
    recording: bool = False
    genre_code: int | None = None
    last_played: datetime | None = None  # lastPlaybackTime
    resume_sec: int | None = None        # its resumePoint attribute: where playback stopped


def _genre_code(item: ET.Element) -> int | None:
    g = _text(item, "genreID", "")
    return int(g) if g.isdigit() else None


def _fmt_start(dt: datetime) -> str:
    # The recorder accepts "+09:00" but rejects "+0900".
    return dt.astimezone(JST).replace(microsecond=0).isoformat()


def _parse_dt(s: str) -> datetime:
    s = s.strip()
    if len(s) >= 5 and s[-5] in "+-" and s[-3] != ":":
        s = s[:-2] + ":" + s[-2:]
    return datetime.fromisoformat(s)


def _matching_id(service_id: int, event_id: int) -> str:
    return f",,{service_id:#x},{event_id:#x}"


def _parse_matching_id(text: str | None) -> int | None:
    if not text:
        return None
    parts = text.split(",")
    try:
        return int(parts[-1], 16)
    except ValueError:
        return None


def build_create_elements(*, title: str, start: datetime, duration_sec: int, repeat_code: str, broadcasting_type: int,
                          service_id: int, quality_code: int, event_id: int | None = None,
                          destination: str = "HDD") -> str:
    """The exact <Elements> payload the official app sends to X_CreateRecordSchedule."""
    matching = (f'<desiredMatchingID type="SI_PROGRAMID">{_matching_id(service_id, event_id)}</desiredMatchingID>'
                if event_id is not None else "")
    return (
        f'<xsrs xmlns="{XSRS_NS}"><item id="">'
        f"<title>{html.escape(title, quote=False)}</title>"
        f"<scheduledStartDateTime>{_fmt_start(start)}</scheduledStartDateTime>"
        f"<scheduledDuration>{int(duration_sec)}</scheduledDuration>"
        f"<scheduledConditionID>{repeat_code}</scheduledConditionID>"
        f'<scheduledChannelID broadcastingType="{broadcasting_type}" channelType="2">{service_id:#06x}</scheduledChannelID>'
        f"{matching}"
        f"<desiredQualityMode>{quality_code}</desiredQualityMode>"
        "<priorityFlag>0</priorityFlag>"
        f"<recordDestinationID>{destination}</recordDestinationID>"
        '<portableRecordFile target="preselect" transferPath="none"></portableRecordFile>'
        "</item></xsrs>"
    )


def build_title_update_elements(title_id: str, *, title: str | None = None, protected: bool | None = None,
                                is_new: bool | None = None) -> str:
    """X_UpdateTitle payload: the title's id plus only the properties to change."""
    props = ""
    if title is not None:
        props += f"<title>{html.escape(title, quote=False)}</title>"
    if protected is not None:
        props += f"<titleProtectFlag>{int(protected)}</titleProtectFlag>"
    if is_new is not None:
        props += f"<titleNewFlag>{int(is_new)}</titleNewFlag>"
    return f'<xsrs xmlns="{XSRS_NS}"><item id="{title_id}">{props}</item></xsrs>'


def build_update_elements(reservation_id: str, **kwargs) -> str:
    """Same item as for creation, with the id set. Verified on BDZ-FBT4100: changes quality/repeat in place."""
    return build_create_elements(**kwargs).replace('<item id="">', f'<item id="{reservation_id}">', 1)


@dataclass
class Disk:
    """One of the disks the recorder records to, as X_GetMediaInfo describes it. The USB slot is one id; the disk
    behind it can change: unplugged, swapped, or renamed on the recorder's own screen (docs/xsrs-api.md)."""
    destination: str
    name: str             # the recorder's name for it, which its owner can change there
    mounted: bool
    free_mb: int | None   # in the recorder's MB, 10^6 bytes
    total_mb: int | None
    registered: str       # never read as a time, only compared: it tells one registered disk from another

    @property
    def takes_recordings(self) -> bool:
        return self.mounted and (self.total_mb or 0) > 0

    @property
    def free_bytes(self) -> int | None:
        return self.free_mb * 1_000_000 if self.free_mb is not None and (self.total_mb or 0) > 0 else None

    @property
    def total_bytes(self) -> int | None:
        return self.total_mb * 1_000_000 if self.total_mb else None

    @property
    def identity(self) -> str:
        """What tells this disk from another in the same slot. A renamed disk counts as another, the safe way."""
        return f"{self.destination}\n{self.registered}\n{self.name}"


def parse_disk(result: str, destination: str) -> Disk | None:
    """The disk in an X_GetMediaInfo result, read by name wherever it stands so that another model's wrapping reads
    too. None for an empty answer, one that is not XML, and one without <mount>, none of which describes a disk."""
    try:
        root = ET.fromstring(result)
    except ET.ParseError:
        return None

    def value(tag: str) -> str | None:
        el = next((e for e in root.iter() if e.tag.split("}")[-1] == tag), None)
        return (el.text or "").strip() if el is not None else None

    def number(tag: str) -> int | None:
        text = value(tag)
        return int(text) if text and text.isdigit() else None

    if (mount := value("mount")) is None:
        return None
    return Disk(destination, value("name") or "", mount == "1", number("remain"), number("total"),
                value("registeredTime") or "")


def _soap_body(stype: str, action: str, args: list[tuple[str, object]]) -> bytes:
    inner = "".join(f"<{k}>{html.escape(str(v))}</{k}>" for k, v in args)
    return (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/" '
        'xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>'
        f'<u:{action} xmlns:u="{stype}">{inner}</u:{action}></s:Body></s:Envelope>'
    ).encode()


def _find_text(root: ET.Element, tag: str) -> str | None:
    el = next((e for e in root.iter() if e.tag.split("}")[-1] == tag), None)
    return el.text if el is not None else None


def _items(result_xml: str) -> list[ET.Element]:
    if not result_xml.strip():
        return []
    root = ET.fromstring(result_xml)
    return [e for e in root.iter() if e.tag.split("}")[-1] == "item"]


def _child(item: ET.Element, tag: str) -> ET.Element | None:
    return next((c for c in item if c.tag.split("}")[-1] == tag), None)


def _text(item: ET.Element, tag: str, default: str = "") -> str:
    c = _child(item, tag)
    if c is None or c.text is None:
        return default
    return "".join(ch for ch in c.text if ch >= " " or ch == "\n")


def parse_reservation(item: ET.Element) -> Reservation:
    ch = _child(item, "scheduledChannelID")
    return Reservation(
        id=item.get("id", ""),
        title=_text(item, "title"),
        start=_parse_dt(_text(item, "scheduledStartDateTime")),
        duration_sec=int(_text(item, "scheduledDuration", "0")),
        repeat_code=_text(item, "scheduledConditionID", "1"),
        broadcasting_type=int(ch.get("broadcastingType", "0")) if ch is not None else 0,
        service_id=int((ch.text or "0x0"), 16) if ch is not None else 0,
        event_id=_parse_matching_id(_text(item, "desiredMatchingID", "") or None),
        quality_code=int(_text(item, "desiredQualityMode", "0")),
        recording=_text(item, "recordingFlag", "0") == "1",
        conflict=_text(item, "conflictID", "0") != "0",
        destination=_text(item, "recordDestinationID", "HDD"),
        size_mb=int(_text(item, "recordSize")) if _text(item, "recordSize") else None,
        creator=_text(item, "reservationCreatorID", "") or None,
        genre_code=_genre_code(item),
    )


def parse_title(item: ET.Element) -> RecordedTitle:
    ch = _child(item, "scheduledChannelID")
    lp = _child(item, "lastPlaybackTime")
    return RecordedTitle(
        id=item.get("id", ""),
        title=_text(item, "title"),
        start=_parse_dt(_text(item, "scheduledStartDateTime")),
        duration_sec=int(_text(item, "scheduledDuration", "0")),
        broadcasting_type=int(ch.get("broadcastingType", "0")) if ch is not None else 0,
        service_id=int((ch.text or "0x0"), 16) if ch is not None else 0,
        quality_code=int(_text(item, "desiredQualityMode", "0")),
        protected=_text(item, "titleProtectFlag", "0") == "1",
        is_new=_text(item, "titleNewFlag", "0") == "1",
        recording=_text(item, "recordingFlag", "0") == "1",
        destination=_text(item, "recordDestinationID", "HDD"),
        size_mb=int(_text(item, "recordSize")) if _text(item, "recordSize") else None,
        genre_code=_genre_code(item),
        last_played=_parse_dt(lp.text) if lp is not None and lp.text and lp.text[:1].isdigit() else None,  # "notplayed" otherwise
        resume_sec=int(lp.get("resumePoint")) if lp is not None and (lp.get("resumePoint") or "").isdigit() else None,
    )


@dataclass
class RecorderRule:
    """One of the recorder's own おまかせ・まる録 conditions: what the box records by itself, by keyword.

    The channel narrowing the box can hold is neither reported nor accepted over the LAN, so it is not here.
    A condition read this way and written back would lose it, which is why there is no update, only
    create and delete (docs/xsrs-api.md).
    """
    id: str
    name: str                    # composed by the recorder from genre and keywords; whatever is sent is replaced
    keywords: list[str]
    excluded: list[str]
    logic: str                   # OR: any keyword matches; AND: all of them
    genre_level1: int | None     # ARIB level-1 genre; on the wire as hex, 0x50 (type="2") or 0x5* (type="3")
    genre_level2: int | None     # the sub-genre; None means the whole level-1 genre, the 0x5* form
    time_scope: str              # ALL, MORNING, AFTERNOON, NIGHT, MIDNIGHT
    broadcasting_scope: str      # ALL, TRD, BSD, CSD, ADVBSD, ADVCSD
    quality_code: int | None     # 録画モード(地上/BS/CS); only sent for Filter "*", and only if the scope covers those
    quality_code_4k: int | None  # 録画モード(BS4K/CS4K); likewise, and the recorder defaults it to 100 (DR)
    destination: str


def _objects(result_xml: str) -> list[ET.Element]:
    if not result_xml.strip():
        return []
    root = ET.fromstring(result_xml)
    return [e for e in root.iter() if e.tag.split("}")[-1] == "object"]


def _texts(item: ET.Element, tag: str) -> list[str]:
    return [c.text or "" for c in item if c.tag.split("}")[-1] == tag]


def _genre_levels(text: str) -> tuple[int | None, int | None]:
    """`0x50` is level 5, sub-genre 0; `0x5*` (the recorder's type="3") is level 5, any sub-genre."""
    t = text.strip().lower()
    if not t.startswith("0x"):
        return (int(t) >> 4, int(t) & 0xF) if t.isdigit() else (None, None)
    t = t[2:]
    try:
        if t.endswith("*"):
            return int(t[:-1], 16), None
        code = int(t, 16)
        return code >> 4, code & 0xF
    except ValueError:
        return None, None


def parse_recorder_rule(obj: ET.Element) -> RecorderRule:
    setting = _child(obj, "searchSetting")
    if setting is None:
        setting = ET.Element("searchSetting")
    level1, level2 = _genre_levels(_text(setting, "genreID", ""))
    quality = _text(obj, "desiredQualityMode", "")
    quality_4k = _text(obj, "desiredQualityModeForAdvanced", "")
    return RecorderRule(
        id=obj.get("id", ""),
        name=_text(setting, "name"),
        keywords=_texts(setting, "keyword"),
        excluded=_texts(setting, "excludeKeyword"),
        logic=setting.get("logic", "OR"),
        genre_level1=level1,
        genre_level2=level2,
        time_scope=_text(setting, "timeScope", "ALL"),
        broadcasting_scope=_text(setting, "broadcastTypeScope", "ALL"),
        quality_code=int(quality) if quality.isdigit() else None,
        quality_code_4k=int(quality_4k) if quality_4k.isdigit() else None,
        destination=_text(obj, "recordDestinationID", "HDD"),
    )


#: broadcastTypeScope values for the 4K waves, whose quality lives in its own element
ADVANCED_SCOPES = ("ADVBSD", "ADVCSD")
#: broadcastTypeScope values for one of the other waves alone. Every scope that is neither -- ALL, and a spelling
#: the recorder does not know, which it takes for ALL -- covers both kinds of wave.
ORDINARY_SCOPES = ("TRD", "BSD", "CSD")


def build_recorder_rule_elements(*, keywords: list[str], excluded: list[str] | tuple[str, ...] = (), logic: str = "OR",
                                 genre_level1: int | None = None, genre_level2: int | None = None,
                                 time_scope: str = "ALL", broadcasting_scope: str = "ALL",
                                 quality_code: int, destination: str = "HDD") -> str:
    """The <Elements> for X_CreatePrefRecSetting, in the order the recorder itself writes a condition and with no
    id attribute at all. A name is sent because every request that went through carried one, but the recorder
    composes its own from the genre and the keywords and drops whatever arrives. A genre without a sub-genre is
    the recorder's own `0x5*` form, which stands for the whole level-1 genre."""
    def esc(s: str) -> str:
        return html.escape(s, quote=False)
    if genre_level1 is None:
        genre = ""
    elif genre_level2 is None:
        genre = f'<genreID type="3">{genre_level1:#x}*</genreID>'
    else:
        genre = f'<genreID type="2">{genre_level1 * 16 + genre_level2:#x}</genreID>'
    # The recorder keeps a quality per wave -- desiredQualityMode for 地上/BS/CS, the Advanced one for BS4K/CS4K --
    # and reads only those the scope covers. A 4K-only condition drops desiredQualityMode. A condition on every
    # wave that carries desiredQualityMode alone gets DR on its 4K side, so one made as LSR recorded BS4K
    # programmes at full size; it gets the chosen quality in both. So does a scope the recorder does not know,
    # since that is a condition on every wave by the time the recorder has it.
    quality = ""
    if broadcasting_scope not in ADVANCED_SCOPES:
        quality += f"<desiredQualityMode>{quality_code}</desiredQualityMode>"
    if broadcasting_scope not in ORDINARY_SCOPES:
        quality += f"<desiredQualityModeForAdvanced>{quality_code}</desiredQualityModeForAdvanced>"
    return (
        f'<xsrs xmlns="{XSRS_NS}"><object type="SEARCH">'
        f"{quality}"
        f"<recordDestinationID>{destination}</recordDestinationID>"
        f'<searchSetting type="MULTIPLE" logic="{logic}">'
        f"<name>{esc(keywords[0]) if keywords else ''}</name>{genre}"
        + "".join(f"<keyword>{esc(k)}</keyword>" for k in keywords)
        + "".join(f"<excludeKeyword>{esc(k)}</excludeKeyword>" for k in excluded)
        + f"<timeScope>{time_scope}</timeScope><broadcastTypeScope>{broadcasting_scope}</broadcastTypeScope>"
        "</searchSetting></object></xsrs>"
    )


class XsrsClient:
    def __init__(self, host: str, http: httpx.AsyncClient, port: int = 64220):
        self.base = f"http://{host}:{port}"
        self.http = http

    async def _call(self, ctrl: str, stype: str, action: str, args: list[tuple[str, object]]) -> ET.Element:
        headers = dict(_CLIENT_HEADERS, SOAPACTION=f'"{stype}#{action}"')
        body = _soap_body(stype, action, args)
        r = await past_busy(lambda: self.http.post(self.base + ctrl, content=body, headers=headers, timeout=30))
        try:
            root = ET.fromstring(r.text)
        except ET.ParseError:
            # A busy recorder answers 503 with no SOAP in it, and a request cut short can leave an empty body. Either
            # is this request failing, which is what callers catch XsrsError for; a bare ParseError went past them
            # and ended whatever they were in the middle of, an auto-reservation pass among them.
            raise XsrsError(action, r.status_code, None, r.text[:500]) from None
        code = _find_text(root, "errorCode")
        if r.status_code != 200 or code:
            raise XsrsError(action, r.status_code, code, r.text[:500])
        return root

    async def _result_items(self, ctrl, stype, action, args) -> tuple[list[ET.Element], ET.Element]:
        root = await self._call(ctrl, stype, action, args)
        result = _find_text(root, "Result") or ""
        try:
            return _items(result), root
        except ET.ParseError:  # the list inside the answer, escaped as text, is parsed on its own
            raise XsrsError(action, 200, None, result[:500]) from None

    # --- reservations ---
    async def list_reservations(self, count: int = 200) -> list[Reservation]:
        items, _ = await self._result_items("/XSRS", XSRS_TYPE, "X_GetRecordScheduleList",
                                            [("SearchCriteria", ""), ("StartingIndex", 0), ("RequestedCount", count),
                                             ("SortCriteria", "-scheduledStartDateTime"), ("Filter", "*")])
        return [parse_reservation(i) for i in items]

    async def conflicts(self, elements: str) -> list[Reservation]:
        items, _ = await self._result_items("/XSRS", XSRS_TYPE, "X_GetConflictList", [("Elements", elements)])
        return [parse_reservation(i) for i in items]

    async def create_reservation(self, elements: str) -> str:
        root = await self._call("/XSRS", XSRS_TYPE, "X_CreateRecordSchedule", [("Elements", elements)])
        return _find_text(root, "RecordScheduleID") or ""

    async def update_reservation(self, elements: str) -> None:
        await self._call("/XSRS", XSRS_TYPE, "X_UpdateRecordSchedule", [("Elements", elements)])

    async def delete_reservation(self, reservation_id: str) -> None:
        await self._call("/XSRS", XSRS_TYPE, "X_DeleteRecordSchedule", [("RecordScheduleID", reservation_id)])

    # --- recorded titles ---
    async def list_titles_all(self, page: int = 200, destination: str | None = None) -> list[RecordedTitle]:
        """Every recorded title on the internal disk, newest first (one call returns at most 200), or on the disk
        named. A criterion the recorder cannot read is taken as all of them, so what comes back is filtered again."""
        criteria = f'recordDestinationID="{destination}"' if destination else _DESTINATION_HDD
        out: list[RecordedTitle] = []
        start = 0
        while True:
            items, root = await self._result_items("/XSRS", XSRS_TYPE, "X_GetTitleList",
                                                   [("SearchCriteria", criteria), ("StartingIndex", start),
                                                    ("RequestedCount", page), ("SortCriteria", "-scheduledStartDateTime"),
                                                    ("Filter", "*")])
            out += [parse_title(i) for i in items]
            start += len(items)
            if not items or start >= int(_find_text(root, "TotalMatches") or 0):
                return [t for t in out if t.destination == destination] if destination else out

    # --- PvrControl ---
    async def _pvr(self, action: str, args: list[tuple[str, object]]) -> str:
        root = await self._call("/X_PvrControl", PVR_TYPE, action, args)
        return _find_text(root, "Result") or ""

    async def private_ip(self) -> dict[str, str]:
        """The recorder's own network settings: ipAddress, subNetMask, defaultGateWay, primaryDns,
        useDhcp, and both MAC addresses (macAddress wired, wirelessMacAddress). Verified on a
        BDZ-FBT4100, where macAddress matches what ARP reports."""
        res = ET.fromstring(await self._pvr("X_GetPrivateIp", []))
        return {child.tag.split("}")[-1]: (child.text or "") for child in res}

    async def play_status(self) -> dict[str, str]:
        res = ET.fromstring(await self._pvr("X_GetPlayStatus", []))
        return {e.tag.split("}")[-1]: (e.text or "") for e in res}

    async def firmware_version(self) -> str:
        return _find_text(ET.fromstring(await self._pvr("X_GetFirmwareVersion", [])), "version") or ""

    async def power_on(self) -> str:
        return _find_text(ET.fromstring(await self._pvr("X_PowerControl", [("Operation", "on")])), "powerstatus") or ""

    async def live_channel_ids(self, broadcasting_type: int) -> list[int]:
        res = ET.fromstring(await self._pvr("X_GetLiveChList", [("BroadcastType", broadcasting_type), ("SkipChannel", 0)]))
        text = _find_text(res, "channelList") or ""
        return [int(x) for x in text.split("_") if x]

    # --- the recorder's own keyword conditions (おまかせ・まる録) ---
    async def list_recorder_rules(self) -> list[RecorderRule]:
        # Filter must be "*": unlike the title and reservation lists this one honours it, and an empty one drops
        # the quality and the destination without a word
        res = await self._pvr("X_GetPrefRecSettingList", [("SearchCriteria", ""), ("Filter", "*"), ("StartingIndex", 0),
                                                          ("RequestedCount", 200), ("SortCriteria", ""), ("Format", "")])
        return [parse_recorder_rule(o) for o in _objects(res)]

    async def create_recorder_rule(self, elements: str) -> str:
        """Answers with the new condition's id, which the recorder renumbers if the box later edits it."""
        root = await self._call("/X_PvrControl", PVR_TYPE, "X_CreatePrefRecSetting", [("Elements", elements), ("Format", "")])
        return _find_text(root, "SearchSettingID") or ""

    async def delete_recorder_rule(self, rule_id: str) -> None:
        await self._call("/X_PvrControl", PVR_TYPE, "X_DeletePrefRecSetting", [("SearchSettingID", rule_id)])

    async def play_control(self, title_id: str, operation: str, position: int = 0) -> None:
        """Playback on the TV connected to the recorder. operation: play | stop | pause (lower case; "pause" toggles,
        there is no resume). "play" with a Position restarts from the beginning on the BDZ-FBT4100.
        The recorder must be fully on (X_PowerControl "on"); in network standby it answers error 880."""
        await self._call("/X_PvrControl", PVR_TYPE, "X_PlayControlTitle",
                         [("TitleID", title_id), ("Operation", operation), ("Position", position)])

    async def title_detail(self, title_id: str) -> dict:
        """Summary and detail paragraphs of a recorded title (from its EPG data)."""
        res = await self._pvr("X_GetTitleDetail", [("Id", title_id)])
        root = ET.fromstring(res)
        out = {"summary": "", "details": []}
        for e in root:
            tag = e.tag.split("}")[-1]
            if tag == "summary":
                out["summary"] = (e.text or "").strip()
            elif tag.startswith("detail"):
                out["details"].append((e.text or "").strip())
        return out

    # --- ContentDirectory ---
    async def browse_children(self, object_id: str, count: int = 5, control_url: str = "/DMSContentDirectory") -> str:
        """Raw DIDL-Lite of a container's children (used to learn the media server's streaming port)."""
        root = await self._call(control_url, CDS_TYPE, "Browse",
                                [("ObjectID", object_id), ("BrowseFlag", "BrowseDirectChildren"), ("Filter", "*"),
                                 ("StartingIndex", 0), ("RequestedCount", count), ("SortCriteria", "")])
        return _find_text(root, "Result") or ""

    async def update_title(self, elements: str) -> None:
        """Change a recorded title's name / protect flag / new flag (see build_title_update_elements)."""
        await self._call("/XSRS", XSRS_TYPE, "X_UpdateTitle", [("Elements", elements)])

    async def delete_title(self, title_id: str) -> None:
        """Delete a recording (X_DeleteTitle). The recorder refuses protected titles."""
        await self._call("/XSRS", XSRS_TYPE, "X_DeleteTitle", [("TitleID", title_id)])

    async def record_destination_info(self, destination: str = "HDD") -> dict[str, int]:
        """Capacity of a record destination in bytes (ContentDirectory X_HDLnkGetRecordDestinationInfo)."""
        root = await self._call("/DMSContentDirectory", CDS_TYPE, "X_HDLnkGetRecordDestinationInfo",
                                [("RecordDestinationID", destination)])
        info = ET.fromstring(_find_text(root, "RecordDestinationInfo") or "<RecordDestinationInfo/>")
        return {"total_bytes": int(info.get("totalCapacity", 0)), "free_bytes": int(info.get("availableCapacity", 0))}

    async def internal_disk(self) -> Disk | None:
        """The internal disk as X_GetMediaInfo describes it: its size in the recorder's MB, a million bytes each,
        which comes to the size the recorder is sold as (4,000,000 MB on a 4 TB one). None for an answer that
        describes no disk."""
        return parse_disk(await self._pvr("X_GetMediaInfo", [("recordDestinationID", "HDD")]), "HDD")

    async def usb_disk(self) -> Disk | None:
        """The registered disk in the USB slot, or None. X_GetMediaInfo alone says this: the two destination calls
        answer for the internal disk whatever they are given. A disk with no registered time is no disk here."""
        disk = parse_disk(await self._pvr("X_GetMediaInfo", [("recordDestinationID", "USBHDD")]), "USBHDD")
        return disk if disk and disk.registered else None

    async def send_key(self, key: str) -> None:
        await self._call("/X_PvrControl", PVR_TYPE, "X_InputRemoteKey", [("RemoteKey", key)])


def duration_from(start: datetime, end: datetime) -> int:
    return int((end - start) / timedelta(seconds=1))
