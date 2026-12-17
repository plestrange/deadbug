"""Progress per exercise, calculated from the logged sets of finished workouts.

Each workout an exercise was done in is one point: its best set, by the exercise's measure.
The measure is the heaviest weight if any set had one, else the band if any set had one,
else the longest hold if any set was timed, else the most reps. Nothing derived is stored.

By band, the best set is on the heaviest band (the lightest, if the band assists), then with
the most reps or the longest hold on it; the point's value is that band's place in its set.

An exercise done with several things (deadbug_api.resistance) has a line for each, with its
own measure, since 15 bodyweight reps and 8 with a kettlebell don't compare.

Reps with a hold in each (a set with both reps and seconds, e.g. 3 bird dogs held 10 s) don't
compare with straight reps either: an exercise done both ways has a "held" line beside the
plain one, judged by the hold.

By weight, each point also has an estimated one-rep max and the workout's volume, and one
exercise's lines have a rep-max table: for each rep count you've done, the heaviest weight
lifted for that many reps or more, from logged sets and maxes added by hand (rep_maxes).

A bodyweight lift (loaded_bodyweight) is by the weight added, below zero if assisted and zero
with none. It has no estimate or volume: those would need your own weight.
"""

import uuid
from collections import defaultdict
from collections.abc import Iterable
from datetime import UTC, date, datetime, timedelta
from decimal import Decimal
from typing import Annotated, Any, Literal

from fastapi import Query
from sqlalchemy import select

from deadbug_api import bands, resistance, schemas
from deadbug_api.models import (
    Exercise,
    RepMax,
    Session,
    SessionBlock,
    SessionExercise,
    SetLog,
    User,
)
from deadbug_api.models.enums import SessionStatus, WeightUnit
from deadbug_api.sessions import SET_FIELDS
from deadbug_api.units import from_kg

Measure = Literal["weight", "band", "duration", "reps"]

UNFINISHED = (SessionStatus.in_progress, SessionStatus.paused)

UtcOffset = Annotated[
    int,
    Query(
        ge=-14 * 3600,
        le=14 * 3600,
        description="Your time zone's offset from UTC, in seconds, to date workouts by your "
        "day (as maxes added by hand are). UTC if not given.",
    ),
]


# Rep counts the rep-max table has rows for; and the most reps an estimate is made from,
# since past about a dozen the formula drifts.
TABLE_REPS = 20
ESTIMATE_REPS = 12


def _logged(user: User, exercise_id: uuid.UUID | None = None):
    """Live sets from your finished, live workouts, with their exercise and workout."""
    query = (
        select(
            SetLog,
            resistance.shown_id,
            resistance.of_set(),
            Session.id,
            Session.started_at,
        )
        .join(SessionExercise, SessionExercise.id == SetLog.session_exercise_id)
        .join(Exercise, Exercise.id == SessionExercise.exercise_id)
        .join(SessionBlock, SessionBlock.id == SessionExercise.session_block_id)
        .join(Session, Session.id == SessionBlock.session_id)
        .where(
            Session.user_id == user.id,
            Session.status.not_in(UNFINISHED),
            Session.deleted_at.is_(None),
            SessionBlock.deleted_at.is_(None),
            SessionExercise.deleted_at.is_(None),
            SetLog.deleted_at.is_(None),
        )
        .order_by(Session.started_at, Session.id, SetLog.completed_at, SetLog.round)
    )
    if exercise_id is not None:
        query = query.where(resistance.shown_id == exercise_id)
    return query


def measure_of(sets: list[SetLog], exercise: Exercise) -> Measure:
    """What a set is judged by: from what was logged, or the exercise's defaults if nothing was."""
    if any(s.weight_kg is not None for s in sets):
        return "weight"
    if any(s.band_id is not None for s in sets):
        return "band"
    if any(s.duration_s is not None for s in sets):
        return "duration"
    if sets:
        return "reps"
    if exercise.tracks_weight:
        return "weight"
    if exercise.band_kind_id is not None:
        return "band"
    return "duration" if exercise.tracks_duration and not exercise.tracks_reps else "reps"


def estimated_1rm(kg: Decimal, reps: int) -> Decimal:
    """Epley's formula; a single is its own max."""
    return kg if reps == 1 else kg * (1 + Decimal(reps) / 30)


