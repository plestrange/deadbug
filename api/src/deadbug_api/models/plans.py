import uuid
from datetime import datetime
from decimal import Decimal

from sqlalchemy import CheckConstraint, Computed, DateTime, ForeignKey, Index, Numeric, Text, text
from sqlalchemy.orm import Mapped, mapped_column, relationship

from deadbug_api.models.base import LIVE, Base, Timestamps, UUIDPk
from deadbug_api.models.enums import BlockFlow, Sides, WeightUnit, block_flow, sides, weight_unit

# A plan list shows the current, unarchived, live versions.
LISTED = text("is_current AND archived_at IS NULL AND deleted_at IS NULL")


def _version_rules(table: str) -> tuple:
    """Versions form a straight line: each version has at most one predecessor."""
    return (
        CheckConstraint("superseded_by <> id", name="not_superseded_by_self"),
        Index(f"uq_{table}_superseded_by", "superseded_by", unique=True, postgresql_where=LIVE),
        Index(f"ix_{table}_user_id_listed", "user_id", postgresql_where=LISTED),
    )


class Folder(UUIDPk, Timestamps, Base):
    """A folder that groups workouts and blocks in their lists. One set of folders serves
    both lists; each workout or block is in one folder or none."""

    __tablename__ = "folders"
    __table_args__ = (
        Index(
            "uq_folders_user_id_name",
            "user_id",
            text("lower(name)"),
            unique=True,
            postgresql_where=LIVE,
        ),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    name: Mapped[str] = mapped_column(Text)


class Workout(UUIDPk, Timestamps, Base):
    """One version of a named plan. A version never changes; saving makes a new one."""

    __tablename__ = "workouts"
    __table_args__ = _version_rules("workouts")

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    name: Mapped[str] = mapped_column(Text)
    notes: Mapped[str | None] = mapped_column(Text)
    # Where it's listed; not part of the plan, so a move changes it in place.
    folder_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("folders.id"), index=True)
    folder: Mapped[Folder | None] = relationship()
    superseded_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("workouts.id"))
    is_current: Mapped[bool] = mapped_column(Computed("superseded_by IS NULL", persisted=True))
    archived_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class Block(UUIDPk, Timestamps, Base):
    """One version of a reusable block, shared between workouts."""

    __tablename__ = "blocks"
    __table_args__ = (
        *_version_rules("blocks"),
        CheckConstraint("rounds >= 1", name="rounds_positive"),
        CheckConstraint(
            "lead_in_s_override >= 0 AND switch_sides_s_override >= 0"
            " AND rest_after_exercise_s_override >= 0 AND rest_between_rounds_s_override >= 0",
            name="overrides_not_negative",
        ),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    name: Mapped[str] = mapped_column(Text)
    flow: Mapped[BlockFlow] = mapped_column(block_flow)
    rounds: Mapped[int] = mapped_column(server_default="1")
    lead_in_s_override: Mapped[int | None]
    switch_sides_s_override: Mapped[int | None]
    rest_after_exercise_s_override: Mapped[int | None]
    rest_between_rounds_s_override: Mapped[int | None]
    # Where it's listed; not part of the plan, so a move changes it in place.
    folder_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("folders.id"), index=True)
    folder: Mapped[Folder | None] = relationship()
    superseded_by: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("blocks.id"))
    is_current: Mapped[bool] = mapped_column(Computed("superseded_by IS NULL", persisted=True))
    based_on_block_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("blocks.id"), index=True)
    archived_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))


class WorkoutBlock(UUIDPk, Timestamps, Base):
    """Places a pinned block version in a workout version, in order."""

    __tablename__ = "workout_blocks"
    __table_args__ = (
        Index(
            "uq_workout_blocks_workout_id_position",
            "workout_id",
            "position",
            unique=True,
            postgresql_where=LIVE,
        ),
        CheckConstraint("rounds_override >= 1", name="rounds_override_positive"),
        CheckConstraint(
            "rest_after_block_s_override >= 0", name="rest_after_block_s_override_not_negative"
        ),
    )

    workout_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("workouts.id"))
    block_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("blocks.id"), index=True)
    position: Mapped[int]
    rounds_override: Mapped[int | None]
    rest_after_block_s_override: Mapped[int | None]


class BlockExercise(UUIDPk, Timestamps, Base):
    """One exercise inside a block version, with its targets and timing."""

    __tablename__ = "block_exercises"
    __table_args__ = (
        Index(
            "uq_block_exercises_block_id_position",
            "block_id",
            "position",
            unique=True,
            postgresql_where=LIVE,
        ),
        CheckConstraint("target_reps >= 0 AND target_duration_s >= 0", name="targets_not_negative"),
        CheckConstraint("target_reps_max >= target_reps", name="rep_range_in_order"),
        CheckConstraint("target_weight_kg >= 0", name="target_weight_not_negative"),
        CheckConstraint(
            "(target_weight_kg IS NULL) = (target_weight_unit IS NULL)",
            name="target_weight_has_unit",
        ),
        CheckConstraint(
            "lead_in_s_override >= 0 AND switch_sides_s_override >= 0"
            " AND rest_after_exercise_s_override >= 0",
            name="overrides_not_negative",
        ),
    )

    block_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("blocks.id"))
    exercise_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("exercises.id"), index=True)
    position: Mapped[int]
    tracks_reps: Mapped[bool] = mapped_column(server_default="false")
    tracks_duration: Mapped[bool] = mapped_column(server_default="false")
    tracks_weight: Mapped[bool] = mapped_column(server_default="false")
    tracks_distance: Mapped[bool] = mapped_column(server_default="false")
    tracks_band: Mapped[bool] = mapped_column(server_default="false")
    target_reps: Mapped[int | None]
    target_reps_max: Mapped[int | None]
    target_duration_s: Mapped[int | None]
    target_weight_kg: Mapped[Decimal | None] = mapped_column(Numeric(9, 4))
    target_weight_unit: Mapped[WeightUnit | None] = mapped_column(weight_unit)
    target_band_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("bands.id"), index=True)
    # What to start with, for an exercise that can be done with several things.
    resistance: Mapped[str | None] = mapped_column(Text)
    sides: Mapped[Sides] = mapped_column(sides, server_default="both_together")
    lead_in_s_override: Mapped[int | None]
    switch_sides_s_override: Mapped[int | None]
    rest_after_exercise_s_override: Mapped[int | None]
    notes: Mapped[str | None] = mapped_column(Text)
