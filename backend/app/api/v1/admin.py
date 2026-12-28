"""Fitnest platform super-admin. Requires users.is_platform_admin — never granted via gym roles."""
import uuid
from datetime import timedelta
from decimal import Decimal
from typing import Any, Literal

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.deps import get_platform_admin
from app.core.entitlements import FEATURES, QUOTAS
from app.core.errors import NotFound
from app.core.security import utcnow
from app.database.session import get_db
from app.models import (AuditLog, ContactMessage, Gym, GymMember, GymSubscription, GymUser, PlatformAnnouncement,
                        SaasInvoice, SaasPlan, SupportRequest, User)
from app.repositories.base import paginate
from app.services import saas_service
from app.services.common import audit

router = APIRouter(prefix="/admin", tags=["super admin"])


def _valid_flags(v: list[str]) -> list[str]:
    unknown = sorted(set(v) - set(FEATURES))
    if unknown:
        raise ValueError(f"Unknown features: {', '.join(unknown)}. Valid: {', '.join(FEATURES)}")
    return sorted(set(v))


def _valid_quotas(v: dict[str, int]) -> dict[str, int]:
    unknown = sorted(set(v) - set(QUOTAS))
    if unknown:
        raise ValueError(f"Unknown quotas: {', '.join(unknown)}. Valid: {', '.join(QUOTAS)}")
    if any(n < 0 for n in v.values()):
        raise ValueError("Quotas cannot be negative")
    return v


class SaasPlanIn(BaseModel):
    code: str = Field(pattern=r"^[a-z0-9_-]{2,40}$")
    name: str = Field(min_length=2, max_length=80)
    description: str | None = Field(None, max_length=2000)
    price_monthly: Decimal = Field(ge=0, max_digits=12, decimal_places=2)
    price_annual: Decimal = Field(ge=0, max_digits=12, decimal_places=2)
    currency: str = Field("INR", min_length=3, max_length=3)
    trial_days: int = Field(0, ge=0, le=90)
    max_members: int | None = Field(None, ge=1)
    max_staff: int | None = Field(None, ge=0)
    features: list[str] = Field(default_factory=list, max_length=40)
    feature_flags: list[str] = Field(default_factory=list, max_length=40)
    quotas: dict[str, int] = Field(default_factory=dict)
    is_active: bool = True
    is_public: bool = True
    sort_order: int = 0

    _flags = field_validator("feature_flags")(lambda cls, v: _valid_flags(v))
    _quotas = field_validator("quotas")(lambda cls, v: _valid_quotas(v))


class SaasPlanUpdate(BaseModel):
    name: str | None = Field(None, min_length=2, max_length=80)
    description: str | None = Field(None, max_length=2000)
    price_monthly: Decimal | None = Field(None, ge=0, max_digits=12, decimal_places=2)
    price_annual: Decimal | None = Field(None, ge=0, max_digits=12, decimal_places=2)
    trial_days: int | None = Field(None, ge=0, le=90)
    max_members: int | None = Field(None, ge=1)
    max_staff: int | None = Field(None, ge=0)
    features: list[str] | None = Field(None, max_length=40)
    feature_flags: list[str] | None = Field(None, max_length=40)
    quotas: dict[str, int] | None = None
    is_active: bool | None = None
    is_public: bool | None = None
    sort_order: int | None = None

    _flags = field_validator("feature_flags")(lambda cls, v: None if v is None else _valid_flags(v))
    _quotas = field_validator("quotas")(lambda cls, v: None if v is None else _valid_quotas(v))


class GymStatusIn(BaseModel):
    status: Literal["active", "suspended"]
    reason: str = Field(min_length=2, max_length=255)


class SubscriptionAdjustIn(BaseModel):
    action: Literal["extend_trial", "grant_period", "set_status"]
    days: int | None = Field(None, ge=1, le=366)
    plan_code: str | None = None
    status: Literal["trial", "active", "past_due", "suspended", "cancelled", "expired"] | None = None
    reason: str = Field(min_length=2, max_length=255)


class SettingIn(BaseModel):
    value: Any


class SupportReplyIn(BaseModel):
    status: Literal["open", "in_progress", "resolved"]
    admin_response: str | None = Field(None, max_length=5000)


class PlatformAnnouncementIn(BaseModel):
    title: str = Field(min_length=2, max_length=140)
    body: str = Field(min_length=2, max_length=5000)
    is_published: bool = True


