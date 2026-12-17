import uuid

from fastapi.testclient import TestClient
from sqlalchemy import func
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Block
from tests.factories import builtin_exercise, custom_exercise, user


def test_requests_without_the_key_are_rejected(client: TestClient) -> None:
    assert client.get("/exercises", headers={"X-API-Key": "wrong"}).status_code == 401


def test_list_shows_builtins_and_own_exercises(client: TestClient, db: DbSession) -> None:
    builtin_exercise(db, "Dead bug")
    client.post("/exercises", json={"name": "Bird dog"})

    names = [(e["name"], e["custom"]) for e in client.get("/exercises").json()]
    assert names == [("Bird dog", True), ("Dead bug", False)]


def test_search_ignores_case_punctuation_and_plurals(client: TestClient, db: DbSession) -> None:
    builtin_exercise(db, "Dead bug")
    client.post("/exercises", json={"name": "Bird dog"})

    for search in ("bird", "BIRD-DOGS", "d dog"):
        found = [e["name"] for e in client.get("/exercises", params={"search": search}).json()]
        assert found == ["Bird dog"], search
    assert client.get("/exercises", params={"search": "100%"}).json() == []


def test_create_uses_the_device_id(client: TestClient) -> None:
    device_id = str(uuid.uuid4())
    created = client.post("/exercises", json={"id": device_id, "name": "Clamshell"})
    assert created.status_code == 201
    assert created.json()["id"] == device_id


def test_names_are_tidied(client: TestClient) -> None:
    created = client.post("/exercises", json={"name": "dumbbell flyes"}).json()
    assert created["name"] == "Dumbbell fly"
    renamed = client.patch(f"/exercises/{created['id']}", json={"name": "SINGLE ARM ROWS"})
    assert renamed.json()["name"] == "Single-arm row"
    # Checked as it'll be saved: "Single-arm row" is taken.
    assert client.post("/exercises", json={"name": "single arm rows"}).status_code == 409


def test_duplicate_name_is_rejected_with_the_existing_exercise(client: TestClient) -> None:
    first = client.post("/exercises", json={"name": "Bird dog"}).json()
    clash = client.post("/exercises", json={"name": "bird-dogs"})
    assert clash.status_code == 409
    assert clash.json()["detail"] == {
        "message": "You already have Bird dog",
        "existing_id": first["id"],
    }


def test_rename_to_own_name_variant_is_allowed(client: TestClient) -> None:
    ex = client.post("/exercises", json={"name": "Bird dog"}).json()
    renamed = client.patch(f"/exercises/{ex['id']}", json={"name": "Bird-dog"})
    assert renamed.status_code == 200
    assert renamed.json()["name"] == "Bird-dog"


def test_builtin_exercises_are_read_only(client: TestClient, db: DbSession) -> None:
    dead_bug = builtin_exercise(db, "Dead bug")
    assert client.patch(f"/exercises/{dead_bug.id}", json={"name": "X"}).status_code == 403
    assert client.delete(f"/exercises/{dead_bug.id}").status_code == 403


def test_duplicate_makes_an_editable_copy(client: TestClient, db: DbSession) -> None:
    dead_bug = builtin_exercise(db, "Dead bug")
    copy = client.post(f"/exercises/{dead_bug.id}/duplicate", json={}).json()
    assert (copy["name"], copy["custom"], copy["based_on_exercise_id"]) == (
        "Dead bug",
        True,
        str(dead_bug.id),
    )
    edited = client.patch(f"/exercises/{copy['id']}", json={"default_sides": "alternating"})
    assert edited.json()["default_sides"] == "alternating"


def test_duplicate_your_own_exercise_picks_a_free_name(client: TestClient) -> None:
    mine = client.post(
        "/exercises", json={"name": "Dead bug", "instructions": "Press the low back down"}
    ).json()
    first = client.post(f"/exercises/{mine['id']}/duplicate", json={})
    assert first.status_code == 201
    second = client.post(f"/exercises/{mine['id']}/duplicate", json={}).json()
    assert (first.json()["name"], second["name"]) == ("Dead bug (copy)", "Dead bug (copy 2)")
    assert first.json()["instructions"] == "Press the low back down"
    assert first.json()["based_on_exercise_id"] == mine["id"]


