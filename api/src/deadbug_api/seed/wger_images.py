"""Take out any wger image that wger no longer lets us use.

Run with: uv run python -m deadbug_api.seed.wger_images [--dry-run]

Images only come in by hand, from "Find an image" on an exercise's page, so someone looks
at each one first: wger's AI-generated flag is set by whoever uploaded the image and is
sometimes missing. This adds nothing. It removes images whose license, author or AI flag
has since changed so that they're no longer allowed (see deadbug_api.media). Safe to run
again. Uses the media store in the settings, so a deployed run needs DEADBUG_MEDIA_BUCKET
and Google credentials that can write to it.
"""

import argparse
from dataclasses import dataclass, field

from sqlalchemy import select
from sqlalchemy.orm import Session

from deadbug_api.media import MediaStore, Wger, remove
from deadbug_api.models import Exercise, ExerciseMedia
from deadbug_api.models.enums import MediaSource


@dataclass
class Report:
    kept: int = 0
    removed: list[str] = field(default_factory=list)


def sync(db: Session, store: MediaStore, source: Wger, dry_run: bool = False) -> Report:
    """Doesn't commit. A dry run changes nothing, in the database or the store."""
    usable = {c.ref for c in source.candidates(fresh=True)}
    report = Report()
    live = db.scalars(
        select(ExerciseMedia).where(
            ExerciseMedia.source == MediaSource.wger, ExerciseMedia.deleted_at.is_(None)
        )
    ).all()
    names = dict(db.execute(select(Exercise.id, Exercise.name)).tuples().all())
    for media in live:
        if media.source_ref in usable:
            report.kept += 1
            continue
        report.removed.append(f"{names.get(media.exercise_id)}: {media.attribution}")
        if not dry_run:
            remove(store, media)
    db.flush()
    return report


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--dry-run", action="store_true", help="report changes, save nothing")
    args = parser.parse_args()

    from deadbug_api.db import SessionLocal
    from deadbug_api.deps import media_store

    with SessionLocal() as db:
        report = sync(db, media_store(), Wger(), dry_run=args.dry_run)
        if args.dry_run:
            db.rollback()
        else:
            db.commit()
    for line in report.removed:
        print(f"- {line}")
    prefix = "Dry run, nothing saved: " if args.dry_run else ""
    print(f"{prefix}{report.kept} kept, {len(report.removed)} removed.")


if __name__ == "__main__":
    main()
