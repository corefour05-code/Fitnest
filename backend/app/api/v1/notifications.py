import uuid

from fastapi import APIRouter, BackgroundTasks, Depends
from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.core.deps import AuthContext, TenantContext, get_auth, get_tenant, require_perm
from app.core.security import utcnow
from app.database.session import get_db
from app.models import Announcement, DeviceToken, Notification, NotificationPreference
from app.repositories.base import paginate
from app.schemas.common import Page
from app.schemas.gym import (AnnouncementIn, AnnouncementOut, DeviceTokenIn, NotificationOut, PreferenceIn)
from app.services.notification_service import CATEGORIES, publish_announcement

router = APIRouter(prefix="/notifications", tags=["notifications"])


@router.get("", response_model=Page[NotificationOut])
def inbox(unread_only: bool = False, page: int = 1, page_size: int = 30,
          ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    """Always scoped to the caller's own workspace."""
    stmt = select(Notification).where(Notification.recipient_id == ctx.gym_user.id)
    if unread_only:
        stmt = stmt.where(Notification.read_at.is_(None))
    return paginate(db, stmt.order_by(Notification.created_at.desc()), page, page_size)


@router.get("/unread-count")
def unread_count(ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    return {"count": db.scalar(select(func.count()).select_from(Notification).where(
        Notification.recipient_id == ctx.gym_user.id, Notification.read_at.is_(None)))}


@router.post("/{notification_id}/read")
def mark_read(notification_id: uuid.UUID, ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    db.execute(update(Notification).where(Notification.id == notification_id,
                                          Notification.recipient_id == ctx.gym_user.id,
                                          Notification.read_at.is_(None)).values(read_at=utcnow()))
    db.commit()
    return {"ok": True}


@router.post("/read-all")
def mark_all_read(ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    db.execute(update(Notification).where(Notification.recipient_id == ctx.gym_user.id,
                                          Notification.read_at.is_(None)).values(read_at=utcnow()))
    db.commit()
    return {"ok": True}


@router.get("/preferences")
def preferences(ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    rows = {p.category: p for p in db.scalars(select(NotificationPreference).where(
        NotificationPreference.gym_user_id == ctx.gym_user.id))}
    return [{"category": c, "push_enabled": rows[c].push_enabled if c in rows else True,
             "in_app_enabled": rows[c].in_app_enabled if c in rows else True} for c in CATEGORIES]


@router.put("/preferences")
def set_preference(body: PreferenceIn, ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    if body.category not in CATEGORIES:
        from app.core.errors import AppError
        raise AppError("Unknown category", code="invalid_category")
    row = db.scalar(select(NotificationPreference).where(NotificationPreference.gym_user_id == ctx.gym_user.id,
                                                         NotificationPreference.category == body.category))
    if row is None:
        row = NotificationPreference(gym_id=ctx.gym_id, gym_user_id=ctx.gym_user.id, category=body.category)
        db.add(row)
    row.push_enabled, row.in_app_enabled = body.push_enabled, body.in_app_enabled
    db.commit()
    return {"ok": True}


@router.post("/devices", status_code=201)
def register_device(body: DeviceTokenIn, auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)):
    row = db.scalar(select(DeviceToken).where(DeviceToken.token == body.token))
    if row is None:
        db.add(DeviceToken(user_id=auth.user.id, token=body.token, platform=body.platform))
    else:
        row.user_id, row.platform = auth.user.id, body.platform  # device changed hands
    db.commit()
    return {"ok": True}


@router.delete("/devices/{token}")
def unregister_device(token: str, auth: AuthContext = Depends(get_auth), db: Session = Depends(get_db)):
    row = db.scalar(select(DeviceToken).where(DeviceToken.token == token, DeviceToken.user_id == auth.user.id))
    if row:
        db.delete(row)
        db.commit()
    return {"ok": True}


ann_router = APIRouter(prefix="/announcements", tags=["notifications"])


@ann_router.get("", response_model=Page[AnnouncementOut])
def announcements(page: int = 1, page_size: int = 20, ctx: TenantContext = Depends(get_tenant),
                  db: Session = Depends(get_db)):
    aud = {"member": ("members", "all"), "staff": ("staff", "all"), "owner": ("members", "staff", "all")}[ctx.role]
    stmt = select(Announcement).where(Announcement.gym_id == ctx.gym_id, Announcement.audience.in_(aud))
    return paginate(db, stmt.order_by(Announcement.created_at.desc()), page, page_size)


@ann_router.post("", response_model=AnnouncementOut, status_code=201)
def create_announcement(body: AnnouncementIn, background: BackgroundTasks,
                        ctx: TenantContext = Depends(require_perm("notifications.send", write=True)),
                        db: Session = Depends(get_db)):
    return publish_announcement(db, ctx, body, background)
