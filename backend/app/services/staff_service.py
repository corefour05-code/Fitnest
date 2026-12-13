import uuid
from datetime import date

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import AppError, Conflict, NotFound
from app.core.security import utcnow
from app.models import GymUser, Payroll, StaffAttendance, StaffLeave, StaffPermission, StaffProfile, User
from app.permissions.catalog import DEFAULT_STAFF_PERMISSIONS, all_permission_codes
from app.repositories.base import get_scoped
from app.services.common import audit, gym_today, money
from app.services.membership_service import _link_or_create_login
from app.services.saas_service import enforce_staff_limit


def staff_out(db: Session, sp: StaffProfile, *, include_salary: bool) -> dict:
    gu = db.get(GymUser, sp.gym_user_id)
    user = db.get(User, gu.user_id)
    perms = sorted(db.scalars(select(StaffPermission.permission_code)
                              .where(StaffPermission.gym_user_id == gu.id)))
    return {"id": sp.id, "gym_user_id": gu.id, "full_name": user.full_name, "phone": user.phone,
            "email": user.email, "job_title": sp.job_title,
            "monthly_salary": sp.monthly_salary if include_salary else None, "joined_on": sp.joined_on,
            "employment_status": sp.employment_status, "account_status": gu.status, "address": sp.address,
            "emergency_contact": sp.emergency_contact, "permissions": perms}


def _validate_perms(perms: list[str]) -> list[str]:
    unknown = set(perms) - all_permission_codes()
    if unknown:
        raise AppError(f"Unknown permissions: {', '.join(sorted(unknown))}", code="invalid_permissions")
    return sorted(set(perms))


def create_staff(db: Session, ctx: TenantContext, data) -> dict:
    enforce_staff_limit(db, ctx.gym_id)
    perms = _validate_perms(data.permissions if data.permissions is not None else DEFAULT_STAFF_PERMISSIONS)
    gu, temp_pw, linked = _link_or_create_login(db, ctx, full_name=data.full_name, phone=data.phone,
                                                email=data.email, role="staff")
    if db.scalar(select(StaffProfile.id).where(StaffProfile.gym_user_id == gu.id)):
        raise Conflict("This person already has a staff profile")
    sp = StaffProfile(gym_id=ctx.gym_id, gym_user_id=gu.id, job_title=data.job_title,
                      monthly_salary=money(data.monthly_salary), joined_on=data.joined_on or gym_today(ctx.gym),
                      address=data.address, emergency_contact=data.emergency_contact)
    db.add(sp)
    for p in perms:
        db.add(StaffPermission(gym_user_id=gu.id, permission_code=p))
    db.flush()
    audit(db, action="staff.created", entity_type="staff", entity_id=sp.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"name": data.full_name, "permissions": perms})
    db.commit()
    return {"staff": staff_out(db, sp, include_salary=True), "temporary_password": temp_pw,
            "login_linked_existing_account": linked}


def update_staff(db: Session, ctx: TenantContext, staff_id: uuid.UUID, data) -> StaffProfile:
    sp = get_scoped(db, StaffProfile, staff_id, ctx.gym_id, label="Staff member")
    changes = data.model_dump(exclude_unset=True)
    gu = db.get(GymUser, sp.gym_user_id)
    if "full_name" in changes:
        db.get(User, gu.user_id).full_name = changes.pop("full_name")
    for k, v in changes.items():
        setattr(sp, k, v)
    if changes.get("employment_status") == "exited":
        gu.status = "disabled"  # access is revoked immediately; history is preserved
    elif changes.get("employment_status") in ("active", "on_leave"):
        gu.status = "active"
    audit(db, action="staff.updated", entity_type="staff", entity_id=sp.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes=data.model_dump(exclude_unset=True))
    db.commit()
    return sp


def set_permissions(db: Session, ctx: TenantContext, staff_id: uuid.UUID, perms: list[str]) -> StaffProfile:
    sp = get_scoped(db, StaffProfile, staff_id, ctx.gym_id, label="Staff member")
    perms = _validate_perms(perms)
    before = sorted(db.scalars(select(StaffPermission.permission_code)
                               .where(StaffPermission.gym_user_id == sp.gym_user_id)))
    db.execute(delete(StaffPermission).where(StaffPermission.gym_user_id == sp.gym_user_id))
    for p in perms:
        db.add(StaffPermission(gym_user_id=sp.gym_user_id, permission_code=p))
    audit(db, action="staff.permissions_changed", entity_type="staff", entity_id=sp.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"before": before, "after": perms})
    db.commit()
    return sp


def own_profile(db: Session, ctx: TenantContext) -> StaffProfile:
    sp = db.scalar(select(StaffProfile).where(StaffProfile.gym_user_id == ctx.gym_user.id))
    if not sp:
        raise NotFound("Staff profile not found")
    return sp


