"""All tables. Importing this package registers every model on Base.metadata."""

from deadbug_api.models.activities import Activity
from deadbug_api.models.app_errors import AppError
from deadbug_api.models.bands import Band, BandKind
from deadbug_api.models.base import Base
from deadbug_api.models.exercises import Exercise, ExerciseMedia, ExerciseNote
from deadbug_api.models.loops import Loop
from deadbug_api.models.plans import Block, BlockExercise, Folder, Workout, WorkoutBlock
from deadbug_api.models.rep_maxes import RepMax
from deadbug_api.models.schedule import (
    RunPlan,
    RunPlanItem,
    ScheduleDay,
    ScheduleItem,
    ScheduleSlot,
)
from deadbug_api.models.sessions import Session, SessionBlock, SessionExercise, SetLog
from deadbug_api.models.users import User

__all__ = [
    "Activity",
    "AppError",
    "Band",
    "BandKind",
    "Base",
    "Block",
    "BlockExercise",
    "Exercise",
    "ExerciseMedia",
    "ExerciseNote",
    "Folder",
    "Loop",
    "Session",
    "SessionBlock",
    "SessionExercise",
    "RepMax",
    "RunPlan",
    "RunPlanItem",
    "ScheduleDay",
    "ScheduleItem",
    "ScheduleSlot",
    "SetLog",
    "User",
    "Workout",
    "WorkoutBlock",
]
