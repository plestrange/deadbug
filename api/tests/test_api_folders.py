"""Folders: grouping workouts and blocks in their lists."""

from typing import Any

from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Block, Workout
from tests import test_api_workouts
from tests.factories import user
from tests.test_api_workouts import as_input, create, stretching

# The same exercises the workout tests build plans from.
ex = test_api_workouts.ex


def folder(client: TestClient, name: str) -> dict[str, Any]:
    response = client.post("/folders", json={"name": name})
    assert response.status_code == 201, response.json()
    return response.json()


def test_create_list_and_names_are_unique(client: TestClient, ex: dict[str, str]) -> None:
    pt = folder(client, "  PT  ")
    assert pt["name"] == "PT"
    assert client.post("/folders", json={"name": "pt"}).status_code == 409
    assert client.post("/folders", json={"name": "  "}).status_code == 422
    strength = folder(client, "Strength")
    assert [f["name"] for f in client.get("/folders").json()] == ["PT", "Strength"]
    assert client.patch(f"/folders/{strength['id']}", json={"name": "PT"}).status_code == 409


def test_save_a_workout_into_a_folder_and_it_stays_there(
    client: TestClient, ex: dict[str, str]
) -> None:
    pt = folder(client, "PT")
    response = client.post(
        "/workouts",
        json={"name": "PT routine", "folder_id": pt["id"], "blocks": [{"block": stretching(ex)}]},
    )
    workout = response.json()
    assert workout["folder"] == {"id": pt["id"], "name": "PT"}
    assert client.get("/workouts").json()[0]["folder"]["name"] == "PT"

    # Saving without a folder_id keeps it; a renamed folder shows its new name.
    client.patch(f"/folders/{pt['id']}", json={"name": "Physio"})
    body = as_input(workout)
    body["notes"] = "Daily"
    saved = client.put(f"/workouts/{workout['id']}", json=body).json()
    assert saved["id"] != workout["id"]
    assert saved["folder"] == {"id": pt["id"], "name": "Physio"}


def test_moving_is_not_a_new_version(client: TestClient, db: DbSession, ex: dict[str, str]) -> None:
    workout = create(client, "PT routine", stretching(ex))
    block_id = workout["blocks"][0]["block"]["id"]
    pt = folder(client, "PT")
    before = (
        db.scalar(select(func.count()).select_from(Workout)),
        db.scalar(select(func.count()).select_from(Block)),
    )

    moved = client.put(f"/workouts/{workout['id']}/folder", json={"folder_id": pt["id"]}).json()
    assert moved["id"] == workout["id"]
    assert moved["folder"]["name"] == "PT"
    block = client.put(f"/blocks/{block_id}/folder", json={"folder_id": pt["id"]}).json()
    assert block["id"] == block_id
    assert block["folder"]["name"] == "PT"
    assert client.get("/blocks").json()[0]["folder"]["name"] == "PT"
    after = (
        db.scalar(select(func.count()).select_from(Workout)),
        db.scalar(select(func.count()).select_from(Block)),
    )
    assert after == before


def test_a_folder_change_in_the_editor_with_nothing_else_changed(
    client: TestClient, ex: dict[str, str]
) -> None:
    workout = create(client, "PT routine", stretching(ex))
    block = workout["blocks"][0]["block"]
    knee = folder(client, "Knee")
    body = {k: v for k, v in block.items() if k not in {"used_in", "is_current"}}
    body["exercises"] = [
        {k: v for k, v in e.items() if k not in {"id", "exercise_name"}} for e in block["exercises"]
    ]
    saved = client.put(f"/blocks/{block['id']}", json={**body, "folder_id": knee["id"]}).json()
    assert saved["id"] == block["id"]  # same version
    assert saved["folder"]["name"] == "Knee"


def test_a_changed_block_keeps_its_folder(client: TestClient, ex: dict[str, str]) -> None:
    workout = create(client, "PT routine", stretching(ex))
    block_id = workout["blocks"][0]["block"]["id"]
    pt = folder(client, "PT")
    client.put(f"/blocks/{block_id}/folder", json={"folder_id": pt["id"]})
    changed = client.put(f"/blocks/{block_id}", json=stretching(ex, reps=12)).json()
    assert changed["id"] != block_id
    assert changed["folder"]["name"] == "PT"


def test_deleting_a_folder_keeps_whats_in_it(client: TestClient, ex: dict[str, str]) -> None:
    pt = folder(client, "PT")
    workout = client.post(
        "/workouts", json={"name": "PT routine", "folder_id": pt["id"], "blocks": []}
    ).json()
    assert client.delete(f"/folders/{pt['id']}").status_code == 204
    assert client.get("/folders").json() == []
    assert client.get(f"/workouts/{workout['id']}").json()["folder"] is None
    assert client.delete(f"/folders/{pt['id']}").status_code == 404


def test_empty_folders_go_away(client: TestClient, ex: dict[str, str]) -> None:
    pt = folder(client, "PT")
    workout = client.post(
        "/workouts", json={"name": "PT routine", "folder_id": pt["id"], "blocks": []}
    ).json()
    client.put(f"/workouts/{workout['id']}/folder", json={"folder_id": None})
    assert client.get("/folders").json() == []


def test_someone_elses_folder_is_refused(
    client: TestClient, db: DbSession, ex: dict[str, str]
) -> None:
    from deadbug_api.models import Folder

    other = user(db, "someone-else")
    theirs = Folder(user_id=other.id, name="Theirs")
    db.add(theirs)
    db.flush()
    workout = create(client, "PT routine", stretching(ex))
    response = client.put(f"/workouts/{workout['id']}/folder", json={"folder_id": str(theirs.id)})
    assert response.status_code == 422
    assert client.patch(f"/folders/{theirs.id}", json={"name": "Mine"}).status_code == 404


def test_a_new_folder_survives_other_saves(client: TestClient, ex: dict[str, str]) -> None:
    knee = folder(client, "Knee")
    create(client, "PT routine", stretching(ex))  # something else saved meanwhile
    response = client.post(
        "/workouts", json={"name": "Knee", "folder_id": knee["id"], "blocks": []}
    )
    assert response.status_code == 201
    assert [f["name"] for f in client.get("/folders").json()] == ["Knee"]
