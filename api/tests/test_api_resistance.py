"""Exercises done with several things, and exercises merged because only that differed."""

from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import BlockExercise, Exercise, ExerciseNote, SessionExercise, SetLog
from tests.factories import builtin_exercise
from tests.test_api_bands import band, bands, kind
from tests.test_api_progress import new_id, workout


@pytest.fixture
def squats(db: DbSession) -> dict[str, Exercise]:
    """Squat and Dumbbell squat, not merged yet."""
    squat = builtin_exercise(db, "Bodyweight squat", ref="Squat")
    dumbbell = builtin_exercise(db, "Dumbbell squat", ref="Dumbbell_Squat")
    squat.tracks_reps = dumbbell.tracks_reps = dumbbell.tracks_weight = True
    db.flush()
    return {"squat": squat, "dumbbell": dumbbell}


def merge(db: DbSession, squats: dict[str, Exercise]) -> None:
    squat, dumbbell = squats["squat"], squats["dumbbell"]
    squat.name = "Squat"
    squat.resistances = ["bodyweight", "dumbbell", "kettlebell", "band"]
    squat.default_resistance = "bodyweight"
    dumbbell.default_resistance = "dumbbell"
    dumbbell.merged_into_id = squat.id
    db.flush()


def ok(response: Any, status: int = 200) -> Any:
    assert response.status_code == status, response.json()
    return response.json()


def save_workout(client: TestClient, *entries: dict[str, Any], status: int = 201) -> Any:
    block = {"name": "Legs", "flow": "circuit", "rounds": 3, "exercises": list(entries)}
    return ok(client.post("/workouts", json={"name": "Legs", "blocks": [{"block": block}]}), status)


def entry_of(workout: dict[str, Any]) -> dict[str, Any]:
    return workout["blocks"][0]["block"]["exercises"][0]


LB20 = {"reps": 10, "weight": 20, "weight_unit": "lb"}


def test_history_moves_to_the_merged_exercise(
    client: TestClient, db: DbSession, squats: dict[str, Exercise]
) -> None:
    first = workout(client, 0, (squats["dumbbell"], [LB20]))
    workout(client, 1, (squats["squat"], [{"reps": 15}]))
    merge(db, squats)

    [progress] = ok(client.get("/progress"))
    assert (progress["name"], progress["resistance"]) == ("Squat", "bodyweight")
    assert [
        (line["resistance"], line["measure"], [p["value"] for p in line["points"]])
        for line in progress["lines"]
    ] == [("bodyweight", "reps", [15]), ("dumbbell", "weight", [20])]
    # An old ID still works.
    detail = ok(client.get(f"/progress/{squats['dumbbell'].id}"))
    assert [line["points"][0]["sets"][0]["resistance"] for line in detail["lines"]] == [
        "bodyweight",
        "dumbbell",
    ]

    session = ok(client.get(f"/sessions/{first}"))
    done = session["blocks"][0]["exercises"][0]
    assert (done["exercise_name"], done["sets"][0]["resistance"]) == ("Squat", "dumbbell")
    # Saved again as it came, e.g. after editing its note.
    ok(client.put(f"/sessions/{first}", json=session))
    assert db.scalar(select(SetLog.resistance).where(SetLog.reps == 10)) == "dumbbell"


def test_nothing_is_rewritten_so_unmerging_restores_it(
    client: TestClient, db: DbSession, squats: dict[str, Exercise]
) -> None:
    workout(client, 0, (squats["dumbbell"], [LB20]))
    merge(db, squats)
    squats["dumbbell"].merged_into_id = None
    db.flush()
    [progress] = ok(client.get("/progress"))
    assert (progress["name"], progress["points"][0]["value"]) == ("Dumbbell squat", 20)


