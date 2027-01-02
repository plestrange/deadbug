"""Someone else's ids get them nothing: every endpoint that takes an id refuses one that
isn't yours, and leaves it as it was.

Each case is tried as someone else, then as the owner. The owner's try must succeed, which
shows the request was a valid one, so the refusal came from whose it is, not from a bad
body.
"""

import uuid
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from deadbug_api.config import settings
from deadbug_api.main import app
from tests.factories import builtin_exercise

OWNER = settings.dev_user_id


def new_id() -> str:
    return str(uuid.uuid4())


def block_body(exercise_id: str, name: str = "Strength") -> dict[str, Any]:
    return {
        "name": name,
        "flow": "circuit",
        "rounds": 2,
        "exercises": [{"exercise_id": exercise_id, "target_reps": 12}],
    }


def session_body(exercise_id: str) -> dict[str, Any]:
    started = "2026-12-01T16:00:00+00:00"
    return {
        "name": "PT routine",
        "status": "completed",
        "started_at": started,
        "blocks": [
            {
                "id": new_id(),
                "position": 0,
                "name": "Strength",
                "flow": "circuit",
                "rounds": 1,
                "rest_between_rounds_s": 60,
                "rest_after_block_s": 90,
                "exercises": [
                    {
                        "id": new_id(),
                        "exercise_id": exercise_id,
                        "position": 0,
                        "tracks_reps": True,
                        "tracks_duration": False,
                        "tracks_weight": False,
                        "tracks_distance": False,
                        "sides": "both_together",
                        "lead_in_s": 5,
                        "switch_sides_s": 5,
                        "rest_after_exercise_s": 30,
                        "status": "done",
                        "sets": [{"id": new_id(), "round": 1, "completed_at": started, "reps": 10}],
                    }
                ],
            }
        ],
    }


def made(response: Any) -> dict[str, Any]:
    assert response.status_code in (200, 201), response.json()
    return response.json()


@pytest.fixture
def owned(client: TestClient, db: Session) -> dict[str, Any]:
    """One of everything, belonging to the dev user. Request bodies use a library
    exercise, which anyone may use, so a refusal can only be about the id."""
    library = builtin_exercise(db, "Goblet squat", "Goblet_Squat")
    library.tracks_weight = True
    db.flush()
    anyones = str(library.id)
    used = made(client.post("/exercises", json={"name": "Clamshell"}))
    spare = made(client.post("/exercises", json={"name": "Bird dog"}))
    folder = made(client.post("/folders", json={"name": "Rehab"}))
    workout = made(
        client.post(
            "/workouts", json={"name": "PT routine", "blocks": [{"block": block_body(used["id"])}]}
        )
    )
    block = made(client.post("/blocks", json=block_body(used["id"], "Core")))
    session_id = new_id()
    made(client.put(f"/sessions/{session_id}", json=session_body(used["id"])))
    rep_max_id = new_id()
    rep_max = {
        "exercise_id": anyones,
        "reps": 5,
        "weight": 100,
        "weight_unit": "lb",
        "achieved_on": "2026-12-01",
    }
    assert client.put(f"/rep-maxes/{rep_max_id}", json=rep_max).status_code == 204
    activity = made(
        client.post(
            "/activities",
            json={
                "sport": "running",
                "started_at": "2026-11-15T16:30:00Z",
                "utc_offset_s": -8 * 3600,
                "duration_s": 1800,
                "distance_m": 5000.0,
            },
        )
    )
    plan_id = new_id()
    plan = {
        "starting": "2026-12-06",
        "name": "Base build",
        "starts_on": "2026-12-06",
        "weeks": 4,
        "items": [],
    }
    made(client.put(f"/schedule/run-plans/{plan_id}", json=plan))
    loop = {
        "id": new_id(),
        "name": "Park loop",
        "distance_m": 4440.0,
        "points": [[0, 0], [0, 0.01], [0.01, 0.01], [0, 0]],
    }
    made(client.post("/loops", json=loop))
    return {
        "loop": loop["id"],
        "loop_body": loop,
        "exercise": spare["id"],
        "used_exercise": used["id"],
        "folder": folder["id"],
        "workout": workout["id"],
        "block": block["id"],
        "session": session_id,
        "session_body": session_body(anyones),
        "rep_max": rep_max_id,
        "rep_max_body": rep_max | {"weight": 110},
        "activity": activity["id"],
        "plan": plan_id,
        "plan_body": plan | {"name": "Mine now"},
        "block_body": block_body(anyones, "Changed"),
        "workout_body": {
            "name": "Changed",
            "blocks": [{"block": block_body(anyones)}],
        },
    }


