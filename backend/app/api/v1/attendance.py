import uuid
from datetime import date

from fastapi import APIRouter, Depends, Query
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, require_perm
from app.database.session import get_db
from app.models import Attendance
from app.repositories.base import get_scoped, paginate
from app.schemas.common import Page
from app.schemas.gym import AttendanceCorrectionIn, AttendanceOut, CheckInIn, ManualAttendanceIn
from app.services import attendance_service as svc
from app.services.common import gym_day_bounds

router = APIRouter(prefix="/attendance", tags=["attendance"])


def att_out(a: Attendance) -> dict:
    return {**AttendanceOut.model_validate(a).model_dump(), "member_name": a.member.full_name,
            "member_code": a.member.member_code}


@router.get("/day", response_model=list[AttendanceOut])
def day_list(day: date | None = None, q: str | None = Query(None, max_length=100),
             ctx: TenantContext = Depends(require_perm("attendance.view")), db: Session = Depends(get_db)):
    return [att_out(a) for a in svc.list_for_day(db, ctx, day, q)]


@router.get("", response_model=Page[AttendanceOut])
def history(member_id: uuid.UUID | None = None, start: date | None = None, end: date | None = None,
            page: int = 1, page_size: int = 50,
            ctx: TenantContext = Depends(require_perm("attendance.view")), db: Session = Depends(get_db)):
    stmt = select(Attendance).where(Attendance.gym_id == ctx.gym_id)
    if member_id:
        stmt = stmt.where(Attendance.member_id == member_id)
    if start:
        stmt = stmt.where(Attendance.check_in_at >= gym_day_bounds(ctx.gym, start)[0])
    if end:
        stmt = stmt.where(Attendance.check_in_at < gym_day_bounds(ctx.gym, end)[1])
    res = paginate(db, stmt.order_by(Attendance.check_in_at.desc()), page, page_size)
    res["items"] = [att_out(a) for a in res["items"]]
    return res


@router.post("/check-in", response_model=AttendanceOut, status_code=201)
def check_in(body: CheckInIn, ctx: TenantContext = Depends(require_perm("attendance.record", write=True)),
             db: Session = Depends(get_db)):
    return att_out(svc.check_in(db, ctx, body.member_id, override=body.override_inactive_membership))


@router.post("/{attendance_id}/check-out", response_model=AttendanceOut)
def check_out(attendance_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("attendance.record", write=True)),
              db: Session = Depends(get_db)):
    return att_out(svc.check_out(db, ctx, attendance_id))


@router.post("/manual", response_model=AttendanceOut, status_code=201)
def manual(body: ManualAttendanceIn, ctx: TenantContext = Depends(require_perm("attendance.modify", write=True)),
           db: Session = Depends(get_db)):
    return att_out(svc.manual_entry(db, ctx, body))


@router.post("/{attendance_id}/correct", response_model=AttendanceOut)
def correct(attendance_id: uuid.UUID, body: AttendanceCorrectionIn,
            ctx: TenantContext = Depends(require_perm("attendance.modify", write=True)), db: Session = Depends(get_db)):
    return att_out(svc.correct(db, ctx, attendance_id, body))


@router.get("/{attendance_id}", response_model=AttendanceOut)
def get_one(attendance_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("attendance.view")),
            db: Session = Depends(get_db)):
    return att_out(get_scoped(db, Attendance, attendance_id, ctx.gym_id, label="Attendance record"))