def test_the_library_lists_only_the_merged_one(
    client: TestClient, db: DbSession, squats: dict[str, Exercise]
) -> None:
    workout(client, 0, (squats["dumbbell"], [LB20]))
    db.add(ExerciseNote(user_id="dev-user", exercise_id=squats["dumbbell"].id, note="Heels down"))
    merge(db, squats)
    [listed] = ok(client.get("/exercises"))
    assert (listed["name"], listed["also_known_as"]) == ("Squat", ["Dumbbell squat"])
    assert list(listed["lasts"]) == ["dumbbell"]
    assert listed["lasts"]["dumbbell"]["weight"] == 20
    assert [e["name"] for e in ok(client.get("/exercises?search=dumbbell squats"))] == ["Squat"]
    detail = ok(client.get(f"/exercises/{squats['dumbbell'].id}"))
    assert (detail["name"], detail["note"]) == ("Squat", "Heels down")
    assert [v["resistance"] for v in detail["versions"]] == ["dumbbell"]


def test_a_workout_keeps_its_resistance_and_target(
    client: TestClient, db: DbSession, squats: dict[str, Exercise]
) -> None:
    saved = save_workout(
        client,
        {
            "exercise_id": str(squats["dumbbell"].id),
            "target_reps": 10,
            "target_weight": 20,
            "target_weight_unit": "lb",
        },
    )
    workout(client, 0, (squats["squat"], [{"reps": 15}]))
    merge(db, squats)

    loaded = ok(client.get(f"/workouts/{saved['id']}"))
    entry = entry_of(loaded)
    assert entry["exercise_id"] == str(squats["squat"].id)
    assert (entry["exercise_name"], entry["resistance"]) == ("Squat", "dumbbell")
    assert (entry["tracks_weight"], entry["target_weight"]) == (True, 20)

    template = ok(client.get(f"/workouts/{saved['id']}/session-template"))
    ready = template["blocks"][0]["exercises"][0]
    assert (ready["exercise_name"], ready["resistance"]) == ("Squat", "dumbbell")
    assert ready["last"] is None  # never with a dumbbell
    assert ready["lasts"]["bodyweight"]["reps"] == 15

    # Saving it unchanged doesn't make a new version of the block.
    block = loaded["blocks"][0]["block"]
    again = ok(
        client.put(f"/workouts/{saved['id']}", json={"name": "Legs", "blocks": [{"block": block}]})
    )
    assert again["blocks"][0]["block"]["id"] == block["id"]


def test_the_resistance_decides_weight_or_band(
    client: TestClient, db: DbSession, squats: dict[str, Exercise]
) -> None:
    merge(db, squats)
    squat = str(squats["squat"].id)
    weight = {"target_weight": 26, "target_weight_unit": "lb"}

    plain = entry_of(save_workout(client, {"exercise_id": squat}))
    assert (plain["resistance"], plain["tracks_weight"]) == ("bodyweight", False)
    bell = entry_of(
        save_workout(client, {"exercise_id": squat, "resistance": "kettlebell"} | weight)
    )
    assert (bell["tracks_weight"], bell["target_weight"]) == (True, 26)
    body = entry_of(
        save_workout(client, {"exercise_id": squat, "resistance": "bodyweight"} | weight)
    )
    assert (body["tracks_weight"], body["target_weight"]) == (False, None)
    # A built-in has no set of bands of its own: any of yours will do.
    loops = kind(bands(client), "Mini loops")
    banded = entry_of(
        save_workout(
            client,
            {
                "exercise_id": squat,
                "resistance": "band",
                "target_band_id": band(loops, "green"),
            },
        )
    )
    assert (banded["tracks_band"], banded["band_kind_id"]) == (True, loops["id"])
    save_workout(client, {"exercise_id": squat, "resistance": "plate"}, status=422)


