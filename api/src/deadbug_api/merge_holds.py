"""Fold your own "with a hold" exercises into the plain one, now that holding each rep is a
choice in each workout (reps plus seconds) rather than another exercise.

Run with: uv run python -m deadbug_api.merge_holds [--preview]

--preview only reads: for each pair found, what moves. Applying moves the hold exercise's
workout entries, past sets and notes to the plain one, clears the resistance they named
(the plain exercise has no choice of one), and marks the hold exercise merged into it, so it
leaves the exercise list and a device still holding its ID can upload it.

To undo: the plain exercise's workout entries and session exercises with tracks_duration came
from the hold one (it had none of its own before); point them back and clear merged_into_id.
Safe to run again: a merged exercise is skipped.
"""

import argparse

from sqlalchemy import func, select, text, update
from sqlalchemy.orm import Session

from deadbug_api.models import BlockExercise, Exercise, ExerciseNote, RepMax, SessionExercise
from deadbug_api.names import exercise_name_key

# Your own exercise -> the one it folds into, by name.
MERGES = {"Bird dog (hold)": "Bird dog"}

_ENTRIES = text("""
SELECT w.name AS workout, b.name AS block, be.target_reps, be.target_duration_s, be.sides
FROM block_exercises be
JOIN blocks b ON b.id = be.block_id AND b.deleted_at IS NULL
JOIN workout_blocks wb ON wb.block_id = b.id AND wb.deleted_at IS NULL
JOIN workouts w ON w.id = wb.workout_id AND w.is_current AND w.deleted_at IS NULL
WHERE be.exercise_id = :id AND be.deleted_at IS NULL
ORDER BY w.name
""")

_HISTORY = text("""
SELECT count(DISTINCT s.id) AS workouts, count(l.id) AS sets,
  min(s.started_at)::date AS first, max(s.started_at)::date AS last,
  count(DISTINCT s.id) FILTER (WHERE s.status IN ('in_progress', 'paused')) AS unfinished
FROM session_exercises se
JOIN session_blocks sb ON sb.id = se.session_block_id AND sb.deleted_at IS NULL
JOIN sessions s ON s.id = sb.session_id AND s.deleted_at IS NULL
LEFT JOIN set_logs l ON l.session_exercise_id = se.id AND l.deleted_at IS NULL
WHERE se.exercise_id = :id AND se.deleted_at IS NULL
""")


def pairs(db: Session) -> list[tuple[Exercise, Exercise]]:
    """(hold exercise, plain exercise) for each of MERGES someone has both of."""
    found = []
    for old_name, new_name in MERGES.items():
        for old in db.scalars(
            select(Exercise).where(
                Exercise.user_id.is_not(None),
                Exercise.deleted_at.is_(None),
                Exercise.merged_into_id.is_(None),
                Exercise.name_key == exercise_name_key(old_name),
            )
        ):
            new = db.scalar(
                select(Exercise).where(
                    Exercise.user_id == old.user_id,
                    Exercise.deleted_at.is_(None),
                    Exercise.merged_into_id.is_(None),
                    Exercise.name_key == exercise_name_key(new_name),
                )
            )
            if new is not None:
                found.append((old, new))
    return found


def preview(db: Session) -> list[str]:
    lines = []
    for old, new in pairs(db):
        lines.append(f"{old.name}  ->  {new.name}")
        for e in db.execute(_ENTRIES, {"id": old.id}).mappings():
            lines.append(
                f"  workout {e['workout']} ({e['block']}): {e['target_reps']} reps,"
                f" hold each rep {e['target_duration_s']} s, {e['sides']}"
            )
        h = db.execute(_HISTORY, {"id": old.id}).mappings().one()
        if h["workouts"]:
            lines.append(
                f"  history: {h['sets']} sets in {h['workouts']} workouts,"
                f" {h['first']} to {h['last']}"
            )
        if h["unfinished"]:
            lines.append(f"  {h['unfinished']} unfinished workout(s) use it")
        notes = [n for n in _notes(db, old) if n.note.strip()]
        if notes:
            lines.append(f"  notes: {notes[0].note.strip()!r}")
        lines.append(f"  {new.name} keeps its own {len(_notes(db, new))} note(s) and history")
    return lines or ["Nothing to merge."]


def _notes(db: Session, exercise: Exercise) -> list[ExerciseNote]:
    return list(
        db.scalars(
            select(ExerciseNote).where(
                ExerciseNote.exercise_id == exercise.id, ExerciseNote.deleted_at.is_(None)
            )
        )
    )


def apply(db: Session) -> list[tuple[Exercise, Exercise]]:
    done = pairs(db)
    for old, new in done:
        for model in (BlockExercise, SessionExercise):
            db.execute(
                update(model)
                .where(model.exercise_id == old.id)
                .values(exercise_id=new.id, resistance=None)
            )
        db.execute(
            text("""
UPDATE set_logs l SET resistance = NULL FROM session_exercises se
WHERE l.session_exercise_id = se.id AND se.exercise_id = :new AND se.tracks_duration
"""),
            {"new": new.id},
        )
        db.execute(update(RepMax).where(RepMax.exercise_id == old.id).values(exercise_id=new.id))
        mine = _notes(db, new)
        for note in _notes(db, old):
            if not note.note.strip():
                continue
            if mine:  # one note per exercise: add it to the end
                mine[0].note = f"{mine[0].note.rstrip()}\n\n{note.note.strip()}"
                note.deleted_at = func.now()
            else:
                note.exercise_id = new.id
        old.default_resistance = old.default_resistance or "bodyweight"
        old.merged_into_id = new.id
    db.flush()
    return done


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
        for old, new in apply(db):
            print(f"{old.name}  ->  {new.name}")
        db.commit()


if __name__ == "__main__":
    main()
