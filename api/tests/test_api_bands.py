"""Resistance bands: your sets, exercises done with one, and progress by band."""

import uuid
from datetime import timedelta
from typing import Any

from fastapi.testclient import TestClient
from sqlalchemy.orm import Session as DbSession

from tests.factories import custom_exercise, user
from tests.test_api_progress import DAY1, new_id


def bands(client: TestClient) -> list[dict[str, Any]]:
    response = client.get("/bands")
    assert response.status_code == 200, response.json()
    return response.json()["kinds"]


def save(client: TestClient, kinds: list[dict[str, Any]], status: int = 200) -> Any:
    response = client.put("/bands", json={"kinds": kinds})
    assert response.status_code == status, response.json()
    return response.json()


def as_input(kinds: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The live sets, as the Bands screen would send them back."""
    return [
        {
            "id": k["id"],
            "name": k["name"],
            "bands": [
                {"id": b["id"], "colour": b["colour"], "note": b["note"]}
                for b in k["bands"]
                if not b["removed"]
            ],
        }
        for k in kinds
        if not k["removed"]
    ]


def kind(kinds: list[dict[str, Any]], name: str) -> dict[str, Any]:
    return next(k for k in kinds if k["name"] == name)


def colours(k: dict[str, Any]) -> list[str]:
    return [b["colour"] for b in k["bands"] if not b["removed"]]


def band(k: dict[str, Any], colour: str) -> str:
    return next(b["id"] for b in k["bands"] if b["colour"] == colour)


def exercise(client: TestClient, name: str, kind_id: str, **fields: Any) -> dict[str, Any]:
    response = client.post(
        "/exercises",
        json={"name": name, "band_kind_id": kind_id, "default_sides": "each_side"} | fields,
    )
    assert response.status_code == 201, response.json()
    return response.json()


def test_a_new_account_starts_with_the_default_sets(client: TestClient) -> None:
    kinds = bands(client)
    assert [k["name"] for k in kinds] == ["Mini loops", "Power bands", "Therapy bands"]
    assert colours(kinds[0]) == ["yellow", "green", "blue", "black", "red"]
    assert colours(kinds[1]) == ["red", "black", "purple"]
    assert colours(kinds[2]) == []
    assert bands(client) == kinds  # seeded once

    # Removing every set doesn't bring the defaults back.
    assert all(k["removed"] for k in save(client, [])["kinds"])
    assert all(k["removed"] for k in bands(client))


def test_edit_sets_in_place(client: TestClient) -> None:
    kinds = as_input(bands(client))
    therapy = kinds[2]
    therapy["bands"] = [
        {"id": new_id(), "colour": "red", "note": "long"},
        {"id": new_id(), "colour": "red", "note": "short"},
        {"id": new_id(), "colour": "green", "note": None},
    ]
    therapy["name"] = "  Therapy  "
    mini = kinds[0]
    mini["bands"] = mini["bands"][:4]  # red goes
    out = save(client, [therapy, mini, kinds[1]])["kinds"]

    assert [k["name"] for k in out] == ["Therapy", "Mini loops", "Power bands"]
    assert [(b["colour"], b["note"]) for b in out[0]["bands"]] == [
        ("red", "long"),
        ("red", "short"),
        ("green", None),
    ]
    # The removed band is still listed, for workouts logged with it.
    assert [(b["colour"], b["removed"]) for b in out[1]["bands"]][-1] == ("red", True)
    assert colours(out[1]) == ["yellow", "green", "blue", "black"]


def test_names_and_colours_are_checked(client: TestClient) -> None:
    kinds = as_input(bands(client))
    kinds[1]["name"] = "mini LOOPS"
    save(client, kinds, 409)
    kinds = as_input(bands(client))
    kinds[0]["bands"].append({"id": new_id(), "colour": "chartreuse"})
    save(client, kinds, 422)


def test_a_set_an_exercise_uses_cant_be_removed(client: TestClient) -> None:
    kinds = bands(client)
    exercise(client, "Monster walk", kind(kinds, "Mini loops")["id"])
    body = [k for k in as_input(kinds) if k["name"] != "Mini loops"]
    assert "Monster walk uses Mini loops" in save(client, body, 409)["detail"]


def test_an_exercise_uses_a_band_or_a_weight(client: TestClient) -> None:
    mini = kind(bands(client), "Mini loops")["id"]
    response = client.post(
        "/exercises", json={"name": "Banded squat", "band_kind_id": mini, "tracks_weight": True}
    )
    assert response.status_code == 422
    walk = exercise(client, "Monster walk", mini)
    assert walk["band_kind_id"] == mini and walk["band_assists"] is False
    response = client.patch(f"/exercises/{walk['id']}", json={"tracks_weight": True})
    assert response.status_code == 422
    response = client.patch(
        f"/exercises/{walk['id']}", json={"band_kind_id": None, "tracks_weight": True}
    )
    assert response.status_code == 200


def test_only_your_own_bands(client: TestClient, db: DbSession) -> None:
    other = user(db, "someone-else")
    theirs = custom_exercise(db, other, "Their walk")
    db.flush()
    from deadbug_api.models import BandKind

    their_kind = BandKind(id=uuid.uuid4(), user_id=other.id, name="Theirs", position=0)
    db.add(their_kind)
    db.flush()
    assert theirs.band_kind_id is None
    response = client.post("/exercises", json={"name": "Walk", "band_kind_id": str(their_kind.id)})
    assert response.status_code == 422
    # Their set isn't listed, and its ID can't be taken.
    assert "Theirs" not in [k["name"] for k in bands(client)]
    body = as_input(bands(client)) + [{"id": str(their_kind.id), "name": "Mine", "bands": []}]
    save(client, body, 409)


def workout_with(client: TestClient, exercise_id: str, **entry: Any) -> dict[str, Any]:
    body = {
        "name": "PT + Legs",
        "blocks": [
            {
                "block": {
                    "name": "Strength",
                    "flow": "circuit",
                    "rounds": 2,
                    "exercises": [{"exercise_id": exercise_id, "target_reps": 12, **entry}],
                }
            }
        ],
    }
    response = client.post("/workouts", json=body)
    assert response.status_code == 201, response.json()
    return response.json()


def test_a_workout_sets_the_band(client: TestClient) -> None:
    kinds = bands(client)
    mini, power = kind(kinds, "Mini loops"), kind(kinds, "Power bands")
    walk = exercise(client, "Monster walk", mini["id"])

    plan = workout_with(client, walk["id"], target_band_id=band(mini, "green"))
    entry = plan["blocks"][0]["block"]["exercises"][0]
    assert entry["tracks_band"] is True  # from the exercise
    assert entry["band_kind_id"] == mini["id"]
    assert entry["target_band_id"] == band(mini, "green")

    # A band from another set is refused.
    response = client.post(
        "/workouts",
        json={
            "name": "Wrong band",
            "blocks": [
                {
                    "block": {
                        "name": "Strength",
                        "flow": "circuit",
                        "rounds": 1,
                        "exercises": [
                            {"exercise_id": walk["id"], "target_band_id": band(power, "red")}
                        ],
                    }
                }
            ],
        },
    )
    assert response.status_code == 422

    template = client.get(f"/workouts/{plan['id']}/session-template").json()
    ready = template["blocks"][0]["exercises"][0]
    assert (ready["tracks_band"], ready["band_kind_id"], ready["target_band_id"]) == (
        True,
        mini["id"],
        band(mini, "green"),
    )
    assert ready["last"] is None

    # After logging blue, last time says so.
    log(client, walk["id"], mini["id"], [("blue", 12)], mini)
    template = client.get(f"/workouts/{plan['id']}/session-template").json()
    assert template["blocks"][0]["exercises"][0]["last"]["band_id"] == band(mini, "blue")


def log(
    client: TestClient,
    exercise_id: str,
    kind_id: str,
    sets: list[tuple[str, int]],
    k: dict[str, Any],
    day: int = 0,
) -> str:
    started = DAY1 + timedelta(days=day)
    session_id = new_id()
    body = {
        "name": "PT + Legs",
        "status": "completed",
        "started_at": started.isoformat(),
        "blocks": [
            {
                "id": new_id(),
                "position": 0,
                "name": "Strength",
                "flow": "circuit",
                "rounds": len(sets),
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
                        "tracks_band": True,
                        "band_kind_id": kind_id,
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
                                "reps": reps,
                                "band_id": band(k, colour),
                            }
                            for n, (colour, reps) in enumerate(sets)
                        ],
                    }
                ],
            }
        ],
    }
    response = client.put(f"/sessions/{session_id}", json=body)
    assert response.status_code == 200, response.json()
    return session_id


def test_sets_log_their_band(client: TestClient) -> None:
    mini = kind(bands(client), "Mini loops")
    walk = exercise(client, "Monster walk", mini["id"])
    session_id = log(client, walk["id"], mini["id"], [("green", 12), ("blue", 10)], mini)
    sets = client.get(f"/sessions/{session_id}").json()["blocks"][0]["exercises"][0]["sets"]
    assert [s["band_id"] for s in sets] == [band(mini, "green"), band(mini, "blue")]


def test_someone_elses_band_cant_be_logged(client: TestClient, db: DbSession) -> None:
    mini = kind(bands(client), "Mini loops")
    walk = exercise(client, "Monster walk", mini["id"])
    from deadbug_api.models import Band, BandKind

    other = user(db, "someone-else")
    their_kind = BandKind(id=uuid.uuid4(), user_id=other.id, name="Theirs", position=0)
    db.add(their_kind)
    db.flush()
    their_band = Band(id=uuid.uuid4(), user_id=other.id, kind_id=their_kind.id, colour="red")
    their_band.position = 0
    db.add(their_band)
    db.flush()
    theirs = {"bands": [{"id": str(their_band.id), "colour": "red"}]}
    try:
        log(client, walk["id"], mini["id"], [("red", 12)], theirs)
    except AssertionError as exc:
        assert "Unknown band" in str(exc)
    else:
        raise AssertionError("someone else's band was accepted")


def test_progress_by_band_then_reps(client: TestClient) -> None:
    mini = kind(bands(client), "Mini loops")
    walk = exercise(client, "Monster walk", mini["id"])
    log(client, walk["id"], mini["id"], [("green", 15), ("green", 12)], mini, day=0)
    log(client, walk["id"], mini["id"], [("green", 10), ("blue", 8)], mini, day=1)
    log(client, walk["id"], mini["id"], [("blue", 12)], mini, day=2)

    progress = client.get(f"/progress/{walk['id']}").json()
    assert progress["measure"] == "band"
    assert progress["band_assists"] is False
    points = [(p["value"], p["band_id"], p["reps"]) for p in progress["points"]]
    assert points == [
        (2, band(mini, "green"), 15),  # most reps on the heaviest band
        (3, band(mini, "blue"), 8),  # a heavier band beats more reps
        (3, band(mini, "blue"), 12),
    ]
    listed = next(p for p in client.get("/progress").json() if p["exercise_id"] == walk["id"])
    assert [p["value"] for p in listed["points"]] == [2, 3, 3]


def test_progress_with_an_assisting_band(client: TestClient) -> None:
    power = kind(bands(client), "Power bands")
    pullup = exercise(client, "Band-assisted pull-up", power["id"], band_assists=True)
    log(client, pullup["id"], power["id"], [("purple", 5), ("black", 3)], power)

    progress = client.get(f"/progress/{pullup['id']}").json()
    assert progress["band_assists"] is True
    [point] = progress["points"]
    assert (point["band_id"], point["reps"]) == (band(power, "black"), 3)  # less help is better
