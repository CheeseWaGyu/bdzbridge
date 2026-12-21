from __future__ import annotations

from datetime import datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

Broadcasting = Literal["td", "bs", "cs", "bs4k", "cs4k"]
Quality = Literal["DR", "XR", "XSR", "SR", "LSR", "LR", "ER", "EER"]
Repeat = Literal["none", "title", "daily", "mon", "tue", "wed", "thu", "fri", "sat", "sun", "mon-fri", "mon-sat"]


class Channel(BaseModel):
    broadcasting: Broadcasting
    service_id: int
    name: str
    sort: int
    logo: str | None = Field(default=None, description="station logo as a data: URL (64x36 PNG from the recorder)")
    hidden: bool = False


class ChannelPrefs(BaseModel):
    order: list[int] | None = Field(default=None, description="service ids in the wanted order; [] restores the recorder's order")
    hidden: list[int] | None = Field(default=None, description="service ids to hide from the guide and search; [] shows all")


class Genre(BaseModel):
    level1: int
    level2: int | None = Field(description="None stands for the whole level-1 genre, as a recorder condition can")
    label: str
    label2: str | None = Field(None, description="the sub-genre's name; absent for a whole genre or an unused code")


class Program(BaseModel):
    broadcasting: Broadcasting
    service_id: int
    service_name: str
    event_id: int
    start: datetime
    end: datetime
    duration_sec: int
    title: str
    description: str
    extended: str = ""
    genres: list[Genre]
    copy_control: int
    parental_rating: int = Field(description="0 when unrestricted, otherwise the minimum age (15 for R15)")
    is_reference: bool = False
    ref_service_id: int | None = None
    ref_event_id: int | None = None


class Reservation(BaseModel):
    id: str
    title: str
    start: datetime
    end: datetime
    duration_sec: int
    broadcasting: str
    service_id: int
    service_name: str | None = None
    event_id: int | None
    tracks_program: bool
    repeat: str
    repeat_label: str
    quality: str
    quality_label: str
    recording: bool
    conflict: bool
    destination: str
    size_mb: int | None
    creator: str | None = Field(default=None, description="reservationCreatorID。2200 はアプリ、1100 はレコーダー自身。予約を探し直すときに、同じ作成者かを見る")
    created_by_app: bool
    created_by_recorder: bool = Field(False, description="レコーダー自身が入れた予約（おまかせ録画）。消してもレコーダーが入れ直す")
    muse_created: bool = Field(False, description="Muse が承認済み提案で入れた予約。Muse が変更・削除を提案できるのはこれだけ")
    genres: list[Genre] = Field(default_factory=list, description="from the EPG cache when the reservation tracks a program that is still in it")


Destination = Literal["HDD", "USBHDD"]


class ReservationCreate(BaseModel):
    broadcasting: Broadcasting
    service_id: int
    event_id: int | None = Field(default=None, description="ARIB event_id; when given, start/duration/title come from the EPG unless overridden")
    start: datetime | None = None
    duration_sec: int | None = Field(default=None, ge=60, le=24 * 3600)
    title: str | None = Field(default=None, description="used for time-based reservations; with event_id the recorder replaces it with the EPG title")
    quality: Quality | None = None
    repeat: Repeat | None = None
    force: bool = Field(default=False, description="create even if the conflict check reports overlapping reservations")
    destination: Destination = Field(default="HDD", description="the disk to record to; 409 when the USB disk cannot be had")


class ReservationUpdate(BaseModel):
    quality: Quality | None = None
    repeat: Repeat | None = None
    title: str | None = Field(default=None, description="time-based reservations only")
    start: datetime | None = Field(default=None, description="time-based reservations only")
    duration_sec: int | None = Field(default=None, ge=60, le=24 * 3600, description="time-based reservations only")
    destination: Destination | None = Field(default=None, description="move it to this disk; left out, it stays on its own")


class ConflictReport(BaseModel):
    conflicts: list[Reservation]
    ok: bool


class ReservationCreated(BaseModel):
    reservation: Reservation
    conflicts: list[Reservation]


class TvCreateProposal(BaseModel):
    """A terrestrial reservation proposed for the television. With `event_id` the television
    follows the programme; without it the reservation is by its times. The television records
    in DR: a `quality` other than DR is refused when the proposal is made."""
    model_config = ConfigDict(extra="forbid")

    service_id: int
    event_id: int | None = None
    start: datetime
    duration_sec: int = Field(ge=60, le=24 * 3600)
    title: str | None = None
    repeat: Repeat | None = None
    quality: Quality | None = None


