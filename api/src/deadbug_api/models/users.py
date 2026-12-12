from typing import Any

from sqlalchemy import CheckConstraint, Text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from deadbug_api.models.base import Base, Timestamps
from deadbug_api.models.enums import DistanceUnit, WeightUnit, distance_unit, weight_unit


class User(Timestamps, Base):
    """One Firebase account. Holds the account defaults that plan settings fall back to."""

    __tablename__ = "users"
    __table_args__ = (
        CheckConstraint(
            "default_distance_unit IN ('km', 'mi')", name="default_distance_unit_km_or_mi"
        ),
        CheckConstraint(
            "default_lead_in_s >= 0 AND default_switch_sides_s >= 0"
            " AND default_rest_after_exercise_s >= 0 AND default_rest_between_rounds_s >= 0"
            " AND default_rest_after_block_s >= 0",
            name="default_times_not_negative",
        ),
        CheckConstraint(
            "default_rest_between_sets_s >= 0", name="default_rest_between_sets_not_negative"
        ),
    )

    id: Mapped[str] = mapped_column(Text, primary_key=True)  # Firebase user ID
    email: Mapped[str | None] = mapped_column(Text)
    display_name: Mapped[str | None] = mapped_column(Text)
    default_weight_unit: Mapped[WeightUnit] = mapped_column(weight_unit, server_default="lb")
    default_distance_unit: Mapped[DistanceUnit] = mapped_column(distance_unit, server_default="km")
    default_lead_in_s: Mapped[int] = mapped_column(server_default="10")
    default_switch_sides_s: Mapped[int] = mapped_column(server_default="10")
    default_rest_after_exercise_s: Mapped[int] = mapped_column(server_default="30")
    default_rest_between_rounds_s: Mapped[int] = mapped_column(server_default="60")
    # Straight sets: heavier lifts rest longer than a circuit's rounds.
    default_rest_between_sets_s: Mapped[int] = mapped_column(server_default="150")
    default_rest_after_block_s: Mapped[int] = mapped_column(server_default="90")
    # Your gym's bars and plates, in lb (schemas.WeightSettings); null for the defaults.
    weight_settings: Mapped[dict[str, Any] | None] = mapped_column(JSONB)
