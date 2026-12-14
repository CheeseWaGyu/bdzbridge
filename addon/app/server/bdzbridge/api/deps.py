"""FastAPI dependencies: bearer-token auth and access to the application state."""
from __future__ import annotations

import secrets

from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from ..state import Bridge

bearer = HTTPBearer(auto_error=False)


def bridge_of(request: Request) -> Bridge:
    return request.app.state.bridge


def _matches(presented: str, token: str) -> bool:
    # Bytes, not str: compare_digest rejects non-ASCII str, and a malformed bearer must be a 401, not a 500.
    return bool(token) and secrets.compare_digest(presented.encode(), token.encode())


async def auth(request: Request, creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> None:
    """Two token roles: api_token (full) and the optional read_token (GET/HEAD only).

    The read-only restriction is enforced here, server-side: a read_token holder gets 403 on any
    other method, whatever the client claims. Settings.ensure_token refuses read_token == api_token
    at startup, so the read role can never silently be the full one.
    """
    if creds is None:
        raise HTTPException(401, "invalid token")
    settings = bridge_of(request).settings
    if _matches(creds.credentials, settings.api_token):
        return
    if _matches(creds.credentials, settings.read_token):
        if request.method in ("GET", "HEAD"):
            return
        raise HTTPException(403, "read-only token")
    raise HTTPException(401, "invalid token")
