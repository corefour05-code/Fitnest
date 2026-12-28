import uuid
from datetime import date, timedelta
from typing import Literal

from fastapi import APIRouter, Depends
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.entitlements import require_feature
from app.core.deps import TenantContext, get_tenant, require_owner, require_perm, require_roles
from app.database.session import get_db
from app.models import GymUser, Payroll, StaffLeave, StaffProfile, User
from app.permissions.catalog import PERMISSIONS
from app.repositories.base import get_scoped, scoped
from app.schemas.gym import (LeaveDecisionIn, LeaveIn, LeaveOut, PayrollIn, PayrollOut, PayrollPayIn, PermissionsIn,
                             StaffAttendanceIn, StaffAttendanceOut, StaffCreatedOut, StaffIn, StaffOut, StaffUpdate)
from app.services import auth_service
from app.services import staff_service as svc
from app.services.common import gym_today

router = APIRouter(prefix="/staff", tags=["staff"])


class ResetUserPasswordIn(BaseModel):
    new_password: str | None = Field(None, min_length=8, max_length=128)
    must_change_password: bool = True


@router.get("/permissions/catalog")
def permission_catalog(ctx: TenantContext = Depends(require_owner())):
    return [{"code": c, "category": cat, "description": d} for c, (cat, d) in PERMISSIONS.items()]


@router.get("", response_model=list[StaffOut])
def list_staff(include_exited: bool = False, ctx: TenantContext = Depends(require_perm("staff.view")),
               db: Session = Depends(get_db)):
    stmt = scoped(StaffProfile, ctx.gym_id).order_by(StaffProfile.joined_on)
    if not include_exited:
        stmt = stmt.where(StaffProfile.employment_status != "exited")
    return [svc.staff_out(db, sp, include_salary=ctx.role == "owner") for sp in db.scalars(stmt)]


@router.post("", response_model=StaffCreatedOut, status_code=201)
def create_staff(body: StaffIn, ctx: TenantContext = Depends(require_owner(write=True)),
                 db: Session = Depends(get_db)):
    return svc.create_staff(db, ctx, body)


@router.get("/me", response_model=StaffOut)
def my_profile(ctx: TenantContext = Depends(require_roles("staff")), db: Session = Depends(get_db)):
    return svc.staff_out(db, svc.own_profile(db, ctx), include_salary=True)


@router.post("/me/clock/{action}", response_model=StaffAttendanceOut)
def clock(action: Literal["in", "out"], ctx: TenantContext = Depends(require_roles("staff")),
          db: Session = Depends(get_db)):
    return svc.self_clock(db, ctx, action)


@router.get("/me/attendance", response_model=list[StaffAttendanceOut])
def my_attendance(ctx: TenantContext = Depends(require_roles("staff")), db: Session = Depends(get_db)):
    sp = svc.own_profile(db, ctx)
    today = gym_today(ctx.gym)
    return svc.staff_attendance_range(db, ctx, sp.id, today - timedelta(days=60), today)


@router.get("/leaves", response_model=list[LeaveOut])
def leaves(status: str | None = None, ctx: TenantContext = Depends(require_roles("owner", "staff")),
           db: Session = Depends(get_db)):
    stmt = scoped(StaffLeave, ctx.gym_id).order_by(StaffLeave.start_date.desc())
    if ctx.role == "staff":
        stmt = stmt.where(StaffLeave.staff_id == svc.own_profile(db, ctx).id)
    if status:
        stmt = stmt.where(StaffLeave.status == status)
    return list(db.scalars(stmt))


@router.post("/leaves", response_model=LeaveOut, status_code=201)
def apply_leave(body: LeaveIn, ctx: TenantContext = Depends(require_roles("owner", "staff")),
                db: Session = Depends(get_db)):
    return svc.apply_leave(db, ctx, body)


@router.post("/leaves/{leave_id}/decision", response_model=LeaveOut)
def decide_leave(leave_id: uuid.UUID, body: LeaveDecisionIn, ctx: TenantContext = Depends(require_owner(write=True)),
                 db: Session = Depends(get_db)):
    return svc.decide_leave(db, ctx, leave_id, body.status)


