"""FastAPI dependencies: bearer-token auth, Ingress-session auth, and access to the application state."""
from __future__ import annotations

import hashlib
import hmac
import ipaddress
import re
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


def token_role(request: Request, creds: HTTPAuthorizationCredentials | None) -> str | None:
    """Which token role the request carries: "api" (full), "read", "proposal", "playback", or None."""
    if creds is None:
        return None
    settings = bridge_of(request).settings
    if _matches(creds.credentials, settings.api_token):
        return "api"
    if _matches(creds.credentials, settings.read_token):
        return "read"
    if _matches(creds.credentials, settings.proposal_token):
        return "proposal"
    if _matches(creds.credentials, settings.playback_token):
        return "playback"
    return None


# The only writes the playback role may make, anchored to the whole path: start a recorded
# title, or pause/resume/stop the recorder's playback. Nothing nested under them, nothing else.
_PLAYBACK_POST = re.compile(r"^/api/v1/(?:titles/[^/]+/play|recorder/playback)$")


async def auth(request: Request, creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> str:
    """Four token roles: api_token (full), read_token (GET/HEAD only), proposal_token (GET/HEAD plus
    creating reservation proposals — never executing them; approval is Ingress-session only),
    playback_token (GET/HEAD plus starting/pausing/stopping playback of a recorded title).

    The restrictions are enforced here, server-side, whatever the client claims. Settings.ensure_token
    refuses any two tokens being equal at startup, so a weaker role can never silently be a stronger one.
    """
    role = token_role(request, creds)
    if role == "api":
        return role
    if role == "read":
        if request.method in ("GET", "HEAD"):
            return role
        raise HTTPException(403, "read-only token")
    if role == "proposal":
        if request.method in ("GET", "HEAD"):
            return role
        if request.method == "POST" and request.url.path.rstrip("/").endswith("/api/v1/proposals"):
            return role
        raise HTTPException(403, "proposal token may only create proposals")
    if role == "playback":
        if request.method in ("GET", "HEAD"):
            return role
        if request.method == "POST" and _PLAYBACK_POST.match(request.url.path.rstrip("/")):
            return role
        raise HTTPException(403, "playback token may only start, pause and stop playback")
    raise HTTPException(401, "invalid token")


def ingress_user(request: Request) -> str | None:
    """The HA user behind a request from a configured HA Ingress proxy."""
    client = request.client
    if client is None:
        return None
    try:
        source_ip = ipaddress.ip_address(client.host)
    except ValueError:
        return None
    if source_ip not in bridge_of(request).settings.trusted_ingress_ips:
        return None
    if not request.headers.get("x-ingress-path"):
        return None
    return (request.headers.get("x-remote-user-display-name")
            or request.headers.get("x-remote-user-name")
            or request.headers.get("x-remote-user-id"))


async def ingress_auth(request: Request) -> str:
    """Approval surface: HA Ingress session only. Any bearer token — even the full api_token — is
    refused, so a token holder (including the proposer) can never approve their own proposal."""
    if "authorization" in request.headers:
        raise HTTPException(403, "approval requires a Home Assistant Ingress session, not a token")
    user = ingress_user(request)
    if user is None:
        raise HTTPException(403, "approval requires a Home Assistant Ingress session")
    return user


def csrf_token_for(request: Request, user: str) -> str:
    """Stateless CSRF token bound to the Ingress user, keyed by the server's api_token."""
    secret = bridge_of(request).settings.api_token.encode()
    return hmac.new(secret, f"bdzbridge-approval-csrf:{user}".encode(), hashlib.sha256).hexdigest()


def check_csrf(request: Request, user: str, presented: str) -> None:
    if not secrets.compare_digest(presented.encode(), csrf_token_for(request, user).encode()):
        raise HTTPException(403, "invalid CSRF token")
