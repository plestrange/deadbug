<p align="center">
  <img src="app/web/icons/Icon-512.png" alt="The Dead Bug icon: a beetle on its back, legs kicking, in a sweatband" width="128">
</p>

# Dead Bug

A workout tracker built for circuits, timed holds and per-side exercises, with automatic
timers that keep running when the phone is locked. Named after the core exercise.

It's a personal project, built around one person's training: physical therapy circuits, lifting,
and runs imported from a Garmin watch through Health Connect. It runs on an Android phone and in
the browser, against one API and database. Workouts keep working without signal and sync later,
and an unfinished workout can be carried on from another device.

You're welcome to read it, run it or borrow from it. Issues are welcome; pull requests may not be
merged, since the app follows one person's needs.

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

## Security

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE). The built-in exercise text comes from
[free-exercise-db](https://github.com/yuhonas/free-exercise-db) (public domain), and the Manrope
font is under the SIL Open Font License ([app/assets/fonts/OFL.txt](app/assets/fonts/OFL.txt)).
