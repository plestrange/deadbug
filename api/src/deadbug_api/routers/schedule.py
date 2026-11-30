"""The Plan tab: a weekly template, and days changed by hand.

The phone fills upcoming days from the template and works out what's done; the API
only stores the plan. Dates are the phone's local dates.
"""

import uuid
from collections.abc import Iterable
from datetime import date
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import func, or_, select, update

from deadbug_api import schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import ScheduleDay, ScheduleItem, ScheduleSlot, User, Workout

router = APIRouter(prefix="/schedule", tags=["schedule"])


class _Workouts:
    """The user's workouts by version, to show any version as its current one."""

    def __init__(self, db: Db, user: User) -> None:
        rows = db.execute(
            select(Workout.id, Workout.superseded_by, Workout.name, Workout.archived_at).where(
                Workout.user_id == user.id, Workout.deleted_at.is_(None)
            )
        ).all()
        self._next = {r.id: r.superseded_by for r in rows}
        self._rows = {r.id: r for r in rows}

    def __contains__(self, workout_id: uuid.UUID) -> bool:
        return workout_id in self._rows

    def _current(self, workout_id: uuid.UUID) -> uuid.UUID:
        seen = {workout_id}
        while (nxt := self._next.get(workout_id)) is not None and nxt not in seen:
            workout_id = nxt
            seen.add(nxt)
        return workout_id

    def ref(self, workout_id: uuid.UUID | None) -> schemas.ScheduledWorkout | None:
        if workout_id is None or workout_id not in self._rows:
            return None
        current = self._current(workout_id)
        row = self._rows[current]
        return schemas.ScheduledWorkout(
            id=current,
            name=row.name,
            version_ids=[v for v in self._rows if self._current(v) == current],
            archived=row.archived_at is not None,
        )

    def check(self, workout_ids: Iterable[uuid.UUID | None]) -> None:
        for workout_id in workout_ids:
            if workout_id is not None and workout_id not in self:
                raise HTTPException(status.HTTP_404_NOT_FOUND, "Workout not found")


_PLANNED = ("kind", "workout_id", "target_distance_m", "target_duration_s")


def _slot_out(slot: ScheduleSlot, workouts: _Workouts) -> schemas.SlotOut:
    return schemas.SlotOut(
        id=slot.id,
        weekday=slot.weekday,
        position=slot.position,
        active_from=slot.active_from,
        active_until=slot.active_until,
        workout=workouts.ref(slot.workout_id),
        **{f: getattr(slot, f) for f in _PLANNED},
    )


def _item_out(item: ScheduleItem, workouts: _Workouts) -> schemas.ItemOut:
    return schemas.ItemOut.model_validate(
        {
            **{f: getattr(item, f) for f in schemas.ItemOut.model_fields if f != "workout"},
            "workout": workouts.ref(item.workout_id),
        }
    )


def _live_slots(db: Db, user: User, on_or_after: date) -> list[ScheduleSlot]:
    return list(
        db.scalars(
            select(ScheduleSlot)
            .where(
                ScheduleSlot.user_id == user.id,
                ScheduleSlot.deleted_at.is_(None),
                or_(ScheduleSlot.active_until.is_(None), ScheduleSlot.active_until > on_or_after),
            )
            .order_by(ScheduleSlot.active_from, ScheduleSlot.weekday, ScheduleSlot.position)
        )
    )


@router.get("")
def get_schedule(
    db: Db, user: CurrentUser, from_: Annotated[date, Query(alias="from")]
) -> schemas.Schedule:
    """The template slots in force on or after `from`, and the days changed by hand
    from then on."""
    workouts = _Workouts(db, user)
    days = db.scalars(
        select(ScheduleDay)
        .where(
            ScheduleDay.user_id == user.id,
            ScheduleDay.deleted_at.is_(None),
            ScheduleDay.date >= from_,
        )
        .order_by(ScheduleDay.date)
    ).all()
    items: dict[uuid.UUID, list[ScheduleItem]] = {d.id: [] for d in days}
    if days:
        for item in db.scalars(
            select(ScheduleItem)
            .where(ScheduleItem.day_id.in_(items), ScheduleItem.deleted_at.is_(None))
            .order_by(ScheduleItem.position)
        ):
            items[item.day_id].append(item)
    return schemas.Schedule(
        slots=[_slot_out(s, workouts) for s in _live_slots(db, user, from_)],
        days=[
            schemas.DayOut(date=d.date, items=[_item_out(i, workouts) for i in items[d.id]])
            for d in days
        ],
    )


