"""The phone's error log, uploaded so it can be read without the phone."""

from typing import Any

from fastapi.testclient import TestClient


def line(id: str = "e1", **kw: Any) -> dict[str, Any]:
    return {
        "id": id,
        "time": "2026-12-08T17:02:11Z",
        "kind": "async",
        "message": "Bad state: no element",
        "route": "/workouts/w1/session",
        "stack": "#0 main (file:///main.dart:1)",
        "count": 1,
        "app_build": "212",
        **kw,
    }


def test_upload_then_read_newest_first(client: TestClient) -> None:
    sent = [
        line("e1"),
        line("e2", kind="opened", message="App opened", time="2026-12-08T18:00:00Z", stack=None),
    ]
    assert client.post("/app-errors", json=sent).status_code == 204
    got = client.get("/app-errors").json()
    assert [e["id"] for e in got] == ["e2", "e1"]
    assert got[1]["message"] == "Bad state: no element"
    assert got[1]["app_build"] == "212"
    assert got[1]["received_at"]


def test_sending_again_updates_the_count(client: TestClient) -> None:
    client.post("/app-errors", json=[line()])
    client.post("/app-errors", json=[line(count=3, time="2026-12-08T17:05:00Z")])
    [only] = client.get("/app-errors").json()
    assert only["count"] == 3
    assert only["time"].startswith("2026-12-08T17:05:00")


def test_the_same_id_twice_in_one_batch(client: TestClient) -> None:
    assert client.post("/app-errors", json=[line(), line(count=2)]).status_code == 204
    assert client.get("/app-errors").json()[0]["count"] == 2


def test_limits(client: TestClient) -> None:
    assert client.post("/app-errors", json=[line(kind="other")]).status_code == 422
    assert client.post("/app-errors", json=[line(count=0)]).status_code == 422
    too_many = [line(f"e{i}") for i in range(101)]
    assert client.post("/app-errors", json=too_many).status_code == 422
    assert client.post("/app-errors", json=[]).status_code == 204
