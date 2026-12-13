import uuid
from datetime import date

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import AppError, Conflict, Forbidden
from app.core.security import utcnow
from app.models import Attendance, GymMember
from app.repositories.base import get_scoped
from app.services.common import audit, gym_day_bounds, gym_today
from app.services.membership_service import refresh_member_status


def _open_visit(db: Session, gym_id, member_id) -> Attendance | None:
    return db.scalar(select(Attendance).where(Attendance.gym_id == gym_id, Attendance.member_id == member_id,
                                              Attendance.check_out_at.is_(None), Attendance.is_voided.is_(False))
                     .order_by(Attendance.check_in_at.desc()))


def check_in(db: Session, ctx: TenantContext, member_id: uuid.UUID, *, override: bool = False,
             source: str = "staff") -> Attendance:
    member = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    if member.is_archived:
        raise AppError("This member is archived", code="member_archived")
    today = gym_today(ctx.gym)
    refresh_member_status(db, member, today)
    allow = (ctx.gym.settings or {}).get("allow_checkin_without_active_membership", False)
    if member.membership_status != "active" and not allow:
        if not override:
            raise AppError(f"Membership is {member.membership_status}. Renew before check-in.",
                           code="membership_inactive", details={"status": member.membership_status})
        if not ctx.has("attendance.modify"):
            raise Forbidden("Only authorised staff can override an inactive membership")
    open_visit = _open_visit(db, ctx.gym_id, member.id)
    if open_visit:
        start, _ = gym_day_bounds(ctx.gym, today)
        if open_visit.check_in_at >= start:
            raise Conflict("Member is already checked in", code="already_checked_in")
        open_visit.check_out_at = open_visit.check_in_at  # close a stale visit from a previous day
    a = Attendance(gym_id=ctx.gym_id, member_id=member.id, check_in_at=utcnow(), source=source,
                   recorded_by=ctx.gym_user.id)
    db.add(a)
    db.flush()
    if override and member.membership_status != "active":
        audit(db, action="attendance.override", entity_type="attendance", entity_id=a.id, gym_id=ctx.gym_id,
              actor_user_id=ctx.user.id, changes={"membership_status": member.membership_status})
    db.commit()
    return a


def check_out(db: Session, ctx: TenantContext, attendance_id: uuid.UUID) -> Attendance:
    a = get_scoped(db, Attendance, attendance_id, ctx.gym_id, label="Attendance record")
    if a.check_out_at or a.is_voided:
        raise AppError("Visit is already closed", code="invalid_state")
    a.check_out_at = utcnow()
    db.commit()
    return a


def manual_entry(db: Session, ctx: TenantContext, data) -> Attendance:
    member = get_scoped(db, GymMember, data.member_id, ctx.gym_id, label="Member")
    if data.check_in_at > utcnow():
        raise AppError("Check-in time cannot be in the future", code="invalid_date")
    a = Attendance(gym_id=ctx.gym_id, member_id=member.id, check_in_at=data.check_in_at,
                   check_out_at=data.check_out_at, source="manual", recorded_by=ctx.gym_user.id,
                   correction_reason=data.reason)
    db.add(a)
    db.flush()
    audit(db, action="attendance.manual", entity_type="attendance", entity_id=a.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"member": member.id, "in": data.check_in_at, "out": data.check_out_at,
                                              "reason": data.reason})
    db.commit()
    return a


def correct(db: Session, ctx: TenantContext, attendance_id: uuid.UUID, data) -> Attendance:
    a = get_scoped(db, Attendance, attendance_id, ctx.gym_id, label="Attendance record")
    before = {"in": a.check_in_at, "out": a.check_out_at, "voided": a.is_voided}
    if data.void:
        a.is_voided = True
    if data.check_in_at:
        a.check_in_at = data.check_in_at
    if data.check_out_at:
        a.check_out_at = data.check_out_at
    if a.check_out_at and a.check_out_at <= a.check_in_at:
        raise AppError("Check-out must be after check-in", code="invalid_times")
    a.corrected_by, a.correction_reason = ctx.gym_user.id, data.reason
    audit(db, action="attendance.corrected", entity_type="attendance", entity_id=a.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"before": before, "after": {"in": a.check_in_at, "out": a.check_out_at,
                                                                          "voided": a.is_voided},
                                              "reason": data.reason})
    db.commit()
    return a


def list_for_day(db: Session, ctx: TenantContext, day: date | None, q: str | None = None) -> list[Attendance]:
    day = day or gym_today(ctx.gym)
    start, end = gym_day_bounds(ctx.gym, day)
    stmt = (select(Attendance).join(GymMember, GymMember.id == Attendance.member_id)
            .where(Attendance.gym_id == ctx.gym_id, Attendance.check_in_at >= start, Attendance.check_in_at < end)
            .order_by(Attendance.check_in_at.desc()))
    if q:
        like = f"%{q.strip()}%"
        stmt = stmt.where(GymMember.full_name.ilike(like) | GymMember.phone.ilike(like)
                          | GymMember.member_code.ilike(like))
    return list(db.scalars(stmt))
