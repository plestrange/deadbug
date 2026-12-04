"""The Plan tab: a weekly template, and days you've changed by hand.

Named "schedule" in code, since "plans" already means workouts and blocks.

Upcoming days are filled from the template on the phone. A day you change (add, move,
skip) is stored whole as a ScheduleDay, and from then on shows exactly its own items,
whatever the template says.
"""

import uuid
from datetime import date

from sqlalchemy import CheckConstraint, Date, Double, ForeignKey, Index, Text
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import LIVE, Base, Timestamps, UUIDPk

KINDS = "kind IN ('workout', 'running', 'cycling')"
# A workout item names the workout; a run or ride doesn't.
WORKOUT_NAMED = "(kind = 'workout') = (workout_id IS NOT NULL)"
TARGETS = (
    "(target_distance_m IS NULL OR target_distance_m > 0)"
    " AND (target_duration_s IS NULL OR target_duration_s > 0)"
)


class ScheduleSlot(UUIDPk, Timestamps, Base):
    """One item in the weekly template, e.g. "PT + Legs on Mondays".

    Saving the template ends the old slots and starts new ones from that day, so days
    before it keep what they were planned as.
    """

    __tablename__ = "schedule_slots"
    __table_args__ = (
        Index("ix_schedule_slots_user_id_active", "user_id", "active_until"),
        CheckConstraint("weekday BETWEEN 0 AND 6", name="weekday_in_week"),
        CheckConstraint(KINDS, name="kind_known"),
        CheckConstraint(WORKOUT_NAMED, name="workout_named"),
        CheckConstraint(TARGETS, name="targets_positive"),
        CheckConstraint(
            "active_until IS NULL OR active_until > active_from", name="ends_after_start"
        ),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    # 0 = Monday … 6 = Sunday.
    weekday: Mapped[int]
    position: Mapped[int]
    kind: Mapped[str] = mapped_column(Text)
    # Any version; shown and started as its current one.
    workout_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("workouts.id"), index=True)
    target_distance_m: Mapped[float | None] = mapped_column(Double)
    target_duration_s: Mapped[int | None]
    # In force from this day, up to (not including) active_until.
    active_from: Mapped[date] = mapped_column(Date)
    active_until: Mapped[date | None] = mapped_column(Date)


class ScheduleDay(UUIDPk, Timestamps, Base):
    """A day changed by hand. Its items replace the template's for that date."""

    __tablename__ = "schedule_days"
    __table_args__ = (
        Index(
            "uq_schedule_days_user_id_date", "user_id", "date", unique=True, postgresql_where=LIVE
        ),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    date: Mapped[date] = mapped_column(Date)


class ScheduleItem(UUIDPk, Timestamps, Base):
    """A workout, run or ride planned on a changed day."""

    __tablename__ = "schedule_items"
    __table_args__ = (
        CheckConstraint(KINDS, name="kind_known"),
        CheckConstraint(WORKOUT_NAMED, name="workout_named"),
        CheckConstraint(TARGETS, name="targets_positive"),
        CheckConstraint("NOT (skipped AND moved_to IS NOT NULL)", name="skipped_or_moved"),
    )

    day_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("schedule_days.id"), index=True)
    position: Mapped[int]
    kind: Mapped[str] = mapped_column(Text)
    workout_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("workouts.id"), index=True)
    target_distance_m: Mapped[float | None] = mapped_column(Double)
    target_duration_s: Mapped[int | None]
    # The template slot it came from, if any.
    slot_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("schedule_slots.id"))
    # Or the running plan item.
    run_item_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("run_plan_items.id"))
    # Skipped: stays listed, faded, so it can be brought back.
    skipped: Mapped[bool] = mapped_column(server_default="false")
    # Moved to another day (it's listed there, with moved_from set).
    moved_to: Mapped[date | None] = mapped_column(Date)
    moved_from: Mapped[date | None] = mapped_column(Date)
    # Missed, and you said not to offer it again.
    dismissed: Mapped[bool] = mapped_column(server_default="false")


class RunPlan(UUIDPk, Timestamps, Base):
    """A running plan: weeks of runs and rides, each week laid out on its own.

    While one is on, it places the runs and rides; the weekly template's are off from
    the first plan's start on. Plans don't overlap.
    """

    __tablename__ = "run_plans"
    __table_args__ = (
        Index("ix_run_plans_user_id", "user_id"),
        CheckConstraint("weeks BETWEEN 1 AND 104", name="weeks_in_range"),
        CheckConstraint("extract(isodow FROM starts_on) = 7", name="starts_on_sunday"),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    name: Mapped[str] = mapped_column(Text)
    # Always a Sunday; week 0 runs from here, weeks Sunday to Saturday.
    starts_on: Mapped[date] = mapped_column(Date)
    weeks: Mapped[int]


class RunPlanItem(UUIDPk, Timestamps, Base):
    """A run or ride on one day of one week of a plan.

    Saving a plan ends the old items and starts new ones from that day, like the
    template, so days before it keep what they were planned as.
    """

    __tablename__ = "run_plan_items"
    __table_args__ = (
        CheckConstraint("kind IN ('running', 'cycling')", name="kind_cardio"),
        CheckConstraint("week >= 0", name="week_positive"),
        CheckConstraint("weekday BETWEEN 0 AND 6", name="weekday_in_week"),
        CheckConstraint(TARGETS, name="targets_positive"),
        CheckConstraint(
            "active_until IS NULL OR active_until > active_from", name="ends_after_start"
        ),
    )

    plan_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("run_plans.id"), index=True)
    # 0 = the plan's first week.
    week: Mapped[int]
    # The day of the plan's week: 0 = Sunday … 6 = Saturday.
    weekday: Mapped[int]
    position: Mapped[int]
    kind: Mapped[str] = mapped_column(Text)
    target_distance_m: Mapped[float | None] = mapped_column(Double)
    target_duration_s: Mapped[int | None]
    active_from: Mapped[date] = mapped_column(Date)
    active_until: Mapped[date | None] = mapped_column(Date)
