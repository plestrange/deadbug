"""Workout and block saving: versions, shared blocks and stale saves."""

import uuid
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event, func, select
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Block, Workout
from deadbug_api.models.enums import Sides
from tests.factories import builtin_exercise, custom_exercise, user


@pytest.fixture
def ex(db: DbSession) -> dict[str, str]:
    """A few exercises to build plans from."""
    dead_bug = builtin_exercise(db, "Dead bug", ref="Dead_Bug")
    dead_bug.default_sides = Sides.alternating
    dead_bug.tracks_reps = True
    plank = builtin_exercise(db, "Plank", ref="Plank")
    plank.tracks_duration = True
    db.flush()
    return {"dead_bug": str(dead_bug.id), "plank": str(plank.id)}


def stretching(ex: dict[str, str], reps: int = 10, **block: Any) -> dict[str, Any]:
    return {
        "name": "Static stretching",
        "flow": "circuit",
        "rounds": 2,
        "exercises": [
            {"exercise_id": ex["dead_bug"], "target_reps": reps},
            {"exercise_id": ex["plank"], "target_duration_s": 30},
        ],
        **block,
    }


def core(ex: dict[str, str]) -> dict[str, Any]:
    return {
        "name": "Core",
        "flow": "straight_sets",
        "rounds": 3,
        "exercises": [{"exercise_id": ex["plank"], "target_duration_s": 45}],
    }


def as_input(workout: dict[str, Any]) -> dict[str, Any]:
    """Turn a GET response back into a save body, as the editor would."""
    return {
        "name": workout["name"],
        "notes": workout["notes"],
        "blocks": [
            {
                "rounds_override": p["rounds_override"],
                "rest_after_block_s_override": p["rest_after_block_s_override"],
                "block": {
                    **{k: v for k, v in p["block"].items() if k not in {"used_in", "is_current"}},
                    "exercises": [
                        {k: v for k, v in e.items() if k not in {"id", "exercise_name"}}
                        for e in p["block"]["exercises"]
                    ],
                },
            }
            for p in workout["blocks"]
        ],
    }


def create(client: TestClient, name: str, *blocks: dict[str, Any]) -> dict[str, Any]:
    response = client.post(
        "/workouts", json={"name": name, "blocks": [{"block": b} for b in blocks]}
    )
    assert response.status_code == 201, response.json()
    return response.json()


def versions(db: DbSession, model: type) -> int:
    return db.execute(select(func.count()).select_from(model)).scalar_one()


# Creating and reading


def test_create_returns_the_whole_plan(client: TestClient, ex: dict[str, str]) -> None:
    device_id = str(uuid.uuid4())
    response = client.post(
        "/workouts",
        json={
            "id": device_id,
            "name": "PT routine",
            "blocks": [{"block": stretching(ex)}, {"block": core(ex), "rounds_override": 1}],
        },
    )
    w = response.json()
    assert w["id"] == device_id
    assert [p["block"]["name"] for p in w["blocks"]] == ["Static stretching", "Core"]
    assert w["blocks"][1]["rounds_override"] == 1
    dead_bug, plank = w["blocks"][0]["block"]["exercises"]
    # Left-out tracks_* and sides are copied from the exercise.
    assert (dead_bug["exercise_name"], dead_bug["sides"], dead_bug["tracks_reps"]) == (
        "Dead bug",
        "alternating",
        True,
    )
    assert (plank["tracks_duration"], plank["target_duration_s"]) == (True, 30)


def test_list_shows_current_versions_only(client: TestClient, ex: dict[str, str]) -> None:
    w = create(client, "PT routine", stretching(ex))
    client.put(f"/workouts/{w['id']}", json=as_input(w))
    assert [x["name"] for x in client.get("/workouts").json()] == ["PT routine"]


def test_unknown_exercise_is_rejected(client: TestClient, db: DbSession) -> None:
    theirs = custom_exercise(db, user(db, "someone-else"), "Secret move")
    block = {"name": "B", "flow": "circuit", "exercises": [{"exercise_id": str(theirs.id)}]}
    response = client.post("/workouts", json={"name": "W", "blocks": [{"block": block}]})
    assert response.status_code == 422


