import enum

from sqlalchemy import Enum


class WeightUnit(enum.StrEnum):
    kg = "kg"
    lb = "lb"


class DistanceUnit(enum.StrEnum):
    km = "km"
    mi = "mi"
    m = "m"


class Sides(enum.StrEnum):
    both_together = "both_together"
    each_side = "each_side"
    alternating = "alternating"


class Side(enum.StrEnum):
    left = "left"
    right = "right"


class BlockFlow(enum.StrEnum):
    circuit = "circuit"
    straight_sets = "straight_sets"


class SessionStatus(enum.StrEnum):
    in_progress = "in_progress"
    paused = "paused"
    completed = "completed"
    abandoned = "abandoned"


class SessionExerciseStatus(enum.StrEnum):
    pending = "pending"
    done = "done"
    skipped = "skipped"
    swapped_out = "swapped_out"


class MediaKind(enum.StrEnum):
    image = "image"
    video = "video"


class MediaSource(enum.StrEnum):
    """Where an exercise image came from. See deadbug_api.media."""

    wger = "wger"


class ExerciseSource(enum.StrEnum):
    free_exercise_db = "free_exercise_db"
    custom = "custom"


def pg_enum(enum_class: type[enum.Enum], name: str) -> Enum:
    """A native Postgres enum that stores the Python enum's values."""
    return Enum(enum_class, name=name, values_callable=lambda e: [m.value for m in e])


weight_unit = pg_enum(WeightUnit, "weight_unit")
distance_unit = pg_enum(DistanceUnit, "distance_unit")
sides = pg_enum(Sides, "sides")
side = pg_enum(Side, "side")
block_flow = pg_enum(BlockFlow, "block_flow")
session_status = pg_enum(SessionStatus, "session_status")
session_exercise_status = pg_enum(SessionExerciseStatus, "session_exercise_status")
media_kind = pg_enum(MediaKind, "media_kind")
exercise_source = pg_enum(ExerciseSource, "exercise_source")
media_source = pg_enum(MediaSource, "media_source")
