"""Scheduled jobs, triggered by an external scheduler (e.g. a Render Cron Job) with a shared token.
They can also be run from the CLI: `python -m app.tasks.run daily`."""
from fastapi import APIRouter, Depends, Header
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.errors import Forbidden
from app.core.security import constant_time_equals
from app.database.session import get_db
from app.services.notification_service import run_daily_reminders
from app.services.saas_service import run_lifecycle

router = APIRouter(prefix="/tasks", tags=["scheduled tasks"], include_in_schema=False)


def _check(token: str | None) -> None:
    expected = get_settings().cron_token
    if not expected or not token or not constant_time_equals(token, expected):
        raise Forbidden("Invalid task token")


@router.post("/daily")
def daily(x_cron_token: str | None = Header(None), db: Session = Depends(get_db)):
    _check(x_cron_token)
    return {"saas": run_lifecycle(db), "members": run_daily_reminders(db)}
