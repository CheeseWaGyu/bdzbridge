"""TV service: owns the credential file, a pending PIN registration, and the
per-operation Scalar clients. The router talks only to this, and so does the
proposal machinery when an approved tv_create/tv_update/tv_delete executes
(through ``session``, which serialises writers). Recordings stay view-only:
no method here deletes or protects one.

Coordinator wiring (see also the package docstring):

    tv_service = TVService(data_dir=Path(settings.db_path).parent)   # /data in the add-on
    app.include_router(make_router(tv_service))

``data_dir`` is where ``tv_credentials.json`` (mode 0600) lives -- alongside the
database and the other /data files. ``credentials_path`` overrides the whole path.
A transport can be injected for tests; in production leave it None.
"""
from __future__ import annotations

import asyncio
import uuid
from contextlib import asynccontextmanager
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path

import httpx

from . import capabilities
from . import models as M
from .client import (
    CredentialFile,
    ScalarTVClient,
    TVError,
    TVNotATelevision,
    TVNotRegistered,
    TVRpcError,
    validate_host,
)

CREDENTIALS_FILENAME = "tv_credentials.json"


@dataclass
class _Pending:
    """A registration that was started and waits for its PIN. Memory only: if the
    server restarts between start and confirm, the owner starts again and the
    television shows a fresh PIN. The client id is the same one the PIN was
    issued for, as upstream keeps it."""
    host: str
    client_id: str
    model: str | None
    registration_id: str


class TVPinRejected(TVError):
    def __init__(self):
        super().__init__("PIN が受け付けられませんでした。テレビの画面の数字を確かめて、もう一度入力してください")


class TVNoPendingRegistration(TVError):
    def __init__(self):
        super().__init__("登録が開始されていません。先にテレビのアドレスを送って PIN を表示させてください")


class TVScreenOff(TVError):
    def __init__(self):
        super().__init__("テレビの画面が消えているため、登録できませんでした。"
                         "テレビの電源を入れて、放送を映してから、もう一度お試しください")


