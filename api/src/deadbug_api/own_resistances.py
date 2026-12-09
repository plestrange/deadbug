"""Give the kettlebell exercises people made themselves a choice of resistances.

Run with: uv run python -m deadbug_api.own_resistances [--preview]

The library's come from seed/merges.py. --preview only reads: it lists every exercise in use
that either of them changes, and works before the migration too. Safe to run again: a renamed
exercise no longer matches, and one whose new name is taken is left alone.
"""

import argparse

from sqlalchemy import select, text
from sqlalchemy.orm import Session

from deadbug_api.models import Exercise
from deadbug_api.names import exercise_name_key, tidy_exercise_name
from deadbug_api.seed import free_exercise_db
from deadbug_api.seed.merges import FIELDS, MERGED_INTO

# Name: (new name, link group, what it can be done with)
OWN = {
    "Kettlebell sumo squat": ("Sumo squat", "squat", ["bodyweight", "dumbbell", "kettlebell"]),
    "Kettlebell deadlift": ("Deadlift", "deadlift", ["dumbbell", "kettlebell"]),
    "Kettlebell swing": ("Swing", "swing", ["dumbbell", "kettlebell"]),
}

# What weighted sets of these were done with, as people have said, for ones logged before
# sets recorded it: by the exercise's name after the import.
SAID = {"Good morning": "medicine_ball", "Glute bridge": "kettlebell"}

_SAY = [
    text("""
UPDATE set_logs l SET resistance = :said FROM session_exercises se, exercises e
WHERE l.session_exercise_id = se.id AND se.exercise_id = e.id AND e.name = :name
  AND e.user_id IS NULL AND l.weight_kg IS NOT NULL AND l.resistance IS NULL
"""),
    text("""
UPDATE session_exercises se SET resistance = :said FROM exercises e
WHERE se.exercise_id = e.id AND e.name = :name AND e.user_id IS NULL
  AND se.resistance IS NULL AND EXISTS (
    SELECT 1 FROM set_logs l WHERE l.session_exercise_id = se.id AND l.weight_kg IS NOT NULL)
"""),
    text("""
UPDATE block_exercises be SET resistance = :said FROM exercises e
WHERE be.exercise_id = e.id AND e.name = :name AND e.user_id IS NULL
  AND be.resistance IS NULL AND be.tracks_weight
"""),
]

_IN_USE = text("""
SELECT e.name, e.source_ref, e.user_id IS NOT NULL AS own,
  (SELECT string_agg(DISTINCT w.name, ', ') FROM workouts w
     JOIN workout_blocks wb ON wb.workout_id = w.id AND wb.deleted_at IS NULL
     JOIN block_exercises be ON be.block_id = wb.block_id AND be.deleted_at IS NULL
   WHERE be.exercise_id = e.id AND w.is_current AND w.deleted_at IS NULL) AS workouts,
  count(l.id) AS sets, count(l.weight_kg) AS weighted
FROM exercises e
LEFT JOIN session_exercises se ON se.exercise_id = e.id AND se.deleted_at IS NULL
LEFT JOIN set_logs l ON l.session_exercise_id = se.id AND l.deleted_at IS NULL
WHERE e.deleted_at IS NULL
GROUP BY e.id ORDER BY lower(e.name)
""")


def preview(db: Session) -> list[str]:
    """What changes, for exercises in a current workout or with logged sets."""
    # The merge list goes by the source's names, which the import may have changed since.
    source_names = {raw["id"]: tidy_exercise_name(raw["name"]) for raw in free_exercise_db.load()}
    lines = []
    for name, ref, own, workouts, sets, weighted in db.execute(_IN_USE):
        if not workouts and not sets:
            continue
        new, offered = name, None
        if own and name in OWN:
            new, _, offered = OWN[name]
        elif not own and source_names.get(ref, name) in FIELDS:
            source = source_names.get(ref, name)
            shown = FIELDS[MERGED_INTO.get(source, source)]
            new, offered = shown.get("name", name), shown.get("resistances")
        change = f"{name} -> {new}" if new != name else name
        if new in SAID and weighted:
            offered = offered and [*offered, f"weights logged as {SAID[new]}"]
        choice = ", ".join(offered) if offered else "no change" if new == name else "renamed only"
        lines.append(
            f"{change}  [{choice}]  {sets} sets, {weighted} with a weight;"
            f" workouts: {workouts or 'none'}"
        )
    return lines


def apply(db: Session) -> list[tuple[str, Exercise]]:
    changed = []
    for old, (name, group, offered) in OWN.items():
        for exercise in db.scalars(
            select(Exercise).where(
                Exercise.user_id.is_not(None),
                Exercise.deleted_at.is_(None),
                Exercise.name == old,
            )
        ).all():
            if db.scalar(
                select(Exercise.id).where(
                    Exercise.user_id == exercise.user_id,
                    Exercise.deleted_at.is_(None),
                    Exercise.name_key == exercise_name_key(name),
                )
            ):
                continue
            exercise.name = name
            exercise.link_group = group
            exercise.resistances = offered
            exercise.default_resistance = "kettlebell"
            exercise.tracks_weight = True
            exercise.band_kind_id = None
            changed.append((old, exercise))
    for name, said in SAID.items():
        for statement in _SAY:
            db.execute(statement, {"name": name, "said": said})
    db.flush()
    return changed


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--preview", action="store_true", help="list changes, only reading")
    args = parser.parse_args()

    from deadbug_api.db import SessionLocal

    with SessionLocal() as db:
        if args.preview:
            db.execute(text("SET TRANSACTION READ ONLY"))
            print("\n".join(preview(db)))
            return
        for old, exercise in apply(db):
            print(f"{old}  ->  {exercise.name}")
        db.commit()


if __name__ == "__main__":
    main()
