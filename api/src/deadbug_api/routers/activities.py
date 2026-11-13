"""Runs and rides recorded on a watch, imported from Health Connect by the phone."""

import uuid

from fastapi import APIRouter, HTTPException, status
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert

from deadbug_api import schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import Activity, User

router = APIRouter(prefix="/activities", tags=["activities"])

# Imports update what was measured; your feeling, notes and hiding stay as they are.
MEASURED = (
    "sport",
    "source_app",
    "external_id",
    "started_at",
    "ended_at",
    "utc_offset_s",
    "duration_s",
    "distance_m",
    "distance_estimated",
    "elevation_gain_m",
    "calories_kcal",
    "heart_rate_avg",
    "heart_rate_max",
    "heart_rate",
)


def _out(activity: Activity) -> schemas.Activity:
    return schemas.Activity.model_validate(
        {
            **{f: getattr(activity, f) for f in schemas.Activity.model_fields if f != "hidden"},
            "hidden": activity.hidden_at is not None,
        }
    )


def _get(db: Db, user: User, activity_id: uuid.UUID) -> Activity:
    activity = db.get(Activity, activity_id)
    if activity is None or activity.user_id != user.id or activity.deleted_at is not None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Activity not found")
    return activity


@router.post("/import")
def import_activities(
    db: Db, user: CurrentUser, body: list[schemas.ActivityIn]
) -> list[schemas.ActivitySummary]:
    """Add or update activities read from Health Connect, matched on source_record_id.

    Safe to repeat. Hidden activities stay hidden, and aren't in the response.
    """
    if len(body) > 500:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "At most 500 at a time")
    if not body:
        return []
    rows = [{**a.model_dump(), "user_id": user.id} for a in body]
    stmt = insert(Activity).values(rows)
    stmt = stmt.on_conflict_do_update(
        index_elements=["user_id", "source_record_id"],
        set_={f: stmt.excluded[f] for f in MEASURED} | {"updated_at": func.now()},
    ).returning(Activity.id)
    ids = list(db.scalars(stmt))
    db.commit()
    imported = db.scalars(
        select(Activity)
        .where(Activity.id.in_(ids), Activity.hidden_at.is_(None))
        .order_by(Activity.started_at.desc())
        .execution_options(populate_existing=True)
    )
    return [schemas.ActivitySummary.model_validate(a) for a in imported]


@router.get("")
def list_activities(db: Db, user: CurrentUser, limit: int = 200) -> list[schemas.ActivitySummary]:
    """Your activities, newest first, leaving out hidden ones."""
    return [
        schemas.ActivitySummary.model_validate(a)
        for a in db.scalars(
            select(Activity)
            .where(
                Activity.user_id == user.id,
                Activity.deleted_at.is_(None),
                Activity.hidden_at.is_(None),
            )
            .order_by(Activity.started_at.desc(), Activity.id)
            .limit(min(limit, 1000))
        )
    ]


@router.get("/{activity_id}")
def get_activity(db: Db, user: CurrentUser, activity_id: uuid.UUID) -> schemas.Activity:
    return _out(_get(db, user, activity_id))


@router.patch("/{activity_id}")
def update_activity(
    db: Db, user: CurrentUser, activity_id: uuid.UUID, body: schemas.ActivityUpdate
) -> schemas.Activity:
    """Set how it felt, notes, or hide it from History (it won't be imported again)."""
    activity = _get(db, user, activity_id)
    sent = body.model_fields_set
    if "feeling" in sent:
        activity.feeling = body.feeling
    if "notes" in sent:
        activity.notes = body.notes.strip() or None if body.notes else None
    if body.hidden is not None:
        activity.hidden_at = func.now() if body.hidden else None
    db.commit()
    db.refresh(activity)
    return _out(activity)
