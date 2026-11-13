"""All tables. Importing this package registers every model on Base.metadata."""

from deadbug_api.models.activities import Activity
from deadbug_api.models.base import Base
from deadbug_api.models.exercises import Exercise, ExerciseMedia, ExerciseNote
from deadbug_api.models.plans import Block, BlockExercise, Workout, WorkoutBlock
from deadbug_api.models.sessions import Session, SessionBlock, SessionExercise, SetLog
from deadbug_api.models.users import User

__all__ = [
    "Activity",
    "Base",
    "Block",
    "BlockExercise",
    "Exercise",
    "ExerciseMedia",
    "ExerciseNote",
    "Session",
    "SessionBlock",
    "SessionExercise",
    "SetLog",
    "User",
    "Workout",
    "WorkoutBlock",
]