# (method, path, body): {name} in either is filled in from [owned].
CASES: list[tuple[str, str, Any]] = [
    ("GET", "/exercises/{exercise}", None),
    ("PATCH", "/exercises/{exercise}", {"name": "Renamed"}),
    ("POST", "/exercises/{exercise}/duplicate", {}),
    ("PUT", "/exercises/{exercise}/note", {"note": "Mine"}),
    ("DELETE", "/exercises/{exercise}/note", None),
    ("GET", "/progress/{exercise}", None),
    ("DELETE", "/exercises/{exercise}", None),
    ("GET", "/workouts/{workout}", None),
    ("PUT", "/workouts/{workout}", "workout_body"),
    ("POST", "/workouts/{workout}/archive", None),
    ("POST", "/workouts/{workout}/unarchive", None),
    ("PUT", "/workouts/{workout}/folder", {"folder_id": None}),
    ("GET", "/workouts/{workout}/session-template", None),
    ("DELETE", "/workouts/{workout}", None),
    ("GET", "/blocks/{block}", None),
    ("PUT", "/blocks/{block}", "block_body"),
    ("PUT", "/blocks/{block}/folder", {"folder_id": None}),
    ("DELETE", "/blocks/{block}", None),
    ("PATCH", "/folders/{folder}", {"name": "Renamed"}),
    ("DELETE", "/folders/{folder}", None),
    ("GET", "/sessions/{session}", None),
    ("GET", "/sessions/{session}/resume", None),
    ("PUT", "/sessions/{session}", "session_body"),
    ("DELETE", "/sessions/{session}", None),
    ("PUT", "/rep-maxes/{rep_max}", "rep_max_body"),
    ("DELETE", "/rep-maxes/{rep_max}", None),
    ("GET", "/activities/{activity}", None),
    ("PATCH", "/activities/{activity}", {"notes": "Mine"}),
    ("DELETE", "/activities/{activity}", None),
    ("PUT", "/schedule/run-plans/{plan}", "plan_body"),
    ("DELETE", "/schedule/run-plans/{plan}", None),
    ("PATCH", "/loops/{loop}", {"name": "Renamed"}),
    ("DELETE", "/loops/{loop}", None),
]


def snapshot(client: TestClient, owned: dict[str, Any]) -> dict[str, Any]:
    """Everything the owner can see of what they own."""
    return {
        "exercise": client.get(f"/exercises/{owned['exercise']}").json(),
        "workout": client.get(f"/workouts/{owned['workout']}").json(),
        "block": client.get(f"/blocks/{owned['block']}").json(),
        "session": client.get(f"/sessions/{owned['session']}").json(),
        "activity": client.get(f"/activities/{owned['activity']}").json(),
        "rep_maxes": client.get("/rep-maxes").json(),
        "schedule": client.get("/schedule", params={"from": "2026-12-01"}).json(),
        "folders": client.get("/folders").json(),
        "loops": client.get("/loops").json(),
    }


# [owned]'s names for each path parameter.
PARAMS = {
    "exercise_id": "exercise",
    "workout_id": "workout",
    "block_id": "block",
    "folder_id": "folder",
    "session_id": "session",
    "rep_max_id": "rep_max",
    "activity_id": "activity",
    "plan_id": "plan",
    "loop_id": "loop",
}


def test_every_id_endpoint_is_covered() -> None:
    """A new endpoint that takes an id needs a case here."""
    endpoints = set()
    for path, ops in app.openapi()["paths"].items():
        if "{" in path:
            for param, name in PARAMS.items():
                path = path.replace("{" + param + "}", "{" + name + "}")
            endpoints |= {(method.upper(), path) for method in ops}
    assert endpoints == {(method, path) for method, path, _ in CASES}


@pytest.mark.parametrize(("method", "path", "body"), CASES, ids=[f"{m} {p}" for m, p, _ in CASES])
def test_someone_elses_id_is_refused(
    client: TestClient,
    owned: dict[str, Any],
    monkeypatch: pytest.MonkeyPatch,
    method: str,
    path: str,
    body: Any,
) -> None:
    url = path.format(**owned)
    json = owned[body] if isinstance(body, str) else body
    before = snapshot(client, owned)

    monkeypatch.setattr(settings, "dev_user_id", "someone-else")
    theirs = client.request(method, url, json=json)
    # Not found, as if it didn't exist; a session id in use can only say so (409).
    expected = 409 if (method, path) == ("PUT", "/sessions/{session}") else 404
    assert theirs.status_code == expected, theirs.json()

    monkeypatch.setattr(settings, "dev_user_id", OWNER)
    assert snapshot(client, owned) == before  # untouched
    mine = client.request(method, url, json=json)
    assert mine.status_code < 300, mine.json()  # a valid request, from its owner


def test_adding_a_loop_with_someone_elses_id_is_refused(
    client: TestClient, owned: dict[str, Any], monkeypatch: pytest.MonkeyPatch
) -> None:
    before = snapshot(client, owned)
    monkeypatch.setattr(settings, "dev_user_id", "someone-else")
    theirs = client.post("/loops", json=owned["loop_body"] | {"name": "Mine now"})
    assert theirs.status_code == 404
    assert client.get("/loops").json() == []
    monkeypatch.setattr(settings, "dev_user_id", OWNER)
    assert snapshot(client, owned) == before