def _plan_dict(p: SaasPlan) -> dict:
    return {c: getattr(p, c) for c in ("id", "code", "name", "description", "price_monthly", "price_annual",
                                       "currency", "trial_days", "max_members", "max_staff", "features",
                                       "feature_flags", "quotas", "is_active", "is_public", "sort_order")}


@router.get("/overview")
def overview(admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    subs = list(db.scalars(select(GymSubscription)))
    statuses: dict[str, int] = {}
    for s in subs:
        st = saas_service.effective_saas_status(s)
        statuses[st] = statuses.get(st, 0) + 1
    now = utcnow()
    month_start = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    paid = lambda since: db.scalar(select(func.coalesce(func.sum(SaasInvoice.amount), 0)).where(  # noqa: E731
        SaasInvoice.status == "paid", SaasInvoice.paid_at >= since))
    return {"gyms": db.scalar(select(func.count()).select_from(Gym)),
            "gyms_suspended": db.scalar(select(func.count()).select_from(Gym).where(Gym.status == "suspended")),
            "subscription_status": statuses,
            "platform_revenue": {"this_month": paid(month_start), "last_30_days": paid(now - timedelta(days=30)),
                                 "all_time": paid(now.replace(year=2000))},
            "members_total": db.scalar(select(func.count()).select_from(GymMember)),
            "open_support_requests": db.scalar(select(func.count()).select_from(SupportRequest)
                                               .where(SupportRequest.status != "resolved")),
            "new_contact_messages": db.scalar(select(func.count()).select_from(ContactMessage)
                                              .where(ContactMessage.status == "new"))}


@router.get("/gyms")
def gyms(q: str | None = Query(None, max_length=100), status: str | None = None, page: int = 1, page_size: int = 25,
         admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    stmt = select(Gym)
    if q:
        like = f"%{q}%"
        stmt = stmt.where(Gym.name.ilike(like) | Gym.email.ilike(like) | Gym.city.ilike(like))
    if status:
        stmt = stmt.where(Gym.status == status)
    res = paginate(db, stmt.order_by(Gym.created_at.desc()), page, page_size)
    gids = [g.id for g in res["items"]]
    sub_map = {s.gym_id: s for s in db.scalars(
        select(GymSubscription).where(GymSubscription.gym_id.in_(gids)))} if gids else {}
    pids = {s.plan_id for s in sub_map.values()}
    plan_map = {p.id: p.name for p in db.scalars(select(SaasPlan).where(SaasPlan.id.in_(pids)))} if pids else {}
    member_counts = dict(db.execute(
        select(GymMember.gym_id, func.count()).where(GymMember.gym_id.in_(gids)).group_by(GymMember.gym_id)
    ).all()) if gids else {}
    items = []
    for g in res["items"]:
        sub = sub_map.get(g.id)
        items.append({"id": g.id, "name": g.name, "owner_name": g.owner_name, "email": g.email, "phone": g.phone,
                      "city": g.city, "status": g.status, "created_at": g.created_at,
                      "plan": plan_map.get(sub.plan_id) if sub else None,
                      "subscription_status": saas_service.effective_saas_status(sub) if sub else None,
                      "members": member_counts.get(g.id, 0)})
    res["items"] = items
    return res


@router.get("/gyms/{gym_id}")
def gym_detail(gym_id: uuid.UUID, admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    g = db.get(Gym, gym_id)
    if not g:
        raise NotFound("Gym not found")
    sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == g.id))
    invoices = db.scalars(select(SaasInvoice).where(SaasInvoice.gym_id == g.id).order_by(SaasInvoice.created_at.desc()))
    owners = db.scalars(select(GymUser).where(GymUser.gym_id == g.id, GymUser.role == "owner"))
    # Platform admins see account-level data only; gym member records are not exposed here.
    return {"gym": {c: getattr(g, c) for c in ("id", "name", "owner_name", "email", "phone", "address", "city",
                                               "state", "country", "status", "created_at", "onboarding_completed")},
            "owners": [{"name": o.user.full_name, "email": o.user.email, "phone": o.user.phone} for o in owners],
            "subscription": None if not sub else {
                "plan": db.get(SaasPlan, sub.plan_id).name, "status": saas_service.effective_saas_status(sub),
                "billing_cycle": sub.billing_cycle, "trial_ends_at": sub.trial_ends_at,
                "current_period_end": sub.current_period_end, "grace_ends_at": sub.grace_ends_at,
                "cancel_at_period_end": sub.cancel_at_period_end},
            "invoices": [{"invoice_no": i.invoice_no, "amount": i.amount, "status": i.status,
                          "created_at": i.created_at, "paid_at": i.paid_at} for i in invoices]}


@router.post("/gyms/{gym_id}/status")
def set_gym_status(gym_id: uuid.UUID, body: GymStatusIn, admin: User = Depends(get_platform_admin),
                   db: Session = Depends(get_db)):
    g = db.get(Gym, gym_id)
    if not g:
        raise NotFound("Gym not found")
    prev = g.status
    g.status = body.status
    audit(db, action="admin.gym_status", entity_type="gym", entity_id=g.id, gym_id=g.id, actor_user_id=admin.id,
          changes={"from": prev, "to": body.status, "reason": body.reason})
    db.commit()
    return {"id": g.id, "status": g.status}


@router.post("/gyms/{gym_id}/subscription")
def adjust_subscription(gym_id: uuid.UUID, body: SubscriptionAdjustIn, admin: User = Depends(get_platform_admin),
                        db: Session = Depends(get_db)):
    """Authorised manual adjustments (trial extension, complimentary period). Always audited."""
    sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == gym_id))
    if not sub:
        raise NotFound("Subscription not found")
    before = {"status": sub.status, "trial_ends_at": sub.trial_ends_at, "period_end": sub.current_period_end}
    now = utcnow()
    if body.action == "extend_trial":
        sub.status = "trial"
        sub.trial_ends_at = max(sub.trial_ends_at or now, now) + timedelta(days=body.days or 7)
    elif body.action == "grant_period":
        plan = db.scalar(select(SaasPlan).where(SaasPlan.code == body.plan_code)) if body.plan_code \
            else db.get(SaasPlan, sub.plan_id)
        if not plan:
            raise NotFound("Plan not found")
        start = max(sub.current_period_end or now, now)
        sub.plan_id, sub.status = plan.id, "active"
        sub.current_period_start, sub.current_period_end = start, start + timedelta(days=body.days or 30)
        sub.grace_ends_at = sub.current_period_end + timedelta(
            days=int(saas_service.get_platform_setting(db, "grace_period_days") or 0))
        sub.cancel_at_period_end = False
    elif body.action == "set_status" and body.status:
        sub.status = body.status
    audit(db, action=f"admin.subscription_{body.action}", entity_type="gym_subscription", entity_id=sub.id,
          gym_id=gym_id, actor_user_id=admin.id, changes={"before": before, "reason": body.reason,
                                                           "days": body.days, "plan": body.plan_code,
                                                           "status": body.status})
    db.commit()
    return {"status": saas_service.effective_saas_status(sub), "trial_ends_at": sub.trial_ends_at,
            "current_period_end": sub.current_period_end}


