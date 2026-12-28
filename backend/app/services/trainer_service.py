"""Trainers and personal training (PT).

A trainer is any staff member (or the owner) set as a member's `trainer_id`. Trainers always see their
own assigned clients, even without the general "members.view" permission, but nobody else's.
A member is a PT client while their current membership is on a personal-training plan.
"""
import uuid
from datetime import date, timedelta

from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session, joinedload

from app.core.deps import TenantContext
from app.core.errors import AppError, Forbidden, NotFound
from app.models import Attendance, GymMember, GymUser, MemberSubscription, MembershipPlan, PtSession
from app.services.common import audit, gym_day_bounds, gym_today

LIVE = ("active", "frozen")


def _trainer_names(db: Session, trainer_ids: set[uuid.UUID]) -> dict[uuid.UUID, str]:
    if not trainer_ids:
        return {}
    rows = db.scalars(select(GymUser).options(joinedload(GymUser.user)).where(GymUser.id.in_(trainer_ids))).all()
    return {gu.id: gu.user.full_name for gu in rows}


def pt_session_out(db: Session, x: PtSession, names: dict[uuid.UUID, str] | None = None) -> dict:
    if names is not None:
        trainer_name = names.get(x.trainer_id)
    else:
        gu = db.scalar(select(GymUser).options(joinedload(GymUser.user)).where(GymUser.id == x.trainer_id))
        trainer_name = gu.user.full_name if gu else None
    return {"id": x.id, "member_id": x.member_id, "session_date": x.session_date, "title": x.title,
            "workout": x.workout, "notes": x.notes, "status": x.status, "member_feedback": x.member_feedback,
            "trainer": trainer_name, "created_at": x.created_at}


def pt_sessions_out(db: Session, sessions: list[PtSession]) -> list[dict]:
    names = _trainer_names(db, {x.trainer_id for x in sessions})
    return [pt_session_out(db, x, names) for x in sessions]


def current_pt_plan(db: Session, gym_id: uuid.UUID, member_ids: list[uuid.UUID], today: date) -> dict:
    """{member_id: plan name} for members whose membership running today is a PT plan."""
    if not member_ids:
        return {}
    rows = db.execute(select(MemberSubscription.member_id, MemberSubscription.plan_name)
                      .join(MembershipPlan, MembershipPlan.id == MemberSubscription.plan_id)
                      .where(MemberSubscription.gym_id == gym_id, MemberSubscription.member_id.in_(member_ids),
                             MemberSubscription.status.in_(LIVE), MemberSubscription.start_date <= today,
                             MemberSubscription.end_date >= today,
                             MembershipPlan.is_personal_training.is_(True))).all()
    return {mid: name for mid, name in rows}


def _client_query(ctx: TenantContext):
    return select(GymMember).where(GymMember.gym_id == ctx.gym_id, GymMember.trainer_id == ctx.gym_user.id,
                                   GymMember.is_archived.is_(False))


def my_clients(db: Session, ctx: TenantContext, q: str | None = None) -> list[dict]:
    stmt = _client_query(ctx)
    if q:
        like = f"%{q.strip()}%"
        stmt = stmt.where(or_(GymMember.full_name.ilike(like), GymMember.phone.ilike(like),
                              GymMember.member_code.ilike(like)))
    members = list(db.scalars(stmt.order_by(GymMember.full_name).limit(500)))
    ids = [m.id for m in members]
    today = gym_today(ctx.gym)
    pt = current_pt_plan(db, ctx.gym_id, ids, today)
    last = dict(db.execute(select(Attendance.member_id, func.max(Attendance.check_in_at))
                           .where(Attendance.gym_id == ctx.gym_id, Attendance.member_id.in_(ids),
                                  Attendance.is_voided.is_(False))
                           .group_by(Attendance.member_id)).all()) if ids else {}
    start, end = gym_day_bounds(ctx.gym, today)
    in_today = set(db.scalars(select(Attendance.member_id).where(
        Attendance.gym_id == ctx.gym_id, Attendance.member_id.in_(ids), Attendance.is_voided.is_(False),
        Attendance.check_in_at >= start, Attendance.check_in_at < end))) if ids else set()
    sent_today = set(db.scalars(select(PtSession.member_id).where(
        PtSession.gym_id == ctx.gym_id, PtSession.member_id.in_(ids), PtSession.session_date == today))) if ids else set()
    out = []
    for m in members:
        lv = last.get(m.id)
        out.append({"id": m.id, "full_name": m.full_name, "member_code": m.member_code, "phone": m.phone,
                    "membership_status": m.membership_status, "membership_end_date": m.membership_end_date,
                    "is_pt": m.id in pt, "pt_plan": pt.get(m.id), "last_visit": lv,
                    "came_today": m.id in in_today, "workout_sent_today": m.id in sent_today})
    # PT clients first, then by name
    out.sort(key=lambda c: (not c["is_pt"], c["full_name"].lower()))
    return out


