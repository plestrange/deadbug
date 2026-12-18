"""Your account: units, timer defaults and weight settings."""

from typing import Annotated, Self

from pydantic import (
    Field,
    model_validator,
)

from deadbug_api.models.enums import (
    DistanceUnit,
    WeightUnit,
)
from deadbug_api.schemas.common import NAME_MAX, ApiModel, NonNegative

Pounds = Annotated[float, Field(gt=0, le=1000)]


class WeightSettings(ApiModel):
    """Your gym's bars and plates, in lb, and where dumbbells go from 2.5 to 5 lb apart."""

    bars: list[Pounds] = Field(min_length=1, max_length=20, description="The usual one first")
    plates: list[Pounds] = Field(min_length=1, max_length=20)
    dumbbell_switch: Pounds


class Me(ApiModel):
    id: str
    email: str | None
    display_name: str | None
    default_weight_unit: WeightUnit
    default_distance_unit: DistanceUnit
    default_lead_in_s: int
    default_switch_sides_s: int
    default_rest_after_exercise_s: int
    default_rest_between_rounds_s: int
    default_rest_between_sets_s: int
    default_rest_after_block_s: int
    weight_settings: WeightSettings | None = Field(description="Null for the app's defaults")


class MeUpdate(ApiModel):
    """Only the fields you send are changed."""

    display_name: str | None = Field(None, max_length=NAME_MAX)
    default_weight_unit: WeightUnit | None = None
    default_distance_unit: DistanceUnit | None = None
    default_lead_in_s: NonNegative | None = None
    default_switch_sides_s: NonNegative | None = None
    default_rest_after_exercise_s: NonNegative | None = None
    default_rest_between_rounds_s: NonNegative | None = None
    default_rest_between_sets_s: NonNegative | None = None
    default_rest_after_block_s: NonNegative | None = None
    weight_settings: WeightSettings | None = None

    @model_validator(mode="after")
    def _distance_default(self) -> Self:
        if self.default_distance_unit == DistanceUnit.m:
            raise ValueError("default_distance_unit is km or mi")
        return self