def _kg(s: SetLog, done_with: str | None) -> Decimal | None:
    """A set's weight; plain bodyweight is none added."""
    if s.weight_kg is None and done_with == resistance.LOADED:
        return Decimal(0)
    return s.weight_kg


def _weighed(
    sets: Iterable[SetLog], done_with: str | None = None
) -> list[tuple[SetLog, Decimal, int]]:
    """The sets with a weight and reps, each with its weight in kg and its reps."""
    return [(s, kg, s.reps) for s in sets if (kg := _kg(s, done_with)) is not None and s.reps]


def _day(started_at: datetime, offset: timedelta) -> date:
    """The day a workout started on, in the time zone [offset] from UTC."""
    return (started_at.astimezone(UTC) + offset).date()


def rep_maxes(
    by_session: dict[uuid.UUID, tuple[Any, list[SetLog]]],
    manual: list[RepMax],
    unit: WeightUnit,
    done_with: str | None = None,
    offset: timedelta = timedelta(0),
) -> list[dict[str, Any]]:
    """One row per rep count done, up to TABLE_REPS: the heaviest weight for that many reps
    or more, the earliest if tied. So 5 × 185 raises a 3-rep max of 180, but adds no 4-rep
    row if you've never done 4. [offset]: your time zone's, to date workouts by your day,
    as maxes added by hand are."""
    done: list[tuple[int, Decimal, date, dict[str, Any]]] = [
        (reps, kg, _day(started_at, offset), {"session_id": sid, "started_at": started_at})
        for sid, (started_at, sets) in by_session.items()
        for _, kg, reps in _weighed(sets, done_with)
    ] + [
        (m.reps, m.weight_kg, m.achieved_on, {"rep_max_id": m.id, "achieved_on": m.achieved_on})
        for m in manual
    ]
    rows = []
    for reps in sorted({r for r, *_ in done if r <= TABLE_REPS}):
        _, kg, _, source = max(
            (d for d in done if d[0] >= reps), key=lambda d: (d[1], -d[2].toordinal())
        )
        rows.append({"reps": reps, "weight": from_kg(kg, unit), **source})
    return rows


def _line(
    exercise: Exercise,
    done_with: str | None,
    by_session: dict[uuid.UUID, tuple[Any, list[SetLog]]],
    with_sets: bool,
    unit: WeightUnit,
    rank: dict[uuid.UUID, int],
    manual: list[RepMax] | None = None,
    held: bool = False,
    offset: timedelta = timedelta(0),
) -> dict[str, Any]:
    """Weights are in [unit], the user's chosen unit, whatever they were entered in. [rank]
    is each band's place in its set. [manual] are maxes added by hand, given only when the
    rep-max table is wanted. [held]: these are sets of reps with a hold in each."""
    all_sets = [s for _, sets in by_session.values() for s in sets]
    loaded = done_with == resistance.LOADED
    if loaded or manual and not all_sets:
        measure = "weight"
    else:
        measure = measure_of(all_sets, exercise)

    def place(s: SetLog) -> int:
        """The set's band's place in its set of bands; 0 without one."""
        return 0 if s.band_id is None else rank.get(s.band_id, 0)

    def best_on_band(sets: list[SetLog]) -> SetLog | None:
        banded = [s for s in sets if s.band_id is not None]
        if not banded:
            return None

        def key(s: SetLog) -> tuple[int, int]:
            return (-place(s) if exercise.band_assists else place(s), s.reps or s.duration_s or 0)

        return max(banded, key=key)

    def best(sets: list[SetLog]) -> Decimal | int | None:
        if measure == "band":
            top = best_on_band(sets)
            return None if top is None else place(top)
        if measure == "weight":
            weights = [_kg(s, done_with) for s in sets]
            kg = max((w for w in weights if w is not None), default=None)
            return None if kg is None else from_kg(kg, unit)
        values = [s.duration_s if measure == "duration" else s.reps for s in sets]
        return max((v for v in values if v is not None), default=None)

    points = []
    for session_id, (started_at, sets) in by_session.items():
        value = best(sets)
        if value is None:
            continue  # e.g. reps logged once for an exercise now judged by weight
        point: dict[str, Any] = {
            "session_id": session_id,
            "started_at": started_at,
            "value": value,
        }
        if measure == "band" and (top_band := best_on_band(sets)) is not None:
            point |= {
                "band_id": top_band.band_id,
                "reps": top_band.reps,
                "duration_s": top_band.duration_s,
            }
        if held and measure == "duration":
            # The longest hold, with the most reps at it.
            top = max(sets, key=lambda s: (s.duration_s or 0, s.reps or 0))
            point |= {"reps": top.reps, "duration_s": top.duration_s}
        if measure == "weight" and not loaded:
            weighed = _weighed(sets)
            estimates = [
                estimated_1rm(kg, reps) for _, kg, reps in weighed if reps <= ESTIMATE_REPS
            ]
            volume = sum((kg * reps for _, kg, reps in weighed), Decimal(0))
            point |= {
                "estimated_1rm": from_kg(max(estimates), unit) if estimates else None,
                "volume": from_kg(volume, unit) if weighed else None,
            }
        if with_sets:
            point["sets"] = [
                {
                    "id": s.id,
                    **{f: getattr(s, f) for f in SET_FIELDS},
                    "resistance": done_with,
                    "weight": None if s.weight_kg is None else from_kg(s.weight_kg, unit),
                    "weight_unit": None if s.weight_kg is None else unit,
                    "weight_kg": s.weight_kg,
                }
                for s in sets
            ]
        points.append(point)
    line = {
        "resistance": done_with,
        "measure": measure,
        "weight_unit": unit if measure == "weight" else None,
        "band_assists": measure == "band" and exercise.band_assists,
        "held": held,
        "points": points,
    }
    if manual is not None and measure == "weight":
        line["rep_maxes"] = rep_maxes(by_session, manual, unit, done_with, offset)
    return line


