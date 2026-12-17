"""Activities: runs imported from Health Connect, listed in History."""

from typing import Any

from fastapi.testclient import TestClient
from sqlalchemy.orm import Session as DbSession

from deadbug_api.models import Activity
from tests.factories import user


def run(record: str = "hc-1", **kw: Any) -> dict[str, Any]:
    """A short run as the phone sends it, like the ones Garmin writes."""
    return {
        "sport": "running",
        "source_record_id": record,
        "source_app": "com.garmin.android.apps.connectmobile",
        "external_id": "25045740476",
        "started_at": "2026-11-11T17:19:41Z",
        "ended_at": "2026-11-11T17:26:06Z",
        "utc_offset_s": -8 * 3600,
        "duration_s": 385,
        "distance_m": 970.4,
        "distance_estimated": True,
        "elevation_gain_m": 8.0,
        "calories_kcal": 78,
        "heart_rate_avg": 163,
        "heart_rate_max": 174,
        "heart_rate": [[0, 120], [6, 131], [12, 140]],
        **kw,
    }


def test_import_then_list_and_get(client: TestClient) -> None:
    imported = client.post("/activities/import", json=[run()]).json()
    assert len(imported) == 1
    assert imported[0]["distance_m"] == 970.4
    assert imported[0]["feeling"] is None

    listed = client.get("/activities").json()
    assert [a["id"] for a in listed] == [imported[0]["id"]]

    full = client.get(f"/activities/{imported[0]['id']}").json()
    assert full["external_id"] == "25045740476"
    assert full["heart_rate"] == [[0, 120], [6, 131], [12, 140]]
    assert full["hidden"] is False


def test_importing_again_updates_and_keeps_your_notes(client: TestClient) -> None:
    [first] = client.post("/activities/import", json=[run()]).json()
    client.patch(f"/activities/{first['id']}", json={"feeling": "tough", "notes": " Windy "})

    # Garmin wrote the distance later.
    [again] = client.post(
        "/activities/import", json=[run(distance_m=995.9, distance_estimated=False)]
    ).json()
    assert again["id"] == first["id"]
    full = client.get(f"/activities/{first['id']}").json()
    assert full["distance_m"] == 995.9
    assert full["distance_estimated"] is False
    assert full["feeling"] == "tough"
    assert full["notes"] == "Windy"
    assert len(client.get("/activities").json()) == 1


def test_hidden_activities_stay_hidden(client: TestClient) -> None:
    [a] = client.post("/activities/import", json=[run()]).json()
    assert client.patch(f"/activities/{a['id']}", json={"hidden": True}).json()["hidden"]
    assert client.get("/activities").json() == []

    # Importing it again doesn't bring it back.
    assert client.post("/activities/import", json=[run()]).json() == []
    assert client.get("/activities").json() == []

    client.patch(f"/activities/{a['id']}", json={"hidden": False})
    assert len(client.get("/activities").json()) == 1


def test_clear_feeling_and_notes(client: TestClient) -> None:
    [a] = client.post("/activities/import", json=[run()]).json()
    client.patch(f"/activities/{a['id']}", json={"feeling": "great", "notes": "Easy"})
    full = client.patch(f"/activities/{a['id']}", json={"notes": None}).json()
    assert (full["feeling"], full["notes"]) == ("great", None)
    full = client.patch(f"/activities/{a['id']}", json={"feeling": None}).json()
    assert full["feeling"] is None


def test_newest_first(client: TestClient) -> None:
    client.post(
        "/activities/import",
        json=[
            run("old", started_at="2026-11-08T18:17:20Z", ended_at="2026-11-08T18:23:44Z"),
            run("new"),
        ],
    )
    assert [a["started_at"] for a in client.get("/activities").json()] == [
        "2026-11-11T17:19:41Z",
        "2026-11-08T18:17:20Z",
    ]


def test_in_pages(client: TestClient) -> None:
    client.post(
        "/activities/import",
        json=[
            run(f"r{i}", started_at=f"2026-11-0{i}T18:00:00Z", ended_at=f"2026-11-0{i}T18:30:00Z")
            for i in range(1, 6)
        ],
    )
    everything = [a["id"] for a in client.get("/activities").json()]
    paged: list[str] = []
    params: dict[str, Any] = {"limit": 2}
    while page := client.get("/activities", params=params).json():
        paged += [a["id"] for a in page]
        params["after"] = page[-1]["id"]
    assert len(everything) == 5
    assert paged == everything
    assert client.get("/activities", params={"limit": -1}).status_code == 422
    unknown = "00000000-0000-0000-0000-000000000000"
    assert client.get("/activities", params={"after": unknown}).status_code == 404


def test_bad_imports_are_rejected(client: TestClient) -> None:
    bad = [
        run(ended_at="2026-11-11T17:00:00Z"),
        run(sport="swimming"),
        run(distance_m=-1),
        run(source_record_id=""),
    ]
    for activity in bad:
        assert client.post("/activities/import", json=[activity]).status_code == 422
    assert (
        client.patch(
            f"/activities/{client.post('/activities/import', json=[run()]).json()[0]['id']}",
            json={"feeling": "meh"},
        ).status_code
        == 422
    )


def test_other_peoples_activities_are_not_found(client: TestClient, db: DbSession) -> None:
    [a] = client.post("/activities/import", json=[run()]).json()
    other = user(db, "someone-else")
    row = db.get(Activity, a["id"])
    assert row is not None
    row.user_id = other.id
    db.commit()
    assert client.get(f"/activities/{a['id']}").status_code == 404
    assert client.patch(f"/activities/{a['id']}", json={"hidden": True}).status_code == 404
    assert client.get("/activities").json() == []


