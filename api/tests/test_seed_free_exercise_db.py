import copy

import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Exercise, ExerciseNote
from deadbug_api.models.enums import ExerciseSource, Sides
from deadbug_api.names import exercise_name_key
from deadbug_api.seed.free_exercise_db import load, sync, to_fields
from tests.factories import add, custom_exercise, user

ENTRIES = load()
BY_NAME = {e["name"]: e for e in ENTRIES}


def test_data_file_is_usable() -> None:
    assert len(ENTRIES) == 876
    assert len({e["id"] for e in ENTRIES}) == len(ENTRIES)
    assert all(exercise_name_key(e["name"]) for e in ENTRIES)
    assert all("images" not in e for e in ENTRIES)


@pytest.mark.parametrize(
    ("name", "reps", "duration", "weight", "distance", "sides"),
    [
        ("Dead Bug", True, False, False, False, Sides.both_together),
        ("Plank", False, True, False, False, Sides.both_together),
        ("Hamstring Stretch", False, True, False, False, Sides.both_together),
        ("One-Arm Dumbbell Row", True, False, True, False, Sides.each_side),
        ("Single Leg Glute Bridge", True, False, False, False, Sides.each_side),
        ("Alternate Hammer Curl", True, False, True, False, Sides.alternating),
        ("Running, Treadmill", False, True, False, True, Sides.both_together),
    ],
)
def test_metrics_and_sides_are_guessed(
    name: str, reps: bool, duration: bool, weight: bool, distance: bool, sides: Sides
) -> None:
    fields = to_fields(BY_NAME[name])
    assert (
        fields["tracks_reps"],
        fields["tracks_duration"],
        fields["tracks_weight"],
        fields["tracks_distance"],
        fields["default_sides"],
    ) == (reps, duration, weight, distance, sides)


def test_instructions_become_one_step_per_line() -> None:
    raw = BY_NAME["Dead Bug"]
    assert to_fields(raw)["instructions"] == "\n".join(raw["instructions"])
    assert to_fields(BY_NAME["Side Bridge"])["instructions"] is None  # source has none


def _live_builtins(db: DbSession) -> int:
    return db.scalar(
        select(func.count()).where(
            Exercise.source == ExerciseSource.free_exercise_db, Exercise.deleted_at.is_(None)
        )
    )


def test_import_adds_everything_then_changes_nothing(db: DbSession) -> None:
    first = sync(db, ENTRIES)
    assert (first.added, first.updated, first.removed) == (876, 0, 0)
    assert _live_builtins(db) == 876

    again = sync(db, ENTRIES)
    assert (again.added, again.updated, again.unchanged, again.removed) == (0, 0, 876, 0)


def test_reimport_updates_changed_and_removes_dropped(db: DbSession) -> None:
    sync(db, ENTRIES)
    changed = copy.deepcopy(ENTRIES)
    changed[0]["instructions"] = ["New step."]
    dropped = changed.pop()

    counts = sync(db, changed)
    assert (counts.added, counts.updated, counts.removed) == (0, 1, 1)
    assert _live_builtins(db) == 875
    gone = db.scalar(select(Exercise).where(Exercise.source_ref == dropped["id"]))
    assert gone.deleted_at is not None  # soft-deleted, so workouts using it still work

    # If the source brings it back, it's added again.
    assert sync(db, ENTRIES).added == 1


def test_reimport_leaves_custom_exercises_and_notes_alone(db: DbSession) -> None:
    me = user(db)
    mine = custom_exercise(db, me, "Dead bug")  # same name as a built-in is fine
    sync(db, ENTRIES)
    dead_bug = db.scalar(select(Exercise).where(Exercise.source_ref == "Dead_Bug"))
    note = add(db, ExerciseNote(user_id=me.id, exercise_id=dead_bug.id, note="Slow!"))

    sync(db, ENTRIES[:10])  # even a re-import that drops almost everything

    db.refresh(mine)
    db.refresh(note)
    assert mine.deleted_at is None
    assert note.deleted_at is None
