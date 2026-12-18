"""The Plan tab: a weekly template, running plans, and days changed by hand.

The phone fills upcoming days from the template and works out what's done; the API
only stores the plan. Dates are the phone's local dates.
"""

import uuid
from collections.abc import Iterable
from datetime import date, datetime, timedelta
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import func, or_, select, update

from deadbug_api import plans, schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import (
    RunPlan,
    RunPlanItem,
    ScheduleDay,
    ScheduleItem,
    ScheduleSlot,
    User,
    Workout,
)

router = APIRouter(prefix="/schedule", tags=["schedule"])


class _Workouts:
    """The user's workouts by version, to show any version as its current one.

    Deleted versions are loaded too, so a deleted workout's versions are still known: a
    session of any of them counts for what was planned. Only the current version can be
    deleted, so a deleted version is always the newest of its workout."""

    def __init__(self, db: Db, user: User) -> None:
        rows = db.execute(
            select(
                Workout.id,
                Workout.superseded_by,
                Workout.name,
                Workout.archived_at,
                Workout.deleted_at,
            ).where(Workout.user_id == user.id)
        ).all()
        self._next = {r.id: r.superseded_by for r in rows}
        self._rows = {r.id: r for r in rows if r.deleted_at is None}
        self._newest = {r.id: self._walk(r.id) for r in rows}

    def _walk(self, workout_id: uuid.UUID) -> uuid.UUID:
        seen = {workout_id}
        while (nxt := self._next.get(workout_id)) is not None and nxt not in seen:
            workout_id = nxt
            seen.add(nxt)
        return workout_id

    def versions(self, workout_id: uuid.UUID | None) -> list[uuid.UUID]:
        """Every version of the workout [workout_id] is a version of, deleted or not."""
        newest = self._newest.get(workout_id) if workout_id is not None else None
        if newest is None:
            return []
        return [v for v, n in self._newest.items() if n == newest]

    def ref(self, workout_id: uuid.UUID | None) -> schemas.ScheduledWorkout | None:
        """The workout as its current version; None if it was deleted."""
        newest = self._newest.get(workout_id) if workout_id is not None else None
        if newest is None or newest not in self._rows:
            return None
        row = self._rows[newest]
        return schemas.ScheduledWorkout(
            id=newest,
            name=row.name,
            version_ids=self.versions(newest),
            archived=row.archived_at is not None,
        )

    def check(self, workout_ids: Iterable[uuid.UUID | None]) -> None:
        """Each must be a version of one of the user's workouts. A deleted one is kept: the
        plan still shows it as deleted, and the phone sends it back with every save."""
        for workout_id in workout_ids:
            if workout_id is not None and workout_id not in self._next:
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
        workout_version_ids=workouts.versions(slot.workout_id),
        **{f: getattr(slot, f) for f in _PLANNED},
    )


def _item_out(item: ScheduleItem, workouts: _Workouts) -> schemas.ItemOut:
    return schemas.ItemOut.model_validate(
        {
            **{f: getattr(item, f) for f in schemas.ItemIn.model_fields},
            "id": item.id,
            "workout": workouts.ref(item.workout_id),
            "workout_version_ids": workouts.versions(item.workout_id),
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
        run_plans=_run_plans_out(db, user),
        template_version=_template_version(db, user),
    )


def _template_version(db: Db, user: User) -> datetime | None:
    """When the template last changed: every save that changes it touches a slot (ends,
    deletes or adds one) with clock_timestamp, so two saves never share a version, and
    slots are never removed, so this only moves forward."""
    return db.scalar(
        select(func.max(ScheduleSlot.updated_at)).where(ScheduleSlot.user_id == user.id)
    )


def _lock(db: Db, user: User) -> None:
    """One save at a time per user, so a version check can't race another save."""
    db.execute(select(User.id).where(User.id == user.id).with_for_update())


@router.put("/template")
def save_template(db: Db, user: CurrentUser, body: schemas.TemplateIn) -> schemas.TemplateOut:
    """Replace the weekly template from `starting` on. Days before it keep the old
    template; days changed by hand keep their own items."""
    _lock(db, user)
    if body.base is not None and body.base != _template_version(db, user):
        raise plans.StaleVersion("weekly plan")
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
        .values(deleted_at=func.now(), updated_at=func.clock_timestamp())
        .execution_options(synchronize_session=False)
    )
    db.execute(
        update(ScheduleSlot)
        .where(
            ScheduleSlot.user_id == user.id,
            ScheduleSlot.deleted_at.is_(None),
            or_(ScheduleSlot.active_until.is_(None), ScheduleSlot.active_until > body.starting),
        )
        .values(active_until=body.starting, updated_at=func.clock_timestamp())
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
                updated_at=func.clock_timestamp(),
                **slot.model_dump(include=set(_PLANNED)),
            )
        )
    db.commit()
    return schemas.TemplateOut(
        slots=[_slot_out(s, workouts) for s in _live_slots(db, user, body.starting)],
        template_version=_template_version(db, user),
    )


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
    run_item_ids = {i.run_item_id for d in body.days for i in d.items or [] if i.run_item_id}
    if run_item_ids:
        mine = set(
            db.scalars(
                select(RunPlanItem.id)
                .join(RunPlan, RunPlan.id == RunPlanItem.plan_id)
                .where(RunPlanItem.id.in_(run_item_ids), RunPlan.user_id == user.id)
            )
        )
        if mine != run_item_ids:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Running plan item not found")

    # One day save per user at a time, until commit: two saves of a new date at once
    # would both insert it, and the unique index would refuse the second as a 500.
    # Waiting, the second finds the first's day and replaces its items instead.
    db.execute(select(User.id).where(User.id == user.id).with_for_update())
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


