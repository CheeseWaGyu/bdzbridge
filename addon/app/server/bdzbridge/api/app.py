"""The FastAPI application: lifespan, routers, and the built web app."""
from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles

from ..config import Settings
from ..services import epg as epg_service
from ..services import session
from ..state import Bridge
from ..store import Store
from ..tv import TVService
from ..tv import make_router as make_tv_router
from .routers import guide, jobs, proposals, recorder, reservations, rules, titles

log = logging.getLogger("bdzbridge")


def create_app(settings: Settings | None = None, bridge: Bridge | None = None) -> FastAPI:
    settings = settings or Settings()
    settings.ensure_token()

    @asynccontextmanager
    async def lifespan(app: FastAPI):
        b = bridge
        if b is None:
            settings.ensure_db_dir()
            b = Bridge(settings, None, Store(settings.db_path))
            try:
                await session.resolve_recorder(b)
            except Exception:
                # A recorder that cannot be found is no reason not to serve: the guide cache is still there
                # to read, and the web app can look for the recorder and pick it again.
                log.exception("could not select a recorder at startup; starting unconfigured")
        app.state.bridge = b
        task = asyncio.create_task(epg_service.refresh_loop(b)) if bridge is None else None
        try:
            yield
        finally:
            if task:
                task.cancel()
            if bridge is None:
                await b.close()

    app = FastAPI(title="bdzbridge", version="0.1.0", lifespan=lifespan,
                  docs_url="/docs" if settings.api_docs else None,
                  redoc_url="/redoc" if settings.api_docs else None,
                  openapi_url="/openapi.json" if settings.api_docs else None)
    for r in (recorder, guide, reservations, rules, titles, jobs, proposals):
        app.include_router(r.router)
    # The television (KJ Bravia): PIN registration + capability probe + read-only lists,
    # and reservation writes through proposals (tv_create/tv_update/tv_delete).
    # Credentials live beside the database (/data in the add-on), mode 0600.
    # app.state.tv is the same instance the proposals router executes through.
    tv_data_dir = Path(settings.db_path).parent if settings.db_path != ":memory:" else Path("data")
    app.state.tv = TVService(data_dir=tv_data_dir)
    app.include_router(make_tv_router(app.state.tv))

    static_dir = Path(settings.static_dir) if settings.static_dir else Path(__file__).resolve().parents[3] / "web" / "dist"
    if static_dir.is_dir():
        # The built PWA. Mounted last so /api/* keeps precedence; same origin means no CORS.
        app.mount("/", StaticFiles(directory=str(static_dir), html=True), name="web")
        log.info("serving web app from %s", static_dir)
    return app
