"""Workouts as performed: starting, logging and history."""

import uuid

from fastapi import APIRouter, Response, status
from sqlalchemy import func, select

from deadbug_api import schemas, sessions
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Session

router = APIRouter(tags=["sessions"])


@router.get("/workouts/{workout_id}/session-template")
def session_template(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> schemas.SessionTemplate:
    """The workout version ready to run, with every timer setting resolved to a number.

    The phone caches this and copies it into a new session, so a workout can start
    without signal. Fetch it again after the workout or the account defaults change.
    """
    return sessions.session_template(db, user, workout_id)


@router.get("/sessions")
def list_sessions(db: Db, user: CurrentUser, limit: int = 50) -> list[schemas.SessionSummary]:
    """Your sessions, newest first."""
    query = (
        select(Session)
        .where(Session.user_id == user.id, Session.deleted_at.is_(None))
        .order_by(Session.started_at.desc(), Session.id)
        .limit(min(limit, 500))
    )
    return [schemas.SessionSummary.model_validate(s) for s in db.scalars(query)]


@router.get("/sessions/{session_id}")
def get_session(db: Db, user: CurrentUser, session_id: uuid.UUID) -> schemas.SessionOut:
    return sessions.session_out(db, sessions.get_session(db, user, session_id))


@router.put("/sessions/{session_id}")
def save_session(
    db: Db, user: CurrentUser, session_id: uuid.UUID, body: schemas.SessionIn
) -> schemas.SessionOut:
    """Create or update a session from the phone's whole snapshot.

    Safe to repeat: the same snapshot saved twice changes nothing. Rows left out of the
    snapshot are deleted. Saving a session as in_progress pauses any other running one.
    """
    return sessions.session_out(db, sessions.save_session(db, user, session_id, body))


@router.delete("/sessions/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_session(db: Db, user: CurrentUser, session_id: uuid.UUID) -> Response:
    session = sessions.get_session(db, user, session_id)
    session.deleted_at = func.now()
    db.commit()
    return Response(status_code=status.HTTP_204_NO_CONTENT)
