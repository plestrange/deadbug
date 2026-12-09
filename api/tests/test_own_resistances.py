from fastapi.testclient import TestClient
from sqlalchemy import select, update
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import BlockExercise, SessionExercise, SetLog
from deadbug_api.own_resistances import apply, preview
from tests.factories import builtin_exercise, custom_exercise, user
from tests.test_api_progress import workout
from tests.test_api_resistance import LB20, save_workout


def test_kettlebell_exercises_get_a_choice(db: DbSession) -> None:
    me, other = user(db), user(db, "user-2")
    swing = custom_exercise(db, me, "Kettlebell swing")
    custom_exercise(db, other, "Swing")
    clash = custom_exercise(db, other, "Kettlebell swing")

    assert [e for _, e in apply(db)] == [swing]
    assert (swing.name, swing.default_resistance) == ("Swing", "kettlebell")
    assert swing.resistances == ["dumbbell", "kettlebell"]
    assert swing.link_group == "swing"  # with the pull-throughs
    assert clash.name == "Kettlebell swing"  # its new name is taken
    assert apply(db) == []


def test_preview_lists_only_what_is_in_use(db: DbSession, client: TestClient) -> None:
    squat = builtin_exercise(db, "Dumbbell squat", ref="Dumbbell_Squat")
    builtin_exercise(db, "Dumbbell lunge", ref="Dumbbell_Lunges")
    save_workout(client, {"exercise_id": str(squat.id)})
    assert preview(db) == [
        "Dumbbell squat -> Squat  [bodyweight, dumbbell, kettlebell, band]"
        "  0 sets, 0 with a weight; workouts: Legs"
    ]


def test_past_weights_are_recorded_as_said(db: DbSession, client: TestClient) -> None:
    morning = builtin_exercise(db, "Good morning", ref="Good_Morning")
    morning.resistances = ["bodyweight", "kettlebell", "medicine_ball"]
    morning.default_resistance = "bodyweight"
    morning.tracks_reps = morning.tracks_weight = True
    db.flush()
    workout(client, 0, (morning, [LB20, {"reps": 12}]))
    save_workout(client, {"exercise_id": str(morning.id), "resistance": "kettlebell"})
    db.execute(update(BlockExercise).values(resistance=None))  # saved before resistances

    apply(db)

    assert db.scalars(select(SetLog.resistance).order_by(SetLog.reps)).all() == [
        "medicine_ball",
        None,  # no weight: left to what it was done with
    ]
    assert db.scalar(select(SessionExercise.resistance)) == "medicine_ball"
    assert db.scalar(select(BlockExercise.resistance)) == "medicine_ball"


def test_preview_still_right_after_the_import(db: DbSession, client: TestClient) -> None:
    # The import renamed it to a name the merge list uses for the machine one.
    calf = builtin_exercise(db, "Standing calf raise", ref="Standing_Dumbbell_Calf_Raise")
    save_workout(client, {"exercise_id": str(calf.id)})
    assert preview(db) == [
        "Standing calf raise  [bodyweight, dumbbell, kettlebell, band]"
        "  0 sets, 0 with a weight; workouts: Legs"
    ]