class TvUpdateProposal(BaseModel):
    """A change to a television reservation Muse itself inserted: repeat and/or quality,
    nothing else. Only the repeat can actually change on the television (quality is DR
    there; asking for another is refused when the proposal is made)."""
    model_config = ConfigDict(extra="forbid")

    reservation_id: str
    repeat: Repeat | None = None
    quality: Quality | None = None

    @model_validator(mode="after")
    def _something(self):
        if self.repeat is None and self.quality is None:
            raise ValueError("give at least one of repeat / quality")
        return self


class TvDeleteProposal(BaseModel):
    """Deleting a television reservation Muse itself inserted."""
    model_config = ConfigDict(extra="forbid")

    reservation_id: str


class ProposalCreate(BaseModel):
    """A reservation change proposed for the owner's approval. Exactly one of `create` / `update` / `delete`
    (the recorder) or `tv_create` / `tv_update` / `tv_delete` (the television). Update and delete, on
    either device, may target only a reservation Muse itself inserted (`muse_created`)."""
    create: ReservationCreate | None = None
    update: ReservationUpdate | None = None
    delete: bool = Field(default=False, description="propose deleting the reservation named by `reservation_id`")
    reservation_id: str | None = Field(default=None, description="the recorder reservation to change or delete; required with `update` / `delete`")
    tv_create: TvCreateProposal | None = None
    tv_update: TvUpdateProposal | None = None
    tv_delete: TvDeleteProposal | None = None

    @model_validator(mode="after")
    def _one_kind(self):
        kinds = [self.create is not None, self.update is not None, self.delete,
                 self.tv_create is not None, self.tv_update is not None, self.tv_delete is not None]
        if sum(kinds) != 1:
            raise ValueError("give exactly one of create / update / delete / tv_create / tv_update / tv_delete")
        if (self.update is not None or self.delete) and not self.reservation_id:
            raise ValueError("reservation_id is required with update / delete")
        if (self.tv_create is not None or self.tv_update is not None or self.tv_delete is not None) \
                and self.reservation_id:
            raise ValueError("reservation_id is not used with tv_create / tv_update / tv_delete; "
                             "tv_update and tv_delete carry their own")
        return self


class ProposalConflictReport(BaseModel):
    ok: bool | None = Field(description="null when the device could not be asked (recorder standby, "
                                        "television unreachable or unregistered); rechecked at approval")
    conflicts: list[dict[str, Any]] = Field(
        default_factory=list,
        description="the reservations the proposal would conflict with: recorder Reservation rows, "
                    "or television reservation rows for a tv_create")
    error: str | None = None


class Proposal(BaseModel):
    id: str
    kind: Literal["create", "update", "delete", "tv_create", "tv_update", "tv_delete"]
    status: Literal["pending", "approving", "executed", "rejected", "expired"]
    payload: dict[str, Any]
    payload_hash: str
    conflict_report: ProposalConflictReport | None = None
    target_snapshot: dict[str, Any] | None = Field(
        default=None, description="the target reservation as read when proposed: a recorder "
                                  "Reservation row, or a television reservation row for tv_update/tv_delete")
    warnings: list[str] = Field(default_factory=list)
    created_at: datetime
    expires_at: datetime
    decided_by: str | None = None
    decided_at: datetime | None = None
    result: dict[str, Any] | None = None


class ApprovalSession(BaseModel):
    user: str
    csrf_token: str


class ProposalDecision(BaseModel):
    payload_hash: str = Field(description="the hash of the proposal as shown; approval is refused if it changed")
    csrf_token: str
    reason: str | None = None


class RecordedTitle(BaseModel):
    id: str
    title: str
    start: datetime
    duration_sec: int
    broadcasting: str
    service_id: int
    service_name: str | None = None
    quality: str
    protected: bool
    is_new: bool
    recording: bool = Field(default=False, description="the recorder is still writing to this one; it refuses to delete it")
    destination: str
    size_mb: int | None
    dlna_id: str = Field(description="the title's DLNA object id on the recorder")
    genres: list[Genre] = Field(default_factory=list, description="from the recorder's genreID")
    series: str = Field(default="", description="grouping key derived from the title (episodes of one programme share it)")
    last_played: datetime | None = None
    resume_sec: int | None = Field(default=None, description="where playback stopped last time, 0 when it ran to the end")
    watch_state: Literal["unwatched", "partway", "watched"] = "unwatched"


