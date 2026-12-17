"""Progress per exercise over time."""

import uuid
from datetime import timedelta

from fastapi import APIRouter

from deadbug_api import progress, schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.routers.exercises import _get_visible

router = APIRouter(prefix="/progress", tags=["progress"])


@router.get("")
def all_progress(db: Db, user: CurrentUser) -> list[schemas.ExerciseProgress]:
    """Every exercise you've logged in a finished workout, most recently done first, with its
    best set from each workout."""
    return progress.all_progress(db, user)


@router.get("/{exercise_id}")
def exercise_progress(
    db: Db, user: CurrentUser, exercise_id: uuid.UUID, utc_offset_s: progress.UtcOffset = 0
) -> schemas.ExerciseProgressDetail:
    """One exercise's best set from each workout, with every set logged. No points if you
    haven't logged it yet."""
    return progress.exercise_progress(
        db, user, _get_visible(db, user, exercise_id), timedelta(seconds=utc_offset_s)
    )
