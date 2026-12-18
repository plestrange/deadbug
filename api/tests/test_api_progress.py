"""Progress per exercise: each finished workout's best set, by the exercise's measure."""

import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session as DbSession

from deadbug_api.config import settings
from deadbug_api.models import Exercise
from deadbug_api.models.enums import Sides
from tests.factories import builtin_exercise, custom_exercise, user

DAY1 = datetime(2026, 10, 14, 7, 0, tzinfo=UTC)


def new_id() -> str:
    return str(uuid.uuid4())


@pytest.fixture
def ex(db: DbSession) -> dict[str, Exercise]:
    clamshell = builtin_exercise(db, "Clamshell", ref="Clamshell")
    clamshell.default_sides = Sides.each_side
    plank = builtin_exercise(db, "Side plank", ref="Side_Plank")
    squat = builtin_exercise(db, "Goblet squat", ref="Goblet_Squat")
    db.flush()
    return {"clamshell": clamshell, "plank": plank, "squat": squat}


def workout(
    client: TestClient,
    day: int,
    *exercises: tuple[Exercise, list[dict[str, Any]]],
    status: str = "completed",
    hours: float = 0,
) -> str:
    """Save a workout done on DAY1 + day (and hours), logging these sets of these exercises."""
    started = DAY1 + timedelta(days=day, hours=hours)
    session_id = new_id()
    body = {
        "name": "PT routine",
        "status": status,
        "started_at": started.isoformat(),
        "blocks": [
            {
                "id": new_id(),
                "position": 0,
                "name": "Strength",
                "flow": "circuit",
                "rounds": 3,
                "rest_between_rounds_s": 60,
                "rest_after_block_s": 90,
                "exercises": [
                    {
                        "id": new_id(),
                        "exercise_id": str(exercise.id),
                        "position": i,
                        "tracks_reps": True,
                        "tracks_duration": False,
                        "tracks_weight": False,
                        "tracks_distance": False,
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
                                **values,
                            }
                            for n, values in enumerate(sets)
                        ],
                    }
                    for i, (exercise, sets) in enumerate(exercises)
                ],
            }
        ],
    }
    assert client.put(f"/sessions/{session_id}", json=body).status_code == 200
    return session_id


def values(progress: dict[str, Any]) -> list[float]:
    return [p["value"] for p in progress["points"]]