class TitleGroup(BaseModel):
    key: str
    name: str
    count: int
    size_mb: int
    latest: datetime
    earliest: datetime
    last_end: datetime = Field(description="when the last of them to end ends: the far side of the span the group covers")
    protected_count: int
    new_count: int


class TitlesDelete(BaseModel):
    ids: list[str] = Field(min_length=1, max_length=300)


class TitleSkipped(BaseModel):
    id: str
    reason: str


class TitlesDeleteResult(BaseModel):
    deleted: list[str]
    skipped: list[TitleSkipped]


class DuplicateSet(BaseModel):
    title: str
    confidence: Literal["high", "boilerplate", "low"] = Field(
        description="high: same title, length and programme text; boilerplate: the same, but the text is one the programme "
                    "carries every time (under 20 characters, or repeated on other days in the guide); low: same title and length only")
    size_mb: int
    items: list[RecordedTitle]
    keep: str = Field(description="id of the copy worth keeping")
    suggest_delete: list[str]
    reasons: dict[str, str] = Field(default_factory=dict, description="per id, why it is kept or suggested for deletion")


class Job(BaseModel):
    """A background job. Poll GET /jobs/{id}; POST /jobs/{id}/cancel stops it after the current item."""
    id: str
    kind: Literal["delete", "protect", "duplicates"]
    total: int
    done: int
    finished: bool
    cancelled: bool
    error: str | None = None
    result: dict[str, Any] = Field(default_factory=dict, description="delete: deleted/skipped; protect: changed/skipped; duplicates: sets")


class TitlesProtect(BaseModel):
    ids: list[str] = Field(min_length=1, max_length=500)
    protected: bool


class PlaybackStatus(BaseModel):
    power: str | None = None
    play: str | None = None
    title_id: str | None = None
    position_sec: int | None = None
    chapter: int | None = None


class PlaybackControl(BaseModel):
    operation: Literal["stop", "pause", "resume"] = Field(description="resume is only valid while paused")


class TitleUpdate(BaseModel):
    protected: bool | None = Field(default=None, description="protect from deletion (the recorder's 保護)")
    is_new: bool | None = None
    title: str | None = Field(default=None, min_length=1, max_length=200)


class TitleFlags(BaseModel):
    id: str
    protected: bool | None = None
    is_new: bool | None = None
    title: str | None = None


class TitleDetail(BaseModel):
    id: str
    summary: str = ""
    details: list[str] = []


class Storage(BaseModel):
    destination: str = "HDD"
    total_bytes: int
    free_bytes: int


class UsbDisk(BaseModel):
    name: str = Field(description="the recorder's name for the disk, which can be changed on its screen")
    mounted: bool
    total_bytes: int | None = None
    free_bytes: int | None = None
    answered: bool = Field(description="False: the disk last known, shown while the recorder has not said it is there")


class RecorderStatus(BaseModel):
    configured: bool
    host: str | None = None
    friendly_name: str | None = None
    model: str | None = None
    product: str | None = None
    epg_capable: bool | None = None
    udn: str | None = None
    firmware: str | None = None
    power: str | None = None
    play: str | None = None
    storage: Storage | None = None
    usb: UsbDisk | None = Field(default=None, description="the registered disk in the USB slot, when there is one")
    reachable: bool | None = Field(default=None, description="False when the recorder is not answering on the network (try POST /recorder/wake)")
    mac: str | None = None
    epg: dict


class RecorderCandidate(BaseModel):
    host: str
    port: int
    friendly_name: str
    product: str
    model: str
    udn: str
    epg_capable: bool
    location: str
    via: str
    selected: bool = False


class RecorderSelect(BaseModel):
    host: str


class RuleCreate(BaseModel):
    query: str = Field(min_length=1, max_length=100, description="matched case-insensitively (NFKC) against the title, or title + description")
    broadcasting: Broadcasting | None = None
    service_id: int | None = None
    title_only: bool = True
    quality: Quality | None = None
    destination: Destination = "HDD"


class RuleUpdate(BaseModel):
    enabled: bool | None = None
    quality: Quality | None = None
    title_only: bool | None = None
    destination: Destination | None = None


RuleLogic = Literal["OR", "AND"]


