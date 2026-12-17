"""Lists in pages, newest first: each page starts after the last row of the one before."""

import uuid

from fastapi import HTTPException, status
from sqlalchemy import ColumnElement, and_, or_, select
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Activity, Session


def after(
    db: DbSession, model: type[Session] | type[Activity], user_id: str, row_id: uuid.UUID
) -> ColumnElement[bool]:
    """Rows after [row_id] in newest-first order (started_at descending, then id).

    Deleted and hidden rows still mark a place, so a page ends where it did even if its
    last row has gone since. 404 if it isn't one of yours.
    """
    started_at = db.scalar(
        select(model.started_at).where(model.id == row_id, model.user_id == user_id)
    )
    if started_at is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, f"{model.__name__} not found")
    return or_(
        model.started_at < started_at,
        and_(model.started_at == started_at, model.id > row_id),
    )
