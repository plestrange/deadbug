"""The Plan tab: the weekly template and days changed by hand."""

from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event
from sqlalchemy.orm import Session as DbSession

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


def test_a_workout_edited_then_deleted_shows_as_deleted(
    client: TestClient, ex: dict[str, str]
) -> None:
    legs = create(client, "PT + Legs", stretching(ex))
    planned = {"kind": "workout", "workout_id": legs["id"]}
    template(client, "2026-11-30", {"weekday": MON, **planned})
    days(client, {"date": "2026-12-01", "items": [planned]})
    # Editing makes a new version (as editing one of its blocks does too); then the
    # workout is deleted. The slot and the day still name the first version.
    body = as_input(legs)
    body["name"] = "PT and legs"
    new = client.put(f"/workouts/{legs['id']}", json=body).json()
    assert client.delete(f"/workouts/{new['id']}").status_code == 204

    plan = schedule(client, "2026-11-30")
    assert plan["slots"][0]["workout"] is None
    assert plan["slots"][0]["workout_id"] == legs["id"]
    assert plan["days"][0]["items"][0]["workout"] is None
    # Both versions still count, so a session of the edited one isn't "missed".
    both = {legs["id"], new["id"]}
    assert set(plan["slots"][0]["workout_version_ids"]) == both
    assert set(plan["days"][0]["items"][0]["workout_version_ids"]) == both
    # The app sends it back as it was when the template is saved again.
    slots = template(client, "2026-12-07", {"weekday": MON, **planned})
    assert slots[0]["workout"] is None
    assert set(slots[0]["workout_version_ids"]) == both


def test_a_deleted_workouts_earlier_versions_still_count(
    client: TestClient, ex: dict[str, str]
) -> None:
    legs = create(client, "PT + Legs", stretching(ex))
    body = as_input(legs)
    body["name"] = "PT and legs"
    new = client.put(f"/workouts/{legs['id']}", json=body).json()
    # Planned as the current version, then deleted without another edit.
    template(client, "2026-11-30", {"weekday": MON, "kind": "workout", "workout_id": new["id"]})
    assert client.delete(f"/workouts/{new['id']}").status_code == 204

    slot = schedule(client, "2026-11-30")["slots"][0]
    assert slot["workout"] is None
    assert set(slot["workout_version_ids"]) == {legs["id"], new["id"]}


def test_saving_still_works_with_a_deleted_workout_planned(
    client: TestClient, ex: dict[str, str]
) -> None:
    legs = create(client, "PT + Legs", stretching(ex))
    planned = {"kind": "workout", "workout_id": legs["id"]}
    template(client, "2026-11-30", {"weekday": MON, **planned})
    days(client, {"date": "2026-12-01", "items": [planned]})
    assert client.delete(f"/workouts/{legs['id']}").status_code == 204

    # The app sends the deleted workout back with any other change; it's kept, still
    # shown as deleted, instead of the whole save being refused.
    slots = template(client, "2026-12-07", {"weekday": MON, **planned}, run(TUE))
    assert slots[0]["workout"] is None and slots[0]["workout_id"] == legs["id"]
    assert slots[0]["workout_version_ids"] == [legs["id"]]
    [day] = days(client, {"date": "2026-12-01", "items": [planned, {"kind": "running"}]})
    assert day["items"][0]["workout"] is None
    assert [i["kind"] for i in day["items"]] == ["workout", "running"]


def test_version_ids_for_live_workouts_and_runs(client: TestClient, ex: dict[str, str]) -> None:
    legs = create(client, "PT + Legs", stretching(ex))
    slots = template(
        client,
        "2026-11-30",
        {"weekday": MON, "kind": "workout", "workout_id": legs["id"]},
        run(TUE),
    )
    assert slots[0]["workout_version_ids"] == [legs["id"]]
    assert slots[0]["workout"]["version_ids"] == [legs["id"]]
    assert slots[1]["workout_version_ids"] == []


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
    assert schedule(client, "2026-11-01") == {
        "slots": [],
        "days": [],
        "run_plans": [],
        "template_version": None,
    }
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


# Running plans

PLAN = "6f1c7a52-6d39-4a8e-9d4f-3f3c2b1a0e01"
NEXT = "6f1c7a52-6d39-4a8e-9d4f-3f3c2b1a0e02"


def run_plan(
    client: TestClient,
    plan_id: str,
    starting: str,
    *items: dict[str, Any],
    starts_on: str = "2026-12-06",
    weeks: int = 4,
    name: str = "Base build",
    expect: int = 200,
) -> dict[str, Any]:
    response = client.put(
        f"/schedule/run-plans/{plan_id}",
        json={
            "starting": starting,
            "name": name,
            "starts_on": starts_on,
            "weeks": weeks,
            "items": list(items),
        },
    )
    assert response.status_code == expect, response.json()
    return response.json()


def cell(week: int, weekday: int, kind: str = "running", **target: Any) -> dict[str, Any]:
    return {"week": week, "weekday": weekday, "kind": kind, **target}


