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

### Signing in (development only)

Until Firebase Auth is set up, the API has a temporary login: put a key of your choice in
`api/.env` as `DEADBUG_DEV_API_KEY=...` and send it in an `X-API-Key` header (the docs page's
"Authorize" button does this). Requests then act as one development user, created on the
first request. With no key set, nobody can sign in.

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

Autogenerate gets most things right but needs a read-through, e.g. it doesn't drop enum
types on downgrade.

## Checks

```sh
uv run pytest
uv run ruff check .
uv run ruff format .
```

Database tests need the local Postgres running (`docker compose up -d`). They create a
separate `deadbug_test` database, run every migration down and up again, and roll back each
test's changes. `test_migrations.py` fails if a model changes without a matching migration.

## Configuration

Settings come from environment variables prefixed `DEADBUG_`, or from `api/.env`
(see `.env.example`). The default database URL matches the Postgres in `docker-compose.yml`.
