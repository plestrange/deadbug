"""Progress per exercise: each finished workout's best set, by the exercise's measure."""

import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session as DbSession

from deadbug_api.config import settings
from deadbug_api.models import Exercise
from deadbug_api.models.enums import Sides
from tests.factories import builtin_exercise, custom_exercise, user

DAY1 = datetime(2026, 10, 14, 7, 0, tzinfo=UTC)


def new_id() -> str:
    return str(uuid.uuid4())


@pytest.fixture
def ex(db: DbSession) -> dict[str, Exercise]:
    clamshell = builtin_exercise(db, "Clamshell", ref="Clamshell")
    clamshell.default_sides = Sides.each_side
    plank = builtin_exercise(db, "Side plank", ref="Side_Plank")
    squat = builtin_exercise(db, "Goblet squat", ref="Goblet_Squat")
    db.flush()
    return {"clamshell": clamshell, "plank": plank, "squat": squat}


def workout(
    client: TestClient,
    day: int,
    *exercises: tuple[Exercise, list[dict[str, Any]]],
    status: str = "completed",
) -> str:
    """Save a workout done on DAY1 + day, logging these sets of these exercises."""
    started = DAY1 + timedelta(days=day)
    session_id = new_id()
    body = {
        "name": "PT routine",
        "status": status,
        "started_at": started.isoformat(),
        "blocks": [
            {
                "id": new_id(),
                "position": 0,
                "name": "Strength",
                "flow": "circuit",
                "rounds": 3,
                "rest_between_rounds_s": 60,
                "rest_after_block_s": 90,
                "exercises": [
                    {
                        "id": new_id(),
                        "exercise_id": str(exercise.id),
                        "position": i,
                        "tracks_reps": True,
                        "tracks_duration": False,
                        "tracks_weight": False,
                        "tracks_distance": False,
                        "sides": "both_together",
                        "lead_in_s": 5,
                        "switch_sides_s": 5,
                        "rest_after_exercise_s": 30,
                        "status": "done",
                        "sets": [
                            {
                                "id": new_id(),
                                "round": n + 1,
                                "completed_at": (started + timedelta(minutes=n)).isoformat(),
                                **values,
                            }
                            for n, values in enumerate(sets)
                        ],
                    }
                    for i, (exercise, sets) in enumerate(exercises)
                ],
            }
        ],
    }
    assert client.put(f"/sessions/{session_id}", json=body).status_code == 200
    return session_id


def values(progress: dict[str, Any]) -> list[float]:
    return [p["value"] for p in progress["points"]]


def test_each_workouts_best_set_by_measure(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(
        client,
        0,
        (ex["clamshell"], [{"reps": 10}, {"reps": 12}]),
        (ex["plank"], [{"duration_s": 30}, {"duration_s": 25}]),
        (ex["squat"], [{"reps": 10, "weight": 35, "weight_unit": "lb"}]),
    )
    workout(
        client,
        2,
        (ex["clamshell"], [{"reps": 15}]),
        (ex["squat"], [{"reps": 8, "weight": 40, "weight_unit": "lb"}, {"reps": 12}]),
    )
    progress = {p["name"]: p for p in client.get("/progress").json()}

    assert values(progress["Clamshell"]) == [12, 15]  # most reps
    assert values(progress["Side plank"]) == [30]  # longest hold
    assert values(progress["Goblet squat"]) == [35, 40]  # heaviest, as entered
    assert [p["measure"] for p in progress.values()] == ["reps", "weight", "duration"]
    assert progress["Goblet squat"]["weight_unit"] == "lb"
    # Most recently done first; the plank was only done on the first day.
    assert list(progress) == ["Clamshell", "Goblet squat", "Side plank"]


def test_weights_show_in_your_unit(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(client, 0, (ex["squat"], [{"reps": 10, "weight": 20, "weight_unit": "kg"}]))
    workout(client, 1, (ex["squat"], [{"reps": 10, "weight": 50, "weight_unit": "lb"}]))
    [squat] = client.get("/progress").json()
    assert (squat["weight_unit"], values(squat)) == ("lb", [44.09, 50])  # the default

    client.patch("/me", json={"default_weight_unit": "kg"})
    [squat] = client.get("/progress").json()
    assert (squat["weight_unit"], values(squat)) == ("kg", [20, 22.68])
    detail = client.get(f"/progress/{ex['squat'].id}").json()
    assert [(s["weight"], s["weight_unit"]) for p in detail["points"] for s in p["sets"]] == [
        (20, "kg"),
        (22.68, "kg"),
    ]


def test_only_finished_live_workouts_count(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(client, 0, (ex["clamshell"], [{"reps": 10}]))
    workout(client, 1, (ex["clamshell"], [{"reps": 11}]), status="abandoned")  # done is done
    workout(client, 2, (ex["clamshell"], [{"reps": 20}]), status="paused")
    deleted = workout(client, 3, (ex["clamshell"], [{"reps": 30}]))
    client.delete(f"/sessions/{deleted}")
    [clamshell] = client.get("/progress").json()
    assert values(clamshell) == [10, 11]


def test_only_your_own(
    client: TestClient, ex: dict[str, Exercise], monkeypatch: pytest.MonkeyPatch
) -> None:
    workout(client, 0, (ex["clamshell"], [{"reps": 10}]))
    monkeypatch.setattr(settings, "dev_user_id", "someone-else")  # sign in as someone else
    assert client.get("/progress").json() == []


def test_one_exercise_with_its_sets(client: TestClient, ex: dict[str, Exercise]) -> None:
    first = workout(client, 0, (ex["clamshell"], [{"reps": 10}, {"reps": 12}]))
    workout(client, 1, (ex["plank"], [{"duration_s": 30}]))
    detail = client.get(f"/progress/{ex['clamshell'].id}").json()
    [point] = detail["points"]
    assert (point["session_id"], point["value"]) == (first, 12)
    assert [s["reps"] for s in point["sets"]] == [10, 12]


def test_an_exercise_not_done_yet(client: TestClient, ex: dict[str, Exercise]) -> None:
    detail = client.get(f"/progress/{ex['plank'].id}").json()
    assert (detail["name"], detail["measure"], detail["points"]) == ("Side plank", "reps", [])


def test_another_users_exercise_is_not_found(client: TestClient, db: DbSession) -> None:
    theirs = custom_exercise(db, user(db, "someone-else"))
    db.flush()
    assert client.get(f"/progress/{theirs.id}").status_code == 404