# One exercise's sets: resistance -> workout ID -> (when it started, its sets), in order.
Lines = dict[str | None, dict[uuid.UUID, tuple[Any, list[SetLog]]]]


def _by_exercise(db, query) -> dict[uuid.UUID, Lines]:
    grouped: dict[uuid.UUID, Lines] = defaultdict(lambda: defaultdict(dict))
    for log, exercise_id, done_with, session_id, started_at in db.execute(query):
        grouped[exercise_id][done_with].setdefault(session_id, (started_at, []))[1].append(log)
    return grouped


def _progress(
    exercise: Exercise,
    by_resistance: Lines,
    with_sets: bool,
    unit: WeightUnit,
    rank,
    manual: list[RepMax] | None = None,
    offset: timedelta = timedelta(0),
) -> dict[str, Any]:
    """[manual]: maxes added by hand, given only when rep-max tables are wanted. [offset]:
    your time zone's, for the days of maxes."""
    sessions_by: dict[str | None, dict] = defaultdict(dict)
    for done_with, sessions in by_resistance.items():
        # One line, even if it once had a choice.
        key = None if not exercise.resistances else done_with or exercise.default_resistance
        line_sessions = sessions_by[key]
        for session_id, (started_at, sets) in sessions.items():
            line_sessions.setdefault(session_id, (started_at, []))[1].extend(sets)
    manual_by: dict[str | None, list[RepMax]] = defaultdict(list)
    for m in manual or []:
        key = resistance.in_use(exercise, m.resistance, weight=True)
        manual_by[key if exercise.resistances else None].append(m)
    # Each resistance's sets, straight and with a hold in each rep, as separate lines.
    parts: list[tuple[str | None, bool, dict]] = []
    for done_with in [*sessions_by, *(r for r in manual_by if r not in sessions_by)]:
        plain: dict = {}
        held: dict = {}
        for session_id, (started_at, sets) in sorted(
            sessions_by[done_with].items(), key=lambda s: s[1][0]
        ):
            for s in sets:
                part = held if s.reps is not None and s.duration_s is not None else plain
                part.setdefault(session_id, (started_at, []))[1].append(s)
        if plain or not held:
            parts.append((done_with, False, plain))
        if held:
            parts.append((done_with, True, held))
    lines = [
        _line(
            exercise,
            done_with,
            sessions,
            with_sets,
            unit,
            rank,
            None if manual is None or held else manual_by[done_with],
            held=held,
            offset=offset,
        )
        for done_with, held, sessions in parts
    ]
    if not exercise.resistances and len(lines) <= 1:
        line = (
            lines[0]
            if lines
            else _line(exercise, None, {}, with_sets, unit, rank, manual, offset=offset)
        )
        return {"exercise_id": exercise.id, "name": exercise.name, **line}
    lines = [line for line in lines if line["points"] or line.get("rep_maxes")]
    # Most recently used first; any with only maxes added by hand come last.
    used = [line for line in lines if line["points"]]
    used.sort(key=lambda line: line["points"][-1]["started_at"], reverse=True)
    lines = used + [line for line in lines if not line["points"]]
    first = (
        lines[0]
        if lines
        else _line(exercise, None, {}, with_sets, unit, rank, manual, offset=offset)
    )
    return {"exercise_id": exercise.id, "name": exercise.name, **first, "lines": lines}


