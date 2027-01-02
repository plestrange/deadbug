from fastapi import FastAPI, HTTPException, status
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError

from deadbug_api.config import settings
from deadbug_api.deps import Db
from deadbug_api.routers import (
    activities,
    app_errors,
    bands,
    exercises,
    loops,
    map_key,
    me,
    progress,
    rep_maxes,
    schedule,
    sessions,
    workouts,
)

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
app.include_router(workouts.folders)
app.include_router(sessions.router)
app.include_router(progress.router)
app.include_router(rep_maxes.router)
app.include_router(activities.router)
app.include_router(schedule.router)
app.include_router(bands.router)
app.include_router(app_errors.router)
app.include_router(map_key.router)
app.include_router(loops.router)


@app.get("/health")
def health(db: Db) -> dict[str, str]:
    """Up and able to reach the database: what a deploy checks before switching to it."""
    try:
        db.execute(text("SELECT 1"))
    except SQLAlchemyError as exc:
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Database unreachable") from exc
    return {"status": "ok"}
