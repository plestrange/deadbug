"""Things every request needs: a database session and the signed-in user."""

import functools
import secrets
from collections.abc import Callable, Iterator
from typing import Annotated

from fastapi import Depends, HTTPException, Request, Security, status
from fastapi.security import APIKeyHeader, HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from deadbug_api.auth import FirebaseTokens, InvalidToken
from deadbug_api.config import settings
from deadbug_api.db import SessionLocal
from deadbug_api.media import GcsMediaStore, LocalMediaStore, MediaStore, Wger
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
    """The signed-in user, created on first sign-in.

    Normally a Firebase ID token; locally, the development key can stand in for one.
    """
    tokens = firebase_tokens()
    if credentials is not None and tokens is not None:
        try:
            claims = tokens.verify(credentials.credentials)
        except InvalidToken as exc:
            raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not signed in") from exc
        user_id, email, name = claims["sub"], claims.get("email"), claims.get("name")
    elif (
        settings.dev_api_key is not None
        and x_api_key is not None
        and secrets.compare_digest(x_api_key, settings.dev_api_key)
    ):
        user_id, email, name = settings.dev_user_id, None, None
    else:
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not signed in")

    created = db.execute(
        insert(User).values(id=user_id, email=email, display_name=name).on_conflict_do_nothing()
    ).rowcount
    if created:
        db.commit()
    return db.get(User, user_id)


CurrentUser = Annotated[User, Depends(current_user)]


@functools.cache
def media_store() -> MediaStore:
    if settings.media_bucket:
        return GcsMediaStore(settings.media_bucket)
    return LocalMediaStore(settings.media_dir)


@functools.cache
def wger() -> Wger:
    """One per process, so its hourly copy of wger's catalog is shared."""
    return Wger()


Store = Annotated[MediaStore, Depends(media_store)]
WgerSource = Annotated[Wger, Depends(wger)]


def media_links(request: Request, store: Store) -> Callable[[str], str]:
    """Turns a stored image's path into a link the app can load."""
    return lambda path: store.url(path, str(request.base_url))


MediaLinks = Annotated[Callable[[str], str], Depends(media_links)]