def test_a_running_plan_lays_out_each_week(client: TestClient) -> None:
    plan = run_plan(
        client,
        PLAN,
        "2026-12-03",
        cell(0, TUE, target_duration_s=1800),
        cell(0, 5, target_distance_m=5000),
        cell(0, 5, "cycling", target_duration_s=2700),
        cell(1, MON, target_duration_s=1800),
    )
    assert plan["id"] == PLAN
    assert (plan["name"], plan["starts_on"], plan["weeks"]) == ("Base build", "2026-12-06", 4)
    assert [(i["week"], i["weekday"], i["position"], i["kind"]) for i in plan["items"]] == [
        (0, TUE, 0, "running"),
        (0, 5, 0, "running"),
        (0, 5, 1, "cycling"),
        (1, MON, 0, "running"),
    ]
    assert all(i["active_from"] == "2026-12-03" for i in plan["items"])
    assert schedule(client, "2026-12-03")["run_plans"] == [plan]


def test_editing_a_plan_keeps_earlier_days(client: TestClient) -> None:
    run_plan(client, PLAN, "2026-12-03", cell(0, TUE), cell(1, TUE))
    # In week 2, move the second week's run to Thursday.
    plan = run_plan(client, PLAN, "2026-12-16", cell(0, TUE), cell(1, 3))
    assert [
        (i["week"], i["weekday"], i["active_from"], i["active_until"]) for i in plan["items"]
    ] == [
        (0, TUE, "2026-12-03", "2026-12-16"),
        (1, TUE, "2026-12-03", "2026-12-16"),
        (0, TUE, "2026-12-16", None),
        (1, 3, "2026-12-16", None),
    ]
    # Saving again the same day replaces that day's, rather than stacking them up.
    plan = run_plan(client, PLAN, "2026-12-16", cell(1, 4))
    assert [(i["week"], i["weekday"], i["active_until"]) for i in plan["items"]] == [
        (0, TUE, "2026-12-16"),
        (1, TUE, "2026-12-16"),
        (1, 4, None),
    ]


def test_running_plan_rules(client: TestClient) -> None:
    run_plan(client, PLAN, "2026-12-03", starts_on="2026-12-08", expect=422)  # a Tuesday
    run_plan(client, PLAN, "2026-12-03", starts_on="2026-12-07", expect=422)  # a Monday
    run_plan(client, PLAN, "2026-12-03", cell(4, MON), weeks=4, expect=422)  # after the end
    run_plan(
        client,
        PLAN,
        "2026-12-03",
        cell(0, MON, target_distance_m=1, target_duration_s=1),
        expect=422,
    )
    run_plan(client, PLAN, "2026-12-03", {"week": 0, "weekday": 0, "kind": "workout"}, expect=422)

    run_plan(client, PLAN, "2026-12-03", weeks=4)  # 6 Dec to 2 Jan
    # Another can't overlap it, but can start the Sunday after.
    clash = run_plan(client, NEXT, "2026-12-03", starts_on="2026-12-27", expect=409)
    assert "Base build" in clash["detail"]
    run_plan(client, NEXT, "2026-12-03", starts_on="2027-01-03")
    # Nor can this one grow into the next.
    run_plan(client, PLAN, "2026-12-03", weeks=5, expect=409)

    # Once it's started, its start stays and weeks under way stay.
    run_plan(client, PLAN, "2026-12-16", starts_on="2026-11-29", expect=422)
    run_plan(client, PLAN, "2026-12-16", weeks=1, expect=422)  # week 2 is under way
    run_plan(client, PLAN, "2026-12-16", weeks=2)


def test_deleting_a_plan(client: TestClient) -> None:
    run_plan(client, PLAN, "2026-12-03", cell(0, TUE))
    assert client.delete(f"/schedule/run-plans/{PLAN}").status_code == 204
    assert schedule(client, "2026-12-03")["run_plans"] == []
    assert client.delete(f"/schedule/run-plans/{PLAN}").status_code == 404
    # Its id can't be reused.
    run_plan(client, PLAN, "2026-12-03", expect=404)


def test_a_changed_day_can_keep_a_plan_run(client: TestClient) -> None:
    item = run_plan(client, PLAN, "2026-12-03", cell(0, TUE))["items"][0]
    saved = days(
        client, {"date": "2026-12-08", "items": [{"kind": "running", "run_item_id": item["id"]}]}
    )
    assert saved[0]["items"][0]["run_item_id"] == item["id"]
    response = client.put(
        "/schedule/days",
        json={
            "days": [{"date": "2026-12-08", "items": [{"kind": "running", "run_item_id": PLAN}]}]
        },
    )
    assert response.status_code == 404


