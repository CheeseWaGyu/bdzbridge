"""Sony BRAVIA Scalar Web API client: JSON-RPC over plain HTTP on port 80,
``POST /sony/<service>`` with ``{"method", "id", "params", "version"}``.

Modelled on the upstream Swift client (app/RecorderKit ScalarClient.swift,
TVSchedule.swift, TVRecordings.swift), whose readings of a real set this ports:

- Every answer is HTTP 200, method errors included (``{"error": [code, message]}``),
  except 401 from actRegister (the PIN is wanted) and 403 for a request whose
  cookie the television no longer takes. Errors 12 (no such method) and 14
  (unsupported version -- the KJ-49X8500C measured here answers getContentList
  1.5 with 14, not 12) mean the method version asked for is one this television
  does not have -- that is what the version fallbacks key on, and only that.
  Other codes (7 illegal state, auth, transport) are real failures and surface.
- Registration: actRegister with no PIN answers 401 and the television puts a
  4-digit PIN on its screen (only while it is on and showing something; in standby
  it turns the request down with error 40005). The same request with the PIN as
  HTTP Basic password (empty user) registers and answers with an ``auth`` cookie.
  A client that is already registered gets a fresh cookie from actRegister with
  no PIN, in standby as well -- that is the renewal mechanism, and the cookie is
  renewed once past half its Max-Age, as upstream does.
- The client id is a secret, not just the cookie: anything on the LAN that knows
  a registered client id can get a cookie for it without a PIN. Neither is ever
  logged or returned by the API; both live only in the credential file (0600).
- Requests go one at a time (a lock), with the cookie read from the store for
  each request and sent by hand; the httpx client keeps no cookies of its own
  and ignores proxy environment variables (trust_env=False): the television is
  on the LAN and must never be reached through a proxy.
"""
from __future__ import annotations

import asyncio
import base64
import json
import os
import re
import tempfile
import uuid
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, Self

import httpx

from ..recorder.epg import JST
from . import models as M

RECORDINGS_SOURCE = "usb:recStorage"
RECORDINGS_PAGE = 50
RECORDING_PAGES = 100          # 5,000 recordings: a list that never ends is not read for ever
VERSION_UNSUPPORTED_CODES = (12, 14)   # no such method / unsupported version: try the next version
SCHEDULE_ROWS = 130            # the most a television is said to hold; one request, never a second
BYTES_PER_MB = 1_048_576       # the television's MB, as measured upstream


# --- errors -----------------------------------------------------------------

class TVError(Exception):
    """What went wrong with the television, in words safe to show (and to log:
    no cookie, no client id, no programme title is ever in one)."""

    @property
    def explanation(self) -> str:
        return str(self)


class TVTransportError(TVError):
    def __init__(self):
        super().__init__("テレビに接続できませんでした。テレビの電源とネットワーク接続を確かめてください")


class TVBadHost(TVError):
    def __init__(self, host: str):
        super().__init__(f"{host!r} はテレビのアドレスとして使えません")


class TVNotATelevision(TVError):
    def __init__(self, host: str):
        super().__init__(f"{host} はテレビとして応答しませんでした")


class TVHttpError(TVError):
    def __init__(self, status: int, method: str):
        self.status, self.method = status, method
        super().__init__(f"テレビが HTTP {status} を返しました ({method})")


class TVRpcError(TVError):
    """The method's own error. The television's message is kept for the capability
    probe's sanitised phrase only; the explanation never echoes it raw."""

    def __init__(self, method: str, version: str, code: int, message: str = ""):
        self.method, self.version, self.code, self.message = method, version, code, message
        if code == 40005:
            text = "テレビの電源が入っていないため、操作できませんでした"
        elif code == 41020:
            text = "録画用の USB HDD が見つかりません"
        elif code in VERSION_UNSUPPORTED_CODES:
            text = f"このテレビは {method} {version} に対応していません"
        else:
            text = f"テレビがエラーを返しました ({code}: {method})"
        super().__init__(text)


class TVUnreadable(TVError):
    def __init__(self, method: str):
        self.method = method
        super().__init__(f"テレビの応答を読み取れませんでした ({method})")


class TVNotRegistered(TVError):
    """No registration is held, so nothing that needs one can be asked."""

    def __init__(self, needs_reregistration: bool = False):
        self.needs_reregistration = needs_reregistration
        super().__init__(
            "テレビへの登録が必要です。PWA のテレビ画面から登録してください"
            if not needs_reregistration else
            "テレビが登録を受け付けなくなりました。PWA のテレビ画面からもう一度登録してください")


# --- credentials --------------------------------------------------------------

