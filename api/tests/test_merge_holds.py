from typing import Any

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session as DbSession

from deadbug_api.merge_holds import apply, preview
from deadbug_api.models import BlockExercise, Exercise, ExerciseNote, SessionExercise
from tests.factories import custom_exercise, user
from tests.test_api_progress import workout
from tests.test_api_resistance import save_workout


def own(client: TestClient, db: DbSession, name: str, **fields: Any) -> Exercise:
    made = client.post("/exercises", json={"name": name, **fields}).json()
    return db.get_one(Exercise, made["id"])


def test_the_hold_version_folds_into_the_plain_one(client: TestClient, db: DbSession) -> None:
    plain = own(client, db, "Bird dog", tracks_reps=True, default_sides="alternating")
    hold = own(
        client,
        db,
        "Bird dog (hold)",
        tracks_duration=True,
        resistances=["bodyweight"],
        default_resistance="bodyweight",
    )
    workout(client, 0, (plain, [{"reps": 12}]))
    workout(client, 1, (hold, [{"reps": 3, "duration_s": 10}]))
    save_workout(
        client,
        {
            "exercise_id": str(hold.id),
            "tracks_reps": True,
            "tracks_duration": True,
            "target_reps": 3,
            "target_duration_s": 10,
            "resistance": "bodyweight",
        },
    )
    db.add(ExerciseNote(user_id="dev-user", exercise_id=hold.id, note="Slow and steady"))
    db.flush()

    assert preview(db)[0] == "Bird dog (hold)  ->  Bird dog"
    assert [(o.name, n.name) for o, n in apply(db)] == [("Bird dog (hold)", "Bird dog")]

    assert set(db.scalars(select(SessionExercise.exercise_id))) == {plain.id}
    entry = db.scalars(select(BlockExercise)).one()
    assert (entry.exercise_id, entry.resistance, entry.target_duration_s) == (plain.id, None, 10)
    assert hold.merged_into_id == plain.id
    assert db.scalars(select(ExerciseNote.exercise_id)).all() == [plain.id]
    # Gone from the list, and its history is the plain one's "held" line.
    names = [e["name"] for e in client.get("/exercises").json()]
    assert "Bird dog (hold)" not in names
    progress = {p["name"]: p for p in client.get("/progress").json()}["Bird dog"]
    assert sorted((line["held"], line["measure"]) for line in progress["lines"]) == [
        (False, "reps"),
        (True, "duration"),
    ]
    assert apply(db) == []  # already merged


def test_notes_on_both_are_joined(client: TestClient, db: DbSession) -> None:
    plain = own(client, db, "Bird dog", tracks_reps=True)
    hold = own(client, db, "Bird dog (hold)", tracks_duration=True)
    db.add_all(
        [
            ExerciseNote(user_id="dev-user", exercise_id=plain.id, note="Back flat"),
            ExerciseNote(user_id="dev-user", exercise_id=hold.id, note="Hold at the top"),
        ]
    )
    db.flush()
    apply(db)
    live = db.scalars(select(ExerciseNote).where(ExerciseNote.deleted_at.is_(None))).all()
    assert [(n.exercise_id, n.note) for n in live] == [(plain.id, "Back flat\n\nHold at the top")]


def test_only_pairs_someone_has_both_of(db: DbSession) -> None:
    me, other = user(db), user(db, "user-2")
    custom_exercise(db, me, "Bird dog (hold)")
    custom_exercise(db, other, "Bird dog")
    assert apply(db) == []
    assert preview(db) == ["Nothing to merge."]
