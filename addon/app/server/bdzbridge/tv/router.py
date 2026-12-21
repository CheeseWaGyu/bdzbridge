"""TV endpoints under /api/v1/tv.

Auth, by endpoint:

- POST /register/start, POST /register/confirm, GET /status -- HA Ingress session
  only (``ingress_auth`` + CSRF token in the body, the proposal-approval pattern).
  Every bearer token is refused, the full api token included: registration is the
  owner's action in the PWA, and a token holder must not be able to pair a new
  client with the television. GET /status also hands the PWA its CSRF token.
- GET /capabilities -- Ingress session, or the api/read token. The proposal token
  is refused: the report is a diagnostic for the owner and the read client, and
  the proposer has no use for it. It contains no titles either way.
- GET /reservations, GET /recordings, GET /storage -- the existing token roles
  via the same rule as the other GET routers (api and read tokens, and the
  proposal token's GET), or an Ingress session so the PWA's TV tab can read
  without a token. Writes do not exist here at all: recordings are view-only,
  and reservation writes go through proposals (tv_create/tv_update/tv_delete,
  own-only for update/delete; package docstring). Reservation rows carry
  ``muse_created`` from the store's TV ledger.

An unregistered television is a clean 409, never a 500; a television that does
not answer is a 502 with the client's explanation.
"""
from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials

from ..api.deps import bearer, bridge_of, check_csrf, csrf_token_for, ingress_auth, ingress_user, token_role
from . import models as M
from .client import TVBadHost, TVError, TVNotATelevision, TVNotRegistered, TVTransportError
from .service import TVNoPendingRegistration, TVPinRejected, TVScreenOff, TVService


def _reader(allowed_roles: tuple[str, ...]):
    """Ingress session (no bearer header at all) or a bearer token of an allowed
    role. A presented bearer token is judged as a token even beside Ingress
    headers, as in ``ingress_auth``."""
    async def dependency(request: Request,
                         creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> None:
        if "authorization" in request.headers:
            role = token_role(request, creds)
            if role in allowed_roles:
                return
            raise HTTPException(403 if role else 401,
                                "this token may not read the television" if role else "invalid token")
        if ingress_user(request) is not None:
            return
        raise HTTPException(401, "invalid token")
    return dependency


_read_lists = _reader(("api", "read", "proposal"))     # as the other GET routers, via deps.auth
_read_capabilities = _reader(("api", "read"))


def _http(error: TVError) -> HTTPException:
    if isinstance(error, TVNotRegistered):
        return HTTPException(409, error.explanation)
    if isinstance(error, (TVNoPendingRegistration, TVScreenOff)):
        return HTTPException(409, error.explanation)
    if isinstance(error, TVPinRejected):
        return HTTPException(422, error.explanation)
    if isinstance(error, (TVBadHost, TVNotATelevision)):
        return HTTPException(422, error.explanation)
    if isinstance(error, TVTransportError):
        return HTTPException(502, error.explanation)
    return HTTPException(502, error.explanation)


def make_router(service: TVService | None = None) -> APIRouter:
    """The TV router. With no service given, one is resolved per request from
    ``app.state.tv`` (or ``bridge.tv``), falling back to a service whose data
    directory is the database's -- so a bare ``include_router(tv.router)`` works,
    and explicit construction stays available for config and tests."""
    router = APIRouter(prefix="/api/v1/tv", tags=["tv"])

    def svc(request: Request) -> TVService:
        if service is not None:
            return service
        resolved = getattr(request.app.state, "tv", None) or getattr(bridge_of(request), "tv", None)
        if resolved is None:
            resolved = TVService(data_dir=Path(bridge_of(request).settings.db_path).parent)
            request.app.state.tv = resolved
        return resolved

    @router.get("/status", response_model=M.TVStatus)
    async def tv_status(request: Request, user: str = Depends(ingress_auth)):
        return await svc(request).status(user, csrf_token_for(request, user))

    @router.post("/register/start", response_model=M.RegisterStartResponse)
    async def tv_register_start(request: Request, req: M.RegisterStartRequest,
                                user: str = Depends(ingress_auth)):
        check_csrf(request, user, req.csrf_token)
        if not req.accept_plaintext_http_risk:
            raise HTTPException(
                400, "テレビとの通信は暗号化されない HTTP です。リスクを確認して同意してください")
        try:
            return await svc(request).register_start(req.host)
        except TVError as e:
            raise _http(e) from None

    @router.post("/register/confirm", response_model=M.RegisterConfirmResponse)
    async def tv_register_confirm(request: Request, req: M.RegisterConfirmRequest,
                                  user: str = Depends(ingress_auth)):
        check_csrf(request, user, req.csrf_token)
        try:
            return await svc(request).register_confirm(req.pin)
        except TVError as e:
            raise _http(e) from None

    @router.get("/capabilities", response_model=M.TVCapabilities,
                dependencies=[Depends(_read_capabilities)])
    async def tv_capabilities(request: Request):
        try:
            return await svc(request).capabilities()
        except TVError as e:
            raise _http(e) from None

    @router.get("/reservations", response_model=M.TVReservationList,
                dependencies=[Depends(_read_lists)])
    async def tv_reservations(request: Request):
        service = svc(request)
        try:
            async with service.session() as client:
                listing = await client.reservations()
                registration_id = service.registration_id
        except TVError as e:
            raise _http(e) from None
        # ownership is judged over the whole list against the TV ledger, so a
        # duplicated id claims neither row (see store/tv_ledger.py)
        bridge = getattr(request.app.state, "bridge", None)
        if bridge is not None:
            owned = bridge.store.muse_tv_owned(
                [item.model_dump(mode="json") for item in listing.items], registration_id)
            for item in listing.items:
                item.muse_created = item.id in owned
        return listing

    @router.get("/recordings", response_model=M.TVRecordingList,
                dependencies=[Depends(_read_lists)])
    async def tv_recordings(request: Request):
        """The television's recordings, view-only: no delete/protection endpoint exists."""
        try:
            return await svc(request).recordings()
        except TVError as e:
            raise _http(e) from None

    @router.get("/storage", response_model=M.TVStorage, dependencies=[Depends(_read_lists)])
    async def tv_storage(request: Request):
        try:
            return await svc(request).storage()
        except TVError as e:
            raise _http(e) from None

    return router


router = make_router()