def test_rep_range_must_be_in_order(client: TestClient, ex: dict[str, str]) -> None:
    block = stretching(ex)
    block["exercises"][0].update(target_reps=15, target_reps_max=10)
    response = client.post("/workouts", json={"name": "W", "blocks": [{"block": block}]})
    assert response.status_code == 422


# Versions


def test_save_makes_a_new_version_and_keeps_the_old(client: TestClient, ex: dict[str, str]) -> None:
    v1 = create(client, "PT routine", stretching(ex))
    body = as_input(v1) | {"name": "PT routine (morning)"}
    v2 = client.put(f"/workouts/{v1['id']}", json=body).json()

    assert v2["id"] != v1["id"]
    assert v2["is_current"]
    old = client.get(f"/workouts/{v1['id']}").json()
    assert (old["name"], old["is_current"], old["superseded_by"]) == (
        "PT routine",
        False,
        v2["id"],
    )


def test_unchanged_block_keeps_its_version(client: TestClient, ex: dict[str, str]) -> None:
    v1 = create(client, "PT routine", stretching(ex))
    v2 = client.put(f"/workouts/{v1['id']}", json=as_input(v1) | {"notes": "x"}).json()
    assert v2["blocks"][0]["block"]["id"] == v1["blocks"][0]["block"]["id"]


def test_saving_an_old_version_is_rejected(client: TestClient, ex: dict[str, str]) -> None:
    v1 = create(client, "PT routine", stretching(ex))
    client.put(f"/workouts/{v1['id']}", json=as_input(v1))
    stale = client.put(f"/workouts/{v1['id']}", json=as_input(v1) | {"name": "Lost edit"})
    assert stale.status_code == 409
    assert "changed since you opened it" in stale.json()["detail"]["message"]
    assert stale.json()["detail"]["code"] == "stale_version"
    assert [w["name"] for w in client.get("/workouts").json()] == ["PT routine"]


# Shared blocks


def test_editing_a_shared_block_updates_every_workout_using_it(
    client: TestClient, db: DbSession, ex: dict[str, str]
) -> None:
    pt = create(client, "PT routine", stretching(ex), core(ex))
    shared = pt["blocks"][0]["block"]
    travel = client.post(
        "/workouts",
        json={"name": "Travel routine", "blocks": [{"block": as_input(pt)["blocks"][0]["block"]}]},
    ).json()
    assert travel["blocks"][0]["block"]["id"] == shared["id"]  # same block, pinned
    assert {w["name"] for w in travel["blocks"][0]["block"]["used_in"]} == {
        "PT routine",
        "Travel routine",
    }

    # Edit the shared block inside PT routine: 10 reps -> 12.
    body = as_input(pt)
    body["blocks"][0]["block"]["exercises"][0]["target_reps"] = 12
    pt2 = client.put(f"/workouts/{pt['id']}", json=body).json()

    new_block = pt2["blocks"][0]["block"]
    assert new_block["id"] != shared["id"]
    assert new_block["exercises"][0]["target_reps"] == 12
    assert pt2["blocks"][1]["block"]["id"] == pt["blocks"][1]["block"]["id"]  # Core untouched

    # Travel routine got a new version pinned to the new block, automatically.
    current = {w["name"]: w["id"] for w in client.get("/workouts").json()}
    travel2 = client.get(f"/workouts/{current['Travel routine']}").json()
    assert travel2["id"] != travel["id"]
    assert travel2["blocks"][0]["block"]["id"] == new_block["id"]
    assert client.get(f"/blocks/{shared['id']}").json()["is_current"] is False
    # 2 workouts x 2 versions; Static stretching v1 + v2, Core.
    assert (versions(db, Workout), versions(db, Block)) == (4, 3)