@dataclass
class TVCredentials:
    host: str
    client_id: str
    cookie: str | None = None
    cookie_received: datetime | None = None     # arrival + Max-Age is the expiry; answers carry no Date
    cookie_max_age: float | None = None
    model: str | None = None
    needs_reregistration: bool = False
    registration_id: str | None = None

    def renewal_due(self, now: datetime) -> bool:
        """Past half the cookie's life, when a connect renews it (upstream's rule).
        With no timing known, a held cookie is due: renewing is cheap and safe."""
        if self.cookie is None:
            return False
        if self.cookie_received is None or self.cookie_max_age is None:
            return True
        return (now - self.cookie_received).total_seconds() > self.cookie_max_age / 2

    @property
    def cookie_expires_at(self) -> datetime | None:
        if self.cookie_received is None or self.cookie_max_age is None:
            return None
        return self.cookie_received + timedelta(seconds=self.cookie_max_age)

    def to_json(self) -> dict:
        return {"host": self.host, "client_id": self.client_id, "cookie": self.cookie,
                "cookie_received": self.cookie_received.isoformat() if self.cookie_received else None,
                "cookie_max_age": self.cookie_max_age, "model": self.model,
                "needs_reregistration": self.needs_reregistration,
                "registration_id": self.registration_id}

    @classmethod
    def from_json(cls, data: Any) -> TVCredentials | None:
        if not isinstance(data, dict) or not data.get("host") or not data.get("client_id"):
            return None
        received = data.get("cookie_received")
        try:
            received = datetime.fromisoformat(received) if isinstance(received, str) else None
        except ValueError:
            received = None
        max_age = data.get("cookie_max_age")
        return cls(host=str(data["host"]), client_id=str(data["client_id"]),
                   cookie=data.get("cookie") if isinstance(data.get("cookie"), str) else None,
                   cookie_received=received,
                   cookie_max_age=float(max_age) if isinstance(max_age, (int, float)) else None,
                   model=data.get("model") if isinstance(data.get("model"), str) else None,
                   needs_reregistration=bool(data.get("needs_reregistration")),
                   registration_id=data.get("registration_id")
                   if isinstance(data.get("registration_id"), str) else None)


