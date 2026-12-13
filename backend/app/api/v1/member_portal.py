"""Member self-service. Every query is pinned to the caller's own member record — no IDs are accepted
for other members, so a member can never read another member's data or any admin data."""
from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, require_member
from app.core.errors import NotFound
from app.database.session import get_db
from app.models import Announcement, Attendance, GymMember, MemberSubscription, Notification, Payment
from app.schemas.gym import AttendanceOut, OnlinePaymentIn, PaymentOut, WorkoutPlanOut
from app.services import membership_service as ms
from app.services.common import gym_day_bounds, gym_today
from app.services.payment_service import create_online_order, refunded_amount
from app.services.workout_service import active_assignment, trainer_info

router = APIRouter(prefix="/me/member", tags=["member portal"])


def _me(db: Session, ctx: TenantContext) -> GymMember:
    m = db.scalar(select(GymMember).where(GymMember.gym_user_id == ctx.gym_user.id, GymMember.gym_id == ctx.gym_id))
    if not m:
        raise NotFound("Member profile not found")
    return m


def _subs(db, ctx, m):
    return list(db.scalars(select(MemberSubscription).where(MemberSubscription.member_id == m.id,
                                                            MemberSubscription.gym_id == ctx.gym_id)
                           .order_by(MemberSubscription.start_date.desc())))


@router.get("/home")
def home(ctx: TenantContext = Depends(require_member()), db: Session = Depends(get_db)):
    m = _me(db, ctx)
    today = gym_today(ctx.gym)
    ms.refresh_member_status(db, m, today)
    db.commit()
    subs = ms.subscription_out(db, _subs(db, ctx, m), today)
    current = next((s for s in subs if s["effective_status"] in ("active", "frozen")
                    and s["start_date"] <= today), None) or (subs[0] if subs else None)
    month_start = gym_day_bounds(ctx.gym, today.replace(day=1))[0]
    visits_month = db.scalar(select(func.count()).select_from(Attendance).where(
        Attendance.member_id == m.id, Attendance.is_voided.is_(False), Attendance.check_in_at >= month_start))
    last_visit = db.scalar(select(func.max(Attendance.check_in_at)).where(Attendance.member_id == m.id,
                                                                         Attendance.is_voided.is_(False)))
    a = active_assignment(db, ctx.gym_id, m.id)
    anns = db.scalars(select(Announcement).where(Announcement.gym_id == ctx.gym_id,
                                                 Announcement.audience.in_(("members", "all")))
                      .order_by(Announcement.created_at.desc()).limit(3))
    unread = db.scalar(select(func.count()).select_from(Notification).where(
        Notification.recipient_id == ctx.gym_user.id, Notification.read_at.is_(None)))
    return {
        "member": {"id": m.id, "name": m.full_name, "member_code": m.member_code, "joined_on": m.joined_on},
        "gym": {"name": ctx.gym.name, "logo_url": ctx.gym.logo_url, "phone": ctx.gym.phone,
                "address": ctx.gym.address, "currency": ctx.gym.currency},
        "membership": None if not current else {
            "id": current["id"], "plan_name": current["plan_name"], "status": current["effective_status"],
            "start_date": current["start_date"], "end_date": current["end_date"],
            "days_remaining": max((current["end_date"] - today).days + 1, 0)
            if current["effective_status"] == "active" else 0},
        "pending_balance": sum((s["balance_due"] for s in subs), 0),
        "attendance": {"visits_this_month": visits_month, "last_visit": last_visit},
        "workout_plan": {"name": a.plan.name, "assignment_id": a.id} if a else None,
        "trainer": trainer_info(db, m.trainer_id),
        "announcements": [{"id": x.id, "title": x.title, "body": x.body, "created_at": x.created_at} for x in anns],
        "unread_notifications": unread,
    }


@router.get("/memberships")
def memberships(ctx: TenantContext = Depends(require_member()), db: Session = Depends(get_db)):
    m = _me(db, ctx)
    return ms.subscription_out(db, _subs(db, ctx, m), gym_today(ctx.gym))


@router.get("/attendance", response_model=list[AttendanceOut])
def attendance(ctx: TenantContext = Depends(require_member()), db: Session = Depends(get_db)):
    m = _me(db, ctx)
    rows = db.scalars(select(Attendance).where(Attendance.member_id == m.id, Attendance.is_voided.is_(False))
                      .order_by(Attendance.check_in_at.desc()).limit(120))
    return [{**AttendanceOut.model_validate(a).model_dump(), "member_name": m.full_name,
             "member_code": m.member_code} for a in rows]


@router.get("/payments", response_model=list[PaymentOut])
def payments(ctx: TenantContext = Depends(require_member()), db: Session = Depends(get_db)):
    m = _me(db, ctx)
    rows = db.scalars(select(Payment).where(Payment.member_id == m.id, Payment.status.in_(("completed", "reversed")))
                      .order_by(Payment.paid_at.desc()))
    return [{**PaymentOut.model_validate(p).model_dump(), "member_name": m.full_name,
             "refunded_amount": refunded_amount(db, p.id)} for p in rows]


@router.post("/payments/online")
def pay_online(body: OnlinePaymentIn, ctx: TenantContext = Depends(require_member()), db: Session = Depends(get_db)):
    """Starts a gateway checkout for the member's own balance. Only a verified webhook marks it paid."""
    return create_online_order(db, ctx, _me(db, ctx), body.subscription_id, body.amount)


@router.get("/workout")
def workout(ctx: TenantContext = Depends(require_member()), db: Session = Depends(get_db)):
    m = _me(db, ctx)
    a = active_assignment(db, ctx.gym_id, m.id)
    if not a:
        return None
    return {"assignment_id": a.id, "start_date": a.start_date, "end_date": a.end_date,
            "trainer_notes": a.trainer_notes, "trainer": trainer_info(db, a.trainer_id),
            "plan": WorkoutPlanOut.model_validate(a.plan)}


@router.get("/profile")
def profile(ctx: TenantContext = Depends(require_member()), db: Session = Depends(get_db)):
    m = _me(db, ctx)
    return {"full_name": m.full_name, "member_code": m.member_code, "phone": m.phone, "email": m.email,
            "gender": m.gender, "date_of_birth": m.date_of_birth, "address": m.address,
            "emergency_contact_name": m.emergency_contact_name,
            "emergency_contact_phone": m.emergency_contact_phone, "joined_on": m.joined_on}