def test_the_two_tabs_case_loses_nothing(client: TestClient, ex: dict[str, str]) -> None:
    """Tab 1 has PT routine open. Tab 2 edits its block. Tab 1's save is rejected."""
    pt = create(client, "PT routine", stretching(ex))
    block_id = pt["blocks"][0]["block"]["id"]

    tab2 = client.put(f"/blocks/{block_id}", json=stretching(ex, reps=15))
    assert tab2.status_code == 200

    tab1 = client.put(f"/workouts/{pt['id']}", json=as_input(pt) | {"name": "Renamed"})
    assert tab1.status_code == 409
    assert tab1.json()["detail"]["code"] == "stale_version"
    latest = client.get(f"/workouts/{client.get('/workouts').json()[0]['id']}").json()
    assert latest["name"] == "PT routine"
    assert latest["blocks"][0]["block"]["exercises"][0]["target_reps"] == 15  # tab 2's edit


def test_block_edit_also_updates_archived_workouts(client: TestClient, ex: dict[str, str]) -> None:
    pt = create(client, "PT routine", stretching(ex))
    client.post(f"/workouts/{pt['id']}/archive")
    block_id = pt["blocks"][0]["block"]["id"]
    new_block = client.put(f"/blocks/{block_id}", json=stretching(ex, reps=12)).json()

    archived = client.get("/workouts", params={"include_archived": True}).json()
    assert archived[0]["archived_at"] is not None
    latest = client.get(f"/workouts/{archived[0]['id']}").json()
    assert latest["blocks"][0]["block"]["id"] == new_block["id"]


def test_fork_leaves_other_workouts_alone(client: TestClient, ex: dict[str, str]) -> None:
    pt = create(client, "PT routine", stretching(ex))
    shared = as_input(pt)["blocks"][0]["block"]
    travel = client.post(
        "/workouts", json={"name": "Travel routine", "blocks": [{"block": shared}]}
    ).json()

    body = as_input(travel)
    body["blocks"][0]["block"] |= {"fork": True, "name": "Hotel stretching", "rounds": 1}
    travel2 = client.put(f"/workouts/{travel['id']}", json=body).json()

    forked = travel2["blocks"][0]["block"]
    assert (forked["name"], forked["based_on_block_id"]) == ("Hotel stretching", shared["id"])
    pt_now = client.get(f"/workouts/{pt['id']}").json()
    assert pt_now["is_current"]  # PT routine wasn't touched
    assert pt_now["blocks"][0]["block"]["id"] == shared["id"]


def test_same_block_twice_with_different_contents_is_rejected(
    client: TestClient, ex: dict[str, str]
) -> None:
    pt = create(client, "PT routine", stretching(ex))
    body = as_input(pt)
    twice = body["blocks"][0] | {"block": body["blocks"][0]["block"] | {"rounds": 5}}
    body["blocks"].append(twice)
    assert client.put(f"/workouts/{pt['id']}", json=body).status_code == 422


def test_same_block_twice_unchanged_is_fine(client: TestClient, ex: dict[str, str]) -> None:
    pt = create(client, "PT routine", stretching(ex))
    body = as_input(pt)
    body["blocks"].append(body["blocks"][0])  # e.g. the same stretches at the start and end
    saved = client.put(f"/workouts/{pt['id']}", json=body).json()
    assert len({p["block"]["id"] for p in saved["blocks"]}) == 1


def test_placing_an_old_block_version_is_rejected(client: TestClient, ex: dict[str, str]) -> None:
    pt = create(client, "PT routine", stretching(ex))
    old_block = as_input(pt)["blocks"][0]["block"]
    client.put(f"/blocks/{old_block['id']}", json=stretching(ex, reps=12))
    response = client.post("/workouts", json={"name": "New", "blocks": [{"block": old_block}]})
    assert response.status_code == 409


# Archive and delete


def test_archive_unarchive_and_delete(client: TestClient, ex: dict[str, str]) -> None:
    pt = create(client, "PT routine", stretching(ex))
    client.post(f"/workouts/{pt['id']}/archive")
    assert client.get("/workouts").json() == []
    client.post(f"/workouts/{pt['id']}/unarchive")
    assert len(client.get("/workouts").json()) == 1
    assert client.delete(f"/workouts/{pt['id']}").status_code == 204
    assert client.get("/workouts", params={"include_archived": True}).json() == []


