import uuid
from decimal import Decimal
from typing import Literal

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, require_perm
from app.core.entitlements import has_feature
from app.core.errors import AppError, Forbidden
from app.database.session import get_db
from app.models import Attendance, GymMember, GymUser, MemberFaceTemplate, MemberSubscription, Payment, User
from app.repositories.base import get_scoped, paginate, scoped
from app.schemas.common import Page
from app.schemas.gym import (AttendanceOut, ChangePlanIn, ExtendIn, MemberCreatedOut, MemberIn, MemberOut,
                             MemberUpdate, PaymentOut, ReasonIn, SubscriptionIn, SubscriptionOut)
from app.services import auth_service
from app.services import membership_service as ms
from app.services.common import gym_today
from app.services.payment_service import refunded_amounts
from app.services.trainer_service import current_pt_plan
from app.services.workout_service import active_assignment, trainer_info

router = APIRouter(prefix="/members", tags=["members"])


class MemberPasswordResetIn(BaseModel):
    new_password: str | None = Field(None, min_length=8, max_length=128)
    must_change_password: bool = True


def member_out(m: GymMember) -> dict:
    return {**MemberOut.model_validate(m).model_dump(), "has_login": m.gym_user_id is not None}


@router.get("", response_model=Page[MemberOut])
def list_members(q: str | None = Query(None, max_length=100),
                 status: Literal["active", "expired", "frozen", "cancelled", "none", "archived"] | None = None,
                 expiring_within_days: int | None = Query(None, ge=0, le=90),
                 sort: Literal["name", "-created_at", "membership_end_date"] = "-created_at",
                 trainer_id: uuid.UUID | None = None,
                 page: int = 1, page_size: int = 25,
                 ctx: TenantContext = Depends(require_perm("members.view")), db: Session = Depends(get_db)):
    today = gym_today(ctx.gym)
    stmt = scoped(GymMember, ctx.gym_id)
    if status == "archived":
        stmt = stmt.where(GymMember.is_archived.is_(True))
    else:
        stmt = stmt.where(GymMember.is_archived.is_(False))
        if status == "active":
            stmt = stmt.where(GymMember.membership_status == "active", GymMember.membership_end_date >= today)
        elif status == "expired":
            stmt = stmt.where((GymMember.membership_status == "expired")
                              | ((GymMember.membership_status == "active") & (GymMember.membership_end_date < today)))
        elif status:
            stmt = stmt.where(GymMember.membership_status == status)
    if expiring_within_days is not None:
        from datetime import timedelta
        stmt = stmt.where(GymMember.membership_status == "active", GymMember.membership_end_date >= today,
                          GymMember.membership_end_date <= today + timedelta(days=expiring_within_days))
    if trainer_id:
        stmt = stmt.where(GymMember.trainer_id == trainer_id)
    if q:
        like = f"%{q.strip()}%"
        stmt = stmt.where(GymMember.full_name.ilike(like) | GymMember.phone.ilike(like)
                          | GymMember.member_code.ilike(like) | GymMember.email.ilike(like))
    order = {"name": GymMember.full_name, "-created_at": GymMember.created_at.desc(),
             "membership_end_date": GymMember.membership_end_date}[sort]
    result = paginate(db, stmt.order_by(order), page, page_size)
    result["items"] = [member_out(m) for m in result["items"]]
    return result


@router.post("", response_model=MemberCreatedOut, status_code=201)
def create_member(body: MemberIn, ctx: TenantContext = Depends(require_perm("members.create", write=True)),
                  db: Session = Depends(get_db)):
    if body.plan_id and not ctx.has("memberships.manage"):
        raise Forbidden("You do not have permission to sell memberships", code="permission_denied")
    res = ms.create_member(db, ctx, body)
    res["member"] = member_out(res["member"])
    return res


@router.get("/{member_id}")
def get_member(member_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("members.view")),
               db: Session = Depends(get_db)):
    """Full profile: details, membership history, and (permission-dependent) payments and attendance."""
    m = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    today = gym_today(ctx.gym)
    subs = list(db.scalars(select(MemberSubscription).where(MemberSubscription.member_id == m.id,
                                                            MemberSubscription.gym_id == ctx.gym_id)
                           .order_by(MemberSubscription.start_date.desc())))
    out = {"member": member_out(m), "memberships": ms.subscription_out(db, subs, today)}
    if ctx.has("payments.view"):
        pays = list(db.scalars(select(Payment).where(Payment.member_id == m.id, Payment.gym_id == ctx.gym_id)
                               .order_by(Payment.paid_at.desc()).limit(50)))
        refunds = refunded_amounts(db, [p.id for p in pays])  # one query, not one per payment
        out["payments"] = [{**PaymentOut.model_validate(p).model_dump(), "member_name": m.full_name,
                            "refunded_amount": refunds.get(p.id, Decimal("0.00"))} for p in pays]
        out["balance_due"] = sum((s["balance_due"] for s in out["memberships"]), Decimal("0.00"))
    if ctx.has("attendance.view"):
        visits = db.scalars(select(Attendance).where(Attendance.member_id == m.id, Attendance.gym_id == ctx.gym_id)
                            .order_by(Attendance.check_in_at.desc()).limit(30))
        out["attendance"] = [AttendanceOut.model_validate(a).model_dump() for a in visits]
    out["trainer"] = trainer_info(db, m.trainer_id)
    out["is_personal_training"] = m.id in current_pt_plan(db, ctx.gym_id, [m.id], today)
    face_tpl = db.scalar(select(MemberFaceTemplate).where(
        MemberFaceTemplate.gym_id == ctx.gym_id, MemberFaceTemplate.member_id == m.id))
    out["face_enrolled"] = face_tpl is not None
    out["face_consent_at"] = face_tpl.consent_at if face_tpl else None
    a = active_assignment(db, ctx.gym_id, m.id) if has_feature(ctx, "workouts") else None
    out["workout_plan"] = {"assignment_id": a.id, "plan_id": a.plan_id, "plan_name": a.plan.name,
                           "start_date": a.start_date, "end_date": a.end_date} if a else None
    return out


