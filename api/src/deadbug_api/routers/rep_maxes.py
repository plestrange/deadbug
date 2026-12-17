"""Rep maxes: the heaviest you've lifted for each rep count, from logged sets and ones you
add by hand."""

import uuid
from datetime import timedelta

from fastapi import APIRouter, HTTPException, status
from sqlalchemy import func, select

from deadbug_api import progress, resistance, schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import RepMax
from deadbug_api.routers.exercises import _get_visible
from deadbug_api.units import to_kg

router = APIRouter(prefix="/rep-maxes", tags=["progress"])


@router.get("")
def all_rep_maxes(
    db: Db, user: CurrentUser, utc_offset_s: progress.UtcOffset = 0
) -> list[schemas.ExerciseRepMaxes]:
    """Every lift with a max, the most recently set first, with a table for each thing it's
    done with."""
    return progress.all_rep_maxes(db, user, timedelta(seconds=utc_offset_s))


@router.put("/{rep_max_id}", status_code=status.HTTP_204_NO_CONTENT)
def save_rep_max(db: Db, user: CurrentUser, rep_max_id: uuid.UUID, body: schemas.RepMaxIn) -> None:
    """Add a max by hand, or change one. Safe to repeat."""
    exercise = _get_visible(db, user, body.exercise_id)  # the one shown, if merged
    done_with: str | None = body.resistance
    if exercise.resistances:
        if done_with is None:
            done_with = exercise.default_resistance
        if done_with not in exercise.resistances or done_with not in resistance.WEIGHTED:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                f"{exercise.name} isn't done with a weight from {done_with}",
            )
    elif done_with is not None or not exercise.tracks_weight:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, f"{exercise.name} isn't done with a weight"
        )
    if body.weight <= 0 and done_with != resistance.LOADED:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "The weight must be above 0")
    row = db.get(RepMax, rep_max_id)
    if row is not None and row.user_id != user.id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Max not found")
    if row is None:
        row = RepMax(id=rep_max_id, user_id=user.id)
        db.add(row)
    row.deleted_at = None  # sent again after a delete: back it comes
    row.exercise_id = exercise.id
    row.resistance = done_with
    row.reps = body.reps
    row.weight_kg = to_kg(body.weight, body.weight_unit)
    row.weight_unit = body.weight_unit
    row.achieved_on = body.achieved_on
    db.commit()


@router.delete("/{rep_max_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_rep_max(db: Db, user: CurrentUser, rep_max_id: uuid.UUID) -> None:
    row = _get(db, user, rep_max_id)
    row.deleted_at = func.now()
    db.commit()


def _get(db: Db, user: CurrentUser, rep_max_id: uuid.UUID) -> RepMax:
    row = db.scalar(
        select(RepMax).where(
            RepMax.id == rep_max_id, RepMax.user_id == user.id, RepMax.deleted_at.is_(None)
        )
    )
    if row is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Max not found")
    return row
