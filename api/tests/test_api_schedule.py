"""The Plan tab: the weekly template and days changed by hand."""

from typing import Any

import pytest
from fastapi.testclient import TestClient

from deadbug_api.config import settings
from tests import test_api_workouts
from tests.test_api_workouts import as_input, create, stretching

ex = test_api_workouts.ex

MON, TUE = 0, 1


def template(client: TestClient, starting: str, *slots: dict[str, Any]) -> list[dict[str, Any]]:
    response = client.put("/schedule/template", json={"starting": starting, "slots": list(slots)})
    assert response.status_code == 200, response.json()
    return response.json()


def schedule(client: TestClient, since: str) -> dict[str, Any]:
    response = client.get("/schedule", params={"from": since})
    assert response.status_code == 200, response.json()
    return response.json()


def days(client: TestClient, *days: dict[str, Any]) -> list[dict[str, Any]]:
    response = client.put("/schedule/days", json={"days": list(days)})
    assert response.status_code == 200, response.json()
    return response.json()


def run(weekday: int, **target: Any) -> dict[str, Any]:
    return {"weekday": weekday, "kind": "running", **target}


def test_template_slots_name_the_current_workout(client: TestClient, ex: dict[str, str]) -> None:
    legs = create(client, "PT + Legs", stretching(ex))
    slots = template(
        client,
        "2026-11-30",
        {"weekday": MON, "kind": "workout", "workout_id": legs["id"]},
        run(MON, target_distance_m=5000),
        run(TUE, target_duration_s=2400),
    )
    assert [(s["weekday"], s["position"], s["kind"]) for s in slots] == [
        (MON, 0, "workout"),
        (MON, 1, "running"),
        (TUE, 0, "running"),
    ]
    assert slots[1]["target_distance_m"] == 5000
    assert slots[0]["active_from"] == "2026-11-30" and slots[0]["active_until"] is None

    # Editing the workout makes a new version; the slot shows that one, and lists both
    # versions so sessions of either count.
    body = as_input(legs)
    body["name"] = "PT and legs"
    new = client.put(f"/workouts/{legs['id']}", json=body).json()
    workout = schedule(client, "2026-11-30")["slots"][0]["workout"]
    assert workout["id"] == new["id"]
    assert workout["name"] == "PT and legs"
    assert set(workout["version_ids"]) == {legs["id"], new["id"]}
    assert workout["archived"] is False


def test_saving_the_template_keeps_earlier_days_on_the_old_one(client: TestClient) -> None:
    template(client, "2026-11-01", run(MON))
    template(client, "2026-11-30", run(TUE))
    # Looking back from mid-November, both are there with the dates they apply.
    slots = schedule(client, "2026-11-15")["slots"]
    assert [(s["weekday"], s["active_from"], s["active_until"]) for s in slots] == [
        (MON, "2026-11-01", "2026-11-30"),
        (TUE, "2026-11-30", None),
    ]
    # From today, only the new one.
    assert [s["weekday"] for s in schedule(client, "2026-11-30")["slots"]] == [TUE]

    # Saving again the same day replaces today's, rather than stacking up empty ranges.
    template(client, "2026-11-30", run(MON), run(TUE))
    slots = schedule(client, "2026-11-01")["slots"]
    assert [(s["weekday"], s["active_from"]) for s in slots] == [
        (MON, "2026-11-01"),
        (MON, "2026-11-30"),
        (TUE, "2026-11-30"),
    ]


def test_an_empty_template_clears_it(client: TestClient) -> None:
    template(client, "2026-11-01", run(MON))
    assert template(client, "2026-11-30") == []
    assert schedule(client, "2026-11-30")["slots"] == []