@router.put("/template")
def save_template(db: Db, user: CurrentUser, body: schemas.TemplateIn) -> list[schemas.SlotOut]:
    """Replace the weekly template from `starting` on. Days before it keep the old
    template; days changed by hand keep their own items."""
    workouts = _Workouts(db, user)
    workouts.check(s.workout_id for s in body.slots)
    # Slots that would only have started on or after `starting` never apply.
    db.execute(
        update(ScheduleSlot)
        .where(
            ScheduleSlot.user_id == user.id,
            ScheduleSlot.deleted_at.is_(None),
            ScheduleSlot.active_from >= body.starting,
        )
        .values(deleted_at=func.now(), updated_at=func.now())
        .execution_options(synchronize_session=False)
    )
    db.execute(
        update(ScheduleSlot)
        .where(
            ScheduleSlot.user_id == user.id,
            ScheduleSlot.deleted_at.is_(None),
            or_(ScheduleSlot.active_until.is_(None), ScheduleSlot.active_until > body.starting),
        )
        .values(active_until=body.starting, updated_at=func.now())
        .execution_options(synchronize_session=False)
    )
    positions: dict[int, int] = {}
    for slot in body.slots:
        positions[slot.weekday] = positions.get(slot.weekday, -1) + 1
        db.add(
            ScheduleSlot(
                user_id=user.id,
                weekday=slot.weekday,
                position=positions[slot.weekday],
                active_from=body.starting,
                **slot.model_dump(include=set(_PLANNED)),
            )
        )
    db.commit()
    return [_slot_out(s, workouts) for s in _live_slots(db, user, body.starting)]


@router.put("/days")
def save_days(db: Db, user: CurrentUser, body: schemas.DaysIn) -> list[schemas.DayOut]:
    """Set what's planned on each day, replacing what was there. Together, so a move
    changes both days or neither. A day with items null follows the template again."""
    dates = [d.date for d in body.days]
    if len(set(dates)) != len(dates):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Each day only once")
    workouts = _Workouts(db, user)
    workouts.check(i.workout_id for d in body.days for i in d.items or [])
    slot_ids = {i.slot_id for d in body.days for i in d.items or [] if i.slot_id}
    if slot_ids:
        mine = set(
            db.scalars(
                select(ScheduleSlot.id).where(
                    ScheduleSlot.id.in_(slot_ids), ScheduleSlot.user_id == user.id
                )
            )
        )
        if mine != slot_ids:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Template slot not found")

    existing = {
        d.date: d
        for d in db.scalars(
            select(ScheduleDay).where(
                ScheduleDay.user_id == user.id,
                ScheduleDay.deleted_at.is_(None),
                ScheduleDay.date.in_(dates),
            )
        )
    }
    if existing:
        db.execute(
            update(ScheduleItem)
            .where(
                ScheduleItem.day_id.in_([d.id for d in existing.values()]),
                ScheduleItem.deleted_at.is_(None),
            )
            .values(deleted_at=func.now(), updated_at=func.now())
            .execution_options(synchronize_session=False)
        )
    saved: list[tuple[date, list[ScheduleItem]]] = []
    for day_in in body.days:
        day = existing.get(day_in.date)
        if day_in.items is None:
            if day is not None:
                day.deleted_at = func.now()
            continue
        if day is None:
            day = ScheduleDay(user_id=user.id, date=day_in.date)
            db.add(day)
            db.flush()
        rows = [
            ScheduleItem(day_id=day.id, position=n, **item.model_dump())
            for n, item in enumerate(day_in.items)
        ]
        db.add_all(rows)
        saved.append((day_in.date, rows))
    db.commit()
    return [
        schemas.DayOut(date=d, items=[_item_out(i, workouts) for i in rows]) for d, rows in saved
    ]
