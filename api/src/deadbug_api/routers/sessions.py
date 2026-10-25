"""Workouts as performed: starting, logging and history."""

import uuid

from fastapi import APIRouter, Response, status
from sqlalchemy import func, select

from deadbug_api import schemas, sessions
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Session, SessionBlock, SessionExercise
from deadbug_api.models.enums import SessionExerciseStatus, SessionStatus

router = APIRouter(tags=["sessions"])

SUMMARY_FIELDS = ("id", "workout_id", "name", "status", "started_at", "ended_at")


@router.get("/workouts/{workout_id}/session-template")
def session_template(db: Db, user: CurrentUser, workout_id: uuid.UUID) -> schemas.SessionTemplate:
    """The workout version ready to run, with every timer setting resolved to a number.

    The phone caches this and copies it into a new session, so a workout can start
    without signal. Fetch it again after the workout or the account defaults change.
    """
    return sessions.session_template(db, user, workout_id)


@router.get("/sessions")
def list_sessions(
    db: Db, user: CurrentUser, limit: int = 50, finished: bool | None = None
) -> list[schemas.SessionSummary]:
    """Your sessions, newest first. finished=true leaves out running and paused ones."""
    exercises = (
        select(
            SessionBlock.session_id,
            func.count().label("exercise_count"),
            func.count()
            .filter(SessionExercise.status == SessionExerciseStatus.done)
            .label("exercises_done"),
            func.bool_or(SessionExercise.tracks_distance).label("cardio"),
        )
        .join(SessionExercise, SessionExercise.session_block_id == SessionBlock.id)
        .where(
            SessionBlock.deleted_at.is_(None),
            SessionExercise.deleted_at.is_(None),
            SessionExercise.status != SessionExerciseStatus.swapped_out,
        )
        .group_by(SessionBlock.session_id)
        .subquery()
    )
    query = (
        select(
            Session,
            func.coalesce(exercises.c.exercise_count, 0),
            func.coalesce(exercises.c.exercises_done, 0),
            func.coalesce(exercises.c.cardio, False),
        )
        .outerjoin(exercises, exercises.c.session_id == Session.id)
        .where(Session.user_id == user.id, Session.deleted_at.is_(None))
        .order_by(Session.started_at.desc(), Session.id)
        .limit(min(limit, 500))
    )
    unfinished = [SessionStatus.in_progress, SessionStatus.paused]
    if finished is True:
        query = query.where(Session.status.not_in(unfinished))
    elif finished is False:
        query = query.where(Session.status.in_(unfinished))
    return [
        schemas.SessionSummary.model_validate(
            {
                **{f: getattr(s, f) for f in SUMMARY_FIELDS},
                "exercise_count": count,
                "exercises_done": done,
                "cardio": cardio,
            }
        )
        for s, count, done, cardio in db.execute(query)
    ]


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