def _latest(line: dict[str, Any], offset: timedelta) -> date:
    """When a line's newest max was set."""
    return max(r.get("achieved_on") or _day(r["started_at"], offset) for r in line["rep_maxes"])


def all_progress(db, user: User) -> list[schemas.ExerciseProgress]:
    """Every exercise you've logged, most recently done first."""
    grouped = _by_exercise(db, _logged(user))
    exercises = db.scalars(select(Exercise).where(Exercise.id.in_(list(grouped))))
    exercises = {e.id: e for e in exercises}
    rank = _ranks(db, grouped.values())
    progress = [
        schemas.ExerciseProgress.model_validate(
            _progress(exercises[ex_id], lines, False, user.default_weight_unit, rank)
        )
        for ex_id, lines in grouped.items()
    ]
    progress = [p for p in progress if p.points]
    return sorted(progress, key=lambda p: (-p.points[-1].started_at.timestamp(), p.name))


def exercise_progress(
    db, user: User, exercise: Exercise, offset: timedelta = timedelta(0)
) -> schemas.ExerciseProgressDetail:
    lines = _by_exercise(db, _logged(user, exercise.id)).get(exercise.id, {})
    manual = _manual(db, user).get(exercise.id, [])
    return schemas.ExerciseProgressDetail.model_validate(
        _progress(
            exercise, lines, True, user.default_weight_unit, _ranks(db, [lines]), manual, offset
        )
    )


def _manual(db, user: User) -> dict[uuid.UUID, list[RepMax]]:
    """Your live maxes added by hand, by exercise."""
    grouped: dict[uuid.UUID, list[RepMax]] = defaultdict(list)
    for m in db.scalars(
        select(RepMax).where(RepMax.user_id == user.id, RepMax.deleted_at.is_(None))
    ):
        grouped[m.exercise_id].append(m)
    return grouped


def all_rep_maxes(
    db, user: User, offset: timedelta = timedelta(0)
) -> list[schemas.ExerciseRepMaxes]:
    """Every lift with a max, the most recently set first."""
    grouped = _by_exercise(db, _logged(user))
    manual = _manual(db, user)
    ids = set(grouped) | set(manual)
    exercises = {e.id: e for e in db.scalars(select(Exercise).where(Exercise.id.in_(ids)))}
    unit = user.default_weight_unit
    found = []
    for ex_id in ids:
        progress = _progress(
            exercises[ex_id], grouped.get(ex_id, {}), False, unit, {}, manual.get(ex_id, []), offset
        )
        lines = progress.get("lines") or [progress]
        lines = [line for line in lines if line.get("rep_maxes")]
        if lines:
            found.append(
                {
                    "exercise_id": ex_id,
                    "name": progress["name"],
                    "latest": max(_latest(line, offset) for line in lines),
                    "lines": lines,
                }
            )
    found.sort(key=lambda e: (-e["latest"].toordinal(), e["name"]))
    return [schemas.ExerciseRepMaxes.model_validate(e) for e in found]


def _ranks(db, grouped) -> dict[uuid.UUID, int]:
    """Each logged band's place in its set."""
    return bands.ranks(
        db,
        {
            s.band_id
            for lines in grouped
            for sessions in lines.values()
            for _, sets in sessions.values()
            for s in sets
        }
        - {None},
    )
