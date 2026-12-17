# Dead Bug API

FastAPI backend for Dead Bug. Python 3.12, managed with [uv](https://docs.astral.sh/uv/).

## Run locally

```sh
docker compose up -d                       # from the repo root: local Postgres on port 5432
cd api
uv sync                                    # create .venv and install dependencies
uv run uvicorn deadbug_api.main:app --reload
```

Then open http://localhost:8000/docs for the interactive API docs.

### Signing in

Requests carry a Firebase ID token, `Authorization: Bearer <token>`, from Google sign-in in
the app. The API checks Google's signature, the expiry, and that the token was issued for
`DEADBUG_FIREBASE_PROJECT_ID`; the token's user ID is the user (created on first sign-in).
See `src/deadbug_api/auth.py`.

For local development there's also a shared key: put one in `api/.env` as
`DEADBUG_DEV_API_KEY=...` and send it in an `X-API-Key` header (the docs page's "Authorize"
button does this). Requests then act as one development user. It's never set in production,
so the key can't be used there.

### Endpoints

| Path | What |
|---|---|
| `/exercises` | The library: built-ins plus your own. Search, create, edit, duplicate, notes |
| `/workouts` | Workout plans. `PUT` saves an edited workout, including blocks edited inside it, as a new version |
| `/blocks` | Reusable blocks. `PUT` saves a new version and updates every workout using it |

Saving a version that's no longer current returns `409`; reload and try again. See
`src/deadbug_api/plans.py` for how versions and shared blocks are saved.

## Database migrations

The tables are defined as SQLAlchemy models in `src/deadbug_api/models/` and created by
Alembic migrations in `migrations/versions/`.

```sh
uv run alembic upgrade head                       # bring the local database up to date
uv run alembic revision --autogenerate -m "..."   # after changing a model; review the file!
uv run alembic downgrade -1                       # undo the last migration
```

Load the built-in exercise library (876 exercises from free-exercise-db, text only). It's
safe to rerun: it only changes what differs.

```sh
uv run python -m deadbug_api.seed.free_exercise_db            # add --dry-run to preview
```

Which library exercises are merged or linked because only the equipment differs is in
`deadbug_api/seed/merges.py`; the import applies it. `own_resistances` does the same for
people's own kettlebell exercises. Preview both with `--preview`, which only reads.

```sh
uv run python -m deadbug_api.own_resistances --preview
```

Exercise names are tidied into one style as they're saved: sentence case, the movement in
the singular, standard hyphens, variants in parentheses (see `deadbug_api/names.py`). To
tidy names saved before a rule changed, run the script below; it's safe to rerun. For
production, prefix it with `DEADBUG_DATABASE_URL=$(gcloud secrets versions access latest
--secret=database-url --project=<project>)`, as `deploy.sh` does.

```sh
uv run python -m deadbug_api.tidy_names                       # add --dry-run to preview
```

Autogenerate gets most things right but needs a read-through, e.g. it doesn't drop enum
types on downgrade.

## Checks

```sh
uv run pytest
uv run ruff check .
uv run ruff format .
uv run mypy
```

mypy's settings are in `pyproject.toml`. It checks every function body, with the Pydantic
plugin. CI runs all four.

Database tests need the local Postgres running (`docker compose up -d`). They create a
separate `deadbug_test` database, run every migration down and up again, and roll back each
test's changes. `test_migrations.py` fails if a model changes without a matching migration.

## Deploying

A push to `main` that changes `api/` is tested and then deployed by GitHub Actions
(`.github/workflows/api.yml`), which runs `deploy.sh`. To deploy from the Mac instead:

```sh
./deploy.sh           # build, push, back up and migrate Neon, check, switch Cloud Run over
./deploy.sh --seed    # also load or refresh the built-in exercise library
./deploy.sh --force   # in an emergency: deploy what's checked out, not just main as pushed
```

The image is built for Cloud Run's x86-64 machines (`linux/amd64`) and tagged with the git
commit (`-dirty` if there are uncommitted changes in `api/`). Migrations run from wherever
`deploy.sh` runs, against Neon, using the connection string in Secret Manager, before the new code goes live.
The registry and API address come from Terraform's outputs (`../infra`), or from
`IMAGE_REPOSITORY` and `API_URL` in GitHub Actions. Seeding is only ever done by hand.

The new version starts with no traffic, tagged `candidate`, at its own address
(`https://candidate---…`). `deploy.sh` checks its `/health`, which runs `SELECT 1` against
the database, and only then sends all traffic to the newest version, which is it. Then it
checks the public address, and if that fails, goes back to the version that was serving.

If the candidate fails its check, the deploy stops and the old version keeps serving, by
name. The failed version stays, untagged and without traffic, as the newest (Cloud Run
won't delete a service's newest version), until a deploy that passes. Until then, don't
send traffic to the newest (`--to-latest`), and a Terraform settings change gets no
traffic either.

Otherwise traffic follows the newest version, so a settings change applied with Terraform
(`../infra`) goes live straight away, unchecked, as before. Terraform ignores the service's
traffic, so an apply never moves it.

### Going back to an earlier version

Cloud Run keeps earlier versions, but the image registry keeps only the last 5 images
(`infra/api.tf`), and a version whose image is gone can't start. So only the last few
deploys can be gone back to; check that the version's image is still there first.

```sh
gcloud run revisions list --service=deadbug-api --region=us-west1     # newest first
gcloud artifacts docker images list us-west1-docker.pkg.dev/PROJECT/deadbug/api --include-tags
gcloud run services update-traffic deadbug-api --region=us-west1 --to-revisions=REVISION=100
```

Traffic then stays on that version by name: a later Terraform settings change won't reach
it. The next deploy that passes moves it back to the newest. To do that by hand, once the
newest version is a good one (not one that failed its check),
`gcloud run services update-traffic deadbug-api --region=us-west1 --to-latest`.

The database stays migrated: the earlier version runs against the newer schema. That's fine
while migrations only add (see below). If a migration itself was the problem, undo it with
`uv run alembic downgrade -1` against production (prefixed as for `tidy_names` above), or
restore the copy `deploy.sh` took just before it (`pre-deploy/` in the backups bucket; see
`../infra/README.md`).

### Migrations that are safe to switch over

Migrations run before the switch, so for a minute or two the old version runs against the
new schema, and going back means the same. Write migrations so the old code still works:
add tables, columns (nullable or with a default) and indexes. To rename or remove
something, first deploy code that no longer uses it, and remove it in a later deploy.

## Configuration

Settings come from environment variables prefixed `DEADBUG_`, or from `api/.env`
(see `.env.example`). The default database URL matches the Postgres in `docker-compose.yml`.
