"""Tenant-scoped data access helpers.

Every lookup of a gym-owned record goes through `get_scoped`, which filters by both the id
and the caller's gym_id. A record belonging to another gym is indistinguishable from a
missing record (404), which prevents IDOR and tenant enumeration.
"""
import math
import uuid
from typing import Any, TypeVar

from sqlalchemy import Select, func, select
from sqlalchemy.orm import Session

from app.core.errors import NotFound

T = TypeVar("T")


def get_scoped(db: Session, model: type[T], record_id: uuid.UUID, gym_id: uuid.UUID, *,
               label: str | None = None, for_update: bool = False) -> T:
    stmt = select(model).where(model.id == record_id, model.gym_id == gym_id)
    if for_update:
        stmt = stmt.with_for_update()
    obj = db.scalar(stmt)
    if obj is None:
        raise NotFound(f"{label or model.__name__} not found")
    return obj


def scoped(model: type[T], gym_id: uuid.UUID) -> Select:
    return select(model).where(model.gym_id == gym_id)


def paginate(db: Session, stmt: Select, page: int, page_size: int) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    total = db.scalar(select(func.count()).select_from(stmt.order_by(None).subquery())) or 0
    items = list(db.scalars(stmt.limit(page_size).offset((page - 1) * page_size)))
    return {"items": items, "page": page, "page_size": page_size, "total": total,
            "pages": math.ceil(total / page_size) if total else 0}