def test_another_users_running_plan_is_not_visible(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    item = run_plan(client, PLAN, "2026-12-03", cell(0, TUE))["items"][0]
    monkeypatch.setattr(settings, "dev_user_id", "someone-else")
    assert schedule(client, "2026-12-03")["run_plans"] == []
    run_plan(client, PLAN, "2026-12-03", expect=404)
    assert client.delete(f"/schedule/run-plans/{PLAN}").status_code == 404
    response = client.put(
        "/schedule/days",
        json={
            "days": [
                {"date": "2026-12-08", "items": [{"kind": "running", "run_item_id": item["id"]}]}
            ]
        },
    )
    assert response.status_code == 404
    # Nor does it block their own plans.
    run_plan(client, NEXT, "2026-12-03")


def test_a_day_save_locks_the_users_row_first(client: TestClient, db: DbSession) -> None:
    """So two saves of a new date at once take turns rather than both inserting it."""
    statements: list[str] = []

    def note(*args: Any) -> None:
        statements.append(args[2])

    event.listen(db.connection(), "before_cursor_execute", note)
    days(client, {"date": "2026-12-20", "items": []})
    event.remove(db.connection(), "before_cursor_execute", note)
    lock = next(
        i
        for i, s in enumerate(statements)
        if s.lstrip().startswith("SELECT") and "FROM users" in s and "FOR UPDATE" in s
    )
    assert lock < next(i for i, s in enumerate(statements) if "FROM schedule_days" in s)


def test_a_running_plan_saved_from_an_old_copy_is_refused(client: TestClient) -> None:
    """Two devices editing one plan: the second save, made from the copy both opened, would
    quietly replace the first's changes."""
    opened = run_plan(client, PLAN, "2026-12-03", cell(0, TUE))
    assert opened["version"]

    def save(base: str | None, *items: dict[str, Any]) -> Any:
        return client.put(
            f"/schedule/run-plans/{PLAN}",
            json={
                "starting": "2026-12-03",
                "name": "Base build",
                "starts_on": "2026-12-06",
                "weeks": 4,
                "items": list(items),
                **({"base": base} if base else {}),
            },
        )

    first = save(opened["version"], cell(2, TUE))  # the phone
    assert first.status_code == 200, first.json()
    assert first.json()["version"] != opened["version"]
    second = save(opened["version"], cell(0, 4))  # the laptop, still on the old copy
    assert second.status_code == 409
    assert second.json()["detail"]["code"] == "stale_version"
    live = schedule(client, "2026-12-03")["run_plans"][0]["items"]
    assert [(i["week"], i["weekday"]) for i in live if i["active_until"] is None] == [(2, TUE)]
    # From the latest copy it saves; and a build that sends no base isn't checked.
    assert save(first.json()["version"], cell(0, 4)).status_code == 200
    assert save(None, cell(0, 5)).status_code == 200
    # A base for a plan that isn't there (deleted elsewhere) is stale too.
    assert client.delete(f"/schedule/run-plans/{PLAN}").status_code == 204
    response = client.put(
        f"/schedule/run-plans/{NEXT}",
        json={
            "starting": "2026-12-03",
            "name": "Base build",
            "starts_on": "2026-12-06",
            "weeks": 4,
            "items": [],
            "base": first.json()["version"],
        },
    )
    assert response.status_code == 409


def test_a_template_saved_from_an_old_copy_is_refused(client: TestClient) -> None:
    assert schedule(client, "2026-12-01")["template_version"] is None

    def save(base: str | None, *slots: dict[str, Any]) -> Any:
        return client.put(
            "/schedule/template",
            json={"starting": "2026-12-01", "slots": list(slots), "base": base},
        )

    assert save(None, run(MON)).status_code == 200
    opened = schedule(client, "2026-12-01")["template_version"]
    assert opened is not None
    assert save(opened, run(TUE)).status_code == 200  # the phone
    stale = save(opened, run(3))  # the laptop
    assert stale.status_code == 409
    assert stale.json()["detail"]["code"] == "stale_version"
    assert [s["weekday"] for s in schedule(client, "2026-12-01")["slots"]] == [TUE]
    latest = schedule(client, "2026-12-01")["template_version"]
    assert latest != opened
    assert save(latest, run(3)).status_code == 200


@pytest.mark.parametrize("save", ["template", "run plan"])
def test_plan_saves_lock_the_users_row_first(client: TestClient, db: DbSession, save: str) -> None:
    """So a version check can't race another save."""
    statements: list[str] = []

    def note(*args: Any) -> None:
        statements.append(args[2])

    event.listen(db.connection(), "before_cursor_execute", note)
    if save == "template":
        template(client, "2026-12-01", run(MON))
        table = "schedule_slots"
    else:
        run_plan(client, PLAN, "2026-12-03", cell(0, TUE))
        table = "run_plans"
    event.remove(db.connection(), "before_cursor_execute", note)
    lock = next(
        i
        for i, s in enumerate(statements)
        if s.lstrip().startswith("SELECT") and "FROM users" in s and "FOR UPDATE" in s
    )
    assert lock < next(i for i, s in enumerate(statements) if table in s)
