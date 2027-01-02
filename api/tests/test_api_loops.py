"""Running loops: routes you repeat. Every route here is made up, near latitude 0."""

import threading
import uuid
from collections.abc import Iterator
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import Engine, text
from sqlalchemy.orm import Session, sessionmaker

from deadbug_api.config import settings
from deadbug_api.deps import get_db
from deadbug_api.main import app
from deadbug_api.models import Loop

POINTS = [[0, 0], [0, 0.01], [0.01, 0.01], [0, 0]]


def loop(**changes: Any) -> dict[str, Any]:
    return {
        "id": str(uuid.uuid4()),
        "name": "Park loop",
        "distance_m": 4440.0,
        "points": POINTS,
    } | changes


def add(client: TestClient, **changes: Any) -> dict[str, Any]:
    made = client.post("/loops", json=loop(**changes))
    assert made.status_code == 201, made.json()
    return made.json()


def names(client: TestClient) -> list[str]:
    return [found["name"] for found in client.get("/loops").json()]


def test_add_and_list(client: TestClient) -> None:
    body = loop()
    made = client.post("/loops", json=body)
    assert made.status_code == 201
    assert made.json() == body
    assert client.get("/loops").json() == [body]


def test_sorted_by_name_ignoring_case(client: TestClient) -> None:
    for name in ("b", "A", "c"):
        add(client, name=name)
    assert names(client) == ["A", "b", "c"]


def test_the_name_is_trimmed(client: TestClient) -> None:
    assert add(client, name="  Park loop ")["name"] == "Park loop"


def test_sending_the_same_id_again_adds_nothing(client: TestClient) -> None:
    first = add(client)
    again = client.post("/loops", json=loop(id=first["id"], name="Other", distance_m=1.0))
    assert (again.status_code, again.json()) == (201, first)
    assert client.get("/loops").json() == [first]


def test_name_taken(client: TestClient) -> None:
    add(client)
    other = add(client, name="River loop")
    taken = (409, {"detail": "You already have a loop called “Park loop”"})
    posted = client.post("/loops", json=loop(name=" park LOOP "))
    assert (posted.status_code, posted.json()) == taken
    renamed = client.patch(f"/loops/{other['id']}", json={"name": "PARK loop"})
    assert (renamed.status_code, renamed.json()) == taken
    assert names(client) == ["Park loop", "River loop"]


def test_someone_else_can_use_the_same_name(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    add(client)
    monkeypatch.setattr(settings, "dev_user_id", "someone-else")
    add(client)
    assert names(client) == ["Park loop"]


def test_a_removed_loops_name_can_be_used_again(client: TestClient) -> None:
    first = add(client)
    assert client.delete(f"/loops/{first['id']}").status_code == 204
    second = add(client)
    assert client.get("/loops").json() == [second]


def test_a_removed_loops_id_cant_be_sent_again(client: TestClient) -> None:
    first = add(client)
    client.delete(f"/loops/{first['id']}")
    assert client.post("/loops", json=first).status_code == 404
    assert client.get("/loops").json() == []


def test_rename_and_correct_the_distance(client: TestClient) -> None:
    made = add(client)
    url = f"/loops/{made['id']}"
    renamed = client.patch(url, json={"name": " PARK loop "})  # its own name, in another case
    assert (renamed.status_code, renamed.json()) == (200, made | {"name": "PARK loop"})
    corrected = client.patch(url, json={"distance_m": 4500.5})
    assert corrected.json() == made | {"name": "PARK loop", "distance_m": 4500.5}
    assert client.get("/loops").json() == [corrected.json()]


def test_points_cant_be_changed(client: TestClient) -> None:
    made = add(client)
    changed = client.patch(f"/loops/{made['id']}", json={"points": [[0, 0], [0, 0.02]]})
    assert changed.status_code == 422
    assert client.get("/loops").json() == [made]


@pytest.mark.parametrize("change", [{"name": None}, {"distance_m": None}, {"name": " "}])
def test_a_change_to_nothing_is_refused(client: TestClient, change: dict[str, Any]) -> None:
    made = add(client)
    assert client.patch(f"/loops/{made['id']}", json=change).status_code == 422
    assert client.get("/loops").json() == [made]


@pytest.mark.parametrize(
    "change",
    [
        {"name": "  "},
        {"name": "x" * 201},
        {"distance_m": 0},
        {"distance_m": 1_000_001},
        {"points": [[0, 0]]},
        {"points": [[0, 0]] * 5_001},
        {"points": [[0, 0], [91, 0]]},
        {"points": [[0, 0], [0, 181]]},
        {"points": [[0, 0], [0, 0.01, 12]]},
    ],
    ids=[
        "blank name",
        "long name",
        "no distance",
        "distance too long",
        "one point",
        "too many points",
        "latitude",
        "longitude",
        "three numbers",
    ],
)
def test_refused(client: TestClient, change: dict[str, Any]) -> None:
    assert client.post("/loops", json=loop(**change)).status_code == 422
    assert client.get("/loops").json() == []


def test_the_most_points_allowed(client: TestClient) -> None:
    assert len(add(client, points=[[0, 0], [0, 0.01]] * 2_500)["points"]) == 5_000


def test_remove(client: TestClient, db: Session) -> None:
    made = add(client)
    assert client.delete(f"/loops/{made['id']}").status_code == 204
    assert client.get("/loops").json() == []
    row = db.get_one(Loop, uuid.UUID(made["id"]))
    db.refresh(row)
    assert row.deleted_at is not None
    assert row.points == POINTS
    assert client.delete(f"/loops/{made['id']}").status_code == 404


USER = "loops-at-once-user"


@pytest.fixture
def committing(engine: Engine, monkeypatch: pytest.MonkeyPatch) -> Iterator[TestClient]:
    """An API client whose requests commit, so two can overlap, signed in as [USER]."""
    sessions = sessionmaker(bind=engine, expire_on_commit=False)  # as SessionLocal is

    def real_db() -> Iterator[Session]:
        with sessions() as db:
            yield db

    monkeypatch.setattr(settings, "dev_api_key", "test-key")
    monkeypatch.setattr(settings, "dev_user_id", USER)
    app.dependency_overrides[get_db] = real_db
    try:
        yield TestClient(app, headers={"X-API-Key": "test-key"})
    finally:
        app.dependency_overrides.clear()
        with engine.begin() as conn:
            conn.execute(text("DELETE FROM loops WHERE user_id = :u"), {"u": USER})
            conn.execute(text("DELETE FROM users WHERE id = :u"), {"u": USER})


@pytest.mark.parametrize("same_id", [True, False])
def test_the_same_loop_sent_twice_at_once(committing: TestClient, same_id: bool) -> None:
    """One is added. The same id twice is a retry (201); two ids with one name clash (409)."""
    committing.get("/me")
    first = loop()
    bodies = [first, first if same_id else loop()] * 4
    start = threading.Barrier(len(bodies))
    results: list[int] = []

    def send(body: dict[str, Any]) -> None:
        start.wait()
        results.append(committing.post("/loops", json=body).status_code)

    threads = [threading.Thread(target=send, args=(body,)) for body in bodies]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(timeout=30)
    assert sorted(results) == ([201] * 8 if same_id else [201] * 4 + [409] * 4)
    assert names(committing) == ["Park loop"]
