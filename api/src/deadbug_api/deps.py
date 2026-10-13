"""Things every request needs: a database session and the signed-in user."""

import secrets
from collections.abc import Iterator
from typing import Annotated

from fastapi import Depends, HTTPException, Security, status
from fastapi.security import APIKeyHeader
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from deadbug_api.config import settings
from deadbug_api.db import SessionLocal
from deadbug_api.models import User


def get_db() -> Iterator[Session]:
    with SessionLocal() as db:
        yield db


Db = Annotated[Session, Depends(get_db)]


# Declared as a security scheme so the docs page shows an Authorize button.
dev_key_header = APIKeyHeader(name="X-API-Key", auto_error=False)


def current_user(db: Db, x_api_key: Annotated[str | None, Security(dev_key_header)] = None) -> User:
    """The signed-in user, created on first sign-in.

    Development only: checks the shared key. Firebase ID tokens replace this later.
    """
    if (
        settings.dev_api_key is None
        or x_api_key is None
        or not secrets.compare_digest(x_api_key, settings.dev_api_key)
    ):
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Not signed in")
    user_id = settings.dev_user_id
    if db.execute(insert(User).values(id=user_id).on_conflict_do_nothing()).rowcount:
        db.commit()
    return db.get(User, user_id)


CurrentUser = Annotated[User, Depends(current_user)]