class TVService:
    def __init__(self, *, data_dir: str | Path | None = None,
                 credentials_path: str | Path | None = None,
                 nickname: str = "bdzbridge",
                 transport: httpx.AsyncBaseTransport | None = None,
                 timeout: float = 10.0, now_fn=None):
        if credentials_path is not None:
            path = Path(credentials_path)
        else:
            path = Path(data_dir if data_dir is not None else "data") / CREDENTIALS_FILENAME
        self.store = CredentialFile(path)
        self.nickname = nickname
        self.transport = transport
        self.timeout = timeout
        self._now = now_fn or (lambda: datetime.now(UTC))
        self._pending: _Pending | None = None
        self._speaks: dict[str, str] = {}
        self._write_lock = asyncio.Lock()

    # -- state --

    @property
    def credentials(self):
        return self.store.load()

    @property
    def host(self) -> str | None:
        credentials = self.credentials
        if credentials is not None:
            return credentials.host
        return self._pending.host if self._pending else None

    @property
    def registered(self) -> bool:
        credentials = self.credentials
        return bool(credentials and credentials.cookie)

    @property
    def registration_id(self) -> str | None:
        credentials = self.credentials
        if credentials is None or not credentials.cookie:
            return None
        if credentials.registration_id is None:
            credentials.registration_id = uuid.uuid4().hex
            self.store.save(credentials)
        return credentials.registration_id

    @asynccontextmanager
    async def _client(self, host: str):
        client = ScalarTVClient(host, self.store, nickname=self.nickname,
                                transport=self.transport, timeout=self.timeout,
                                speaks=self._speaks, now_fn=self._now)
        try:
            yield client
        finally:
            await client.close()

    def _require_registered_host(self) -> str:
        credentials = self.credentials
        if credentials is None or not credentials.cookie:
            raise TVNotRegistered(bool(credentials and credentials.needs_reregistration))
        return credentials.host

    # -- registration (owner action, Ingress only at the router) --

    async def register_start(self, host: str) -> M.RegisterStartResponse:
        async with self._write_lock:
            return await self._register_start(host)

    async def _register_start(self, host: str) -> M.RegisterStartResponse:
        """Ask the television to show its PIN, unless this client is already
        registered there (then actRegister answers with a cookie straight away).

        What is at the address is checked first -- power and interface, neither of
        which needs a registration -- so no PIN is put on a panel for a device
        that is not a television, and a set in standby (which shows no PIN) is
        said to be so instead of failing obscurely."""
        host = validate_host(host)
        async with self._client(host) as client:
            power = await client.power_status()
            interface = await client.interface()
            if interface["product_category"] != "tv":
                raise TVNotATelevision(host)
            model = interface["model"] or None
            if power == "standby":
                # A still-registered client renews in standby, so only a fresh
                # registration needs the screen lit.
                existing = self.credentials
                if not (existing and existing.host == host and existing.cookie):
                    raise TVScreenOff()
            existing = self.credentials
            client_id = existing.client_id if existing and existing.host == host \
                else f"bdzbridge:{uuid.uuid4()}"
            try:
                saved = await client.register(client_id, pin=None, model=model)
            except TVRpcError as e:
                if e.code == 40005:
                    raise TVScreenOff() from None
                raise
            if saved is not None:
                self._pending = None
                return M.RegisterStartResponse(status="registered", host=host, model=model)
            self._pending = _Pending(host=host, client_id=client_id, model=model,
                                     registration_id=uuid.uuid4().hex)
            return M.RegisterStartResponse(status="pin_needed", host=host, model=model)

    async def register_confirm(self, pin: str) -> M.RegisterConfirmResponse:
        async with self._write_lock:
            return await self._register_confirm(pin)

    async def _register_confirm(self, pin: str) -> M.RegisterConfirmResponse:
        pending = self._pending
        if pending is None:
            raise TVNoPendingRegistration()
        async with self._client(pending.host) as client:
            try:
                saved = await client.register(pending.client_id, pin=pin, model=pending.model,
                                              registration_id=pending.registration_id)
            except TVRpcError as e:
                if e.code == 40005:
                    raise TVScreenOff() from None
                raise
            if saved is None:
                # The PIN was turned down; the pending registration stays, so the
                # owner can type the number again without a new one being shown.
                raise TVPinRejected()
            self._pending = None
            return M.RegisterConfirmResponse(status="registered", host=pending.host,
                                             model=pending.model)

    async def status(self, user: str, csrf_token: str) -> M.TVStatus:
        credentials = self.credentials
        host = self.host
        status = M.TVStatus(
            user=user, csrf_token=csrf_token, host=host,
            registered=self.registered,
            pending_pin=self._pending is not None,
            needs_reregistration=bool(credentials and credentials.needs_reregistration),
            model=credentials.model if credentials else
                  (self._pending.model if self._pending else None),
            cookie_expires_at=credentials.cookie_expires_at if credentials else None,
            renewal_due=bool(credentials and credentials.renewal_due(self._now())))
        if host is None:
            return status
        try:
            async with self._client(host) as client:
                status.power = await client.power_status()
                interface = await client.interface()
                status.model = interface["model"] or status.model
            status.reachable = True
        except TVError:
            status.reachable = False
        return status

    @asynccontextmanager
    async def session(self):
        """A registered client for one multi-step operation (a proposal's
        check-then-write-then-read-back), cookie renewed first, writers
        serialised so two approvals cannot both pass a duplicate check and
        then both add. Raises TVNotRegistered when no registration is held."""
        async with self._write_lock, self._client(self._require_registered_host()) as client:
            await client.ensure_fresh_cookie()
            yield client

    # -- reads --

    async def capabilities(self) -> M.TVCapabilities:
        host = self.host
        if host is None:
            raise TVNotRegistered()
        async with self._client(host) as client:
            if self.registered:
                await client.ensure_fresh_cookie()
            return await capabilities.probe(client, registered=self.registered)

    async def reservations(self) -> M.TVReservationList:
        async with self._client(self._require_registered_host()) as client:
            await client.ensure_fresh_cookie()
            return await client.reservations()

    async def recordings(self) -> M.TVRecordingList:
        """View-only by design: no delete/protection write exists in this package."""
        async with self._client(self._require_registered_host()) as client:
            await client.ensure_fresh_cookie()
            return await client.recordings()

    async def storage(self) -> M.TVStorage:
        async with self._client(self._require_registered_host()) as client:
            await client.ensure_fresh_cookie()
            return await client.storage()