def get_client(db: Session, ctx: TenantContext, member_id: uuid.UUID) -> GymMember:
    m = db.get(GymMember, member_id)
    if not m or m.gym_id != ctx.gym_id:
        raise NotFound("Member not found")
    if m.trainer_id != ctx.gym_user.id and ctx.role != "owner":
        raise Forbidden("This member is not assigned to you")
    return m


def client_detail(db: Session, ctx: TenantContext, member_id: uuid.UUID) -> dict:
    m = get_client(db, ctx, member_id)
    today = gym_today(ctx.gym)
    pt = current_pt_plan(db, ctx.gym_id, [m.id], today)
    visits = db.scalars(select(Attendance.check_in_at).where(
        Attendance.gym_id == ctx.gym_id, Attendance.member_id == m.id, Attendance.is_voided.is_(False))
        .order_by(Attendance.check_in_at.desc()).limit(14)).all()
    sessions = list(db.scalars(select(PtSession).where(PtSession.gym_id == ctx.gym_id, PtSession.member_id == m.id)
                               .order_by(PtSession.session_date.desc(), PtSession.created_at.desc()).limit(30)))
    return {"member": {"id": m.id, "full_name": m.full_name, "member_code": m.member_code, "phone": m.phone,
                       "gender": m.gender, "date_of_birth": m.date_of_birth, "notes": m.notes,
                       "membership_status": m.membership_status, "membership_end_date": m.membership_end_date},
            "is_pt": m.id in pt, "pt_plan": pt.get(m.id), "recent_visits": list(visits),
            "sessions": pt_sessions_out(db, sessions)}


def create_session(db: Session, ctx: TenantContext, member_id: uuid.UUID, data) -> PtSession:
    m = get_client(db, ctx, member_id)
    today = gym_today(ctx.gym)
    if m.id not in current_pt_plan(db, ctx.gym_id, [m.id], today):
        raise AppError("Daily workouts can only be sent to active personal training (PT) clients.",
                       code="not_pt_client")
    d = data.session_date or today
    if d < today - timedelta(days=7) or d > today + timedelta(days=30):
        raise AppError("Choose a date within the last week or the next 30 days", code="invalid_date")
    x = PtSession(gym_id=ctx.gym_id, member_id=m.id, trainer_id=ctx.gym_user.id, session_date=d,
                  title=data.title, workout=data.workout, notes=data.notes)
    db.add(x)
    db.flush()
    audit(db, action="pt_session.created", entity_type="pt_session", entity_id=x.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"member": m.id, "date": d})
    db.commit()
    if m.gym_user_id:
        from app.services.notification_service import notify_gym_user
        when = "today" if d == today else f"for {d:%d %b}"
        notify_gym_user(db, ctx.gym_id, m.gym_user_id, "workout", f"Workout {when}: {x.title}",
                        f"Your trainer {ctx.user.full_name} sent your workout.", data={"pt_session_id": str(x.id)},
                        dedupe_key=f"pt:{x.id}")
        db.commit()
    return x


def _own_session(db: Session, ctx: TenantContext, session_id: uuid.UUID) -> PtSession:
    x = db.get(PtSession, session_id)
    if not x or x.gym_id != ctx.gym_id:
        raise NotFound("Workout not found")
    if x.trainer_id != ctx.gym_user.id and ctx.role != "owner":
        raise Forbidden("Only the trainer who sent this workout can change it")
    return x


def update_session(db: Session, ctx: TenantContext, session_id: uuid.UUID, data) -> PtSession:
    x = _own_session(db, ctx, session_id)
    for k, v in data.model_dump(exclude_unset=True).items():
        setattr(x, k, v)
    db.commit()
    return x


def delete_session(db: Session, ctx: TenantContext, session_id: uuid.UUID) -> None:
    x = _own_session(db, ctx, session_id)
    audit(db, action="pt_session.deleted", entity_type="pt_session", entity_id=x.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"member": x.member_id, "date": x.session_date})
    db.delete(x)
    db.commit()
