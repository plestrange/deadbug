"""Workout plans: workouts, the blocks in them, and folders for both."""

import uuid
from datetime import datetime
from decimal import Decimal
from typing import Annotated, Self

from pydantic import (
    Field,
    PlainSerializer,
    field_validator,
    model_validator,
)

from deadbug_api.models.enums import (
    BlockFlow,
    Sides,
    WeightUnit,
)
from deadbug_api.schemas.common import (
    LIST_MAX,
    NAME_MAX,
    TEXT_MAX,
    ApiModel,
    NonNegative,
    Resistance,
    Weight,
)


class BlockExerciseIn(ApiModel):
    """One exercise in a block. Leave tracks_* or sides out to copy the exercise's defaults."""

    exercise_id: uuid.UUID
    tracks_reps: bool | None = None
    tracks_duration: bool | None = None
    tracks_weight: bool | None = None
    tracks_distance: bool | None = None
    tracks_band: bool | None = None
    target_reps: NonNegative | None = None
    target_reps_max: NonNegative | None = None
    target_duration_s: NonNegative | None = None
    target_weight: Weight | None = Field(None, description="In target_weight_unit")
    target_weight_unit: WeightUnit | None = None
    target_band_id: uuid.UUID | None = None
    resistance: Resistance | None = Field(
        None, description="What to start with; decides whether it has a weight or a band"
    )
    sides: Sides | None = None
    lead_in_s_override: NonNegative | None = None
    switch_sides_s_override: NonNegative | None = None
    rest_after_exercise_s_override: NonNegative | None = None
    notes: str | None = Field(None, max_length=TEXT_MAX)

    @model_validator(mode="after")
    def _weight_has_unit(self) -> Self:
        if (self.target_weight is None) != (self.target_weight_unit is None):
            raise ValueError("target_weight and target_weight_unit go together")
        return self

    @model_validator(mode="after")
    def _rep_range(self) -> Self:
        if self.target_reps_max is not None and (
            self.target_reps is None or self.target_reps_max < self.target_reps
        ):
            raise ValueError("target_reps_max needs a target_reps no larger than it")
        return self


# Folders


class FolderIn(ApiModel):
    name: str = Field(min_length=1, max_length=60)

    @field_validator("name")
    @classmethod
    def _trimmed(cls, name: str) -> str:
        name = " ".join(name.split())
        if not name:
            raise ValueError("A folder needs a name")
        return name


class FolderOut(ApiModel):
    id: uuid.UUID
    name: str


class FolderMove(ApiModel):
    """Which folder to list it in; null for none."""

    folder_id: uuid.UUID | None


class BlockIn(ApiModel):
    """A block's full contents.

    - No id: a new block.
    - id of the block's current version: keep it if nothing changed, otherwise save a new
      version, which also updates every other workout that uses it.
    - id with fork: a new, independent block based on that one; the original is untouched.
    """

    id: uuid.UUID | None = None
    fork: bool = False
    name: str = Field(min_length=1, max_length=NAME_MAX)
    flow: BlockFlow
    rounds: int = Field(1, ge=1)
    lead_in_s_override: NonNegative | None = None
    switch_sides_s_override: NonNegative | None = None
    rest_after_exercise_s_override: NonNegative | None = None
    rest_between_rounds_s_override: NonNegative | None = None
    folder_id: uuid.UUID | None = Field(
        None, description="Leave out to keep the block's folder; null for none"
    )
    exercises: list[BlockExerciseIn] = Field([], max_length=LIST_MAX)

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
    name: str = Field(min_length=1, max_length=NAME_MAX)
    notes: str | None = Field(None, max_length=TEXT_MAX)
    folder_id: uuid.UUID | None = Field(
        None, description="Leave out to keep the workout's folder; null for none"
    )
    blocks: list[PlacementIn] = Field([], max_length=LIST_MAX)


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
    tracks_band: bool
    band_kind_id: uuid.UUID | None = Field(description="The exercise's set of bands")
    target_reps: int | None
    target_reps_max: int | None
    target_duration_s: int | None
    target_weight: Weight | None = Field(description="In target_weight_unit, as entered")
    target_weight_unit: WeightUnit | None
    target_weight_kg: Annotated[Decimal, PlainSerializer(float, return_type=float)] | None
    target_band_id: uuid.UUID | None
    resistance: Resistance | None
    resistances: list[Resistance] = Field(description="What the exercise can be done with")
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
    superseded_by: uuid.UUID | None = Field(
        description="The next version, once this one has been edited"
    )
    based_on_block_id: uuid.UUID | None
    folder: FolderOut | None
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
    folder: FolderOut | None
    blocks: list[PlacementOut]


class WorkoutSummary(ApiModel):
    id: uuid.UUID
    name: str
    notes: str | None
    archived_at: datetime | None
    created_at: datetime
    folder: FolderOut | None