def test_each_workouts_best_set_by_measure(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(
        client,
        0,
        (ex["clamshell"], [{"reps": 10}, {"reps": 12}]),
        (ex["plank"], [{"duration_s": 30}, {"duration_s": 25}]),
        (ex["squat"], [{"reps": 10, "weight": 35, "weight_unit": "lb"}]),
    )
    workout(
        client,
        2,
        (ex["clamshell"], [{"reps": 15}]),
        (ex["squat"], [{"reps": 8, "weight": 40, "weight_unit": "lb"}, {"reps": 12}]),
    )
    progress = {p["name"]: p for p in client.get("/progress").json()}

    assert values(progress["Clamshell"]) == [12, 15]  # most reps
    assert values(progress["Side plank"]) == [30]  # longest hold
    assert values(progress["Goblet squat"]) == [35, 40]  # heaviest, as entered
    assert [p["measure"] for p in progress.values()] == ["reps", "weight", "duration"]
    assert progress["Goblet squat"]["weight_unit"] == "lb"
    # Most recently done first; the plank was only done on the first day.
    assert list(progress) == ["Clamshell", "Goblet squat", "Side plank"]


def test_weights_show_in_your_unit(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(client, 0, (ex["squat"], [{"reps": 10, "weight": 20, "weight_unit": "kg"}]))
    workout(client, 1, (ex["squat"], [{"reps": 10, "weight": 50, "weight_unit": "lb"}]))
    [squat] = client.get("/progress").json()
    assert (squat["weight_unit"], values(squat)) == ("lb", [44.09, 50])  # the default

    client.patch("/me", json={"default_weight_unit": "kg"})
    [squat] = client.get("/progress").json()
    assert (squat["weight_unit"], values(squat)) == ("kg", [20, 22.68])
    detail = client.get(f"/progress/{ex['squat'].id}").json()
    assert [(s["weight"], s["weight_unit"]) for p in detail["points"] for s in p["sets"]] == [
        (20, "kg"),
        (22.68, "kg"),
    ]


def test_only_finished_live_workouts_count(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(client, 0, (ex["clamshell"], [{"reps": 10}]))
    workout(client, 1, (ex["clamshell"], [{"reps": 11}]), status="abandoned")  # done is done
    workout(client, 2, (ex["clamshell"], [{"reps": 20}]), status="paused")
    deleted = workout(client, 3, (ex["clamshell"], [{"reps": 30}]))
    client.delete(f"/sessions/{deleted}")
    [clamshell] = client.get("/progress").json()
    assert values(clamshell) == [10, 11]


def test_only_your_own(
    client: TestClient, ex: dict[str, Exercise], monkeypatch: pytest.MonkeyPatch
) -> None:
    workout(client, 0, (ex["clamshell"], [{"reps": 10}]))
    monkeypatch.setattr(settings, "dev_user_id", "someone-else")  # sign in as someone else
    assert client.get("/progress").json() == []


def test_one_exercise_with_its_sets(client: TestClient, ex: dict[str, Exercise]) -> None:
    first = workout(client, 0, (ex["clamshell"], [{"reps": 10}, {"reps": 12}]))
    workout(client, 1, (ex["plank"], [{"duration_s": 30}]))
    detail = client.get(f"/progress/{ex['clamshell'].id}").json()
    [point] = detail["points"]
    assert (point["session_id"], point["value"]) == (first, 12)
    assert [s["reps"] for s in point["sets"]] == [10, 12]


def test_an_exercise_not_done_yet(client: TestClient, ex: dict[str, Exercise]) -> None:
    detail = client.get(f"/progress/{ex['plank'].id}").json()
    assert (detail["name"], detail["measure"], detail["points"]) == ("Side plank", "reps", [])


def test_another_users_exercise_is_not_found(client: TestClient, db: DbSession) -> None:
    theirs = custom_exercise(db, user(db, "someone-else"))
    db.flush()
    assert client.get(f"/progress/{theirs.id}").status_code == 404


# Lifting: estimated 1RM, volume and rep maxes.


def lb(reps: int, weight: float) -> dict[str, Any]:
    return {"reps": reps, "weight": weight, "weight_unit": "lb"}


def test_estimated_1rm_and_volume(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(client, 0, (ex["squat"], [lb(5, 100), lb(3, 110), lb(15, 60)]))
    workout(client, 1, (ex["squat"], [lb(15, 60)]))  # too many reps to estimate from
    detail = client.get(f"/progress/{ex['squat'].id}").json()
    first, second = detail["points"]
    # Epley: 3 × 110 gives 110 × 1.1 = 121, more than 5 × 100's 116.67.
    assert first["estimated_1rm"] == 121
    assert first["volume"] == 5 * 100 + 3 * 110 + 15 * 60
    assert (second["estimated_1rm"], second["volume"]) == (None, 900)
    # Reps and holds have neither.
    workout(client, 2, (ex["clamshell"], [{"reps": 10}]))
    [point] = client.get(f"/progress/{ex['clamshell'].id}").json()["points"]
    assert (point["estimated_1rm"], point["volume"]) == (None, None)


def maxes(detail: dict[str, Any]) -> list[tuple[int, float]]:
    return [(r["reps"], r["weight"]) for r in detail["rep_maxes"]]


def test_rep_maxes_from_logged_sets(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(client, 0, (ex["squat"], [lb(3, 180), lb(8, 150)]))
    later = workout(client, 1, (ex["squat"], [lb(5, 185)]))
    detail = client.get(f"/progress/{ex['squat'].id}").json()
    # 5 × 185 raises the 3-rep max, but adds no row for 4 reps, never done.
    assert maxes(detail) == [(3, 185), (5, 185), (8, 150)]
    assert detail["rep_maxes"][0]["session_id"] == later
    # Only on one lift's page, not the overview.
    assert "rep_maxes" not in client.get("/progress").json()[0]


def put_max(client: TestClient, exercise: Exercise, **body: Any) -> str:
    max_id = new_id()
    body = {
        "exercise_id": str(exercise.id),
        "weight_unit": "lb",
        "achieved_on": "2026-01-05",
    } | body
    response = client.put(f"/rep-maxes/{max_id}", json=body)
    assert response.status_code == 204, response.json()
    return max_id


def test_maxes_added_by_hand(client: TestClient, ex: dict[str, Exercise]) -> None:
    ex["squat"].tracks_weight = True
    workout(client, 0, (ex["squat"], [lb(5, 150)]))
    tested = put_max(client, ex["squat"], reps=1, weight=200)
    old = put_max(client, ex["squat"], reps=5, weight=140)  # lighter than one logged since
    detail = client.get(f"/progress/{ex['squat'].id}").json()
    assert maxes(detail) == [(1, 200), (5, 150)]
    assert detail["rep_maxes"][0] == {
        "reps": 1,
        "weight": 200,
        "rep_max_id": tested,
        "achieved_on": "2026-01-05",
        "session_id": None,
        "started_at": None,
    }

    client.delete(f"/rep-maxes/{tested}")
    assert maxes(client.get(f"/progress/{ex['squat'].id}").json()) == [(5, 150)]
    assert client.delete(f"/rep-maxes/{tested}").status_code == 404
    client.delete(f"/rep-maxes/{old}")
    assert maxes(client.get(f"/progress/{ex['squat'].id}").json()) == [(5, 150)]


def test_rep_maxes_screen(client: TestClient, ex: dict[str, Exercise]) -> None:
    ex["squat"].tracks_weight = True
    workout(client, 0, (ex["squat"], [lb(5, 150)]), (ex["clamshell"], [{"reps": 10}]))
    put_max(client, ex["squat"], reps=1, weight=200, achieved_on="2026-12-01")
    [squat] = client.get("/rep-maxes").json()
    assert (squat["name"], squat["latest"]) == ("Goblet squat", "2026-12-01")
    [line] = squat["lines"]
    assert (line["resistance"], line["weight_unit"]) == (None, "lb")
    assert maxes(line) == [(1, 200), (5, 150)]


def test_maxes_are_dated_by_your_day(client: TestClient, ex: dict[str, Exercise]) -> None:
    ex["squat"].tracks_weight = True
    # 9 pm on Oct 14 in Pacific time (UTC-7), which is Oct 15 in UTC.
    evening = workout(client, 0, (ex["squat"], [lb(5, 150)]), hours=21)
    pacific = {"utc_offset_s": -7 * 3600}
    [squat] = client.get("/rep-maxes").json()
    assert squat["latest"] == "2026-10-15"
    [squat] = client.get("/rep-maxes", params=pacific).json()
    assert squat["latest"] == "2026-10-14"

    # The same max added by hand for Oct 14: the earlier one counts, so by UTC the hand
    # one, and by your day a tie, which goes to the workout.
    put_max(client, ex["squat"], reps=5, weight=150, achieved_on="2026-10-14")
    utc = client.get(f"/progress/{ex['squat'].id}").json()["rep_maxes"][0]
    assert utc["session_id"] is None
    local = client.get(f"/progress/{ex['squat'].id}", params=pacific).json()["rep_maxes"][0]
    assert local["session_id"] == evening
    assert client.get("/rep-maxes", params={"utc_offset_s": 15 * 3600}).status_code == 422


def test_a_max_needs_a_weighted_exercise(client: TestClient, ex: dict[str, Exercise]) -> None:
    response = client.put(
        f"/rep-maxes/{new_id()}",
        json={
            "exercise_id": str(ex["clamshell"].id),
            "reps": 5,
            "weight": 10,
            "weight_unit": "lb",
            "achieved_on": "2026-01-05",
        },
    )
    assert response.status_code == 422


def test_rep_maxes_per_resistance(client: TestClient, ex: dict[str, Exercise]) -> None:
    squat = ex["squat"]
    squat.resistances = ["bodyweight", "dumbbell", "kettlebell"]
    squat.default_resistance = "dumbbell"
    workout(client, 0, (squat, [lb(8, 40) | {"resistance": "dumbbell"}]))
    put_max(client, squat, reps=5, weight=53, resistance="kettlebell")
    bad = client.put(
        f"/rep-maxes/{new_id()}",
        json={
            "exercise_id": str(squat.id),
            "resistance": "bodyweight",
            "reps": 5,
            "weight": 10,
            "weight_unit": "lb",
            "achieved_on": "2026-01-05",
        },
    )
    assert bad.status_code == 422
    detail = client.get(f"/progress/{squat.id}").json()
    by = {line["resistance"]: maxes(line) for line in detail["lines"]}
    assert by == {"dumbbell": [(8, 40)], "kettlebell": [(5, 53)]}


# Reps with a hold in each


def test_reps_and_reps_with_a_hold_are_separate_lines(
    client: TestClient, ex: dict[str, Exercise]
) -> None:
    clamshell = ex["clamshell"]
    workout(client, 0, (clamshell, [{"reps": 12}, {"reps": 12}]))
    workout(client, 1, (clamshell, [{"reps": 3, "duration_s": 10}, {"reps": 4, "duration_s": 8}]))
    workout(client, 2, (clamshell, [{"reps": 3, "duration_s": 12}]))
    progress = {p["name"]: p for p in client.get("/progress").json()}["Clamshell"]
    lines = {line["held"]: line for line in progress["lines"]}
    assert lines[False]["measure"] == "reps"
    assert values(lines[False]) == [12]
    # Held: judged by the hold, with the reps done at it.
    assert lines[True]["measure"] == "duration"
    assert values(lines[True]) == [10, 12]
    assert [(p["reps"], p["duration_s"]) for p in lines[True]["points"]] == [(3, 10), (3, 12)]
    # The most recent first, repeated at the top.
    assert progress["held"] is True
    assert [line["held"] for line in progress["lines"]] == [True, False]


def test_done_one_way_only_is_one_line(client: TestClient, ex: dict[str, Exercise]) -> None:
    workout(client, 0, (ex["clamshell"], [{"reps": 3, "duration_s": 10}]))
    workout(client, 0, (ex["plank"], [{"duration_s": 30}]))
    progress = {p["name"]: p for p in client.get("/progress").json()}
    assert progress["Clamshell"]["held"] is True
    assert progress["Clamshell"].get("lines", []) == []
    # A plain hold has no reps: not held, judged by the hold as before.
    assert (progress["Side plank"]["held"], progress["Side plank"]["measure"]) == (
        False,
        "duration",
    )


def test_one_exercises_detail_splits_too(client: TestClient, ex: dict[str, Exercise]) -> None:
    clamshell = ex["clamshell"]
    workout(client, 0, (clamshell, [{"reps": 12}]))
    workout(client, 1, (clamshell, [{"reps": 3, "duration_s": 10}]))
    detail = client.get(f"/progress/{clamshell.id}").json()
    assert sorted(len(line["points"][0]["sets"]) for line in detail["lines"]) == [1, 1]


def test_a_hold_exercise_merged_into_the_plain_one(client: TestClient, db: DbSession) -> None:
    """Production since the Bird dog merge (Dec 2026): an own "with a hold" exercise was
    folded into the plain one by setting merged_into_id. It leaves the list, and its sets,
    even ones a phone still uploads under the old id, are the plain one's held line.

    The merge (merge_holds.py, removed after it ran; see git history) also changed rows.
    Undoing it means reversing each change, and only for rows from before the merge (the
    hold exercise's own workouts ran Dec 10-12, 2026): later held Bird dog sets belong to
    Bird dog.
    - Block entries and session exercises: all of the hold exercise's were moved to the
      plain one, with resistance cleared (it was bodyweight). They're the plain one's rows
      with tracks_duration from before the merge; it had none of its own.
    - Set logs under those session exercises: resistance cleared.
    - Rep maxes: moved to the plain exercise.
    - Notes: the hold's note was moved whole if the plain one had none, or else added to
      the end of the plain one's note (and the hold's soft-deleted).
    - The hold exercise: merged_into_id set, default_resistance bodyweight.
    """
    me = user(db, settings.dev_user_id)
    plain = custom_exercise(db, me, "Bird dog")
    hold = custom_exercise(db, me, "Bird dog (hold)")
    hold.tracks_reps, hold.tracks_duration = False, True
    # As it was: bodyweight, which a merged exercise must name.
    hold.resistances, hold.default_resistance = ["bodyweight"], "bodyweight"
    db.flush()
    workout(client, 0, (plain, [{"reps": 12}]))
    workout(client, 1, (plain, [{"reps": 3, "duration_s": 10}]))
    hold.merged_into_id = plain.id
    db.flush()
    workout(client, 2, (hold, [{"reps": 3, "duration_s": 12}]))  # a phone with the old id

    assert "Bird dog (hold)" not in [e["name"] for e in client.get("/exercises").json()]
    progress = {p["name"]: p for p in client.get("/progress").json()}
    assert "Bird dog (hold)" not in progress
    lines = {line["held"]: line for line in progress["Bird dog"]["lines"]}
    assert (lines[False]["measure"], values(lines[False])) == ("reps", [12])
    assert (lines[True]["measure"], values(lines[True])) == ("duration", [10, 12])
