"""Things every request needs: a database session and the signed-in user."""

import functools
import secrets
from collections.abc import Iterator
from typing import Annotated, Any, cast

from fastapi import Depends, HTTPException, Security, status
from fastapi.security import APIKeyHeader, HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import CursorResult
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from deadbug_api.auth import FirebaseTokens, InvalidToken, KeysUnavailable
from deadbug_api.config import settings
from deadbug_api.db import SessionLocal
from deadbug_api.models import User


def get_db() -> Iterator[Session]:
    with SessionLocal() as db:
        yield db


Db = Annotated[Session, Depends(get_db)]


# Declared as security schemes so the docs page shows an Authorize button for each.
bearer = HTTPBearer(auto_error=False, description="A Firebase ID token")
dev_key_header = APIKeyHeader(name="X-API-Key", auto_error=False)


@functools.cache
def firebase_tokens() -> FirebaseTokens | None:
    """The ID token checker, or None when Firebase sign-in is off."""
    return FirebaseTokens(settings.firebase_project_id) if settings.firebase_project_id else None


def current_user(
    db: Db,
    credentials: Annotated[HTTPAuthorizationCredentials | None, Security(bearer)] = None,
    x_api_key: Annotated[str | None, Security(dev_key_header)] = None,
) -> User:
    """The signed-in user, created on first sign-in if sign-ups are open.

    Normally a Firebase ID token; locally, the development key can stand in for one.
    """
    tokens = firebase_tokens()
    if credentials is not None and tokens is not None:
        try:
            claims = tokens.verify(credentials.credentials)
        except InvalidToken as exc:
            raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not signed in") from exc
        except KeysUnavailable as exc:
            raise HTTPException(
                status.HTTP_503_SERVICE_UNAVAILABLE, "Can't check sign-ins right now"
            ) from exc
        user_id, email, name = claims["sub"], claims.get("email"), claims.get("name")
        if not settings.signups_open and db.get(User, user_id) is None:
            raise HTTPException(status.HTTP_403_FORBIDDEN, "Sign-ups are closed")
    elif (
        settings.dev_api_key is not None
        and x_api_key is not None
        and secrets.compare_digest(x_api_key, settings.dev_api_key)
    ):
        user_id, email, name = settings.dev_user_id, None, None
    else:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not signed in")

    # An INSERT's result is a CursorResult, which has the row count.
    created = cast(
        CursorResult[Any],
        db.execute(
            insert(User).values(id=user_id, email=email, display_name=name).on_conflict_do_nothing()
        ),
    ).rowcount
    if created:
        db.commit()
    return db.get_one(User, user_id)


CurrentUser = Annotated[User, Depends(current_user)]