def test_blocks_list_takes_the_same_queries_however_many_blocks(
    client: TestClient, db: DbSession, ex: dict[str, str]
) -> None:
    def queries() -> int:
        statements: list[str] = []

        def note(*args: Any) -> None:
            statements.append(args[2])

        event.listen(db.connection(), "before_cursor_execute", note)
        assert client.get("/blocks").status_code == 200
        event.remove(db.connection(), "before_cursor_execute", note)
        return len(statements)

    create(client, "A", core(ex) | {"name": "Core A"}, stretching(ex) | {"name": "Stretch A"})
    few = queries()
    for name in "BCDEF":
        create(
            client,
            name,
            core(ex) | {"name": f"Core {name}"},
            stretching(ex) | {"name": f"S {name}"},
        )
    assert len(client.get("/blocks").json()) == 12
    assert queries() == few


def test_blocks_list_shows_current_blocks_with_usage(
    client: TestClient, ex: dict[str, str]
) -> None:
    create(client, "PT routine", stretching(ex), core(ex))
    listed = client.get("/blocks").json()
    assert [(b["name"], [w["name"] for w in b["used_in"]]) for b in listed] == [
        ("Core", ["PT routine"]),
        ("Static stretching", ["PT routine"]),
    ]


def test_blocks_list_keeps_each_blocks_own_details(
    client: TestClient, db: DbSession, ex: dict[str, str]
) -> None:
    """Built together, nothing of one block ends up on another."""
    bird_dog = builtin_exercise(db, "Bird dog", ref="Bird_Dog")
    db.flush()
    balance = {
        "name": "Balance",
        "flow": "straight_sets",
        "rounds": 2,
        "exercises": [{"exercise_id": str(bird_dog.id), "target_reps": 8}],
    }
    create(client, "Morning", core(ex))
    create(client, "Evening", balance, stretching(ex))
    knee = client.post("/folders", json={"name": "Knee"}).json()
    by_name = {b["name"]: b for b in client.get("/blocks").json()}
    client.put(f"/blocks/{by_name['Balance']['id']}/folder", json={"folder_id": knee["id"]})
    # Merged since (a merged exercise keeps what it was done with).
    bird_dog.merged_into_id = uuid.UUID(ex["dead_bug"])
    bird_dog.default_resistance = "bodyweight"
    db.flush()

    listed = client.get("/blocks").json()
    assert [
        (
            b["name"],
            [w["name"] for w in b["used_in"]],
            b["folder"] and b["folder"]["name"],
            [e["exercise_name"] for e in b["exercises"]],
        )
        for b in listed
    ] == [
        ("Balance", ["Evening"], "Knee", ["Dead bug"]),
        ("Core", ["Morning"], None, ["Plank"]),
        ("Static stretching", ["Evening"], None, ["Dead bug", "Plank"]),
    ]


def test_delete_a_block_no_workout_uses(client: TestClient, ex: dict[str, str]) -> None:
    spare = client.post("/blocks", json=core(ex)).json()
    assert client.delete(f"/blocks/{spare['id']}").status_code == 204
    assert client.get("/blocks").json() == []
    assert client.get(f"/blocks/{spare['id']}").status_code == 404


def test_a_block_in_a_workout_is_not_deleted(client: TestClient, ex: dict[str, str]) -> None:
    pt = create(client, "PT routine", core(ex))
    create(client, "Old routine", core(ex) | {"id": pt["blocks"][0]["block"]["id"]})
    old = client.get("/workouts").json()[0]
    client.post(f"/workouts/{old['id']}/archive")  # still counts
    block_id = client.get("/blocks").json()[0]["id"]

    r = client.delete(f"/blocks/{block_id}")
    assert r.status_code == 409
    assert r.json()["detail"] == (
        "Core is in Old routine (archived), PT routine. Take it out of those workouts first."
    )
    assert [b["id"] for b in client.get("/blocks").json()] == [block_id]


