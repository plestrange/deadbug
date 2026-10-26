from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles

from deadbug_api.config import settings
from deadbug_api.routers import exercises, me, progress, sessions, workouts

app = FastAPI(title="Dead Bug API")
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=settings.cors_origin_regex,
    allow_methods=["*"],
    allow_headers=["*"],
)
app.include_router(me.router)
app.include_router(exercises.router)
app.include_router(workouts.workouts)
app.include_router(workouts.blocks)
app.include_router(sessions.router)
app.include_router(progress.router)

if not settings.media_bucket:
    # Exercise images during development; deployed, they're in Cloud Storage.
    settings.media_dir.mkdir(parents=True, exist_ok=True)
    app.mount("/media", StaticFiles(directory=settings.media_dir), name="media")


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}
