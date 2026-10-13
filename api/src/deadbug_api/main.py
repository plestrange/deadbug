from fastapi import FastAPI

from deadbug_api.routers import exercises, workouts

app = FastAPI(title="Dead Bug API")
app.include_router(exercises.router)
app.include_router(workouts.workouts)
app.include_router(workouts.blocks)


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}
