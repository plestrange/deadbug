"""Tidy every exercise name into one style (see deadbug_api.names).

Run with: uv run python -m deadbug_api.tidy_names [--dry-run]

New and renamed exercises are tidied as they're saved; this is for the ones saved before.
Safe to run again: tidy names stay as they are. A custom exercise keeps its name when the
tidy one would clash with another of that person's exercises.
"""

import argparse
from dataclasses import dataclass, field

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from deadbug_api.models import Exercise
from deadbug_api.names import exercise_name_key, tidy_exercise_name


@dataclass
class Tidied:
    renamed: list[tuple[str, Exercise]] = field(default_factory=list)  # (old name, exercise)
    clashes: list[tuple[Exercise, str]] = field(default_factory=list)  # (exercise, tidy name)


def tidy_all(db: Session) -> Tidied:
    exercises = db.scalars(
        select(Exercise)
        .where(Exercise.deleted_at.is_(None))
        .order_by(Exercise.user_id.nulls_first(), func.lower(Exercise.name), Exercise.id)
    ).all()
    taken = {(e.user_id, e.name_key) for e in exercises if e.user_id is not None}
    result = Tidied()
    for exercise in exercises:
        tidy = tidy_exercise_name(exercise.name)
        if tidy == exercise.name:
            continue
        old_key, new_key = exercise.name_key, exercise_name_key(tidy)
        if exercise.user_id is not None and new_key != old_key:
            if (exercise.user_id, new_key) in taken:
                result.clashes.append((exercise, tidy))
                continue
            taken.discard((exercise.user_id, old_key))
            taken.add((exercise.user_id, new_key))
        old = exercise.name
        exercise.name = tidy
        result.renamed.append((old, exercise))
    db.flush()
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="list changes, save nothing")
    args = parser.parse_args()

    from deadbug_api.db import SessionLocal

    with SessionLocal() as db:
        result = tidy_all(db)
        for old, exercise in result.renamed:
            kind = "library" if exercise.user_id is None else "custom "
            print(f"{kind}  {old}  ->  {exercise.name}")
        for exercise, tidy in result.clashes:
            print(f"kept     {exercise.name}  (would clash as {tidy})")
        if args.dry_run:
            db.rollback()
        else:
            db.commit()
    prefix = "Dry run, nothing saved: " if args.dry_run else ""
    print(f"{prefix}{len(result.renamed)} renamed, {len(result.clashes)} kept to avoid a clash")


if __name__ == "__main__":
    main()