@router.patch("/{member_id}", response_model=MemberOut)
def update_member(member_id: uuid.UUID, body: MemberUpdate,
                  ctx: TenantContext = Depends(require_perm("members.edit", write=True)),
                  db: Session = Depends(get_db)):
    return member_out(ms.update_member(db, ctx, member_id, body))


@router.post("/{member_id}/archive", response_model=MemberOut)
def archive(member_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("members.edit", write=True)),
            db: Session = Depends(get_db)):
    """Members are archived, never hard-deleted, so financial history stays intact."""
    return member_out(ms.set_archived(db, ctx, member_id, True))


@router.post("/{member_id}/restore", response_model=MemberOut)
def restore(member_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("members.edit", write=True)),
            db: Session = Depends(get_db)):
    return member_out(ms.set_archived(db, ctx, member_id, False))


@router.post("/{member_id}/reset-password")
def reset_member_password(member_id: uuid.UUID, body: MemberPasswordResetIn,
                          ctx: TenantContext = Depends(require_perm("members.reset_password", write=True)),
                          db: Session = Depends(get_db)):
    """Owner or staff with `members.reset_password` permission resets a member's login password."""
    m = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    if not m.gym_user_id:
        raise AppError("This member does not have app login access enabled.", code="no_login")
    gu = db.get(GymUser, m.gym_user_id)
    user = db.get(User, gu.user_id)
    return auth_service.admin_reset_user_password(
        db, target_user=user, gym_id=ctx.gym_id, actor_user_id=ctx.user.id,
        new_password=body.new_password, must_change=body.must_change_password,
    )


# ---------------------------------------------------------------- memberships
@router.post("/{member_id}/memberships", response_model=SubscriptionOut, status_code=201,
             summary="Register a new membership or renewal")
def add_membership(member_id: uuid.UUID, body: SubscriptionIn,
                   ctx: TenantContext = Depends(require_perm("memberships.manage", write=True)),
                   db: Session = Depends(get_db)):
    sub = ms.add_subscription(db, ctx, member_id, body)
    return ms.subscription_out(db, [sub], gym_today(ctx.gym))[0]


@router.get("/{member_id}/memberships/preview", summary="Dates and amounts before renewing or changing plan")
def preview_membership(member_id: uuid.UUID, plan_id: uuid.UUID, change_from: uuid.UUID | None = None,
                       ctx: TenantContext = Depends(require_perm("memberships.manage")),
                       db: Session = Depends(get_db)):
    return ms.preview_membership(db, ctx, member_id, plan_id, change_from)


sub_router = APIRouter(prefix="/memberships", tags=["members"])


def _one(db, ctx, sub):
    return ms.subscription_out(db, [sub], gym_today(ctx.gym))[0]


@sub_router.post("/{sub_id}/freeze", response_model=SubscriptionOut)
def freeze(sub_id: uuid.UUID, body: ReasonIn,
           ctx: TenantContext = Depends(require_perm("memberships.manage", write=True)), db: Session = Depends(get_db)):
    return _one(db, ctx, ms.freeze(db, ctx, sub_id, body.reason))


@sub_router.post("/{sub_id}/unfreeze", response_model=SubscriptionOut)
def unfreeze(sub_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("memberships.manage", write=True)),
             db: Session = Depends(get_db)):
    return _one(db, ctx, ms.unfreeze(db, ctx, sub_id))


@sub_router.post("/{sub_id}/extend", response_model=SubscriptionOut)
def extend(sub_id: uuid.UUID, body: ExtendIn,
           ctx: TenantContext = Depends(require_perm("memberships.extend", write=True)), db: Session = Depends(get_db)):
    return _one(db, ctx, ms.extend(db, ctx, sub_id, body.days, body.reason))


@sub_router.post("/{sub_id}/cancel", response_model=SubscriptionOut)
def cancel(sub_id: uuid.UUID, body: ReasonIn,
           ctx: TenantContext = Depends(require_perm("memberships.manage", write=True)), db: Session = Depends(get_db)):
    return _one(db, ctx, ms.cancel(db, ctx, sub_id, body.reason))


@sub_router.post("/{sub_id}/change-plan", response_model=SubscriptionOut)
def change_plan(sub_id: uuid.UUID, body: ChangePlanIn,
                ctx: TenantContext = Depends(require_perm("memberships.manage", write=True)),
                db: Session = Depends(get_db)):
    return _one(db, ctx, ms.change_plan(db, ctx, sub_id, body))