class CredentialFile:
    """The registration, persisted server-side as JSON with mode 0600.

    Written atomically (temp file in the same directory, chmod 0600 before the
    rename) so a crash mid-write cannot leave a half-written or world-readable
    secret behind. Read back on every request, as upstream reads its Keychain,
    so a cookie one renewal saved is the one the next request sends.
    """

    def __init__(self, path: Path):
        self.path = Path(path)

    def load(self) -> TVCredentials | None:
        try:
            return TVCredentials.from_json(json.loads(self.path.read_text(encoding="utf-8")))
        except (OSError, ValueError):
            return None

    def save(self, credentials: TVCredentials) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=self.path.parent, prefix=".tv-credentials-", suffix=".tmp")
        try:
            os.fchmod(fd, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(credentials.to_json(), f, ensure_ascii=False)
                f.write("\n")
            os.replace(tmp, self.path)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
        # Belt and braces if the file pre-existed with wider permissions on a
        # filesystem where replace kept them (it does not on POSIX, but cheap).
        try:
            os.chmod(self.path, 0o600)
        except OSError:
            pass


# --- host and value parsing ---------------------------------------------------

_HOSTNAME = re.compile(r"^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$")


def validate_host(host: str) -> str:
    """A hostname or IP, optionally ``:port`` (bracketed for IPv6). No scheme, path,
    userinfo or whitespace: the address is owner-typed in the PWA, and what is
    stored and later dialled must be exactly one television."""
    host = host.strip()
    if not host or any(c in host for c in " \t\r\n/@?#\\"):
        raise TVBadHost(host)
    name, port = host, None
    if host.startswith("["):
        end = host.find("]")
        if end < 0:
            raise TVBadHost(host)
        name, rest = host[1:end], host[end + 1:]
        if rest:
            if not rest.startswith(":") or not rest[1:].isdigit():
                raise TVBadHost(host)
            port = int(rest[1:])
        if not re.fullmatch(r"[0-9A-Fa-f:]+", name) or ":" not in name:
            raise TVBadHost(host)
        return f"[{name.lower()}]" + (f":{port}" if port else "")
    if host.count(":") == 1:
        name, _, port_text = host.partition(":")
        if not port_text.isdigit():
            raise TVBadHost(host)
        port = int(port_text)
    elif ":" in host:
        raise TVBadHost(host)      # a bare IPv6 address must be bracketed to carry a port unambiguously
    if port is not None and not 1 <= port <= 65535:
        raise TVBadHost(host)
    if not _HOSTNAME.match(name):
        raise TVBadHost(host)
    return name.lower() + (f":{port}" if port else "")


def parse_time(text: Any) -> datetime | None:
    """A television start time: offset written ``+0900`` or ``+09:00``, or none
    (then JST, the television's own zone). None for anything unreadable."""
    if not isinstance(text, str):
        return None
    text = text.strip()
    match = re.fullmatch(r"(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})([+-]\d{2})(\d{2})", text)
    if match:
        text = f"{match.group(1)}{match.group(2)}:{match.group(3)}"
    try:
        parsed = datetime.fromisoformat(text)
    except ValueError:
        return None
    return parsed.replace(tzinfo=JST) if parsed.tzinfo is None else parsed


_SCHEMES = {"isdbt": "td", "isdbbs": "bs", "isdbcs": "cs", "isdbs3bs": "bs4k", "isdbs3cs": "cs4k"}


def channel_of(uri: str) -> tuple[str | None, int | None]:
    """Broadcasting type and service id from a ``tv:<scheme>?trip=<onid>.<tsid>.<sid>``
    uri, cut as a string (the station name after ``&srvName=`` is unescaped and may
    hold anything). Both or neither: half a channel is none."""
    if not uri.startswith("tv:") or "?trip=" not in uri:
        return None, None
    scheme, _, rest = uri[3:].partition("?trip=")
    triplet = rest.split("&", 1)[0]
    numbers = triplet.split(".")
    if scheme not in _SCHEMES or len(numbers) != 3 or not all(n.isdigit() for n in numbers):
        return None, None
    service_id = int(numbers[2])
    if service_id > 0xFFFF:
        return None, None
    return _SCHEMES[scheme], service_id


def _int(value: Any) -> int | None:
    return value if isinstance(value, int) and not isinstance(value, bool) else None


def _str(value: Any) -> str | None:
    return value if isinstance(value, str) and value else None


def reservation_row(fields: Any, *, listed_by_times: bool) -> M.TVReservation | None:
    """One getScheduleList row, or None without what a list has to show and a future
    delete has to send back -- such a row is left out, not the whole list refused."""
    if not isinstance(fields, dict):
        return None
    start = parse_time(fields.get("startDateTime"))
    duration = _int(fields.get("durationSec"))
    if not (_str(fields.get("id")) and _str(fields.get("type")) and _str(fields.get("uri"))
            and start is not None and duration is not None):
        return None
    broadcasting, service_id = channel_of(fields["uri"])
    return M.TVReservation(
        id=fields["id"], type=fields["type"], uri=fields["uri"],
        title=_str(fields.get("title")), channel_name=_str(fields.get("channelName")),
        broadcasting=broadcasting, service_id=service_id,
        start=start, end=start + timedelta(seconds=duration),
        start_date_time_raw=fields["startDateTime"], duration_sec=duration,
        repeat_type=_str(fields.get("repeatType")), overlap_status=_str(fields.get("overlapStatus")),
        recording_status=_str(fields.get("recordingStatus")), quality=_str(fields.get("quality")),
        event_id=_str(fields.get("eventId")), listed_by_times=listed_by_times)


# --- reservation writes: bodies in the television's spellings ------------------
#
# Ported from upstream TVReservation.swift / TVSchedule.swift. A create is
# addSchedule 1.1 with the programme id (the version that follows a programme;
# 1.2 is only ever sent with a row's id to change its repeat in place, never to
# create), or 1.0 by its times when there is no programme id to follow. No
# quality is ever sent: upstream never sent one in any version, a television
# took the reservation and listed it in DR, and the KJ set measured here lists
# DR likewise -- so a quality other than DR is refused at proposal time rather
# than silently dropped (see api/routers/proposals_tv.py).

#: The proposal API's Repeat names in the television's spelling: `title` for
#: the recorder's S001, the rest as the recorder spells them.
TV_REPEAT = {"none": "1", "title": "title", "daily": "d",
             "mon": "w1", "tue": "w2", "wed": "w3", "thu": "w4", "fri": "w5",
             "sat": "w6", "sun": "w7", "mon-fri": "w15", "mon-sat": "w16"}
REPEAT_BY_TV_CODE = {v: k for k, v in TV_REPEAT.items()}


def tv_repeat_type(repeat: str, start: datetime) -> str | None:
    """The television's spelling of a repeat for a programme starting at
    ``start``, or None for one a television is not sent (upstream
    ``TVReservationBody.repeatType``): a weekly code that is not the start's
    own weekday (error 7 was seen for that), Monday-to-Friday/-Saturday for a
    start outside those days, and any weekday-bearing repeat for a start
    before 04:00 JST, where the guide's day and the calendar's disagree."""
    code = TV_REPEAT.get(repeat)
    if code is None or code in ("1", "d", "title"):
        return code
    local = start.astimezone(JST)
    if local.hour < 4:
        return None
    day = local.weekday() + 1          # Monday 1 .. Sunday 7, as the weekly codes count
    if code == f"w{day}":
        return code
    if code == "w15" and day <= 5:
        return code
    if code == "w16" and day <= 6:
        return code
    return None


def format_tv_start(start: datetime) -> str:
    """A start as the television writes one: JST, offset ``+0900`` with no colon.
    A television has never been sent the recorder's ``+09:00`` spelling."""
    return start.astimezone(JST).strftime("%Y-%m-%dT%H:%M:%S+0900")


def asking_body(uri: str, title: str, start: datetime, duration_sec: int, repeat_type: str) -> dict:
    """What getConflictScheduleList 1.0 is asked: five fields and no others."""
    return {"uri": uri, "title": title, "startDateTime": format_tv_start(start),
            "durationSec": duration_sec, "repeatType": repeat_type}


def creating_body(uri: str, title: str, start: datetime, duration_sec: int, repeat_type: str,
                  event_id: int | None) -> tuple[dict, str]:
    """(body, version) for addSchedule: 1.1 with the programme id when there is
    one, else 1.0 by its times. Seven fields for 1.1, six for 1.0; no quality."""
    body = asking_body(uri, title, start, duration_sec, repeat_type)
    body["type"] = "recording"
    if event_id is None:
        return body, "1.0"
    body["eventId"] = str(event_id)
    return body, "1.1"


def deletion_body(row: M.TVReservation) -> dict:
    """What deleteSchedule is sent for a row: six fields, each as it was read --
    the raw start string and the television's own form of the title (an empty
    one for a row that came with none)."""
    return {"id": row.id, "startDateTime": row.start_date_time_raw, "title": row.title or "",
            "durationSec": row.duration_sec, "type": row.type, "uri": row.uri}


def changing_body(row: M.TVReservation, repeat_type: str) -> dict:
    """What addSchedule 1.2 is sent to change a row's repeat: its id and every
    value it was read with, but the repeat. The programme id goes only on a row
    read with one; nothing the list alone gives (station name, statuses,
    quality) is sent, as upstream never sent it."""
    body = {"id": row.id, "type": row.type, "uri": row.uri, "title": row.title or "",
            "startDateTime": row.start_date_time_raw, "durationSec": row.duration_sec,
            "repeatType": repeat_type}
    if row.event_id is not None:
        body["eventId"] = row.event_id
    return body


def _flag(value: Any) -> bool:
    """1.5 writes flags as the strings "true"/"false"; 1.2 and 1.0 as booleans."""
    return value is True or value == "true"


def _megabytes(size_bytes: int | None) -> int | None:
    if size_bytes is None or size_bytes < 0:       # -1: a recording past a 32-bit size
        return None
    return round(size_bytes / BYTES_PER_MB)


def recording_row(fields: Any) -> M.TVRecording | None:
    """One getContentList row in any of 1.5/1.2/1.0, or None without a uri or a
    readable start. 1.5 nests the length (duration.durationSec) and gives sizeMB
    (fileSizeByte is -1 on a large recording); older versions give durationSec at
    the top and the size in bytes alone. A row being recorded says 0 for both."""
    if not isinstance(fields, dict):
        return None
    start = parse_time(fields.get("startDateTime"))
    if not _str(fields.get("uri")) or start is None:
        return None
    duration = fields.get("duration")
    duration_sec = _int(duration.get("durationSec")) if isinstance(duration, dict) else None
    if duration_sec is None:
        duration_sec = _int(fields.get("durationSec")) or 0
    info = fields.get("recordingInfo")
    recording = _flag(info.get("isRecording")) if isinstance(info, dict) else False
    size_mb = _int(fields.get("sizeMB"))
    if size_mb is not None and size_mb < 0:
        size_mb = None
    if size_mb is None:
        size_mb = _megabytes(_int(fields.get("fileSizeByte")))
    genre = None
    genres = fields.get("broadcastGenreInfo")
    if isinstance(genres, list) and genres and isinstance(genres[0], dict):
        code = _int(genres[0].get("genreId"))
        genre = code if code is not None and 0 <= code <= 255 else None
    description = fields.get("description")
    summary = _str(description.get("summary")) if isinstance(description, dict) else None
    detail = _str(description.get("detail")) if isinstance(description, dict) else None
    return M.TVRecording(
        uri=fields["uri"], title=fields.get("title") if isinstance(fields.get("title"), str) else "",
        channel_name=_str(fields.get("channelName")), start=start, duration_sec=duration_sec,
        size_mb=None if recording else size_mb,
        is_protected=_flag(fields.get("isProtected")),
        is_already_played=_flag(fields.get("isAlreadyPlayed")),
        is_recording=recording, genre_code=genre, summary=summary, detail=detail)


# --- the client -----------------------------------------------------------------

class ScalarTVClient:
    """One television. ``store`` is read for the cookie on every authenticated
    request and written when registration/renewal answers with a new one.
    ``speaks`` caches which method version answered (shared across clients by the
    service), so an older set is not asked the version it refuses every time."""

    def __init__(self, host: str, store: CredentialFile, *, nickname: str = "bdzbridge",
                 transport: httpx.AsyncBaseTransport | None = None, timeout: float = 10.0,
                 speaks: dict[str, str] | None = None, now_fn=None):
        self.host = validate_host(host)
        self.store = store
        self.nickname = nickname
        self.speaks = speaks if speaks is not None else {}
        self._now = now_fn or (lambda: datetime.now(UTC))
        self._lock = asyncio.Lock()
        self._next_id = 1
        self._http = httpx.AsyncClient(transport=transport, timeout=timeout, trust_env=False)

    async def close(self) -> None:
        await self._http.aclose()

    async def __aenter__(self) -> Self:
        return self

    async def __aexit__(self, *exc) -> None:
        await self.close()

    # -- plumbing --

    async def _send(self, service: str, method: str, version: str, params: list,
                    headers: dict[str, str]) -> httpx.Response:
        async with self._lock:
            request_id, self._next_id = self._next_id, self._next_id + 1
            body = {"method": method, "id": request_id, "params": params, "version": version}
            try:
                return await self._http.post(f"http://{self.host}/sony/{service}",
                                             json=body, headers=headers)
            except httpx.HTTPError:
                # No detail: the exception text can carry the URL, and silence is
                # all the caller can act on either way.
                raise TVTransportError() from None

    @staticmethod
    def _result(response: httpx.Response, method: str, version: str) -> Any:
        if response.status_code != 200:
            raise TVHttpError(response.status_code, method)
        try:
            payload = response.json()
        except ValueError:
            raise TVUnreadable(method) from None
        if not isinstance(payload, dict):
            raise TVUnreadable(method)
        error = payload.get("error")
        if isinstance(error, list) and error and isinstance(error[0], int):
            raise TVRpcError(method, version, error[0],
                             error[1] if len(error) > 1 and isinstance(error[1], str) else "")
        if "result" not in payload:
            raise TVUnreadable(method)
        return payload["result"]

    async def call(self, service: str, method: str, version: str, params: list | None = None) -> Any:
        """A request that needs no registration: the ``result`` of the answer."""
        response = await self._send(service, method, version, params or [],
                                    {"Content-Type": "application/json"})
        return self._result(response, method, version)

    async def whole(self, service: str, method: str, version: str, params: list | None = None) -> dict:
        """As ``call``, but the whole answer: getMethodTypes lists under ``results``."""
        response = await self._send(service, method, version, params or [],
                                    {"Content-Type": "application/json"})
        if response.status_code != 200:
            raise TVHttpError(response.status_code, method)
        try:
            payload = response.json()
        except ValueError:
            raise TVUnreadable(method) from None
        if not isinstance(payload, dict):
            raise TVUnreadable(method)
        error = payload.get("error")
        if isinstance(error, list) and error and isinstance(error[0], int):
            raise TVRpcError(method, version, error[0],
                             error[1] if len(error) > 1 and isinstance(error[1], str) else "")
        return payload

    async def authenticated(self, service: str, method: str, version: str,
                            params: list | None = None) -> Any:
        """A request that needs the cookie.

        A 403 is retried once with a newer cookie if the store gained one meanwhile
        (another renewal), then once after renewing the registration ourselves --
        a still-registered client is issued a fresh cookie by actRegister with no
        PIN. Only when renewal itself wants a PIN is the registration gone: that
        is recorded (needs_reregistration) and raised as TVNotRegistered, so the
        owner is told to register again instead of seeing a bare 403 for ever.
        """
        sent_with: str | None = None
        renewed = False
        while True:
            credentials = self.store.load()
            if credentials is None or not credentials.cookie or credentials.host != self.host:
                raise TVNotRegistered(bool(credentials and credentials.needs_reregistration
                                           and credentials.host == self.host))
            if credentials.cookie == sent_with:
                break
            sent_with = credentials.cookie
            response = await self._send(
                service, method, version, params or [],
                {"Content-Type": "application/json", "Cookie": f"auth={sent_with}"})
            if response.status_code != 403:
                return self._result(response, method, version)
            if not renewed:
                renewed = True
                if await self.renew():
                    continue
                # Renewal wanted a PIN (or failed): if the store meanwhile holds a
                # different cookie, the loop retries with it; otherwise we break.
                current = self.store.load()
                if current is not None and current.cookie and current.cookie != sent_with:
                    continue
            break
        credentials = self.store.load()
        if credentials is not None and credentials.host == self.host \
                and not credentials.needs_reregistration:
            credentials.needs_reregistration = True
            self.store.save(credentials)
        raise TVNotRegistered(True)

    # -- what needs no registration --

    async def power_status(self) -> str:
        result = await self.call("system", "getPowerStatus", "1.0")
        status = result[0].get("status") if isinstance(result, list) and result \
            and isinstance(result[0], dict) else None
        if not isinstance(status, str):
            raise TVUnreadable("getPowerStatus")
        return status

    async def interface(self) -> dict:
        result = await self.call("system", "getInterfaceInformation", "1.0")
        if not (isinstance(result, list) and result and isinstance(result[0], dict)):
            raise TVUnreadable("getInterfaceInformation")
        fields = result[0]
        return {"product_category": fields.get("productCategory") or "",
                "product_name": fields.get("productName") or "",
                "model": fields.get("modelName") or "",
                "interface_version": fields.get("interfaceVersion") or ""}

    async def recording_status(self) -> str:
        result = await self.call("recording", "getRecordingStatus", "1.0")
        status = result[0].get("status") if isinstance(result, list) and result \
            and isinstance(result[0], dict) else None
        if not isinstance(status, str):
            raise TVUnreadable("getRecordingStatus")
        return status

    async def wake_on_lan_present(self) -> bool:
        """Whether getSystemSupportedFunction offers a WOL MAC. The MAC itself is
        never returned: the capability report says present/absent only."""
        result = await self.call("system", "getSystemSupportedFunction", "1.0")
        rows = result[0] if isinstance(result, list) and result else None
        if not isinstance(rows, list):
            raise TVUnreadable("getSystemSupportedFunction")
        return any(isinstance(r, dict) and r.get("option") == "WOL" and r.get("value") for r in rows)

    # -- registration --

    async def _act_register(self, client_id: str, pin: str | None) -> tuple[str, float | None] | None:
        """actRegister itself: (cookie, max_age), or None when the television wants
        its PIN (HTTP 401). Nothing else is sent -- a renewal carrying the old
        cookie ends it before the answer arrives, as upstream measured."""
        headers = {"Content-Type": "application/json"}
        if pin is not None:
            headers["Authorization"] = "Basic " + base64.b64encode(f":{pin}".encode()).decode()
        params = [{"clientid": client_id, "nickname": self.nickname, "level": "private"},
                  [{"value": "no", "function": "WOL"}]]
        response = await self._send("accessControl", "actRegister", "1.0", params, headers)
        if response.status_code == 401:
            return None
        self._result(response, "actRegister", "1.0")
        cookie = _auth_cookie(response.headers.get("set-cookie", ""))
        if cookie is None:
            raise TVUnreadable("actRegister")
        return cookie

    def _keep(self, cookie: tuple[str, float | None], client_id: str, model: str | None,
              registration_id: str | None = None) -> TVCredentials:
        existing = self.store.load()
        if registration_id is None and existing is not None \
                and existing.host == self.host and existing.client_id == client_id:
            registration_id = existing.registration_id
        credentials = TVCredentials(host=self.host, client_id=client_id, cookie=cookie[0],
                                    cookie_received=self._now(), cookie_max_age=cookie[1],
                                    model=model, needs_reregistration=False,
                                    registration_id=registration_id or uuid.uuid4().hex)
        self.store.save(credentials)
        return credentials

    async def register(self, client_id: str, pin: str | None,
                       model: str | None = None,
                       registration_id: str | None = None) -> TVCredentials | None:
        """Register (or renew) under ``client_id``: the saved credentials, or None
        when the television wants its PIN shown/typed first."""
        cookie = await self._act_register(client_id, pin)
        if cookie is None:
            return None
        kept_model = model
        if kept_model is None:
            existing = self.store.load()
            kept_model = existing.model if existing and existing.host == self.host else None
        return self._keep(cookie, client_id, kept_model, registration_id)

    async def renew(self) -> bool:
        """A fresh cookie for the stored registration, no PIN. False when there is
        no registration to renew or the television wants a PIN again -- the latter
        is recorded as needs_reregistration so status can say so plainly."""
        credentials = self.store.load()
        if credentials is None or credentials.host != self.host:
            return False
        try:
            cookie = await self._act_register(credentials.client_id, None)
        except TVError:
            return False
        if cookie is None:
            credentials.needs_reregistration = True
            self.store.save(credentials)
            return False
        # Kept only while the store still holds this registration: one replaced
        # while the request was out stays replaced.
        current = self.store.load()
        if current is None or current.client_id != credentials.client_id or current.host != self.host:
            return False
        self._keep(cookie, credentials.client_id, credentials.model)
        return True

    async def ensure_fresh_cookie(self) -> None:
        """Renew before expiry (past half the Max-Age), best-effort: a failed
        renewal leaves the held cookie to be tried, and ``authenticated`` handles
        a refusal from there."""
        credentials = self.store.load()
        if credentials is not None and credentials.host == self.host \
                and credentials.renewal_due(self._now()):
            await self.renew()

    # -- what needs a registration --

    async def storage(self) -> M.TVStorage:
        """The USB recording disk: getStorageList 1.1, then 1.0 on error 12/14 with
        the same parameters. The KJ-49X8500C measured here answers 1.1 with
        error 12 while its system service speaks 1.0 and 1.1, so 1.0 is asked
        before giving up; error 12/14 from both (an older set with no way to say
        its disk) is supported=False, not an error. Which version answered is
        cached in ``speaks``."""
        known = self.speaks.get("getStorageList")
        versions = [known] if known else ["1.1", "1.0"]
        for version in versions:
            try:
                result = await self.authenticated("system", "getStorageList", version,
                                                  [{"uri": RECORDINGS_SOURCE}])
            except TVRpcError as e:
                if e.code in VERSION_UNSUPPORTED_CODES:
                    if version != versions[-1]:
                        continue
                    return M.TVStorage(supported=False)
                raise
            row = result[0][0] if isinstance(result, list) and result \
                and isinstance(result[0], list) and result[0] else None
            if not isinstance(row, dict):
                raise TVUnreadable("getStorageList")
            self.speaks["getStorageList"] = version
            free_mb, total_mb = _int(row.get("freeCapacityMB")), _int(row.get("wholeCapacityMB"))
            return M.TVStorage(supported=True, mounted=row.get("mounted") == "mounted",
                               free_mb=free_mb, total_mb=total_mb,
                               free_bytes=free_mb * BYTES_PER_MB if free_mb is not None else None,
                               total_bytes=total_mb * BYTES_PER_MB if total_mb is not None else None)
        raise TVUnreadable("getStorageList")   # unreachable: the loop returns or raises

    async def reservations(self) -> M.TVReservationList:
        """getScheduleList 1.1, falling back to 1.0 on error 12/14 (older sets; their
        rows carry no eventId). Which version answered is cached in ``speaks``."""
        known = self.speaks.get("getScheduleList")
        versions = [known] if known else ["1.1", "1.0"]
        for version in versions:
            try:
                rows = await self._schedule_rows(version)
            except TVRpcError as e:
                if e.code in VERSION_UNSUPPORTED_CODES and version != versions[-1]:
                    continue
                raise
            self.speaks["getScheduleList"] = version
            items = [r for r in (reservation_row(row, listed_by_times=version == "1.0")
                                 for row in rows) if r is not None]
            return M.TVReservationList(api_version=version, count=len(items), items=items)
        raise TVUnreadable("getScheduleList")   # unreachable: the loop returns or raises

    async def _schedule_rows(self, version: str) -> list:
        result = await self.authenticated("recording", "getScheduleList", version,
                                          [{"stIdx": 0, "cnt": SCHEDULE_ROWS}])
        rows = result[0] if isinstance(result, list) and result else None
        if not isinstance(rows, list):
            raise TVUnreadable("getScheduleList")
        return rows

    async def station_uri(self, service_id: int) -> str | None:
        """The uri a terrestrial reservation on ``service_id`` is sent with, as
        the television itself lists it (avContent.getContentList 1.0, source
        ``tv:isdbt``, paged as upstream pages stations), or None when its list
        has no such station. The uri is taken as it came, never built from its
        parts: the recorder's guide store holds no onid/tsid to build one from,
        and the television gives a reservation's uri back byte for byte, so its
        own spelling is the only one it has ever been sent. A station listed
        under two different uris is ambiguous and refused, not guessed."""
        found: set[str] = set()
        index = 0
        for _ in range(20):            # a thousand stations, as upstream bounds it
            rows = await self.content_rows("1.0", {"source": "tv:isdbt",
                                                   "stIdx": index, "cnt": RECORDINGS_PAGE})
            for row in rows:
                uri, triplet = row.get("uri"), row.get("tripletStr")
                numbers = triplet.split(".") if isinstance(triplet, str) else []
                if not _str(uri) or len(numbers) != 3 \
                        or not all(n.isdigit() for n in numbers) or int(numbers[2]) != service_id:
                    continue
                if channel_of(uri) == ("td", service_id):
                    found.add(uri)
            if len(rows) < RECORDINGS_PAGE:
                break
            index += len(rows)
        else:
            raise TVUnreadable("getContentList")
        if len(found) > 1:
            raise TVError("テレビのチャンネル一覧でこの局の uri が一意に決まりませんでした")
        return found.pop() if found else None

    async def conflicts(self, asking: dict) -> list[M.TVReservation]:
        """What the television would stop recording if ``asking`` were reserved:
        getConflictScheduleList 1.0, which changes nothing there. Every named
        row must read as a schedule row; one that cannot is an error, not a
        reservation that costs nobody anything (upstream)."""
        result = await self.authenticated("recording", "getConflictScheduleList", "1.0", [asking])
        named = result[0] if isinstance(result, list) and result else None
        if not isinstance(named, list):
            raise TVUnreadable("getConflictScheduleList")
        rows = []
        for fields in named:
            row = reservation_row(fields, listed_by_times=False)
            if row is None:
                raise TVUnreadable("getConflictScheduleList")
            rows.append(row)
        return rows

    async def add_schedule(self, body: dict, version: str) -> int | None:
        """Reserve ``body``: addSchedule in ``version`` (1.1 with a programme id,
        1.0 by times; see ``creating_body``). The answer names no reservation --
        what was made is read from the list afterwards -- and its annotation
        number is handed back for whoever sent it to see. Nothing is resent
        for silence: the first may have arrived."""
        result = await self.authenticated("recording", "addSchedule", version, [body])
        return _int(result[0].get("annotation")) if isinstance(result, list) and result \
            and isinstance(result[0], dict) else None

    async def change_repeat(self, row: M.TVReservation, repeat_type: str) -> int | None:
        """Change a held reservation's repeat in place: addSchedule 1.2 with the
        row as read (``changing_body``). Never a delete and a create, so the
        programme stays reserved throughout. An id the television no longer
        has is answered with error 41200 and makes nothing (upstream)."""
        result = await self.authenticated("recording", "addSchedule", "1.2",
                                          [changing_body(row, repeat_type)])
        return _int(result[0].get("annotation")) if isinstance(result, list) and result \
            and isinstance(result[0], dict) else None

    async def delete_schedule(self, row: M.TVReservation) -> None:
        """Take a reservation off the television: deleteSchedule 1.0 (the version
        the KJ set measured here speaks), the row's six fields as read, as the
        one object of the parameters. One request removes a repeating
        reservation whole; a row it no longer has is error 41200. Nothing is
        resent for silence: the first may have arrived."""
        await self.authenticated("recording", "deleteSchedule", "1.0", [deletion_body(row)])

    async def recordings(self) -> M.TVRecordingList:
        """getContentList on the recording disk: 1.5 by ``uri``, then 1.2 and 1.0 by
        ``source``, falling back on errors 12/14. Paged 50 at a time; any failure on any
        page throws rather than handing back a list cut short."""
        known = self.speaks.get("getContentList")
        versions = [known] if known else ["1.5", "1.2", "1.0"]
        for version in versions:
            try:
                items = await self._recording_rows(version)
            except TVRpcError as e:
                if e.code in VERSION_UNSUPPORTED_CODES and version != versions[-1]:
                    continue
                raise
            self.speaks["getContentList"] = version
            return M.TVRecordingList(api_version=version, count=len(items), items=items)
        raise TVUnreadable("getContentList")    # unreachable

    async def _recording_rows(self, version: str) -> list[M.TVRecording]:
        items: list[M.TVRecording] = []
        index = 0
        for _ in range(RECORDING_PAGES):
            key = "uri" if version == "1.5" else "source"
            rows = await self.content_rows(version, {key: RECORDINGS_SOURCE,
                                                     "stIdx": index, "cnt": RECORDINGS_PAGE})
            items.extend(r for r in (recording_row(row) for row in rows) if r is not None)
            if len(rows) < RECORDINGS_PAGE:
                return items
            index += len(rows)
        raise TVUnreadable("getContentList")

    async def content_rows(self, version: str, params: dict) -> list:
        result = await self.authenticated("avContent", "getContentList", version, [params])
        rows = result[0] if isinstance(result, list) and result else None
        if not isinstance(rows, list) or not all(isinstance(r, dict) for r in rows):
            raise TVUnreadable("getContentList")
        return rows

    async def registered_result(self, service: str, method: str, version: str, params: list) -> Any:
        """The raw result of an authenticated read, for the capability trials."""
        return await self.authenticated(service, method, version, params)


def _auth_cookie(header: str) -> tuple[str, float | None] | None:
    """The ``auth`` cookie of a Set-Cookie value and its Max-Age. The Expires beside
    it is in a form of the television's own and is not read (upstream)."""
    parts = [p.strip() for p in header.split(";")]
    if not parts or not parts[0].startswith("auth="):
        return None
    value = parts[0][len("auth="):]
    if not value:
        return None
    max_age = None
    for part in parts[1:]:
        if part.lower().startswith("max-age="):
            try:
                max_age = float(part[len("max-age="):])
            except ValueError:
                max_age = None
    return value, max_age
