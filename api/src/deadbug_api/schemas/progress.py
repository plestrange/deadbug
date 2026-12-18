"""Progress: each exercise over time, and rep maxes."""

import uuid
from datetime import date, datetime
from typing import Literal

from pydantic import (
    Field,
)

from deadbug_api.models.enums import (
    WeightUnit,
)
from deadbug_api.schemas.common import ApiModel, Resistance, Weight
from deadbug_api.schemas.sessions import SetLogOut


class ProgressPoint(ApiModel):
    """One workout's best set of an exercise."""

    session_id: uuid.UUID
    started_at: datetime
    value: float = Field(
        description="By the exercise's measure: weight (in weight_unit), seconds, reps, or for"
        " a band its place in its set (1 = lightest)"
    )
    band_id: uuid.UUID | None = Field(None, description="Measured by band: the best set's band")
    reps: int | None = Field(
        None, description="Measured by band, or holding each rep: the best set's reps"
    )
    duration_s: int | None = Field(None, description="Measured by band: the best set's hold")
    estimated_1rm: float | None = Field(
        None,
        description="Measured by weight: the best set's estimated one-rep max (Epley), from"
        " sets of 1 to 12 reps; null if none had that many",
    )
    volume: float | None = Field(
        None, description="Measured by weight: weight × reps added up over every set"
    )


class ProgressPointDetail(ProgressPoint):
    sets: list[SetLogOut]


class RepMaxRow(ApiModel):
    """The heaviest weight for this many reps or more, in the line's weight_unit. From a
    logged set (session_id, started_at) or one added by hand (rep_max_id, achieved_on)."""

    reps: int
    weight: float
    session_id: uuid.UUID | None = None
    started_at: datetime | None = None
    rep_max_id: uuid.UUID | None = None
    achieved_on: date | None = None


class ProgressLine(ApiModel):
    """One exercise's progress, or its progress with one resistance."""

    resistance: Resistance | None = None
    measure: Literal["weight", "band", "duration", "reps"]
    weight_unit: WeightUnit | None
    band_assists: bool = Field(False, description="Measured by band: a lighter band is better")
    held: bool = Field(
        False,
        description="Reps with a hold in each (sets with reps and seconds): judged by the hold."
        " An exercise done both ways has a line for each.",
    )
    points: list[ProgressPoint] = Field(description="Oldest first")


class ExerciseProgress(ProgressLine):
    """For an exercise done with several things, each has its own line in `lines`, most
    recently used first; the fields here repeat the first."""

    exercise_id: uuid.UUID
    name: str
    lines: list[ProgressLine] = []


class ProgressLineDetail(ProgressLine):
    # Narrows the base's item type; only ever a response, never changed.
    points: list[ProgressPointDetail]  # type: ignore[assignment]
    rep_maxes: list[RepMaxRow] = Field(
        [], description="Measured by weight: one row per rep count done, fewest reps first"
    )


class ExerciseProgressDetail(ProgressLineDetail):
    exercise_id: uuid.UUID
    name: str
    lines: list[ProgressLineDetail] = []


class RepMaxIn(ApiModel):
    """A max added by hand, for the exercise as shown."""

    exercise_id: uuid.UUID
    resistance: Resistance | None = Field(
        None, description="Required for an exercise with a choice; must be one it offers"
    )
    reps: int = Field(ge=1, le=20)
    weight: Weight = Field(description="Above 0, except on a bodyweight lift")
    weight_unit: WeightUnit
    achieved_on: date


class RepMaxLine(ApiModel):
    resistance: Resistance | None
    weight_unit: WeightUnit
    rep_maxes: list[RepMaxRow] = Field(description="Fewest reps first")


class ExerciseRepMaxes(ApiModel):
    """A lift's rep-max tables, one per thing it's done with."""

    exercise_id: uuid.UUID
    name: str
    latest: date = Field(description="When its most recent max was set, in UTC")
    lines: list[RepMaxLine]
