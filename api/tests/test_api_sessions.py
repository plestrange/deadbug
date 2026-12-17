"""Sessions: the ready-to-run template, and saving the phone's snapshots."""

import copy
import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event, func, select, update
from sqlalchemy.orm import Session as DbSession

from deadbug_api.config import settings
from deadbug_api.models import (
    Block,
    BlockExercise,
    Session,
    SessionBlock,
    SessionExercise,
    SetLog,
    User,
    Workout,
)
from deadbug_api.models.enums import Sides
from tests.factories import builtin_exercise, custom_exercise, user

START = datetime(2026, 10, 14, 7, 0, tzinfo=UTC)


def dev_user(db: DbSession) -> User:
    """The user the test client signs in as."""
    return db.get(User, "dev-user") or user(db, "dev-user")


def new_id() -> str:
    return str(uuid.uuid4())


@pytest.fixture
def pt(client: TestClient, db: DbSession) -> dict[str, Any]:
    """A PT routine with timer overrides at every level, and a target weight."""
    clamshell = builtin_exercise(db, "Clamshell", ref="Clamshell")
    clamshell.default_sides = Sides.each_side
    squat = builtin_exercise(db, "Goblet squat", ref="Goblet_Squat")
    db.flush()
    client.patch("/me", json={"default_lead_in_s": 5, "default_rest_after_block_s": 90})
    w = client.post(
        "/workouts",
        json={
            "name": "PT routine",
            "blocks": [
                {
                    "block": {
                        "name": "Mobility",
                        "flow": "circuit",
                        "rounds": 3,
                        "lead_in_s_override": 10,  # block level
                        "exercises": [
                            {
                                "exercise_id": str(clamshell.id),
                                "target_reps": 12,
                                "switch_sides_s_override": 2,  # exercise level
                            },
                            {
                                "exercise_id": str(squat.id),
                                "target_reps": 10,
                                "tracks_weight": True,
                                "target_weight": 35,
                                "target_weight_unit": "lb",
                                "lead_in_s_override": 0,  # beats the block's 10
                            },
                        ],
                    },
                    "rounds_override": 2,  # this workout only
                    "rest_after_block_s_override": 120,
                }
            ],
        },
    ).json()
    return w


def start(template: dict[str, Any], status: str = "in_progress") -> dict[str, Any]:
    """Copy a template into a session snapshot, as the phone does."""
    return {
        "workout_id": template["workout_id"],
        "name": template["name"],
        "status": status,
        "started_at": START.isoformat(),
        "blocks": [
            {
                **{k: v for k, v in b.items() if k != "exercises"},
                "id": new_id(),
                "exercises": [
                    {
                        **{k: v for k, v in e.items() if k != "exercise_name"},
                        "id": new_id(),
                        "sets": [],
                    }
                    for e in b["exercises"]
                ],
            }
            for b in template["blocks"]
        ],
    }


def log(exercise: dict[str, Any], round: int, side: str | None = None, **values: Any) -> None:
    done = START + timedelta(minutes=len(exercise["sets"]) + 1)
    exercise["sets"].append(
        {"id": new_id(), "round": round, "side": side, "completed_at": done.isoformat(), **values}
    )


def put(client: TestClient, session_id: str, body: dict[str, Any]):
    return client.put(f"/sessions/{session_id}", json=body)


def template(client: TestClient, workout: dict[str, Any]) -> dict[str, Any]:
    return client.get(f"/workouts/{workout['id']}/session-template").json()


# The template


def test_template_resolves_every_setting(client: TestClient, pt: dict[str, Any]) -> None:
    block = template(client, pt)["blocks"][0]
    assert (block["rounds"], block["rest_between_rounds_s"], block["rest_after_block_s"]) == (
        2,  # the workout's override, not the block's 3
        60,  # account default
        120,  # the workout's override
    )
    clamshell, squat = block["exercises"]
    assert (clamshell["lead_in_s"], clamshell["switch_sides_s"], clamshell["sides"]) == (
        10,  # block override
        2,  # exercise override
        "each_side",
    )
    assert (squat["lead_in_s"], squat["switch_sides_s"], squat["rest_after_exercise_s"]) == (
        0,  # exercise override beats the block's
        10,  # account default
        30,  # account default
    )
    assert (squat["target_weight"], squat["target_weight_unit"]) == (35.0, "lb")


