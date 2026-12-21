"""Response/request models for the TV (Sony BRAVIA Scalar Web API) endpoints.

Defined inside the tv package on purpose: ``api/schemas.py`` belongs to the
recorder API, and the proposal shapes that target the television live there
beside the recorder's. Nothing here ever carries the registration cookie or
the client id -- both are secrets (anything on the LAN that knows a registered
client id can obtain a cookie without a PIN, as the upstream Swift client
notes), so they live only in the server-side credential file and in request
headers to the television itself.
"""
from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class RegisterStartRequest(BaseModel):
    host: str = Field(description="television hostname or IP, optionally with :port; no URL scheme or path")
    accept_plaintext_http_risk: bool = Field(
        default=False,
        description="must be true to start registration; acknowledge the television API uses unencrypted HTTP")
    csrf_token: str = Field(description="from GET /api/v1/tv/status (Ingress session), as with proposal approval")


class RegisterConfirmRequest(BaseModel):
    pin: str = Field(pattern=r"^\d{4}$", description="the 4-digit PIN the television shows on its screen")
    csrf_token: str


class RegisterStartResponse(BaseModel):
    status: Literal["pin_needed", "registered"]
    host: str
    model: str | None = None


class RegisterConfirmResponse(BaseModel):
    status: Literal["registered"]
    host: str
    model: str | None = None


class TVStatus(BaseModel):
    """Owner-facing state. Doubles as the CSRF bootstrap for the registration POSTs,
    the way GET /proposals/approval-session does for approval."""

    user: str
    csrf_token: str
    host: str | None = Field(default=None, description="the registered/pending television, if any")
    registered: bool = False
    pending_pin: bool = Field(default=False, description="a registration was started and waits for its PIN")
    needs_reregistration: bool = Field(
        default=False,
        description="the television refused the stored cookie and would not renew it without a PIN; "
                    "register again from the PWA")
    reachable: bool | None = Field(default=None, description="None when no host is known to ask")
    model: str | None = None
    power: str | None = Field(default=None, description="active / standby, when the television answered")
    cookie_expires_at: datetime | None = None
    renewal_due: bool = False


class TVReservation(BaseModel):
    """One row of recording.getScheduleList, normalised. The exact values the television
    sent (uri, raw start string, title) are kept beside the parsed ones: a future
    delete/update has only been seen to be accepted with the row sent back as read."""

    id: str
    type: str = Field(description="recording, or reminder (a reminder to watch, listed among reservations)")
    uri: str
    title: str | None = None
    channel_name: str | None = None
    broadcasting: str | None = Field(default=None, description="td / bs / cs / bs4k / cs4k, from the uri scheme")
    service_id: int | None = None
    start: datetime
    end: datetime
    start_date_time_raw: str = Field(description="startDateTime exactly as the television wrote it")
    duration_sec: int
    repeat_type: str | None = None
    overlap_status: str | None = None
    recording_status: str | None = None
    quality: str | None = None
    event_id: str | None = Field(default=None, description="absent on getScheduleList 1.0 rows and on "
                                                           "reservations made by their times")
    listed_by_times: bool = Field(default=False, description="listed by getScheduleList 1.0, whose rows "
                                                             "carry no eventId")
    muse_created: bool = Field(default=False, description="Muse が承認済み提案で入れた予約。"
                                                           "Muse が変更・削除を提案できるのはこれだけ")


class TVReservationList(BaseModel):
    api_version: str = Field(description="the getScheduleList version that answered (1.1, or 1.0 fallback)")
    count: int
    items: list[TVReservation]


class TVRecording(BaseModel):
    """One row of avContent.getContentList on the USB recording disk. View-only:
    there is deliberately no delete/protection endpoint for recordings."""

    uri: str = Field(description="the recording's identity on the television")
    title: str = ""
    channel_name: str | None = None
    start: datetime
    duration_sec: int = 0
    size_mb: int | None = Field(default=None, description="None when the television gives no usable size "
                                                          "(missing, or fileSizeByte -1 on a large recording)")
    is_protected: bool = False
    is_already_played: bool = False
    is_recording: bool = False
    genre_code: int | None = None
    summary: str | None = None
    detail: str | None = None


class TVRecordingList(BaseModel):
    api_version: str = Field(description="the getContentList version that answered (1.5, 1.2 or 1.0 fallback)")
    count: int
    items: list[TVRecording]


class TVStorage(BaseModel):
    supported: bool = Field(description="False when the television answers neither getStorageList 1.1 nor 1.0")
    mounted: bool = False
    free_mb: int | None = None
    total_mb: int | None = None
    free_bytes: int | None = None
    total_bytes: int | None = None


class TVMethod(BaseModel):
    name: str
    version: str
    parameters: list[str] = Field(default_factory=list)
    results: list[str] = Field(default_factory=list)


class TVServiceCapabilities(BaseModel):
    name: str
    versions: list[str] = Field(default_factory=list)
    methods: list[TVMethod] = Field(default_factory=list)
    failure: str | None = Field(default=None, description="why this service could not be read, if it could not")


class TVTrial(BaseModel):
    """One read tried with the registration, described by kinds and counts alone:
    no programme or station title, no uri value, no time value. Safe to paste."""

    label: str
    failure: str | None = None
    rows: int = 0
    taken: int = Field(default=0, description="rows this module's own reader accepts")
    fields: list[str] = Field(default_factory=list, description="field path:type, with (n/total) when partial")
    forms: list[str] = Field(default_factory=list, description="shapes of start/uri and few-valued fields")


class TVCapabilities(BaseModel):
    registered: bool
    model: str | None = None
    interface_version: str | None = None
    power: str | None = None
    recording_status: str | None = None
    wake_on_lan: str | None = Field(default=None, description="present / absent; never the MAC itself")
    services: list[TVServiceCapabilities] = Field(default_factory=list)
    trials: list[TVTrial] | None = Field(
        default=None, description="read-only trials with the registration; None when not registered")