class RecorderRuleCreate(BaseModel):
    """A condition for the recorder's own おまかせ・まる録, which then records by it without this server. The
    channel narrowing the recorder's screen offers cannot be set over the LAN."""
    keywords: list[str] = Field(default_factory=list, max_length=5, description="as the recorder's own screen allows: up to 5; a genre alone is also a condition")
    excluded: list[str] = Field(default_factory=list, max_length=2, description="up to 2")
    logic: RuleLogic = "OR"
    genre_level1: int | None = Field(None, ge=0, le=0xF, description="ARIB level-1 genre; alone it means the whole genre")
    genre_level2: int | None = Field(None, ge=0, le=0xF, description="the sub-genre within level1")
    time_scope: str = Field("ALL", max_length=16, description="ALL, MORNING, AFTERNOON, NIGHT, MIDNIGHT")
    destination: Destination = Field("HDD", description="the disk the condition records to")
    broadcasting_scope: str = Field("ALL", max_length=16, description="ALL, TRD, BSD, CSD, ADVBSD, ADVCSD; an unknown value widens to ALL on the recorder")
    quality: Quality | None = Field(None, description="the server's default when omitted; with ALL it is sent for BS4K/CS4K as well, "
                                                      "which the recorder would otherwise record in DR")

    @field_validator("keywords", "excluded")
    @classmethod
    def _words(cls, words: list[str]) -> list[str]:
        cleaned = [w.strip() for w in words if w.strip()]
        if any(len(w) > 50 for w in cleaned):
            raise ValueError("a keyword is at most 50 characters")
        return cleaned

    @model_validator(mode="after")
    def _something_to_match(self) -> RecorderRuleCreate:
        if not self.keywords and self.genre_level1 is None:
            raise ValueError("a keyword or a genre is needed")
        if self.genre_level2 is not None and self.genre_level1 is None:
            raise ValueError("a sub-genre needs its level-1 genre")
        return self


class RecorderRule(BaseModel):
    id: str
    name: str = Field(description="composed by the recorder from the genre and the keywords")
    keywords: list[str]
    excluded: list[str]
    logic: str
    logic_label: str
    genres: list[Genre]
    time_scope: str
    time_scope_label: str
    broadcasting_scope: str
    broadcasting_scope_label: str
    quality: str | None = Field(description="録画モード(地上/BS/CS)")
    quality_4k: str | None = Field(description="録画モード(BS4K/CS4K); DR when the condition was made without one")
    destination: str


class Rule(BaseModel):
    id: int
    query: str
    broadcasting: Broadcasting | None = None
    service_id: int | None = None
    service_name: str | None = None
    title_only: bool
    quality: Quality
    destination: str = "HDD"
    enabled: bool
    created: datetime


class AutoLogEntry(BaseModel):
    id: int
    rule_id: int
    rule_query: str | None = None
    broadcasting: str
    service_id: int
    event_id: int
    title: str
    start: datetime
    status: Literal["reserved", "conflict", "error"]
    message: str | None = None
    at: datetime


class AutoRunResult(BaseModel):
    rules: int
    checked: int
    reserved: int
    conflicts: int
    errors: int
    notified: list[str] = Field(default_factory=list, description="channels that delivered the report: email, webhook")
    at: datetime | None = None


class MonitorResult(BaseModel):
    free_gb: float | None = None
    low_space: bool
    usb_free_gb: float | None = None
    low_space_usb: bool = False
    new_conflicts: list[str]
    notified: list[str]


class WakeResult(BaseModel):
    awake: bool = Field(description="the reservation service answers after the magic packets")
    mac: str | None


class PowerResult(BaseModel):
    power: str = Field(description="the recorder's reply to X_PowerControl, normally PowerOn")


class NotifyStatus(BaseModel):
    configured: bool
    email: bool
    webhook: bool
    to: str | None = None
    free_gb: float | None = Field(default=None, description="low-space warning threshold, 0 = off")
    sent: list[str] = Field(default_factory=list)


class Defaults(BaseModel):
    quality: Quality
    repeat: Repeat
    qualities: dict[str, str]
    repeats: dict[str, str]
    broadcastings: dict[str, str]
    genres: dict[int, str] = Field(default_factory=dict, description="ARIB level-1 genre code → label")
    sub_genres: dict[int, dict[int, str]] = Field(default_factory=dict,
                                                  description="ARIB level-1 genre code → sub-genre code → label")
