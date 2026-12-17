import copy

import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Exercise, ExerciseNote
from deadbug_api.models.enums import ExerciseSource, Sides
from deadbug_api.names import exercise_name_key, tidy_exercise_name
from deadbug_api.seed import merges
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
    return db.execute(
        select(func.count()).where(
            Exercise.source == ExerciseSource.free_exercise_db, Exercise.deleted_at.is_(None)
        )
    ).scalar_one()


def test_import_adds_everything_then_changes_nothing(db: DbSession) -> None:
    first = sync(db, ENTRIES)
    assert (first.added, first.updated, first.removed) == (876, 0, 0)
    assert _live_builtins(db) == 876

    again = sync(db, ENTRIES)
    assert (again.added, again.updated, again.unchanged, again.removed) == (0, 0, 876, 0)


def test_merged_exercises_point_at_the_one_shown(db: DbSession) -> None:
    sync(db, ENTRIES)
    by_ref = {e.source_ref: e for e in db.scalars(select(Exercise))}
    names = {tidy_exercise_name(e["name"]): by_ref[e["id"]] for e in ENTRIES}
    assert set(merges.FIELDS) <= set(names)  # every name in the list is a real one
    squat, dumbbell = names["Bodyweight squat"], names["Dumbbell squat"]
    assert (squat.name, squat.default_resistance) == ("Squat", "bodyweight")
    assert squat.resistances == ["bodyweight", "dumbbell", "kettlebell", "band"]
    assert dumbbell.merged_into_id == squat.id
    assert dumbbell.default_resistance == "dumbbell"
    # What's left in the library has a name of its own, and nothing is merged twice over.
    shown = [e for e in by_ref.values() if e.merged_into_id is None]
    assert len({e.name for e in shown}) == len(shown)
    assert all(
        db.get_one(Exercise, e.merged_into_id).merged_into_id is None
        for e in by_ref.values()
        if e.merged_into_id
    )


def test_a_merge_is_undone_by_taking_it_off_the_list(
    db: DbSession, monkeypatch: pytest.MonkeyPatch
) -> None:
    sync(db, ENTRIES)
    monkeypatch.setattr(merges, "FIELDS", {})
    monkeypatch.setattr(merges, "MERGED_INTO", {})
    sync(db, ENTRIES)
    assert db.scalar(select(func.count()).where(Exercise.merged_into_id.is_not(None))) == 0
    assert db.scalar(select(func.count()).where(Exercise.name == "Bodyweight squat")) == 1


def test_reimport_updates_changed_and_removes_dropped(db: DbSession) -> None:
    sync(db, ENTRIES)
    changed = copy.deepcopy(ENTRIES)
    changed[0]["instructions"] = ["New step."]
    dropped = changed.pop()

    counts = sync(db, changed)
    assert (counts.added, counts.updated, counts.removed) == (0, 1, 1)
    assert _live_builtins(db) == 875
    gone = db.scalars(select(Exercise).where(Exercise.source_ref == dropped["id"])).one()
    assert gone.deleted_at is not None  # soft-deleted, so workouts using it still work

    # If the source brings it back, it's added again.
    assert sync(db, ENTRIES).added == 1


def test_reimport_leaves_custom_exercises_and_notes_alone(db: DbSession) -> None:
    me = user(db)
    mine = custom_exercise(db, me, "Dead bug")  # same name as a built-in is fine
    sync(db, ENTRIES)
    dead_bug = db.scalars(select(Exercise).where(Exercise.source_ref == "Dead_Bug")).one()
    note = add(db, ExerciseNote(user_id=me.id, exercise_id=dead_bug.id, note="Slow!"))

    sync(db, ENTRIES[:10])  # even a re-import that drops almost everything

    db.refresh(mine)
    db.refresh(note)
    assert mine.deleted_at is None
    assert note.deleted_at is None
