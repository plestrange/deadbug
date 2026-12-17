"""Runs and rides recorded on a watch, imported from Health Connect by the phone."""

import uuid
from datetime import timedelta
from typing import Annotated

from fastapi import APIRouter, Body, HTTPException, Query, status
from sqlalchemy import and_, case, func, select
from sqlalchemy.dialects.postgresql import insert

from deadbug_api import paging, schemas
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


# source_app for runs and rides added by hand in deadbug, not imported.
MANUAL_APP = "deadbug"

# What you can change on an activity you added by hand.
EDITABLE = ("sport", "started_at", "utc_offset_s", "duration_s", "distance_m", "heart_rate_avg")


def _notes(notes: str | None) -> str | None:
    return notes.strip() or None if notes else None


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
    db: Db,
    user: CurrentUser,
    body: Annotated[list[schemas.ActivityIn], Body(max_length=schemas.LIST_MAX)],
) -> list[schemas.ActivitySummary]:
    """Add or update activities read from Health Connect, matched on source_record_id.

    Safe to repeat. Hidden activities stay hidden, and aren't in the response.
    """
    if not body:
        return []
    # One row per record, the last if it's sent twice: Postgres refuses an upsert that
    # touches the same row twice, which would fail the whole batch every time.
    latest = {a.source_record_id: a for a in body}
    rows = [{**a.model_dump(), "user_id": user.id} for a in latest.values()]
    stmt = insert(Activity).values(rows)
    new = stmt.excluded
    # A distance you typed in stays until the watch sends one it measured.
    keep = and_(
        Activity.distance_entered,
        (new.distance_m.is_(None)) | new.distance_estimated,
    )
    upsert = stmt.on_conflict_do_update(
        index_elements=["user_id", "source_record_id"],
        set_={f: new[f] for f in MEASURED}
        | {
            "distance_m": case((keep, Activity.distance_m), else_=new.distance_m),
            "distance_estimated": case((keep, False), else_=new.distance_estimated),
            "distance_entered": keep,
            "updated_at": func.now(),
        },
    ).returning(Activity.id)
    ids = list(db.scalars(upsert))
    db.commit()
    imported = db.scalars(
        select(Activity)
        .where(Activity.id.in_(ids), Activity.hidden_at.is_(None))
        .order_by(Activity.started_at.desc())
        .execution_options(populate_existing=True)
    )
    return [schemas.ActivitySummary.model_validate(a) for a in imported]


@router.post("", status_code=status.HTTP_201_CREATED)
def add_activity(db: Db, user: CurrentUser, body: schemas.ActivityManualIn) -> schemas.Activity:
    """Add a run or ride by hand: one done without the watch, or one that never
    reached Health Connect."""
    activity = Activity(
        user_id=user.id,
        sport=body.sport,
        source_record_id=f"{MANUAL_APP}:{uuid.uuid4()}",
        source_app=MANUAL_APP,
        started_at=body.started_at,
        ended_at=body.started_at + timedelta(seconds=body.duration_s),
        utc_offset_s=body.utc_offset_s,
        duration_s=body.duration_s,
        distance_m=body.distance_m,
        heart_rate_avg=body.heart_rate_avg,
        feeling=body.feeling,
        notes=_notes(body.notes),
    )
    db.add(activity)
    db.commit()
    db.refresh(activity)
    return _out(activity)


@router.get("")
def list_activities(
    db: Db, user: CurrentUser, limit: int = Query(200, ge=1), after: uuid.UUID | None = None
) -> list[schemas.ActivitySummary]:
    """Your activities, newest first, leaving out hidden ones, at most 1,000 at a time. For
    the next page, pass the last one's id as after."""
    query = (
        select(Activity)
        .where(
            Activity.user_id == user.id,
            Activity.deleted_at.is_(None),
            Activity.hidden_at.is_(None),
        )
        .order_by(Activity.started_at.desc(), Activity.id)
        .limit(min(limit, 1000))
    )
    if after is not None:
        query = query.where(paging.after(db, Activity, user.id, after))
    return [schemas.ActivitySummary.model_validate(a) for a in db.scalars(query)]


@router.get("/{activity_id}")
def get_activity(db: Db, user: CurrentUser, activity_id: uuid.UUID) -> schemas.Activity:
    return _out(_get(db, user, activity_id))


@router.patch("/{activity_id}")
def update_activity(
    db: Db, user: CurrentUser, activity_id: uuid.UUID, body: schemas.ActivityUpdate
) -> schemas.Activity:
    """Set how it felt, notes, or hide it from History (it won't be imported again).
    Activities added by hand can also have what was measured changed, and an
    imported one whose distance was estimated can have its distance typed in."""
    activity = _get(db, user, activity_id)
    sent = body.model_fields_set
    measured = sent.intersection(EDITABLE)
    if (
        measured == {"distance_m"}
        and activity.source_app != MANUAL_APP
        and (activity.distance_estimated or activity.distance_entered)
    ):
        if body.distance_m is None:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "distance_m can't be empty")
        activity.distance_m = body.distance_m
        activity.distance_estimated = False
        activity.distance_entered = True
        measured = set()
    if measured and activity.source_app != MANUAL_APP:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "Only activities added by hand can be changed; imported ones come from the watch",
        )
    for field in measured:
        value = getattr(body, field)
        if value is None and field in ("sport", "started_at", "duration_s"):
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, f"{field} can't be empty")
        setattr(activity, field, value)
    if measured:
        activity.ended_at = activity.started_at + timedelta(seconds=activity.duration_s)
    if "feeling" in sent:
        activity.feeling = body.feeling
    if "notes" in sent:
        activity.notes = _notes(body.notes)
    if body.hidden is not None:
        activity.hidden_at = func.now() if body.hidden else None
    db.commit()
    db.refresh(activity)
    return _out(activity)


@router.delete("/{activity_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_activity(db: Db, user: CurrentUser, activity_id: uuid.UUID) -> None:
    """Delete an activity added by hand. Imported ones are hidden instead, so they
    aren't imported again."""
    activity = _get(db, user, activity_id)
    if activity.source_app != MANUAL_APP:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "Imported activities are hidden, not deleted"
        )
    activity.deleted_at = func.now()
    db.commit()