def test_straight_sets_rest_between_sets(client: TestClient, db: DbSession) -> None:
    """Straight sets rest by the account's between-sets default; circuits keep the
    round rest, and a block's own rest beats either."""
    squat = builtin_exercise(db, "Barbell squat", ref="Barbell_Squat")
    db.flush()
    client.patch("/me", json={"default_rest_between_sets_s": 180})

    def block(flow: str, **overrides: Any) -> dict[str, Any]:
        return {
            "block": {
                "name": flow,
                "flow": flow,
                "rounds": 3,
                "exercises": [{"exercise_id": str(squat.id), "target_reps": 5}],
                **overrides,
            }
        }

    w = client.post(
        "/workouts",
        json={
            "name": "Lifting",
            "blocks": [
                block("straight_sets"),
                block("circuit"),
                block("straight_sets", rest_between_rounds_s_override=90),
            ],
        },
    ).json()
    rests = [b["rest_between_rounds_s"] for b in template(client, w)["blocks"]]
    assert rests == [180, 60, 90]


def test_template_brings_account_timer_defaults(client: TestClient, pt: dict[str, Any]) -> None:
    client.patch("/me", json={"default_switch_sides_s": 3, "default_rest_after_exercise_s": 20})
    t = template(client, pt)
    assert (
        t["default_lead_in_s"],
        t["default_switch_sides_s"],
        t["default_rest_after_exercise_s"],
    ) == (5, 3, 20)


# Saving snapshots


def test_start_and_read_back(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt))
    session_id = new_id()
    saved = put(client, session_id, body)
    assert saved.status_code == 200, saved.json()
    got = client.get(f"/sessions/{session_id}").json()
    assert got["status"] == "in_progress"
    assert [e["exercise_name"] for e in got["blocks"][0]["exercises"]] == [
        "Clamshell",
        "Goblet squat",
    ]
    assert got["blocks"][0]["exercises"][1]["target_weight"] == 35.0


def test_logging_sets_with_weight(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt))
    clamshell, squat = body["blocks"][0]["exercises"]
    log(clamshell, 1, "left", reps=12)
    log(clamshell, 1, "right", reps=11)
    log(squat, 1, reps=10, weight=45, weight_unit="lb")
    saved = put(client, new_id(), body).json()

    sets = saved["blocks"][0]["exercises"][1]["sets"]
    assert [(s["reps"], s["weight"], s["weight_unit"], s["weight_kg"]) for s in sets] == [
        (10, 45.0, "lb", 20.4117)
    ]
    assert [s["side"] for s in saved["blocks"][0]["exercises"][0]["sets"]] == ["left", "right"]


def test_uploading_the_same_snapshot_twice_changes_nothing(
    client: TestClient, db: DbSession, pt: dict[str, Any]
) -> None:
    body = start(template(client, pt))
    log(body["blocks"][0]["exercises"][0], 1, "left", reps=12)
    session_id = new_id()
    first = put(client, session_id, body).json()
    counts = (
        db.scalar(select(func.count(SetLog.id))),
        db.scalar(select(func.count(SessionExercise.id))),
    )
    second = put(client, session_id, body).json()
    # Only the save count moves.
    assert second.pop("revision") == first.pop("revision") + 1
    assert second == first
    assert counts == (
        db.scalar(select(func.count(SetLog.id))),
        db.scalar(select(func.count(SessionExercise.id))),
    )


def test_a_removed_set_can_be_logged_again(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt))
    squat = body["blocks"][0]["exercises"][1]
    log(squat, 1, reps=8)
    session_id = new_id()
    put(client, session_id, body)

    squat["sets"] = []  # fix a mistake: remove it and log round 1 again
    log(squat, 1, reps=10)
    saved = put(client, session_id, body)
    assert saved.status_code == 200
    assert [s["reps"] for s in saved.json()["blocks"][0]["exercises"][1]["sets"]] == [10]


def test_the_same_round_twice_is_rejected(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt))
    squat = body["blocks"][0]["exercises"][1]
    log(squat, 1, reps=10)
    log(squat, 1, reps=10)  # a double-tap that slipped through
    response = put(client, new_id(), body)
    assert response.status_code == 409
    assert "same round" in response.json()["detail"]