def test_sets_log_what_they_were_done_with(
    client: TestClient, db: DbSession, squats: dict[str, Exercise]
) -> None:
    merge(db, squats)
    workout(
        client,
        0,
        (
            squats["squat"],
            [
                {"reps": 10, "weight": 26, "weight_unit": "lb", "resistance": "kettlebell"},
                {"reps": 15, "resistance": "bodyweight"},
            ],
        ),
    )
    [progress] = ok(client.get("/progress"))
    assert {line["resistance"]: line["points"][0]["value"] for line in progress["lines"]} == {
        "kettlebell": 26,
        "bodyweight": 15,
    }


def test_an_older_app_gets_the_workouts_resistance(
    client: TestClient, db: DbSession, squats: dict[str, Exercise]
) -> None:
    merge(db, squats)
    saved = save_workout(
        client, {"exercise_id": str(squats["squat"].id), "resistance": "kettlebell"}
    )
    session_id = workout(client, 0, (squats["squat"], [LB20]))
    body = ok(client.get(f"/sessions/{session_id}"))
    exercise = body["blocks"][0]["exercises"][0]
    exercise["source_block_exercise_id"] = entry_of(saved)["id"]
    del exercise["resistance"], exercise["sets"][0]["resistance"]
    ok(client.put(f"/sessions/{session_id}", json=body))
    assert db.scalar(select(SessionExercise.resistance)) == "kettlebell"
    [progress] = ok(client.get("/progress"))
    assert progress["resistance"] == "kettlebell"


def test_your_own_exercise_can_have_a_choice(client: TestClient, db: DbSession) -> None:
    loops = kind(bands(client), "Mini loops")["id"]
    swing = ok(
        client.post(
            "/exercises",
            json={
                "name": "Swing",
                "resistances": ["kettlebell", "dumbbell", "band"],
                "band_kind_id": loops,
            },
        ),
        201,
    )
    assert swing["resistances"] == ["dumbbell", "kettlebell", "band"]
    assert (swing["default_resistance"], swing["tracks_weight"]) == ("kettlebell", True)
    copy = ok(client.post(f"/exercises/{swing['id']}/duplicate", json={}), 201)
    assert copy["resistances"] == swing["resistances"]

    path = f"/exercises/{swing['id']}"
    assert ok(client.patch(path, json={"name": "Swings"}))["default_resistance"] == "kettlebell"
    changed = ok(client.patch(path, json={"resistances": ["dumbbell"]}))
    assert changed["default_resistance"] == "dumbbell"
    none = ok(
        client.patch(path, json={"resistances": [], "band_kind_id": None, "tracks_weight": True})
    )
    assert (none["resistances"], none["default_resistance"]) == ([], None)
    # Without a choice it's a band or a weight again.
    ok(client.patch(path, json={"band_kind_id": loops}), 422)


def test_giving_an_exercise_a_choice_sorts_its_history(client: TestClient, db: DbSession) -> None:
    """Split squat, done with a weight and without before it had a choice."""
    split = ok(client.post("/exercises", json={"name": "Split squat", "tracks_weight": True}), 201)
    exercise = db.get_one(Exercise, split["id"])
    workout(client, 0, (exercise, [{"reps": 12}]))
    workout(client, 1, (exercise, [LB20]))
    saved = save_workout(client, {"exercise_id": split["id"], "tracks_weight": False})
    ok(
        client.patch(
            f"/exercises/{split['id']}", json={"resistances": ["bodyweight", "kettlebell"]}
        )
    )
    ok(client.patch(f"/exercises/{split['id']}", json={"default_resistance": "kettlebell"}))
    [progress] = ok(client.get("/progress"))
    assert [line["resistance"] for line in progress["lines"]] == ["kettlebell", "bodyweight"]
    assert entry_of(ok(client.get(f"/workouts/{saved['id']}")))["resistance"] == "bodyweight"
    assert db.scalar(select(BlockExercise.resistance)) is None


def test_no_lines_before_anything_is_logged(client: TestClient) -> None:
    made = ok(client.post("/exercises", json={"id": new_id(), "name": "Halo"}), 201)
    assert ok(client.get(f"/progress/{made['id']}"))["lines"] == []