def by_hand(**kw: Any) -> dict[str, Any]:
    """A run added by hand: Sunday's, which Garmin never sent."""
    return {
        "sport": "running",
        "started_at": "2026-11-15T16:30:00Z",
        "utc_offset_s": -8 * 3600,
        "duration_s": 1800,
        "distance_m": 5000.0,
        **kw,
    }


def test_add_by_hand(client: TestClient) -> None:
    response = client.post("/activities", json=by_hand(feeling="great", notes=" No watch "))
    assert response.status_code == 201
    added = response.json()
    assert added["source_app"] == "deadbug"
    assert added["ended_at"].startswith("2026-11-15T17:00:00")
    assert added["feeling"] == "great"
    assert added["notes"] == "No watch"
    assert added["heart_rate"] is None
    assert [a["id"] for a in client.get("/activities").json()] == [added["id"]]


def test_add_by_hand_needs_a_time(client: TestClient) -> None:
    assert client.post("/activities", json=by_hand(duration_s=0)).status_code == 422
    assert client.post("/activities", json=by_hand(sport="walking")).status_code == 422
    assert client.post("/activities", json=by_hand(distance_m=-1)).status_code == 422


def test_edit_one_added_by_hand(client: TestClient) -> None:
    added = client.post("/activities", json=by_hand()).json()
    edited = client.patch(
        f"/activities/{added['id']}",
        json={"sport": "cycling", "duration_s": 3600, "distance_m": None, "heart_rate_avg": 140},
    ).json()
    assert edited["sport"] == "cycling"
    assert edited["ended_at"].startswith("2026-11-15T17:30:00")
    assert edited["distance_m"] is None
    assert edited["heart_rate_avg"] == 140
    assert client.patch(f"/activities/{added['id']}", json={"duration_s": None}).status_code == 422


def test_imported_ones_cant_be_edited_or_deleted(client: TestClient) -> None:
    [imported] = client.post("/activities/import", json=[run()]).json()
    assert client.patch(f"/activities/{imported['id']}", json={"duration_s": 60}).status_code == 422
    assert client.delete(f"/activities/{imported['id']}").status_code == 422
    assert client.get(f"/activities/{imported['id']}").json()["duration_s"] == 385


def test_delete_one_added_by_hand(client: TestClient) -> None:
    added = client.post("/activities", json=by_hand()).json()
    assert client.delete(f"/activities/{added['id']}").status_code == 204
    assert client.get("/activities").json() == []
    assert client.get(f"/activities/{added['id']}").status_code == 404


def test_type_in_an_estimated_distance(client: TestClient) -> None:
    [imported] = client.post("/activities/import", json=[run()]).json()
    url = f"/activities/{imported['id']}"
    edited = client.patch(url, json={"distance_m": 1867.0}).json()
    assert edited["distance_m"] == 1867.0
    assert edited["distance_estimated"] is False
    assert edited["distance_entered"] is True
    assert client.patch(url, json={"distance_m": None}).status_code == 422
    # Only the distance: the rest still comes from the watch.
    assert client.patch(url, json={"distance_m": 1800.0, "duration_s": 60}).status_code == 422

    # Importing again keeps it while the watch still has no measured distance...
    [again] = client.post("/activities/import", json=[run(duration_s=386)]).json()
    assert again["distance_m"] == 1867.0
    assert (again["distance_entered"], again["duration_s"]) == (True, 386)
    # ...and can still be changed.
    assert client.patch(url, json={"distance_m": 1870.0}).json()["distance_m"] == 1870.0

    # A measured one replaces it.
    [measured] = client.post(
        "/activities/import", json=[run(distance_m=1880.0, distance_estimated=False)]
    ).json()
    assert (measured["distance_m"], measured["distance_entered"]) == (1880.0, False)
    assert client.patch(url, json={"distance_m": 1900.0}).status_code == 422


def test_a_measured_distance_cant_be_typed_over(client: TestClient) -> None:
    [imported] = client.post("/activities/import", json=[run(distance_estimated=False)]).json()
    response = client.patch(f"/activities/{imported['id']}", json={"distance_m": 1.0})
    assert response.status_code == 422


def test_an_import_batch_has_a_limit(client: TestClient) -> None:
    batch = [run(f"hc-{i}") for i in range(201)]
    assert client.post("/activities/import", json=batch).status_code == 422
    assert client.post("/activities/import", json=batch[:200]).status_code == 200


def test_a_record_sent_twice_in_one_batch_imports_once(client: TestClient) -> None:
    batch = [run("hc-1", distance_m=900.0), run("hc-2", distance_m=5000.0), run("hc-1")]
    response = client.post("/activities/import", json=batch)
    assert response.status_code == 200, response.json()
    # hc-1 once, as last sent; listing again shows no duplicate.
    assert sorted(a["distance_m"] for a in response.json()) == [970.4, 5000.0]
    assert len(client.get("/activities").json()) == 2


def test_a_long_activity_is_thinned_not_refused(client: TestClient) -> None:
    # Six hours at one reading a second: more than the API keeps.
    readings = [[t, 100 + t % 60] for t in range(6 * 3600)]
    [saved] = client.post(
        "/activities/import", json=[run(heart_rate=readings, duration_s=6 * 3600)]
    ).json()
    full = client.get(f"/activities/{saved['id']}").json()
    assert len(full["heart_rate"]) == 20_000
    assert full["heart_rate"][0] == [0, 100]
    # Spread over the whole ride, in order.
    times = [t for t, _ in full["heart_rate"]]
    assert times == sorted(times)
    assert times[-1] > 6 * 3600 - 5
