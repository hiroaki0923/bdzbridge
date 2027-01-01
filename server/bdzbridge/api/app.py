"""The FastAPI application: lifespan, routers, the built web app, and the one place where a recorder's error
and the server's own refusals become answers."""
from __future__ import annotations

import asyncio
import logging
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from ..config import Settings
from ..errors import BridgeError, NoAnswer, NoRecorderThere, NotConfigured, NotNow
from ..recorder import wol
from ..recorder.xsrs import XsrsError
from ..services import epg as epg_service
from ..services import session
from ..state import Bridge
from ..store import Store
from .routers import guide, jobs, recorder, reservations, rules, titles

log = logging.getLogger("bdzbridge")


async def _recorder_error(request: Request, e: XsrsError) -> JSONResponse:
    """A recorder's error that no route reads as something else: a bad gateway, in the words the web app shows."""
    return JSONResponse({"detail": e.explanation}, status_code=502)


# The status each of the server's own refusals is answered with.
REFUSAL_STATUS: dict[type[BridgeError], int] = {NotConfigured: 503, NoAnswer: 503, NotNow: 409,
                                                 NoRecorderThere: 400}


async def _refusal(request: Request, e: BridgeError) -> JSONResponse:
    """A refusal of the server's own: its class's status, and its sentence."""
    return JSONResponse({"detail": str(e)}, status_code=REFUSAL_STATUS[type(e)])


def create_app(settings: Settings | None = None, bridge: Bridge | None = None) -> FastAPI:
    settings = settings or Settings()
    settings.ensure_token()
    if settings.recorder_mac and wol.normalize_mac(settings.recorder_mac) is None:
        # Said once, as the server starts: a wake would only go without it, with nothing to show why.
        log.warning("BDZBRIDGE_RECORDER_MAC is not a MAC address, so no magic packet goes to it; "
                    "the MACs the recorder reports are still woken")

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
        task = app.state.task = asyncio.create_task(epg_service.refresh_loop(b)) if bridge is None else None
        try:
            yield
        finally:
            if task:
                task.cancel()
            if bridge is None:
                await b.close()

    app = FastAPI(title="bdzbridge", version="0.1.0", lifespan=lifespan)
    app.add_exception_handler(XsrsError, _recorder_error)
    app.add_exception_handler(BridgeError, _refusal)
    for r in (recorder, guide, reservations, rules, titles, jobs):
        app.include_router(r.router)

    @app.get("/api/v1/health", tags=["health"])
    def health() -> JSONResponse:
        """Whether the server is up and its guide refresh still running: no token, and nothing in the answer that
        says what the server talks to. For a container's healthcheck."""
        task = getattr(app.state, "task", None)
        if task is not None and task.done():
            return JSONResponse({"status": "degraded"}, status_code=503)
        return JSONResponse({"status": "ok"})

    static_dir = Path(settings.static_dir) if settings.static_dir else Path(__file__).resolve().parents[3] / "web" / "dist"
    if static_dir.is_dir():
        # The built PWA. Mounted last so /api/* keeps precedence; same origin means no CORS.
        app.mount("/", StaticFiles(directory=str(static_dir), html=True), name="web")
        log.info("serving web app from %s", static_dir)
    return app
