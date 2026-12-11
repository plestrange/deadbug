"""Bodyweight lifts: a weight added, or below zero, assistance."""

import uuid
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Exercise
from tests.factories import builtin_exercise
from tests.test_api_progress import lb, maxes, new_id, workout

LOADED = "loaded_bodyweight"


@pytest.fixture
def pull_up(db: DbSession) -> Exercise:
    ex = builtin_exercise(db, "Pull-up", ref="Pullups")
    ex.resistances = ["band", LOADED]
    ex.default_resistance = LOADED
    ex.tracks_reps = ex.tracks_weight = True
    db.flush()
    return ex


def set_(reps: int, weight: float) -> dict[str, Any]:
    return lb(reps, weight) | {"resistance": LOADED}


def test_one_line_from_assisted_to_added(client: TestClient, pull_up: Exercise) -> None:
    workout(client, 0, (pull_up, [set_(5, -40), set_(8, -60)]))
    workout(client, 1, (pull_up, [set_(5, 0)]))
    workout(client, 2, (pull_up, [set_(3, 25)]))
    detail = client.get(f"/progress/{pull_up.id}").json()
    assert (detail["resistance"], detail["measure"]) == (LOADED, "weight")
    assert [p["value"] for p in detail["points"]] == [-40, 0, 25]
    assert {(p["estimated_1rm"], p["volume"]) for p in detail["points"]} == {(None, None)}
    assert maxes(detail) == [(3, 25), (5, 0), (8, -60)]
    [listed] = client.get("/rep-maxes").json()
    assert maxes(listed["lines"][0]) == [(3, 25), (5, 0), (8, -60)]


def test_earlier_sets_join_the_line(client: TestClient, pull_up: Exercise) -> None:
    """Ones logged when it was bodyweight, or added weight."""
    workout(client, 0, (pull_up, [{"reps": 6, "resistance": "bodyweight"}]))
    workout(client, 1, (pull_up, [lb(4, 10) | {"resistance": "weight"}]))
    session = workout(client, 2, (pull_up, [{"reps": 7}]))
    detail = client.get(f"/progress/{pull_up.id}").json()
    assert [p["value"] for p in detail["points"]] == [0, 10, 0]
    assert len(detail["lines"]) == 1
    [block] = client.get(f"/sessions/{session}").json()["blocks"]
    assert block["exercises"][0]["sets"][0]["resistance"] == LOADED
    lasts = client.get(f"/exercises/{pull_up.id}").json()["lasts"]
    assert lasts[LOADED]["reps"] == 7


def test_last_time_can_be_assisted(client: TestClient, pull_up: Exercise) -> None:
    workout(client, 0, (pull_up, [set_(5, -40)]))
    assert client.get(f"/exercises/{pull_up.id}").json()["lasts"][LOADED]["weight"] == -40


def test_maxes_by_hand(client: TestClient, pull_up: Exercise) -> None:
    body = {
        "exercise_id": str(pull_up.id),
        "resistance": LOADED,
        "reps": 1,
        "weight": -15,
        "weight_unit": "lb",
        "achieved_on": "2026-01-05",
    }
    assert client.put(f"/rep-maxes/{new_id()}", json=body).status_code == 204
    assert maxes(client.get(f"/progress/{pull_up.id}").json()) == [(1, -15)]


def test_a_plan_can_aim_for_assisted(client: TestClient, pull_up: Exercise) -> None:
    entry = {
        "exercise_id": str(pull_up.id),
        "tracks_reps": True,
        "target_reps": 5,
        "target_weight": -40,
        "target_weight_unit": "lb",
    }

    def save(resistance: str):
        block = {
            "name": "Back",
            "flow": "circuit",
            "rounds": 3,
            "exercises": [entry | {"resistance": resistance}],
        }
        return client.post("/workouts", json={"name": new_id(), "blocks": [{"block": block}]})

    response = save("bodyweight")  # an editor from before the scale
    assert response.status_code == 201, response.json()
    template = client.get(f"/workouts/{response.json()['id']}/session-template").json()
    [ex] = template["blocks"][0]["exercises"]
    assert (ex["resistance"], ex["tracks_weight"], ex["target_weight"]) == (LOADED, True, -40)
    assert save("band").status_code == 422


def test_only_bodyweight_lifts_go_below_zero(client: TestClient, db: DbSession) -> None:
    squat = builtin_exercise(db, "Goblet squat", ref="Goblet_Squat")
    squat.tracks_weight = True
    db.flush()
    with pytest.raises(AssertionError):
        workout(client, 0, (squat, [lb(5, -10)]))
    max_ = {
        "exercise_id": str(squat.id),
        "reps": 1,
        "weight": 0,
        "weight_unit": "lb",
        "achieved_on": "2026-01-05",
    }
    assert client.put(f"/rep-maxes/{uuid.uuid4()}", json=max_).status_code == 422


def test_your_own_exercise(client: TestClient) -> None:
    mine = client.post(
        "/exercises", json={"name": "Towel pull-up", "resistances": ["bodyweight", LOADED]}
    ).json()
    assert mine["resistances"] == [LOADED]
    assert (mine["default_resistance"], mine["tracks_weight"]) == (LOADED, True)