def test_swap_skip_reorder_and_move_for_today(
    client: TestClient, db: DbSession, pt: dict[str, Any]
) -> None:
    body = start(template(client, pt))
    session_id = new_id()
    put(client, session_id, body)

    bird_dog = custom_exercise(db, dev_user(db), "Bird dog")
    block = body["blocks"][0]
    clamshell, squat = block["exercises"]
    clamshell["status"] = "swapped_out"
    replacement = copy.deepcopy(clamshell) | {
        "id": new_id(),
        "exercise_id": str(bird_dog.id),
        "source_block_exercise_id": None,
        "status": "pending",
        "replaces_session_exercise_id": clamshell["id"],
        "position": 0,
    }
    squat["position"], clamshell["position"] = 0, 1  # squat first today
    squat["status"] = "skipped"
    block["exercises"].append(replacement)
    # A second block for today, and the replacement moves into it.
    extra = {**{k: v for k, v in block.items() if k != "exercises"}, "id": new_id()}
    extra |= {"position": 1, "source_block_id": None, "name": "Extra", "exercises": []}
    block["exercises"].remove(replacement)
    extra["exercises"] = [replacement]
    body["blocks"].append(extra)
    body["resume_session_exercise_id"] = replacement["id"]
    body["resume_round"] = 1

    saved = put(client, session_id, body).json()
    first, second = saved["blocks"]
    assert [(e["exercise_name"], e["status"]) for e in first["exercises"]] == [
        ("Goblet squat", "skipped"),
        ("Clamshell", "swapped_out"),
    ]
    (moved,) = second["exercises"]
    assert (moved["exercise_name"], moved["replaces_session_exercise_id"]) == (
        "Bird dog",
        clamshell["id"],
    )
    assert saved["resume_session_exercise_id"] == replacement["id"]


def test_an_exercise_added_partway_through_keeps_its_first_round(
    client: TestClient, db: DbSession, pt: dict[str, Any]
) -> None:
    body = start(template(client, pt))
    block = body["blocks"][0]
    bird_dog = custom_exercise(db, dev_user(db), "Bird dog")
    added = copy.deepcopy(block["exercises"][1]) | {
        "id": new_id(),
        "exercise_id": str(bird_dog.id),
        "source_block_exercise_id": None,
        "position": 2,
        "first_round": 2,
    }
    block["exercises"].append(added)
    session_id = new_id()
    put(client, session_id, body)

    saved = client.get(f"/sessions/{session_id}").json()
    assert [e["first_round"] for e in saved["blocks"][0]["exercises"]] == [1, 1, 2]

    added["first_round"] = 0
    assert put(client, session_id, body).status_code == 422


def test_starting_a_workout_pauses_the_running_one(client: TestClient, pt: dict[str, Any]) -> None:
    t = template(client, pt)
    first, second = new_id(), new_id()
    put(client, first, start(t))
    put(client, second, start(t))
    statuses = {s["id"]: s["status"] for s in client.get("/sessions").json()}
    assert statuses == {first: "paused", second: "in_progress"}


def test_pausing_another_session_gives_it_a_new_revision(
    client: TestClient, pt: dict[str, Any]
) -> None:
    """So another device's pull sees it paused, while the device that ran it can still
    upload it."""
    t = template(client, pt)
    first, second = new_id(), new_id()
    phone = {**start(t), "device_id": "phone"}
    assert put(client, first, phone).json()["revision"] == 1
    put(client, second, {**start(t), "device_id": "web"})
    revisions = {s["id"]: s["revision"] for s in client.get("/sessions").json()}
    assert revisions[first] == 2

    # Another device, building on revision 1, is refused: it takes the paused copy.
    tablet = {**phone, "device_id": "tablet", "base_revision": 1}
    assert put(client, first, tablet).status_code == 412

    # The phone, which paused it too, uploads that, building on revision 1.
    saved = put(client, first, {**phone, "status": "paused", "base_revision": 1})
    assert saved.status_code == 200
    assert (saved.json()["status"], saved.json()["revision"]) == ("paused", 3)


def test_a_save_locks_the_users_row(client: TestClient, db: DbSession, pt: dict[str, Any]) -> None:
    session_id = new_id()
    put(client, session_id, start(template(client, pt)))
    statements: list[str] = []
    event.listen(db.connection(), "before_cursor_execute", lambda *a: statements.append(a[2]))
    put(client, session_id, start(template(client, pt), status="paused"))
    lock = next(
        i
        for i, s in enumerate(statements)
        if s.lstrip().startswith("SELECT") and "FROM users" in s and "FOR UPDATE" in s
    )
    # Before the session is read, so a save that waited sees the first one's revision.
    assert lock < next(i for i, s in enumerate(statements) if "FROM sessions" in s)