def mark_attendance(db: Session, ctx: TenantContext, data) -> StaffAttendance:
    sp = get_scoped(db, StaffProfile, data.staff_id, ctx.gym_id, label="Staff member")
    row = db.scalar(select(StaffAttendance).where(StaffAttendance.staff_id == sp.id,
                                                  StaffAttendance.work_date == data.work_date))
    if row is None:
        row = StaffAttendance(gym_id=ctx.gym_id, staff_id=sp.id, work_date=data.work_date, status=data.status)
        db.add(row)
    row.status, row.notes = data.status, data.notes
    db.commit()
    return row


def self_clock(db: Session, ctx: TenantContext, action: str) -> StaffAttendance:
    sp = own_profile(db, ctx)
    today = gym_today(ctx.gym)
    row = db.scalar(select(StaffAttendance).where(StaffAttendance.staff_id == sp.id,
                                                  StaffAttendance.work_date == today))
    if action == "in":
        if row and row.check_in_at:
            raise Conflict("Already clocked in today")
        if row is None:
            row = StaffAttendance(gym_id=ctx.gym_id, staff_id=sp.id, work_date=today, status="present")
            db.add(row)
        row.check_in_at, row.status = utcnow(), "present"
    else:
        if not row or not row.check_in_at or row.check_out_at:
            raise AppError("You are not clocked in", code="invalid_state")
        row.check_out_at = utcnow()
    db.commit()
    return row


def apply_leave(db: Session, ctx: TenantContext, data) -> StaffLeave:
    if ctx.role == "owner" and data.staff_id:
        sp = get_scoped(db, StaffProfile, data.staff_id, ctx.gym_id, label="Staff member")
        status = "approved"
    else:
        sp = own_profile(db, ctx)
        status = "pending"
    lv = StaffLeave(gym_id=ctx.gym_id, staff_id=sp.id, start_date=data.start_date, end_date=data.end_date,
                    leave_type=data.leave_type, reason=data.reason, status=status,
                    decided_by=ctx.gym_user.id if status == "approved" else None)
    db.add(lv)
    db.commit()
    return lv


def decide_leave(db: Session, ctx: TenantContext, leave_id: uuid.UUID, status: str) -> StaffLeave:
    lv = get_scoped(db, StaffLeave, leave_id, ctx.gym_id, label="Leave request")
    if lv.status != "pending":
        raise AppError("Leave request already decided", code="invalid_state")
    lv.status, lv.decided_by = status, ctx.gym_user.id
    audit(db, action=f"leave.{status}", entity_type="staff_leave", entity_id=lv.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id)
    db.commit()
    return lv


def create_payroll(db: Session, ctx: TenantContext, data) -> Payroll:
    sp = get_scoped(db, StaffProfile, data.staff_id, ctx.gym_id, label="Staff member")
    if db.scalar(select(Payroll.id).where(Payroll.staff_id == sp.id, Payroll.period_month == data.period_month)):
        raise Conflict("Payroll already exists for this period")
    base = money(data.base_salary if data.base_salary is not None else sp.monthly_salary)
    net = base + money(data.incentives) - money(data.deductions)
    if net < 0:
        raise AppError("Deductions cannot exceed salary plus incentives", code="invalid_amount")
    pr = Payroll(gym_id=ctx.gym_id, staff_id=sp.id, period_month=data.period_month, base_salary=base,
                 incentives=money(data.incentives), deductions=money(data.deductions), net_amount=net,
                 notes=data.notes)
    db.add(pr)
    db.flush()
    audit(db, action="payroll.created", entity_type="payroll", entity_id=pr.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"net": net, "period": data.period_month})
    db.commit()
    return pr


def pay_payroll(db: Session, ctx: TenantContext, payroll_id: uuid.UUID, method: str) -> Payroll:
    pr = get_scoped(db, Payroll, payroll_id, ctx.gym_id, label="Payroll record", for_update=True)
    if pr.status == "paid":
        raise AppError("Payroll already paid", code="invalid_state")
    pr.status, pr.paid_at, pr.payment_method = "paid", utcnow(), method
    audit(db, action="payroll.paid", entity_type="payroll", entity_id=pr.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"net": pr.net_amount, "method": method})
    db.commit()
    return pr


def staff_attendance_range(db: Session, ctx: TenantContext, staff_id, start: date, end: date):
    stmt = select(StaffAttendance).where(StaffAttendance.gym_id == ctx.gym_id, StaffAttendance.work_date >= start,
                                         StaffAttendance.work_date <= end)
    if staff_id:
        stmt = stmt.where(StaffAttendance.staff_id == staff_id)
    return list(db.scalars(stmt.order_by(StaffAttendance.work_date.desc())))
