"""Request and response bodies."""

import uuid
from datetime import datetime
from typing import Annotated, Self

from pydantic import BaseModel, ConfigDict, Field, model_validator

from deadbug_api.models.enums import BlockFlow, Sides


class ApiModel(BaseModel):
    model_config = ConfigDict(from_attributes=True)


# Exercises


class ExerciseSummary(ApiModel):
    id: uuid.UUID
    name: str
    custom: bool
    tracks_reps: bool
    tracks_duration: bool
    tracks_weight: bool
    tracks_distance: bool
    default_sides: Sides
    equipment: str | None
    muscles: list[str]


class Exercise(ExerciseSummary):
    description: str | None
    instructions: str | None
    based_on_exercise_id: uuid.UUID | None
    note: str | None = Field(description="Your personal note on this exercise")


class ExerciseCreate(ApiModel):
    id: uuid.UUID | None = Field(None, description="Generated on the device; optional")
    name: str = Field(min_length=1)
    description: str | None = None
    instructions: str | None = None
    tracks_reps: bool = True
    tracks_duration: bool = False
    tracks_weight: bool = False
    tracks_distance: bool = False
    default_sides: Sides = Sides.both_together
    equipment: str | None = None
    muscles: list[str] = []


class ExerciseUpdate(ApiModel):
    """Only the fields you send are changed."""

    name: str | None = Field(None, min_length=1)
    description: str | None = None
    instructions: str | None = None
    tracks_reps: bool | None = None
    tracks_duration: bool | None = None
    tracks_weight: bool | None = None
    tracks_distance: bool | None = None
    default_sides: Sides | None = None
    equipment: str | None = None
    muscles: list[str] | None = None


class ExerciseDuplicate(ApiModel):
    id: uuid.UUID | None = None
    name: str | None = Field(None, min_length=1, description="Defaults to the original's name")


class NoteBody(ApiModel):
    note: str = Field(min_length=1)


# Workout plans

NonNegative = Annotated[int, Field(ge=0)]


class BlockExerciseIn(ApiModel):
    """One exercise in a block. Leave tracks_* or sides out to copy the exercise's defaults."""

    exercise_id: uuid.UUID
    tracks_reps: bool | None = None
    tracks_duration: bool | None = None
    tracks_weight: bool | None = None
    tracks_distance: bool | None = None
    target_reps: NonNegative | None = None
    target_reps_max: NonNegative | None = None
    target_duration_s: NonNegative | None = None
    sides: Sides | None = None
    lead_in_s_override: NonNegative | None = None
    switch_sides_s_override: NonNegative | None = None
    rest_after_exercise_s_override: NonNegative | None = None
    notes: str | None = None

    @model_validator(mode="after")
    def _rep_range(self) -> Self:
        if self.target_reps_max is not None and (
            self.target_reps is None or self.target_reps_max < self.target_reps
        ):
            raise ValueError("target_reps_max needs a target_reps no larger than it")
        return self


class BlockIn(ApiModel):
    """A block's full contents.

    - No id: a new block.
    - id of the block's current version: keep it if nothing changed, otherwise save a new
      version, which also updates every other workout that uses it.
    - id with fork: a new, independent block based on that one; the original is untouched.
    """

    id: uuid.UUID | None = None
    fork: bool = False
    name: str = Field(min_length=1)
    flow: BlockFlow
    rounds: int = Field(1, ge=1)
    lead_in_s_override: NonNegative | None = None
    switch_sides_s_override: NonNegative | None = None
    rest_after_exercise_s_override: NonNegative | None = None
    rest_between_rounds_s_override: NonNegative | None = None
    exercises: list[BlockExerciseIn] = []

    @model_validator(mode="after")
    def _fork_needs_id(self) -> Self:
        if self.fork and self.id is None:
            raise ValueError("fork needs the id of the block to fork")
        return self


class PlacementIn(ApiModel):
    block: BlockIn
    rounds_override: int | None = Field(None, ge=1)
    rest_after_block_s_override: NonNegative | None = None


class WorkoutIn(ApiModel):
    id: uuid.UUID | None = Field(None, description="For a new workout: generated on the device")
    name: str = Field(min_length=1)
    notes: str | None = None
    blocks: list[PlacementIn] = []


class WorkoutRef(ApiModel):
    id: uuid.UUID
    name: str


class BlockExerciseOut(ApiModel):
    id: uuid.UUID
    exercise_id: uuid.UUID
    exercise_name: str
    tracks_reps: bool
    tracks_duration: bool
    tracks_weight: bool
    tracks_distance: bool
    target_reps: int | None
    target_reps_max: int | None
    target_duration_s: int | None
    sides: Sides
    lead_in_s_override: int | None
    switch_sides_s_override: int | None
    rest_after_exercise_s_override: int | None
    notes: str | None


class BlockOut(ApiModel):
    id: uuid.UUID
    name: str
    flow: BlockFlow
    rounds: int
    lead_in_s_override: int | None
    switch_sides_s_override: int | None
    rest_after_exercise_s_override: int | None
    rest_between_rounds_s_override: int | None
    is_current: bool
    based_on_block_id: uuid.UUID | None
    used_in: list[WorkoutRef] = Field(description="Current workouts that use this version")
    exercises: list[BlockExerciseOut]


class PlacementOut(ApiModel):
    id: uuid.UUID
    rounds_override: int | None
    rest_after_block_s_override: int | None
    block: BlockOut


class WorkoutOut(ApiModel):
    id: uuid.UUID
    name: str
    notes: str | None
    is_current: bool
    superseded_by: uuid.UUID | None
    archived_at: datetime | None
    created_at: datetime
    blocks: list[PlacementOut]


class WorkoutSummary(ApiModel):
    id: uuid.UUID
    name: str
    notes: str | None
    archived_at: datetime | None
    created_at: datetime
