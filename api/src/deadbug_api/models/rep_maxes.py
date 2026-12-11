import uuid
from datetime import date
from decimal import Decimal

from sqlalchemy import CheckConstraint, Date, ForeignKey, Index, Numeric, Text
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import Base, Timestamps, UUIDPk
from deadbug_api.models.enums import WeightUnit, weight_unit


class RepMax(UUIDPk, Timestamps, Base):
    """A max you add by hand: tested on its own, or from before the app. Maxes from logged
    sets aren't stored; they're worked out from set_logs when read."""

    __tablename__ = "rep_maxes"
    __table_args__ = (
        Index("ix_rep_maxes_user_id_exercise_id", "user_id", "exercise_id"),
        CheckConstraint("reps BETWEEN 1 AND 20", name="reps_in_table"),
        CheckConstraint(
            "weight_kg > 0 OR coalesce(resistance, '') = 'loaded_bodyweight'",
            name="weight_positive",
        ),
    )

    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    # The exercise as shown, never one merged into another.
    exercise_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("exercises.id"), index=True)
    # What it was done with, for an exercise with a choice; null otherwise.
    resistance: Mapped[str | None] = mapped_column(Text)
    reps: Mapped[int]
    weight_kg: Mapped[Decimal] = mapped_column(Numeric(9, 4))  # always kg
    weight_unit: Mapped[WeightUnit] = mapped_column(weight_unit)  # as entered
    achieved_on: Mapped[date] = mapped_column(Date)
