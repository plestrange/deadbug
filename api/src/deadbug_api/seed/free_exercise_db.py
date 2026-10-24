"""Import the built-in exercise library from free-exercise-db (text only).

Run with: uv run python -m deadbug_api.seed.free_exercise_db [--dry-run]

Safe to run again: exercises are matched on source_ref, so a re-import updates changed rows,
adds new ones and soft-deletes ones the source dropped. Custom exercises and notes are
never touched.
"""

import argparse
import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from deadbug_api.models import Exercise
from deadbug_api.models.enums import ExerciseSource, Sides
from deadbug_api.names import tidy_exercise_name

DATA_FILE = Path(__file__).parent / "data" / "free-exercise-db.json"

# Equipment where the load is worth recording.
WEIGHTED_EQUIPMENT = {
    "barbell",
    "dumbbell",
    "cable",
    "machine",
    "kettlebells",
    "e-z curl bar",
    "medicine ball",
}
ALTERNATING = re.compile(r"\balternat", re.IGNORECASE)
ONE_SIDE = re.compile(r"\b(one|single)[- ](arm|leg|legged)\b|\bunilateral\b", re.IGNORECASE)


def to_fields(raw: dict[str, Any]) -> dict[str, Any]:
    """Map one free-exercise-db entry to exercises columns.

    The source has no metric or side information, so both are guessed:
    - stretches, cardio and static holds track duration; everything else tracks reps
    - cardio also tracks distance; loaded equipment (not cardio machines) tracks weight
    - "Alternating ..." is alternating; "One-arm", "Single-leg" etc. is each side
    These only pre-fill a workout entry, where they can be changed.
    """
    timed = raw["category"] in {"stretching", "cardio"} or raw["force"] == "static"
    if ALTERNATING.search(raw["name"]):
        default_sides = Sides.alternating
    elif ONE_SIDE.search(raw["name"]):
        default_sides = Sides.each_side
    else:
        default_sides = Sides.both_together
    muscles = list(dict.fromkeys(raw["primaryMuscles"] + raw["secondaryMuscles"]))
    return {
        "name": tidy_exercise_name(raw["name"]),
        "description": None,
        "instructions": "\n".join(raw["instructions"]) or None,
        "tracks_reps": not timed,
        "tracks_duration": timed,
        "tracks_weight": raw["category"] not in {"stretching", "cardio"}
        and raw["equipment"] in WEIGHTED_EQUIPMENT,
        "tracks_distance": raw["category"] == "cardio",
        "default_sides": default_sides,
        "equipment": raw["equipment"],
        "muscles": muscles,
    }


@dataclass
class Counts:
    added: int = 0
    updated: int = 0
    unchanged: int = 0
    removed: int = 0


def sync(db: Session, entries: list[dict[str, Any]]) -> Counts:
    """Make the live free-exercise-db rows match the entries. Doesn't commit."""
    existing = {
        ex.source_ref: ex
        for ex in db.scalars(
            select(Exercise).where(
                Exercise.source == ExerciseSource.free_exercise_db,
                Exercise.deleted_at.is_(None),
            )
        )
    }
    counts = Counts()
    for raw in entries:
        fields = to_fields(raw)
        ex = existing.pop(raw["id"], None)
        if ex is None:
            db.add(Exercise(source=ExerciseSource.free_exercise_db, source_ref=raw["id"], **fields))
            counts.added += 1
        elif all(getattr(ex, k) == v for k, v in fields.items()):
            counts.unchanged += 1
        else:
            for k, v in fields.items():
                setattr(ex, k, v)
            counts.updated += 1
    # Whatever is left was dropped from the source. Soft-delete it, so workouts and
    # history that use it keep working.
    for ex in existing.values():
        ex.deleted_at = func.now()
        counts.removed += 1
    db.flush()
    return counts


def load(path: Path = DATA_FILE) -> list[dict[str, Any]]:
    return json.loads(path.read_text())


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="report changes, save nothing")
    args = parser.parse_args()

    from deadbug_api.db import SessionLocal

    with SessionLocal() as db:
        counts = sync(db, load())
        if args.dry_run:
            db.rollback()
        else:
            db.commit()
    prefix = "Dry run, nothing saved: " if args.dry_run else ""
    print(
        f"{prefix}{counts.added} added, {counts.updated} updated, "
        f"{counts.unchanged} unchanged, {counts.removed} removed"
    )


if __name__ == "__main__":
    main()