# Running plans


def _run_plans_out(db: Db, user: User, only: uuid.UUID | None = None) -> list[schemas.RunPlanOut]:
    query = select(RunPlan).where(RunPlan.user_id == user.id, RunPlan.deleted_at.is_(None))
    if only is not None:
        query = query.where(RunPlan.id == only)
    plans = db.scalars(query.order_by(RunPlan.starts_on)).all()
    items: dict[uuid.UUID, list[RunPlanItem]] = {p.id: [] for p in plans}
    if plans:
        for item in db.scalars(
            select(RunPlanItem)
            .where(RunPlanItem.plan_id.in_(items), RunPlanItem.deleted_at.is_(None))
            .order_by(
                RunPlanItem.active_from,
                RunPlanItem.week,
                RunPlanItem.weekday,
                RunPlanItem.position,
            )
        ):
            items[item.plan_id].append(item)
    return [
        schemas.RunPlanOut(
            id=p.id,
            version=p.updated_at,
            name=p.name,
            starts_on=p.starts_on,
            weeks=p.weeks,
            items=[schemas.RunItemOut.model_validate(i, from_attributes=True) for i in items[p.id]],
        )
        for p in plans
    ]


def _ends_on(starts_on: date, weeks: int) -> date:
    """The day after the plan's last day."""
    return starts_on + timedelta(weeks=weeks)


@router.put("/run-plans/{plan_id}")
def save_run_plan(
    db: Db, user: CurrentUser, plan_id: uuid.UUID, body: schemas.RunPlanIn
) -> schemas.RunPlanOut:
    """Create a running plan, or replace one's weeks from `starting` on. Days before
    `starting` keep what they were planned as; days changed by hand keep their own
    items."""
    _lock(db, user)
    plan = db.get(RunPlan, plan_id)
    if plan is not None and (plan.user_id != user.id or plan.deleted_at is not None):
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Running plan not found")
    if body.base is not None and (plan is None or plan.updated_at != body.base):
        raise plans.StaleVersion("running plan")
    if plan is not None and plan.starts_on < body.starting:
        if body.starts_on != plan.starts_on:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT, "A plan that's started keeps its start"
            )
        # Weeks already under way can't be taken off.
        under_way = (body.starting - plan.starts_on).days // 7 + 1
        if body.weeks < min(under_way, plan.weeks):
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT, "Weeks already under way can't be removed"
            )

    ends_on = _ends_on(body.starts_on, body.weeks)
    for other in db.scalars(
        select(RunPlan).where(
            RunPlan.user_id == user.id, RunPlan.deleted_at.is_(None), RunPlan.id != plan_id
        )
    ):
        if other.starts_on < ends_on and body.starts_on < _ends_on(other.starts_on, other.weeks):
            raise HTTPException(
                status.HTTP_409_CONFLICT,
                f"It would overlap \u201c{other.name}\u201d, which starts {other.starts_on:%-d %b}",
            )

    if plan is None:
        plan = RunPlan(id=plan_id, user_id=user.id)
        db.add(plan)
    plan.name = body.name.strip()
    plan.starts_on = body.starts_on
    plan.weeks = body.weeks
    plan.updated_at = func.clock_timestamp()  # a new version even if only items change
    db.flush()

    # Items that would only have started on or after `starting` never apply.
    db.execute(
        update(RunPlanItem)
        .where(
            RunPlanItem.plan_id == plan.id,
            RunPlanItem.deleted_at.is_(None),
            RunPlanItem.active_from >= body.starting,
        )
        .values(deleted_at=func.now(), updated_at=func.now())
        .execution_options(synchronize_session=False)
    )
    db.execute(
        update(RunPlanItem)
        .where(
            RunPlanItem.plan_id == plan.id,
            RunPlanItem.deleted_at.is_(None),
            or_(RunPlanItem.active_until.is_(None), RunPlanItem.active_until > body.starting),
        )
        .values(active_until=body.starting, updated_at=func.now())
        .execution_options(synchronize_session=False)
    )
    positions: dict[tuple[int, int], int] = {}
    for item in body.items:
        key = (item.week, item.weekday)
        positions[key] = positions.get(key, -1) + 1
        db.add(
            RunPlanItem(
                plan_id=plan.id,
                position=positions[key],
                active_from=body.starting,
                **item.model_dump(),
            )
        )
    db.commit()
    return _run_plans_out(db, user, only=plan.id)[0]


@router.delete("/run-plans/{plan_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_run_plan(db: Db, user: CurrentUser, plan_id: uuid.UUID) -> None:
    """Delete a running plan. Its runs come off the Plan tab; runs done stay in History."""
    plan = db.get(RunPlan, plan_id)
    if plan is None or plan.user_id != user.id or plan.deleted_at is not None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Running plan not found")
    plan.deleted_at = func.now()
    db.execute(
        update(RunPlanItem)
        .where(RunPlanItem.plan_id == plan.id, RunPlanItem.deleted_at.is_(None))
        .values(deleted_at=func.now(), updated_at=func.now())
        .execution_options(synchronize_session=False)
    )
    db.commit()
