"""The phone's error log, uploaded so it can be read without the phone."""

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert

from deadbug_api import schemas
from deadbug_api.deps import CurrentUser, Db
from deadbug_api.models import AppError

router = APIRouter(prefix="/app-errors", tags=["app errors"])


@router.post("", status_code=status.HTTP_204_NO_CONTENT)
def upload_app_errors(db: Db, user: CurrentUser, body: list[schemas.AppErrorIn]) -> None:
    """Add lines of the error log, or update ones sent before (matched on id).

    Safe to repeat.
    """
    if len(body) > 100:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "At most 100 at a time")
    if not body:
        return
    # The last of each id wins, so a batch can't conflict with itself.
    latest = {e.id: e for e in body}
    rows = [
        {
            "user_id": user.id,
            "client_id": e.id,
            "occurred_at": e.time,
            "kind": e.kind,
            "message": e.message,
            "route": e.route,
            "stack": e.stack,
            "count": e.count,
            "app_build": e.app_build,
        }
        for e in latest.values()
    ]
    stmt = insert(AppError).values(rows)
    stmt = stmt.on_conflict_do_update(
        index_elements=["user_id", "client_id"],
        set_={
            "occurred_at": stmt.excluded.occurred_at,
            "count": stmt.excluded.count,
            "app_build": stmt.excluded.app_build,
            "updated_at": func.now(),
        },
    )
    db.execute(stmt)
    db.commit()


@router.get("")
def list_app_errors(
    db: Db, user: CurrentUser, limit: int = Query(100, ge=1, le=1000)
) -> list[schemas.AppError]:
    """The newest lines first."""
    rows = db.scalars(
        select(AppError)
        .where(AppError.user_id == user.id)
        .order_by(AppError.occurred_at.desc())
        .limit(limit)
    )
    return [
        schemas.AppError(
            id=r.client_id,
            time=r.occurred_at,
            kind=r.kind,
            message=r.message,
            route=r.route,
            stack=r.stack,
            count=r.count,
            app_build=r.app_build,
            received_at=r.created_at,
        )
        for r in rows
    ]
