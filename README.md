# Dead Bug

A workout tracker built for circuits, timed holds and per-side exercises, with automatic
timers that keep running when the phone is locked. Named after the core exercise.

## Layout

| Folder | What |
|---|---|
| `api/` | FastAPI backend (Python, uv) — see [api/README.md](api/README.md) |
| `app/` | Flutter app for Android and the web — see [app/README.md](app/README.md) |
| `infra/` | Terraform for GCP, Firebase and Neon — see [infra/README.md](infra/README.md) |
| `shared/` | Test cases both the API and the app must pass, e.g. exercise name matching |
| `docs/` | Design docs: [architecture](docs/architecture.md) (how the pieces connect), [data model](docs/data-model.md) |

Requirements, research and tech-stack decisions: [requirements-and-research.md](requirements-and-research.md).

## Local development

Needs [uv](https://docs.astral.sh/uv/) and Docker.

```sh
docker compose up -d     # Postgres 17 on localhost:5432 (user/password/db: deadbug)
cd api && uv sync && uv run uvicorn deadbug_api.main:app --reload
```
