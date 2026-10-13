# free-exercise-db (text only)

`free-exercise-db.json` is the exercise text from
[yuhonas/free-exercise-db](https://github.com/yuhonas/free-exercise-db), released under the
[Unlicense](https://unlicense.org/) (public domain).

- Source: `dist/exercises.json` at commit `f00c92c7dcf1216a928a52c3706c7ce8e2f71ed5`
  (2026-09-27)
- Trimmed: the `images` field is removed and entries are sorted by `id`. Nothing else changed.

**The images are deliberately left out.** Their origin is unknown and they may be
copyrighted (see the project's issues #2 and #13), so they can't be redistributed.

To update: download `dist/exercises.json` at a newer commit, trim it the same way, update
the commit above, and rerun the import (`uv run python -m deadbug_api.seed.free_exercise_db`).
