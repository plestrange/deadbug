"""Exercises: the library and your own, with your notes."""

import uuid
from datetime import datetime

from pydantic import (
    Field,
)

from deadbug_api.models.enums import (
    Sides,
    WeightUnit,
)
from deadbug_api.schemas.common import NAME_MAX, TEXT_MAX, ApiModel, Name, Resistance, Weight


class LastTime(ApiModel):
    """Your most recent logged set of an exercise, for pre-filling a new one."""

    reps: int | None
    duration_s: int | None
    weight: Weight | None
    weight_unit: WeightUnit | None
    band_id: uuid.UUID | None = None
    completed_at: datetime


class ExerciseSummary(ApiModel):
    id: uuid.UUID
    name: str
    custom: bool
    tracks_reps: bool
    tracks_duration: bool
    tracks_weight: bool
    tracks_distance: bool
    band_kind_id: uuid.UUID | None = Field(description="Done with a band from this set")
    band_assists: bool = Field(description="The band helps, so a lighter one is progress")
    default_sides: Sides
    resistances: list[Resistance] = Field(description="What it can be done with; often empty")
    default_resistance: Resistance | None
    link_group: str | None = Field(
        description="Shared with the same movement on other equipment, to offer first in Swap"
    )
    also_known_as: list[str] = Field([], description="Names of exercises merged into this one")
    lasts: dict[str, LastTime] = Field(
        {}, description='Your most recent set with each resistance; "" without one'
    )
    equipment: str | None
    muscles: list[str]


class ExerciseVersion(ApiModel):
    """How to do it with another resistance, from an exercise merged into this one."""

    name: str
    resistance: Resistance
    instructions: str | None


class Exercise(ExerciseSummary):
    versions: list[ExerciseVersion] = []
    description: str | None
    instructions: str | None
    based_on_exercise_id: uuid.UUID | None
    note: str | None = Field(description="Your personal note on this exercise")


class ExerciseCreate(ApiModel):
    id: uuid.UUID | None = Field(None, description="Generated on the device; optional")
    name: str = Field(min_length=1, max_length=NAME_MAX)
    description: str | None = Field(None, max_length=TEXT_MAX)
    instructions: str | None = Field(None, max_length=TEXT_MAX)
    tracks_reps: bool = True
    tracks_duration: bool = False
    tracks_weight: bool = False
    tracks_distance: bool = False
    band_kind_id: uuid.UUID | None = None
    band_assists: bool = False
    default_sides: Sides = Sides.both_together
    resistances: list[Resistance] = []
    default_resistance: Resistance | None = Field(None, description="Defaults to the first")
    equipment: str | None = Field(None, max_length=NAME_MAX)
    muscles: list[Name] = Field([], max_length=50)


class ExerciseUpdate(ApiModel):
    """Only the fields you send are changed."""

    name: str | None = Field(None, min_length=1, max_length=NAME_MAX)
    description: str | None = Field(None, max_length=TEXT_MAX)
    instructions: str | None = Field(None, max_length=TEXT_MAX)
    tracks_reps: bool | None = None
    tracks_duration: bool | None = None
    tracks_weight: bool | None = None
    tracks_distance: bool | None = None
    band_kind_id: uuid.UUID | None = None
    band_assists: bool | None = None
    default_sides: Sides | None = None
    resistances: list[Resistance] | None = None
    default_resistance: Resistance | None = None
    equipment: str | None = Field(None, max_length=NAME_MAX)
    muscles: list[Name] | None = Field(None, max_length=50)


class ExerciseDuplicate(ApiModel):
    id: uuid.UUID | None = None
    name: str | None = Field(
        None, min_length=1, max_length=NAME_MAX, description="Defaults to the original's name"
    )


class NoteBody(ApiModel):
    note: str = Field(min_length=1, max_length=TEXT_MAX)
