"""Shared pieces: the base model, size limits and common field types."""

from decimal import Decimal
from typing import Annotated, Literal

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    PlainSerializer,
)


class ApiModel(BaseModel):
    model_config = ConfigDict(from_attributes=True)


NonNegative = Annotated[int, Field(ge=0)]

# Limits on what one request can hold, far above any real use, so a bug or a misused account
# can't fill the database. Most lists also have their own.
NAME_MAX = 200  # a name or a short label
TEXT_MAX = 20_000  # notes, descriptions, instructions
HEART_RATE_MAX = 20_000  # readings kept for an imported activity
LIST_MAX = 200  # blocks, exercises, bands
SETS_MAX = 1_000  # one exercise's sets in a session
Name = Annotated[str, Field(max_length=NAME_MAX)]
# A weight as people enter it: up to 2 decimals, sent and returned as a JSON number. Below
# zero is assistance, only on a bodyweight lift (loaded_bodyweight).
Weight = Annotated[
    Decimal,
    Field(gt=-100_000, lt=100_000, max_digits=7, decimal_places=2),
    PlainSerializer(float, return_type=float),
]

# What an exercise is done with; see deadbug_api.resistance.
Resistance = Literal[
    "bodyweight",
    "dumbbell",
    "kettlebell",
    "band",
    "plate",
    "medicine_ball",
    "weight",
    "loaded_bodyweight",
]