def test_duplicate_with_a_taken_name_is_rejected(client: TestClient) -> None:
    mine = client.post("/exercises", json={"name": "Dead bug"}).json()
    clash = client.post(f"/exercises/{mine['id']}/duplicate", json={"name": "Dead bugs"})
    assert clash.status_code == 409


def test_deleted_exercise_disappears_and_frees_its_name(client: TestClient) -> None:
    ex = client.post("/exercises", json={"name": "Bird dog"}).json()
    assert client.delete(f"/exercises/{ex['id']}").status_code == 204
    assert client.get(f"/exercises/{ex['id']}").status_code == 404
    assert client.post("/exercises", json={"name": "Bird dog"}).status_code == 201


def test_note_on_a_builtin_exercise(client: TestClient, db: DbSession) -> None:
    dead_bug = builtin_exercise(db, "Dead bug")
    url = f"/exercises/{dead_bug.id}/note"
    assert client.put(url, json={"note": "Slow, low back flat"}).json()["note"] == (
        "Slow, low back flat"
    )
    assert client.put(url, json={"note": "Exhale fully"}).json()["note"] == "Exhale fully"
    assert client.delete(url).status_code == 204
    assert client.get(f"/exercises/{dead_bug.id}").json()["note"] is None


def test_name_without_letters_is_rejected(client: TestClient) -> None:
    assert client.post("/exercises", json={"name": "---"}).status_code == 422


def test_other_users_exercises_are_invisible(client: TestClient, db: DbSession) -> None:
    theirs = custom_exercise(db, user(db, "someone-else"), "Secret move")
    assert client.get(f"/exercises/{theirs.id}").status_code == 404
    assert client.get("/exercises").json() == []


def test_overlong_text_is_refused(client: TestClient) -> None:
    assert client.post("/exercises", json={"name": "x" * 201}).status_code == 422
    assert client.post("/exercises", json={"name": "x" * 200}).status_code == 201
    too_long = {"name": "Clamshell", "instructions": "x" * 20_001}
    assert client.post("/exercises", json=too_long).status_code == 422


def test_an_exercise_in_a_block_cant_be_deleted(client: TestClient, db: DbSession) -> None:
    ex = client.post("/exercises", json={"name": "Bird dog"}).json()
    block = {"flow": "circuit", "exercises": [{"exercise_id": ex["id"]}]}
    client.post("/blocks", json={"name": "Core", **block})
    old = client.post("/blocks", json={"name": "Old core", **block}).json()
    archived = db.get(Block, uuid.UUID(old["id"]))
    assert archived is not None
    archived.archived_at = func.now()
    db.commit()

    refused = client.delete(f"/exercises/{ex['id']}")
    assert refused.status_code == 409
    assert refused.json()["detail"] == (
        "Bird dog is in Core, Old core (archived). Take it out of those blocks first."
    )
    assert client.get(f"/exercises/{ex['id']}").status_code == 200


def test_an_exercise_only_in_old_block_versions_can_be_deleted(client: TestClient) -> None:
    bird_dog = client.post("/exercises", json={"name": "Bird dog"}).json()
    plank = client.post("/exercises", json={"name": "Side plank"}).json()
    block = client.post(
        "/blocks",
        json={"name": "Core", "flow": "circuit", "exercises": [{"exercise_id": bird_dog["id"]}]},
    ).json()
    # The block now uses another exercise; the old version keeps Bird dog for history.
    changed = client.put(
        f"/blocks/{block['id']}",
        json={"name": "Core", "flow": "circuit", "exercises": [{"exercise_id": plank["id"]}]},
    )
    assert changed.status_code == 200, changed.json()
    assert client.delete(f"/exercises/{bird_dog['id']}").status_code == 204