def test_history_in_pages(client: TestClient, pt: dict[str, Any]) -> None:
    """Every finished session once, newest first, two at a time; two start together."""
    t = template(client, pt)
    days = [0, 1, 2, 3, 3]
    for i, d in enumerate(days):
        body = start(t, status="completed")
        body["started_at"] = (START - timedelta(days=d)).isoformat()
        for round in range(1, i % 3 + 1):  # 0, 1 or 2 rounds: different counts
            log(body["blocks"][0]["exercises"][1], round, reps=10)
        assert put(client, new_id(), body).status_code == 200
    listed = client.get("/sessions?finished=true").json()
    everything = [s["id"] for s in listed]
    assert len(everything) == len(days)
    assert len({s["rounds_done"] for s in listed}) > 1

    paged: list[dict[str, Any]] = []
    params: dict[str, Any] = {"finished": True, "limit": 2}
    while page := client.get("/sessions", params=params).json():
        paged += page
        params["after"] = page[-1]["id"]
    # The same sessions in the same order, counted the same on every page.
    assert paged == listed

    # A page ends where it did even if its last session has been deleted since.
    client.delete(f"/sessions/{everything[1]}")
    rest = client.get("/sessions", params={"finished": True, "after": everything[1]}).json()
    assert [s["id"] for s in rest] == everything[2:]


def test_history_pages_need_a_session_of_yours_and_a_real_limit(client: TestClient) -> None:
    assert client.get("/sessions", params={"after": new_id()}).status_code == 404
    for limit in (0, -1):
        assert client.get("/sessions", params={"limit": limit}).status_code == 422


def test_a_run_logged_afterwards(client: TestClient, db: DbSession) -> None:
    run = custom_exercise(db, dev_user(db), "Run", tracks_duration=True)
    body: dict[str, Any] = {
        "name": "Morning run",
        "status": "completed",
        "started_at": START.isoformat(),
        "ended_at": (START + timedelta(minutes=30)).isoformat(),
        "blocks": [
            {
                "id": new_id(),
                "position": 0,
                "name": "Run",
                "flow": "straight_sets",
                "rounds": 1,
                "rest_between_rounds_s": 0,
                "rest_after_block_s": 0,
                "exercises": [
                    {
                        "id": new_id(),
                        "exercise_id": str(run.id),
                        "position": 0,
                        "tracks_reps": False,
                        "tracks_duration": True,
                        "tracks_weight": False,
                        "tracks_distance": False,
                        "sides": "both_together",
                        "lead_in_s": 0,
                        "switch_sides_s": 0,
                        "rest_after_exercise_s": 0,
                        "status": "done",
                        "sets": [],
                    }
                ],
            }
        ],
    }
    log(body["blocks"][0]["exercises"][0], 1, duration_s=1800)
    assert put(client, new_id(), body).status_code == 200


def test_someone_elses_session_id_is_refused(
    client: TestClient, db: DbSession, pt: dict[str, Any]
) -> None:
    from deadbug_api.models import Session

    other = user(db, "someone-else")
    taken = Session(user_id=other.id, name="Theirs")
    db.add(taken)
    db.flush()
    response = put(client, str(taken.id), start(template(client, pt)))
    assert response.status_code == 409


def test_a_session_of_a_deleted_workout_still_saves(client: TestClient, pt: dict[str, Any]) -> None:
    # One started before the workout was deleted, and one logged afterwards from the
    # phone's copy of the template (e.g. offline).
    body = start(template(client, pt))
    started = new_id()
    assert put(client, started, body).status_code == 200
    later = start(template(client, pt), status="completed")
    assert client.delete(f"/workouts/{pt['id']}").status_code == 204

    log(body["blocks"][0]["exercises"][1], 1, reps=8)
    saved = put(client, started, body | {"status": "completed"})
    assert saved.status_code == 200, saved.json()
    assert saved.json()["workout_id"] == pt["id"]
    assert put(client, new_id(), later).status_code == 200