def test_an_edited_block_points_to_its_next_version(client: TestClient, ex: dict[str, str]) -> None:
    """So an editor holding an old version can find the latest after a 409."""
    v1 = client.post("/blocks", json=core(ex)).json()
    assert v1["superseded_by"] is None
    v2 = client.put(f"/blocks/{v1['id']}", json=core(ex) | {"rounds": 4}).json()
    assert client.get(f"/blocks/{v1['id']}").json()["superseded_by"] == v2["id"]
    assert v2["superseded_by"] is None


def test_deleting_an_old_block_version_is_rejected(client: TestClient, ex: dict[str, str]) -> None:
    v1 = client.post("/blocks", json=core(ex)).json()
    client.put(f"/blocks/{v1['id']}", json=core(ex) | {"rounds": 4})
    assert client.delete(f"/blocks/{v1['id']}").status_code == 409
    stale = client.put(f"/blocks/{v1['id']}", json=core(ex) | {"rounds": 5})
    assert (stale.status_code, stale.json()["detail"]["code"]) == (409, "stale_version")


def test_rejected_save_leaves_nothing_behind(
    client: TestClient, db: DbSession, ex: dict[str, str]
) -> None:
    """The first block's edit is written before the stale second block is found."""
    pt = create(client, "PT routine", stretching(ex))
    library_v1 = client.post("/blocks", json=core(ex)).json()  # in no workout yet
    client.put(f"/blocks/{library_v1['id']}", json=core(ex) | {"rounds": 4})
    before = (versions(db, Workout), versions(db, Block))

    body = as_input(pt)
    body["blocks"][0]["block"]["exercises"][0]["target_reps"] = 12  # a real edit, written
    body["blocks"].append({"block": core(ex) | {"id": library_v1["id"]}})  # then stale
    assert client.put(f"/workouts/{pt['id']}", json=body).status_code == 409

    assert (versions(db, Workout), versions(db, Block)) == before


# Target weights


def weighted(ex: dict[str, str], weight: Any, unit: str | None = "lb") -> dict[str, Any]:
    block = core(ex)
    block["exercises"][0] |= {"target_weight": weight, "target_weight_unit": unit}
    return block


def test_target_weight_comes_back_as_entered(client: TestClient, ex: dict[str, str]) -> None:
    w = create(client, "Lifting", weighted(ex, 45))
    entry = w["blocks"][0]["block"]["exercises"][0]
    assert (entry["target_weight"], entry["target_weight_unit"]) == (45.0, "lb")
    assert entry["target_weight_kg"] == 20.4117


def test_unchanged_weight_keeps_the_block_version(client: TestClient, ex: dict[str, str]) -> None:
    v1 = create(client, "Lifting", weighted(ex, 137.5))
    body = as_input(v1)
    for b in body["blocks"]:
        for e in b["block"]["exercises"]:
            e.pop("target_weight_kg")  # read-only; the editor sends weight + unit
    v2 = client.put(f"/workouts/{v1['id']}", json=body).json()
    assert v2["blocks"][0]["block"]["id"] == v1["blocks"][0]["block"]["id"]


def test_switching_the_unit_is_a_change(client: TestClient, ex: dict[str, str]) -> None:
    v1 = create(client, "Lifting", weighted(ex, 20, "kg"))
    body = as_input(v1)
    body["blocks"][0]["block"]["exercises"][0] |= {"target_weight_unit": "lb"}
    v2 = client.put(f"/workouts/{v1['id']}", json=body).json()
    assert v2["blocks"][0]["block"]["id"] != v1["blocks"][0]["block"]["id"]
    assert v2["blocks"][0]["block"]["exercises"][0]["target_weight"] == 20.0


def test_weight_needs_a_unit_and_at_most_two_decimals(
    client: TestClient, ex: dict[str, str]
) -> None:
    for block in (weighted(ex, 45, None), weighted(ex, 45.125)):
        response = client.post("/workouts", json={"name": "W", "blocks": [{"block": block}]})
        assert response.status_code == 422
