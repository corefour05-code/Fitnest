import uuid
from datetime import date

from sqlalchemy import select
from sqlalchemy.orm import Session, joinedload

from app.core.crypto import decrypt_embedding, encrypt_embedding, verify_qr_token
from app.core.deps import TenantContext
from app.core.errors import AppError, Conflict, Forbidden, NotFound
from app.core.security import utcnow
from app.models import Attendance, GymMember, MemberFaceTemplate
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
            .options(joinedload(Attendance.member))
            .where(Attendance.gym_id == ctx.gym_id, Attendance.check_in_at >= start, Attendance.check_in_at < end)
            .order_by(Attendance.check_in_at.desc()))
    if q:
        like = f"%{q.strip()}%"
        stmt = stmt.where(GymMember.full_name.ilike(like) | GymMember.phone.ilike(like)
                          | GymMember.member_code.ilike(like))
    return list(db.scalars(stmt))


# ---------------------------------------------------------------- QR check-in
def qr_check_in(db: Session, ctx: TenantContext, token: str, *, override: bool = False) -> Attendance:
    member_id = verify_qr_token(ctx.gym_id, token)
    if not member_id:
        raise AppError("This QR code is invalid or expired. Ask the member to refresh their QR card.",
                       code="invalid_qr")
    return check_in(db, ctx, member_id, override=override, source="qr")


# ---------------------------------------------------------------- Face recognition kiosk
def enroll_face(db: Session, ctx: TenantContext, member_id: uuid.UUID, embedding: list[float], *,
                model_version: str = "mobilefacenet_v1", sample_count: int = 1,
                consent: bool = False) -> MemberFaceTemplate:
    if not consent:
        raise AppError("Member biometric consent is required before registering face data.",
                       code="consent_required")
    if not (64 <= len(embedding) <= 1024):
        raise AppError("Invalid face embedding dimensions", code="invalid_embedding")
    member = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    encrypted = encrypt_embedding(embedding)
    now = utcnow()
    tpl = db.scalar(select(MemberFaceTemplate).where(
        MemberFaceTemplate.gym_id == ctx.gym_id, MemberFaceTemplate.member_id == member.id))
    if tpl is None:
        tpl = MemberFaceTemplate(
            gym_id=ctx.gym_id, member_id=member.id, embedding_encrypted=encrypted,
            model_version=model_version, sample_count=sample_count, consent_at=now,
            enrolled_by=ctx.gym_user.id,
        )
        db.add(tpl)
    else:
        tpl.embedding_encrypted = encrypted
        tpl.model_version = model_version
        tpl.sample_count = sample_count
        tpl.consent_at = now
        tpl.enrolled_by = ctx.gym_user.id
    db.flush()
    audit(db, action="member.face_enrolled", entity_type="member", entity_id=member.id,
          gym_id=ctx.gym_id, actor_user_id=ctx.user.id,
          changes={"model_version": model_version, "sample_count": sample_count})
    db.commit()
    return tpl


def delete_face(db: Session, ctx: TenantContext, member_id: uuid.UUID) -> None:
    tpl = db.scalar(select(MemberFaceTemplate).where(
        MemberFaceTemplate.gym_id == ctx.gym_id, MemberFaceTemplate.member_id == member_id))
    if not tpl:
        raise NotFound("No face data found for this member")
    db.delete(tpl)
    audit(db, action="member.face_deleted", entity_type="member", entity_id=member_id,
          gym_id=ctx.gym_id, actor_user_id=ctx.user.id)
    db.commit()


def list_face_templates(db: Session, ctx: TenantContext) -> list[dict]:
    today = gym_today(ctx.gym)
    rows = db.execute(
        select(MemberFaceTemplate, GymMember)
        .join(GymMember, GymMember.id == MemberFaceTemplate.member_id)
        .where(MemberFaceTemplate.gym_id == ctx.gym_id, GymMember.is_archived.is_(False))
        .order_by(GymMember.full_name)
    ).all()
    out = []
    for tpl, m in rows:
        try:
            vec = decrypt_embedding(tpl.embedding_encrypted)
        except ValueError:
            continue
        days_left = max((m.membership_end_date - today).days + 1, 0) if (
            m.membership_status == "active" and m.membership_end_date and m.membership_end_date >= today
        ) else 0
        out.append({
            "member_id": str(m.id),
            "full_name": m.full_name,
            "member_code": m.member_code,
            "membership_status": m.membership_status,
            "membership_end_date": m.membership_end_date.isoformat() if m.membership_end_date else None,
            "days_remaining": days_left,
            "model_version": tpl.model_version,
            "embedding": vec,
        })
    return out


def face_check_in(db: Session, ctx: TenantContext, member_id: uuid.UUID, *, confidence: float) -> dict:
    member = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    if member.is_archived:
        raise AppError("This member is archived", code="member_archived")
    today = gym_today(ctx.gym)
    refresh_member_status(db, member, today)
    days_left = max((member.membership_end_date - today).days + 1, 0) if (
        member.membership_status == "active" and member.membership_end_date and member.membership_end_date >= today
    ) else 0
    info = {
        "member_id": str(member.id),
        "member_name": member.full_name,
        "member_code": member.member_code,
        "membership_status": member.membership_status,
        "membership_end_date": member.membership_end_date.isoformat() if member.membership_end_date else None,
        "days_remaining": days_left,
        "confidence": round(confidence, 4),
    }
    allow = (ctx.gym.settings or {}).get("allow_checkin_without_active_membership", False)
    if member.membership_status != "active" and not allow:
        return {"status": "membership_inactive", "message": f"Membership is {member.membership_status}. Renew at front desk.",
                **info}
    open_visit = _open_visit(db, ctx.gym_id, member.id)
    now = utcnow()
    if open_visit:
        start, _ = gym_day_bounds(ctx.gym, today)
        if open_visit.check_in_at >= start:
            # Cooldown: ignore repeat face scans gracefully so the kiosk shows green instead of an error.
            return {"status": "already_checked_in", "attendance_id": str(open_visit.id),
                    "check_in_at": open_visit.check_in_at.isoformat(),
                    "message": "Already checked in today", **info}
        open_visit.check_out_at = open_visit.check_in_at
    a = Attendance(gym_id=ctx.gym_id, member_id=member.id, check_in_at=now, source="face",
                   recorded_by=ctx.gym_user.id)
    db.add(a)
    db.flush()
    db.commit()
    return {"status": "checked_in", "attendance_id": str(a.id),
            "check_in_at": a.check_in_at.isoformat(),
            "message": f"Welcome, {member.full_name}!", **info}