def test_someone_elses_workout_is_refused(
    client: TestClient, pt: dict[str, Any], monkeypatch: pytest.MonkeyPatch
) -> None:
    body = start(template(client, pt))
    monkeypatch.setattr(settings, "dev_user_id", "someone-else")  # sign in as someone else
    assert put(client, new_id(), body).status_code == 404


def test_someone_elses_blocks_are_refused_as_sources(
    client: TestClient, pt: dict[str, Any], monkeypatch: pytest.MonkeyPatch
) -> None:
    """Even with no workout named: each source is checked on its own."""
    theirs: dict[str, Any] = {**start(template(client, pt)), "workout_id": None}
    monkeypatch.setattr(settings, "dev_user_id", "someone-else")  # sign in as someone else
    block = theirs["blocks"][0]
    entries_only = {**block, "source_block_id": None}
    block_only = {
        **block,
        "exercises": [{**e, "source_block_exercise_id": None} for e in block["exercises"]],
    }
    for blocks, refused in (
        ([block_only], "Unknown block "),
        ([entries_only], "Unknown block exercise"),
    ):
        response = put(client, new_id(), theirs | {"blocks": blocks})
        assert response.status_code == 422
        assert response.json()["detail"].startswith(refused)
    # Without the sources it saves: they were all that was theirs.
    bare = {
        **block_only,
        "source_block_id": None,
    }
    assert put(client, new_id(), theirs | {"blocks": [bare]}).status_code == 200


def test_resume_must_point_into_the_session(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt)) | {"resume_session_exercise_id": new_id()}
    assert put(client, new_id(), body).status_code == 422


def test_history_newest_first_and_delete(client: TestClient, pt: dict[str, Any]) -> None:
    t = template(client, pt)
    older, newer = new_id(), new_id()
    put(client, older, start(t, "completed") | {"started_at": "2026-10-01T07:00:00Z"})
    put(client, newer, start(t, "completed"))
    assert [s["id"] for s in client.get("/sessions").json()] == [newer, older]
    assert client.delete(f"/sessions/{older}").status_code == 204
    assert [s["id"] for s in client.get("/sessions").json()] == [newer]


def test_logged_afterwards_as_planned_has_no_end(client: TestClient, pt: dict[str, Any]) -> None:
    """A workout logged later as done as planned: finished, but how long it took isn't known."""
    body = start(template(client, pt), "completed")
    sid = new_id()
    assert put(client, sid, body).status_code == 200
    [summary] = client.get("/sessions?finished=true").json()
    assert (summary["id"], summary["ended_at"]) == (sid, None)


def test_history_counts_and_finished_filter(client: TestClient, pt: dict[str, Any]) -> None:
    t = template(client, pt)
    done = start(t, "completed")
    clamshell, squat = done["blocks"][0]["exercises"]
    clamshell["status"] = "done"
    squat["status"] = "swapped_out"  # not counted
    swap = copy.deepcopy(squat) | {"id": new_id(), "status": "skipped"}
    swap["replaces_session_exercise_id"] = squat["id"]
    done["blocks"][0]["exercises"].append(swap)
    finished, running = new_id(), new_id()
    put(client, finished, done)
    put(client, running, start(t))

    by_id = {s["id"]: s for s in client.get("/sessions").json()}
    assert (by_id[finished]["exercise_count"], by_id[finished]["exercises_done"]) == (2, 1)
    assert (by_id[running]["exercise_count"], by_id[running]["exercises_done"]) == (2, 0)
    assert [s["id"] for s in client.get("/sessions?finished=true").json()] == [finished]
    assert [s["id"] for s in client.get("/sessions?finished=false").json()] == [running]


def test_history_counts_rounds_done_for_a_workout_ended_early(
    client: TestClient, pt: dict[str, Any]
) -> None:
    """2 rounds of Clamshell (each side) and Goblet squat: 4 planned. A round counts
    when every side is logged; a skipped exercise still counts as planned."""
    body = start(template(client, pt), "completed")
    clamshell, squat = body["blocks"][0]["exercises"]
    log(clamshell, 1, "left", reps=12)
    log(clamshell, 1, "right", reps=12)  # round 1: both sides
    log(clamshell, 2, "left", reps=12)  # round 2: one side only
    log(squat, 1, reps=10)
    log(squat, 3, reps=10)  # an extra set beyond the plan
    squat["status"] = "skipped"
    sid = new_id()
    put(client, sid, body)

    [summary] = [s for s in client.get("/sessions").json() if s["id"] == sid]
    assert (summary["rounds_planned"], summary["rounds_done"]) == (4, 2)


