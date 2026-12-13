import uuid
from datetime import date, datetime
from decimal import Decimal
from zoneinfo import ZoneInfo

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import AuditLog, Gym, GymCounter
from app.models.base import now_utc


def audit(db: Session, *, action: str, entity_type: str, entity_id: uuid.UUID | str | None = None,
          gym_id: uuid.UUID | None = None, actor_user_id: uuid.UUID | None = None,
          changes: dict | None = None, ip: str | None = None) -> None:
    db.add(AuditLog(gym_id=gym_id, actor_user_id=actor_user_id, action=action, entity_type=entity_type,
                    entity_id=str(entity_id) if entity_id else None, changes=_jsonable(changes or {}),
                    ip_address=ip, created_at=now_utc()))


def _jsonable(v):
    if isinstance(v, dict):
        return {k: _jsonable(x) for k, x in v.items()}
    if isinstance(v, (list, tuple)):
        return [_jsonable(x) for x in v]
    if isinstance(v, (uuid.UUID, Decimal)):
        return str(v)
    if isinstance(v, (date, datetime)):
        return v.isoformat()
    return v


def next_counter(db: Session, gym_id: uuid.UUID, name: str) -> int:
    """Row-locked per-gym sequence (SELECT ... FOR UPDATE on PostgreSQL)."""
    row = db.scalar(select(GymCounter).where(GymCounter.gym_id == gym_id, GymCounter.name == name)
                    .with_for_update())
    if row is None:
        row = GymCounter(gym_id=gym_id, name=name, value=0)
        db.add(row)
    row.value += 1
    db.flush()
    return row.value


def gym_today(gym: Gym) -> date:
    """'Today' in the gym's local timezone, used for membership dates and daily reports."""
    try:
        return datetime.now(ZoneInfo(gym.timezone)).date()
    except Exception:
        return now_utc().date()


def gym_day_bounds(gym: Gym, day: date) -> tuple[datetime, datetime]:
    try:
        tz = ZoneInfo(gym.timezone)
    except Exception:
        tz = ZoneInfo("UTC")
    start = datetime(day.year, day.month, day.day, tzinfo=tz)
    from datetime import timedelta
    return start, start + timedelta(days=1)


def money(v) -> Decimal:
    return Decimal(v or 0).quantize(Decimal("0.01"))