@router.get("/attendance", response_model=list[StaffAttendanceOut])
def staff_attendance(staff_id: uuid.UUID | None = None, start: date | None = None, end: date | None = None,
                     ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    today = gym_today(ctx.gym)
    return svc.staff_attendance_range(db, ctx, staff_id, start or today - timedelta(days=30), end or today)


@router.post("/attendance", response_model=StaffAttendanceOut)
def mark_staff_attendance(body: StaffAttendanceIn, ctx: TenantContext = Depends(require_owner(write=True)),
                          db: Session = Depends(get_db)):
    return svc.mark_attendance(db, ctx, body)


@router.get("/payroll", response_model=list[PayrollOut], dependencies=[Depends(require_feature("payroll"))])
def payroll(period_month: str | None = None, staff_id: uuid.UUID | None = None,
            ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    if ctx.role == "staff":
        staff_id = svc.own_profile(db, ctx).id  # staff only see their own payslips
    elif ctx.role != "owner":
        from app.core.errors import Forbidden
        raise Forbidden("Not available")
    stmt = scoped(Payroll, ctx.gym_id).order_by(Payroll.period_month.desc())
    if period_month:
        stmt = stmt.where(Payroll.period_month == period_month)
    if staff_id:
        stmt = stmt.where(Payroll.staff_id == staff_id)
    return list(db.scalars(stmt))


@router.post("/payroll", response_model=PayrollOut, status_code=201, dependencies=[Depends(require_feature("payroll"))])
def create_payroll(body: PayrollIn, ctx: TenantContext = Depends(require_owner(write=True)),
                   db: Session = Depends(get_db)):
    return svc.create_payroll(db, ctx, body)


@router.post("/payroll/{payroll_id}/pay", response_model=PayrollOut, dependencies=[Depends(require_feature("payroll"))])
def pay_payroll(payroll_id: uuid.UUID, body: PayrollPayIn, ctx: TenantContext = Depends(require_owner(write=True)),
                db: Session = Depends(get_db)):
    return svc.pay_payroll(db, ctx, payroll_id, body.payment_method)


@router.get("/{staff_id}", response_model=StaffOut)
def get_staff(staff_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("staff.view")),
              db: Session = Depends(get_db)):
    sp = get_scoped(db, StaffProfile, staff_id, ctx.gym_id, label="Staff member")
    return svc.staff_out(db, sp, include_salary=ctx.role == "owner")


@router.patch("/{staff_id}", response_model=StaffOut)
def update_staff(staff_id: uuid.UUID, body: StaffUpdate, ctx: TenantContext = Depends(require_owner(write=True)),
                 db: Session = Depends(get_db)):
    return svc.staff_out(db, svc.update_staff(db, ctx, staff_id, body), include_salary=True)


@router.put("/{staff_id}/permissions", response_model=StaffOut)
def set_permissions(staff_id: uuid.UUID, body: PermissionsIn, ctx: TenantContext = Depends(require_owner(write=True)),
                    db: Session = Depends(get_db)):
    return svc.staff_out(db, svc.set_permissions(db, ctx, staff_id, body.permissions), include_salary=True)


@router.post("/{staff_id}/reset-password")
def reset_staff_password(staff_id: uuid.UUID, body: ResetUserPasswordIn,
                         ctx: TenantContext = Depends(require_owner(write=True)),
                         db: Session = Depends(get_db)):
    """Owner-only: reset a staff member's password (existing passwords are never viewable)."""
    sp = get_scoped(db, StaffProfile, staff_id, ctx.gym_id, label="Staff member")
    gu = db.get(GymUser, sp.gym_user_id)
    user = db.get(User, gu.user_id)
    return auth_service.admin_reset_user_password(
        db, target_user=user, gym_id=ctx.gym_id, actor_user_id=ctx.user.id,
        new_password=body.new_password, must_change=body.must_change_password,
    )