def test_history_marks_cardio(client: TestClient, pt: dict[str, Any]) -> None:
    """A session with an exercise that tracks distance is cardio: its time matters."""
    t = template(client, pt)
    run = start(t, "completed")
    run["blocks"][0]["exercises"][0]["tracks_distance"] = True
    cardio, strength = new_id(), new_id()
    put(client, cardio, run)
    put(client, strength, start(t, "completed"))

    by_id = {s["id"]: s for s in client.get("/sessions").json()}
    assert (by_id[cardio]["cardio"], by_id[strength]["cardio"]) == (True, False)


def test_template_brings_last_time(client: TestClient, pt: dict[str, Any]) -> None:
    t = template(client, pt)
    assert t["default_weight_unit"] == "lb"
    assert [e["last"] for e in t["blocks"][0]["exercises"]] == [None, None]

    body = start(t)
    squat = body["blocks"][0]["exercises"][1]
    log(squat, 1, reps=10, weight=40, weight_unit="lb")
    log(squat, 2, reps=8, weight=45, weight_unit="lb")  # the latest
    put(client, new_id(), body)

    last = template(client, pt)["blocks"][0]["exercises"][1]["last"]
    assert (last["reps"], last["weight"], last["weight_unit"]) == (8, 45.0, "lb")


def test_last_time_ignores_deleted_sessions(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt))
    log(body["blocks"][0]["exercises"][1], 1, reps=10)
    session_id = new_id()
    put(client, session_id, body)
    client.delete(f"/sessions/{session_id}")
    assert template(client, pt)["blocks"][0]["exercises"][1]["last"] is None


# Carrying on with a session on another device


def test_each_save_counts_a_revision(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt))
    session_id = new_id()
    assert put(client, session_id, body).json()["revision"] == 1
    assert put(client, session_id, {**body, "base_revision": 1}).json()["revision"] == 2
    listed = client.get("/sessions", params={"finished": False}).json()
    assert [(s["id"], s["revision"]) for s in listed] == [(session_id, 2)]


def test_a_save_from_an_older_copy_is_refused(client: TestClient, pt: dict[str, Any]) -> None:
    body = start(template(client, pt))
    session_id = new_id()
    put(client, session_id, {**body, "device_id": "web"})  # revision 1
    phone = {**body, "device_id": "phone", "base_revision": 1}
    log(phone["blocks"][0]["exercises"][0], 1, "left", reps=12)
    assert put(client, session_id, phone).json()["revision"] == 2

    # The web still has revision 1: it mustn't wipe the phone's set.
    stale = put(client, session_id, {**body, "device_id": "web", "base_revision": 1})
    assert stale.status_code == 412
    sets = client.get(f"/sessions/{session_id}").json()["blocks"][0]["exercises"][0]["sets"]
    assert len(sets) == 1


def test_a_repeated_save_from_the_same_device_is_not_stale(
    client: TestClient, pt: dict[str, Any]
) -> None:
    # The answer to a save was lost, so the phone sends it again from the same base.
    body = {**start(template(client, pt)), "device_id": "phone"}
    session_id = new_id()
    put(client, session_id, body)
    put(client, session_id, {**body, "base_revision": 1})
    again = put(client, session_id, {**body, "base_revision": 1})
    assert again.status_code == 200
    assert again.json()["revision"] == 3


def test_a_save_without_a_base_revision_or_device_is_taken(
    client: TestClient, pt: dict[str, Any]
) -> None:
    # Apps from before revisions.
    body = start(template(client, pt))
    session_id = new_id()
    put(client, session_id, {**body, "device_id": "web"})
    put(client, session_id, {**body, "device_id": "web", "base_revision": 1})
    assert put(client, session_id, body).status_code == 200


