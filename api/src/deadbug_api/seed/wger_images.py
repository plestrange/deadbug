"""Add wger's images to built-in exercises with the same name, and take out any image
wger no longer lets us use.

Run with: uv run python -m deadbug_api.seed.wger_images [--dry-run]

Only images with an allowed license and a named author, and not AI-generated, come in
(see deadbug_api.media). Names must match exactly, ignoring case, punctuation and plurals:
a near match is often a different movement. Other images are added by hand from an
exercise's page. Safe to run again. Uses the media store in the settings, so a deployed
run needs DEADBUG_MEDIA_BUCKET and Google credentials that can write to it.
"""

import argparse
from collections import defaultdict
from dataclasses import dataclass, field

from sqlalchemy import select
from sqlalchemy.orm import Session

from deadbug_api.media import Candidate, MediaStore, Wger, attach, remove
from deadbug_api.models import Exercise, ExerciseMedia
from deadbug_api.models.enums import MediaSource
from deadbug_api.names import exercise_name_key


@dataclass
class Report:
    added: list[str] = field(default_factory=list)
    unchanged: int = 0
    removed: list[str] = field(default_factory=list)


def sync(db: Session, store: MediaStore, source: Wger, dry_run: bool = False) -> Report:
    """Doesn't commit. A dry run changes nothing, in the database or the store."""
    candidates = source.candidates(fresh=True)
    usable = {c.ref for c in candidates}
    report = Report()

    live = db.scalars(
        select(ExerciseMedia).where(
            ExerciseMedia.source == MediaSource.wger, ExerciseMedia.deleted_at.is_(None)
        )
    ).all()
    names = dict(db.execute(select(Exercise.id, Exercise.name)).tuples().all())
    for media in live:
        if media.source_ref not in usable:
            report.removed.append(f"{names.get(media.exercise_id)}: {media.attribution}")
            if not dry_run:
                remove(store, media)
    have = {(m.exercise_id, m.source_ref) for m in live if m.source_ref in usable}

    by_name: dict[str, list[Candidate]] = defaultdict(list)
    for c in candidates:
        by_name[exercise_name_key(c.exercise_name)].append(c)
    builtins = db.scalars(
        select(Exercise).where(Exercise.user_id.is_(None), Exercise.deleted_at.is_(None))
    )
    for exercise in builtins:
        for c in by_name.get(exercise.name_key, []):
            if (exercise.id, c.ref) in have:
                report.unchanged += 1
                continue
            report.added.append(f"{exercise.name}: {c.credit}")
            if not dry_run:
                attach(db, store, source, exercise, c, user_id=None)
    db.flush()
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="report changes, save nothing")
    args = parser.parse_args()

    from deadbug_api.db import SessionLocal
    from deadbug_api.deps import media_store

    source = Wger()
    with SessionLocal() as db:
        report = sync(db, media_store(), source, dry_run=args.dry_run)
        if args.dry_run:
            db.rollback()
        else:
            db.commit()
    for line in report.added:
        print(f"+ {line}")
    for line in report.removed:
        print(f"- {line}")
    left_out = ", ".join(f"{n} {why}" for why, n in source.left_out.most_common())
    prefix = "Dry run, nothing saved: " if args.dry_run else ""
    print(
        f"{prefix}{len(report.added)} added, {report.unchanged} unchanged, "
        f"{len(report.removed)} removed. Left out of wger's images: {left_out or 'none'}"
    )


if __name__ == "__main__":
    main()
