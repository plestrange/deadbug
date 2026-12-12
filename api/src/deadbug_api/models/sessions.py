import uuid
from datetime import datetime
from decimal import Decimal

from sqlalchemy import CheckConstraint, DateTime, ForeignKey, Index, Numeric, Text, func, text
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import LIVE, Base, Timestamps, UUIDPk
from deadbug_api.models.enums import (
    BlockFlow,
    SessionExerciseStatus,
    SessionStatus,
    Side,
    Sides,
    WeightUnit,
    block_flow,
    session_exercise_status,
    session_status,
    side,
    sides,
    weight_unit,
)


class Session(UUIDPk, Timestamps, Base):
    """One workout as performed. Stores where you are, so a paused workout can resume."""

    __tablename__ = "sessions"
    __table_args__ = (
        # One running workout per user; any number can be paused.
        Index(
            "uq_sessions_user_id_in_progress",
            "user_id",
            unique=True,
            postgresql_where=text("status = 'in_progress' AND deleted_at IS NULL"),
        ),
        Index("ix_sessions_user_id_started_at", "user_id", text("started_at DESC")),
        CheckConstraint("resume_round >= 1", name="resume_round_positive"),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    workout_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("workouts.id"), index=True)
    name: Mapped[str] = mapped_column(Text)
    status: Mapped[SessionStatus] = mapped_column(session_status, server_default="in_progress")
    started_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())
    ended_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    # sessions and session_exercises point at each other, so this key is added after both
    # tables exist (use_alter).
    resume_session_exercise_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("session_exercises.id", use_alter=True), index=True
    )
    resume_round: Mapped[int | None]
    resume_side: Mapped[Side | None] = mapped_column(side)
    notes: Mapped[str | None] = mapped_column(Text)
    # Counts saves, so a device carrying on from an older copy can be told to reload
    # rather than overwrite what another device logged since.
    revision: Mapped[int] = mapped_column(server_default="0")
    # The device that saved last: a repeat of its own save is never stale.
    device_id: Mapped[str | None] = mapped_column(Text)


class SessionBlock(UUIDPk, Timestamps, Base):
    """Copy of a block made when the session starts, with settings resolved."""

    __tablename__ = "session_blocks"
    __table_args__ = (
        CheckConstraint("rounds >= 1", name="rounds_positive"),
        CheckConstraint(
            "rest_between_rounds_s >= 0 AND rest_after_block_s >= 0", name="rests_not_negative"
        ),
    )

    session_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("sessions.id"), index=True)
    source_block_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("blocks.id"), index=True)
    position: Mapped[int]  # not unique: reordered in place on the phone
    name: Mapped[str] = mapped_column(Text)
    flow: Mapped[BlockFlow] = mapped_column(block_flow)
    rounds: Mapped[int]
    rest_between_rounds_s: Mapped[int]
    rest_after_block_s: Mapped[int]


class SessionExercise(UUIDPk, Timestamps, Base):
    """Copy of a block exercise for today. Swaps, skips and reordering change only this."""

    __tablename__ = "session_exercises"
    __table_args__ = (
        CheckConstraint("target_reps >= 0 AND target_duration_s >= 0", name="targets_not_negative"),
        CheckConstraint("target_reps_max >= target_reps", name="rep_range_in_order"),
        CheckConstraint(
            "(target_weight_kg IS NULL) = (target_weight_unit IS NULL)",
            name="target_weight_has_unit",
        ),
        CheckConstraint(
            "lead_in_s >= 0 AND switch_sides_s >= 0 AND rest_after_exercise_s >= 0",
            name="times_not_negative",
        ),
        CheckConstraint("replaces_session_exercise_id <> id", name="does_not_replace_itself"),
        CheckConstraint("first_round >= 1", name="first_round_positive"),
    )

    session_block_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("session_blocks.id"), index=True)
    exercise_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("exercises.id"), index=True)
    source_block_exercise_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("block_exercises.id"), index=True
    )
    position: Mapped[int]  # not unique: reordered in place on the phone
    tracks_reps: Mapped[bool] = mapped_column(server_default="false")
    tracks_duration: Mapped[bool] = mapped_column(server_default="false")
    tracks_weight: Mapped[bool] = mapped_column(server_default="false")
    tracks_distance: Mapped[bool] = mapped_column(server_default="false")
    tracks_band: Mapped[bool] = mapped_column(server_default="false")
    # Copied from the exercise when the workout starts: which bands to choose from.
    band_kind_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("band_kinds.id"), index=True)
    target_reps: Mapped[int | None]
    target_reps_max: Mapped[int | None]
    target_duration_s: Mapped[int | None]
    target_weight_kg: Mapped[Decimal | None] = mapped_column(Numeric(9, 4))
    target_weight_unit: Mapped[WeightUnit | None] = mapped_column(weight_unit)
    target_band_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("bands.id"), index=True)
    resistance: Mapped[str | None] = mapped_column(Text)  # in use now; each set logs its own
    sides: Mapped[Sides] = mapped_column(sides)
    lead_in_s: Mapped[int]
    switch_sides_s: Mapped[int]
    rest_after_exercise_s: Mapped[int]
    # Added partway through a circuit: it joins from this round on.
    first_round: Mapped[int] = mapped_column(server_default="1")
    notes: Mapped[str | None] = mapped_column(Text)
    status: Mapped[SessionExerciseStatus] = mapped_column(
        session_exercise_status, server_default="pending"
    )
    replaces_session_exercise_id: Mapped[uuid.UUID | None] = mapped_column(
        ForeignKey("session_exercises.id"), index=True
    )


class SetLog(UUIDPk, Timestamps, Base):
    """One completed piece of work: a round of reps, or one side of a hold."""

    __tablename__ = "set_logs"
    __table_args__ = (
        # One log per exercise, round and side; an empty side counts as a value, so a
        # double-tap can't log a both-sides round twice.
        Index(
            "uq_set_logs_session_exercise_id_round_side",
            "session_exercise_id",
            "round",
            "side",
            unique=True,
            postgresql_nulls_not_distinct=True,
            postgresql_where=LIVE,
        ),
        CheckConstraint("round >= 1", name="round_positive"),
        CheckConstraint("reps >= 0 AND duration_s >= 0", name="actuals_not_negative"),
        # Below zero is assistance, on a bodyweight lift.
        CheckConstraint(
            "weight_kg >= 0 OR coalesce(resistance, '') = 'loaded_bodyweight'",
            name="weight_not_negative",
        ),
        CheckConstraint("(weight_kg IS NULL) = (weight_unit IS NULL)", name="weight_has_unit"),
    )

    session_exercise_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("session_exercises.id"))
    round: Mapped[int]
    side: Mapped[Side | None] = mapped_column(side)
    reps: Mapped[int | None]
    duration_s: Mapped[int | None]
    weight_kg: Mapped[Decimal | None] = mapped_column(Numeric(9, 4))  # always kg
    weight_unit: Mapped[WeightUnit | None] = mapped_column(weight_unit)  # as entered
    band_id: Mapped[uuid.UUID | None] = mapped_column(ForeignKey("bands.id"), index=True)
    resistance: Mapped[str | None] = mapped_column(Text)
    completed_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )
