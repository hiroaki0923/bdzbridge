"""FastAPI dependencies: bearer-token auth and access to the application state."""
from __future__ import annotations

import secrets

from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from ..state import Bridge

bearer = HTTPBearer(auto_error=False)


def bridge_of(request: Request) -> Bridge:
    return request.app.state.bridge


async def auth(request: Request, creds: HTTPAuthorizationCredentials | None = Depends(bearer)) -> None:
    token = bridge_of(request).settings.api_token
    if creds is None or not secrets.compare_digest(creds.credentials.encode(), token.encode()):
        raise HTTPException(401, "invalid token")
