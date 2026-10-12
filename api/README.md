# Dead Bug API

FastAPI backend for Dead Bug. Python 3.12, managed with [uv](https://docs.astral.sh/uv/).

## Run locally

```sh
docker compose up -d                       # from the repo root: local Postgres on port 5432
cd api
uv sync                                    # create .venv and install dependencies
uv run uvicorn deadbug_api.main:app --reload
```

Then open http://localhost:8000/health or http://localhost:8000/docs.

## Checks

```sh
uv run pytest
uv run ruff check .
uv run ruff format .
```

## Configuration

Settings come from environment variables prefixed `DEADBUG_`, or from `api/.env`
(see `.env.example`). The default database URL matches the Postgres in `docker-compose.yml`.