def test_a_lost_answer_doesnt_let_the_retry_overwrite_another_device(
    client: TestClient, pt: dict[str, Any]
) -> None:
    # The phone's first upload reached the server, but the answer was lost.
    body = start(template(client, pt))
    session_id = new_id()
    put(client, session_id, {**body, "device_id": "phone"})  # revision 1
    # The web carries on with it and logs a set.
    web = {**body, "device_id": "web", "base_revision": 1}
    log(web["blocks"][0]["exercises"][0], 1, "left", reps=12)
    assert put(client, session_id, web).status_code == 200

    # The phone retries, still without a revision: refused, not overwriting the set.
    retry = put(client, session_id, {**body, "device_id": "phone"})
    assert retry.status_code == 412
    sets = client.get(f"/sessions/{session_id}").json()["blocks"][0]["exercises"][0]["sets"]
    assert len(sets) == 1


def test_a_save_over_one_stored_without_a_device_is_taken(
    client: TestClient, pt: dict[str, Any]
) -> None:
    # Sessions saved before devices were kept, or by an old build: the phone may
    # edit one offline, with no revision for it.
    body = start(template(client, pt))
    session_id = new_id()
    put(client, session_id, body)
    assert put(client, session_id, {**body, "device_id": "phone"}).status_code == 200


def test_a_retry_without_a_base_revision_from_the_same_device_is_taken(
    client: TestClient, pt: dict[str, Any]
) -> None:
    body = {**start(template(client, pt)), "device_id": "phone"}
    session_id = new_id()
    put(client, session_id, body)
    again = put(client, session_id, body)  # the first answer was lost
    assert again.status_code == 200
    assert again.json()["revision"] == 2


def test_resume_brings_what_the_template_did(client: TestClient, pt: dict[str, Any]) -> None:
    earlier = start(template(client, pt), status="completed")
    log(earlier["blocks"][0]["exercises"][1], 1, reps=8, weight=40, weight_unit="lb")
    put(client, new_id(), earlier)

    body = start(template(client, pt))
    log(body["blocks"][0]["exercises"][1], 1, reps=10, weight=45, weight_unit="lb")
    session_id = new_id()
    put(client, session_id, body)

    got = client.get(f"/sessions/{session_id}/resume").json()
    assert got["revision"] == 1
    assert got["default_weight_unit"] == "lb"
    assert {"default_lead_in_s", "default_rest_after_exercise_s"} <= got.keys()
    assert "base_revision" not in got
    squat = got["blocks"][0]["exercises"][1]
    assert len(squat["sets"]) == 1
    # Last time is the earlier workout, not this one's own set.
    assert (squat["last"]["reps"], squat["last"]["weight"]) == (8, 40.0)
    assert squat["last"] in squat["lasts"].values()


def test_resume_of_someone_elses_or_a_deleted_session_is_not_found(
    client: TestClient, pt: dict[str, Any]
) -> None:
    session_id = new_id()
    put(client, session_id, start(template(client, pt)))
    client.delete(f"/sessions/{session_id}")
    assert client.get(f"/sessions/{session_id}/resume").status_code == 404


def test_text_stored_before_the_limits_still_reads_back(
    client: TestClient, db: DbSession, pt: dict[str, Any]
) -> None:
    session_id = new_id()
    assert put(client, session_id, start(template(client, pt))).status_code == 200
    long = "x" * 30_000
    sid = uuid.UUID(session_id)
    db.execute(update(Session).where(Session.id == sid).values(name=long, notes=long))
    blocks = select(SessionBlock.id).where(SessionBlock.session_id == sid)
    db.execute(update(SessionBlock).where(SessionBlock.session_id == sid).values(name=long))
    db.execute(
        update(SessionExercise)
        .where(SessionExercise.session_block_id.in_(blocks))
        .values(notes=long)
    )
    db.expire_all()
    db.flush()

    got = client.get(f"/sessions/{session_id}")
    assert got.status_code == 200
    assert got.json()["notes"] == long
    assert got.json()["blocks"][0]["exercises"][0]["notes"] == long


def test_a_workout_saved_before_the_limits_still_starts_and_saves(
    client: TestClient, db: DbSession, pt: dict[str, Any]
) -> None:
    long = "x" * 30_000
    db.execute(update(Workout).values(name=long))
    db.execute(update(Block).values(name=long))
    db.execute(update(BlockExercise).values(notes=long))
    db.expire_all()

    tpl = template(client, pt)
    assert len(tpl["name"]) == 200
    assert len(tpl["blocks"][0]["name"]) == 200
    assert len(tpl["blocks"][0]["exercises"][0]["notes"]) == 20_000
    assert put(client, new_id(), start(tpl)).status_code == 200