@router.get("/plans")
def list_plans(admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    return [_plan_dict(p) for p in db.scalars(select(SaasPlan).order_by(SaasPlan.sort_order))]


@router.post("/plans", status_code=201)
def create_plan(body: SaasPlanIn, admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    p = SaasPlan(**body.model_dump())
    db.add(p)
    db.flush()
    audit(db, action="admin.plan_created", entity_type="saas_plan", entity_id=p.id, actor_user_id=admin.id,
          changes=body.model_dump())
    db.commit()
    return _plan_dict(p)


@router.patch("/plans/{plan_id}")
def update_plan(plan_id: uuid.UUID, body: SaasPlanUpdate, admin: User = Depends(get_platform_admin),
                db: Session = Depends(get_db)):
    """Price changes apply to future invoices; paid periods are unaffected."""
    p = db.get(SaasPlan, plan_id)
    if not p:
        raise NotFound("Plan not found")
    changes = body.model_dump(exclude_unset=True)
    for k, v in changes.items():
        setattr(p, k, v)
    audit(db, action="admin.plan_updated", entity_type="saas_plan", entity_id=p.id, actor_user_id=admin.id,
          changes=changes)
    db.commit()
    return _plan_dict(p)


@router.get("/payments")
def saas_payments(status: str | None = None, page: int = 1, page_size: int = 25,
                  admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    stmt = select(SaasInvoice)
    if status:
        stmt = stmt.where(SaasInvoice.status == status)
    res = paginate(db, stmt.order_by(SaasInvoice.created_at.desc()), page, page_size)
    gids = {i.gym_id for i in res["items"]}
    gnames = {g.id: g.name for g in db.scalars(select(Gym).where(Gym.id.in_(gids)))} if gids else {}
    res["items"] = [{"invoice_no": i.invoice_no, "gym_id": i.gym_id, "gym_name": gnames.get(i.gym_id),
                     "amount": i.amount, "currency": i.currency, "status": i.status, "provider": i.provider,
                     "created_at": i.created_at, "paid_at": i.paid_at, "failure_reason": i.failure_reason}
                    for i in res["items"]]
    return res


@router.get("/settings")
def get_settings_(admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    return saas_service.all_platform_settings(db)


@router.put("/settings/{key}")
def put_setting(key: str, body: SettingIn, admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    if key == "suspension_policy" and body.value not in ("read_only", "full_access"):
        from app.core.errors import AppError
        raise AppError("suspension_policy must be read_only or full_access", code="invalid_value")
    saas_service.set_platform_setting(db, key, body.value)
    audit(db, action="admin.setting_changed", entity_type="platform_setting", entity_id=key, actor_user_id=admin.id,
          changes={"value": body.value})
    db.commit()
    return saas_service.all_platform_settings(db)


@router.get("/support")
def support(status: str | None = None, admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    stmt = select(SupportRequest)
    if status:
        stmt = stmt.where(SupportRequest.status == status)
    rows = list(db.scalars(stmt.order_by(SupportRequest.created_at.desc()).limit(200)))
    gids = {r.gym_id for r in rows if r.gym_id}
    gnames = {g.id: g.name for g in db.scalars(select(Gym).where(Gym.id.in_(gids)))} if gids else {}
    return [{"id": r.id, "gym_id": r.gym_id, "gym_name": gnames.get(r.gym_id) if r.gym_id else None,
             "subject": r.subject, "message": r.message, "status": r.status, "admin_response": r.admin_response,
             "created_at": r.created_at} for r in rows]


@router.patch("/support/{request_id}")
def reply_support(request_id: uuid.UUID, body: SupportReplyIn, admin: User = Depends(get_platform_admin),
                  db: Session = Depends(get_db)):
    r = db.get(SupportRequest, request_id)
    if not r:
        raise NotFound("Support request not found")
    r.status = body.status
    if body.admin_response is not None:
        r.admin_response = body.admin_response
    db.commit()
    return {"id": r.id, "status": r.status}


@router.get("/contact-messages")
def contact_messages(admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    rows = db.scalars(select(ContactMessage).order_by(ContactMessage.created_at.desc()).limit(200))
    return [{"id": c.id, "full_name": c.full_name, "email": c.email, "phone": c.phone, "gym_name": c.gym_name,
             "message": c.message, "status": c.status, "created_at": c.created_at} for c in rows]


@router.get("/announcements")
def platform_announcements(admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    rows = db.scalars(select(PlatformAnnouncement).order_by(PlatformAnnouncement.created_at.desc()))
    return [{"id": a.id, "title": a.title, "body": a.body, "is_published": a.is_published,
             "created_at": a.created_at} for a in rows]


@router.post("/announcements", status_code=201)
def create_platform_announcement(body: PlatformAnnouncementIn, admin: User = Depends(get_platform_admin),
                                 db: Session = Depends(get_db)):
    a = PlatformAnnouncement(**body.model_dump())
    db.add(a)
    db.commit()
    return {"id": a.id}


@router.get("/audit-logs")
def audit_logs(gym_id: uuid.UUID | None = None, action: str | None = None, page: int = 1, page_size: int = 50,
               admin: User = Depends(get_platform_admin), db: Session = Depends(get_db)):
    stmt = select(AuditLog)
    if gym_id:
        stmt = stmt.where(AuditLog.gym_id == gym_id)
    if action:
        stmt = stmt.where(AuditLog.action.like(f"{action}%"))
    res = paginate(db, stmt.order_by(AuditLog.created_at.desc()), page, page_size)
    res["items"] = [{"id": a.id, "gym_id": a.gym_id, "actor_user_id": a.actor_user_id, "action": a.action,
                     "entity_type": a.entity_type, "entity_id": a.entity_id, "changes": a.changes,
                     "ip_address": a.ip_address, "created_at": a.created_at} for a in res["items"]]
    return res