def test_slot_rules(client: TestClient, ex: dict[str, str]) -> None:
    def rejected(slot: dict[str, Any]) -> int:
        body = {"starting": "2026-11-30", "slots": [slot]}
        return client.put("/schedule/template", json=body).status_code

    legs = create(client, "Legs", stretching(ex))
    assert rejected({"weekday": 7, "kind": "running"}) == 422
    assert rejected({"weekday": MON, "kind": "workout"}) == 422
    assert rejected({"weekday": MON, "kind": "running", "workout_id": legs["id"]}) == 422
    assert rejected(run(MON, target_distance_m=0)) == 422
    assert rejected(run(MON, target_distance_m=5000, target_duration_s=1800)) == 422
    assert (
        rejected(
            {"weekday": MON, "kind": "workout", "workout_id": legs["id"], "target_duration_s": 60}
        )
        == 422
    )
    other = "00000000-0000-0000-0000-000000000000"
    assert rejected({"weekday": MON, "kind": "workout", "workout_id": other}) == 404


def test_a_changed_day_is_stored_whole(client: TestClient, ex: dict[str, str]) -> None:
    legs = create(client, "PT + Legs", stretching(ex))
    slot = template(
        client, "2026-11-30", {"weekday": MON, "kind": "workout", "workout_id": legs["id"]}
    )[0]
    # Move Monday's workout to Tuesday, as one change to both days.
    planned = {"kind": "workout", "workout_id": legs["id"], "slot_id": slot["id"]}
    saved = days(
        client,
        {"date": "2026-11-30", "items": [{**planned, "moved_to": "2026-12-01"}]},
        {
            "date": "2026-12-01",
            "items": [{**planned, "moved_from": "2026-11-30"}, {"kind": "cycling"}],
        },
    )
    assert [d["date"] for d in saved] == ["2026-11-30", "2026-12-01"]
    got = schedule(client, "2026-11-30")["days"]
    assert got[0]["items"][0]["moved_to"] == "2026-12-01"
    tuesday = got[1]["items"]
    assert [(i["kind"], i["moved_from"]) for i in tuesday] == [
        ("workout", "2026-11-30"),
        ("cycling", None),
    ]
    assert tuesday[0]["workout"]["name"] == "PT + Legs"

    # Saving a day again replaces its items; days before `from` aren't sent.
    days(client, {"date": "2026-12-01", "items": []})
    got = schedule(client, "2026-12-01")["days"]
    assert got == [{"date": "2026-12-01", "items": []}]

    # Null items: the day follows the template again.
    days(client, {"date": "2026-12-01", "items": None})
    assert schedule(client, "2026-12-01")["days"] == []


def test_day_rules(client: TestClient) -> None:
    def status(*days: dict[str, Any]) -> int:
        return client.put("/schedule/days", json={"days": list(days)}).status_code

    assert status({"date": "2026-12-01", "items": [{"kind": "running", "skipped": True}]}) == 200
    assert status({"date": "2026-12-01", "items": []}, {"date": "2026-12-01", "items": []}) == 422
    both = {"kind": "running", "skipped": True, "moved_to": "2026-12-02"}
    assert status({"date": "2026-12-01", "items": [both]}) == 422
    no_slot = {"kind": "running", "slot_id": "00000000-0000-0000-0000-000000000000"}
    assert status({"date": "2026-12-01", "items": [no_slot]}) == 404


def test_another_users_plan_is_not_visible(
    client: TestClient, ex: dict[str, str], monkeypatch: pytest.MonkeyPatch
) -> None:
    legs = create(client, "PT + Legs", stretching(ex))
    slot = template(client, "2026-11-30", run(MON))[0]
    days(client, {"date": "2026-12-01", "items": [{"kind": "running"}]})

    monkeypatch.setattr(settings, "dev_user_id", "someone-else")  # sign in as someone else
    assert schedule(client, "2026-11-01") == {"slots": [], "days": []}
    theirs = {"kind": "workout", "workout_id": legs["id"]}
    response = client.put(
        "/schedule/template", json={"starting": "2026-11-30", "slots": [{"weekday": MON, **theirs}]}
    )
    assert response.status_code == 404
    response = client.put(
        "/schedule/days",
        json={
            "days": [{"date": "2026-12-02", "items": [{"kind": "running", "slot_id": slot["id"]}]}]
        },
    )
    assert response.status_code == 404
