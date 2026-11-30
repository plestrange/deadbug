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
    # Skipped: stays listed, faded, so it can be brought back.
    skipped: Mapped[bool] = mapped_column(server_default="false")
    # Moved to another day (it's listed there, with moved_from set).
    moved_to: Mapped[date | None] = mapped_column(Date)
    moved_from: Mapped[date | None] = mapped_column(Date)
    # Missed, and you said not to offer it again.
    dismissed: Mapped[bool] = mapped_column(server_default="false")
