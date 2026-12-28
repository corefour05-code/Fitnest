import uuid
from datetime import date

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.orm import Session, joinedload

from app.core.deps import TenantContext, require_perm
from app.core.entitlements import require_feature
from app.database.session import get_db
from app.models import Attendance
from app.repositories.base import get_scoped, paginate
from app.schemas.common import Page
from app.schemas.gym import AttendanceCorrectionIn, AttendanceOut, CheckInIn, ManualAttendanceIn
from app.services import attendance_service as svc
from app.services.common import gym_day_bounds

router = APIRouter(prefix="/attendance", tags=["attendance"])


class QrCheckInIn(BaseModel):
    token: str = Field(min_length=10, max_length=200)
    override_inactive_membership: bool = False


class FaceEnrollIn(BaseModel):
    member_id: uuid.UUID
    embedding: list[float] = Field(min_length=64, max_length=1024)
    model_version: str = Field(default="mobilefacenet_v1", max_length=40)
    sample_count: int = Field(default=1, ge=1, le=10)
    consent: bool = False


class FaceCheckInIn(BaseModel):
    member_id: uuid.UUID
    confidence: float = Field(ge=0.0, le=1.0)


def att_out(a: Attendance) -> dict:
    end_ref = a.check_out_at or a.updated_at or a.check_in_at
    mins = max(int((end_ref - a.check_in_at).total_seconds() // 60), 0) if end_ref else 0
    return {**AttendanceOut.model_validate(a).model_dump(), "member_name": a.member.full_name,
            "member_code": a.member.member_code, "updated_at": a.updated_at, "duration_minutes": mins}


@router.get("/day", response_model=list[AttendanceOut])
def day_list(day: date | None = None, q: str | None = Query(None, max_length=100),
             ctx: TenantContext = Depends(require_perm("attendance.view")), db: Session = Depends(get_db)):
    return [att_out(a) for a in svc.list_for_day(db, ctx, day, q)]


@router.get("", response_model=Page[AttendanceOut])
def history(member_id: uuid.UUID | None = None, start: date | None = None, end: date | None = None,
            page: int = 1, page_size: int = 50,
            ctx: TenantContext = Depends(require_perm("attendance.view")), db: Session = Depends(get_db)):
    stmt = select(Attendance).options(joinedload(Attendance.member)).where(Attendance.gym_id == ctx.gym_id)
    if member_id:
        stmt = stmt.where(Attendance.member_id == member_id)
    if start:
        stmt = stmt.where(Attendance.check_in_at >= gym_day_bounds(ctx.gym, start)[0])
    if end:
        stmt = stmt.where(Attendance.check_in_at < gym_day_bounds(ctx.gym, end)[1])
    res = paginate(db, stmt.order_by(Attendance.check_in_at.desc()), page, page_size)
    res["items"] = [att_out(a) for a in res["items"]]
    return res


@router.post("/qr-check-in", response_model=AttendanceOut, status_code=201,
             dependencies=[Depends(require_feature("qr_attendance"))])
def qr_check_in(body: QrCheckInIn, ctx: TenantContext = Depends(require_perm("attendance.record", write=True)),
                db: Session = Depends(get_db)):
    return att_out(svc.qr_check_in(db, ctx, body.token, override=body.override_inactive_membership))


@router.get("/face/templates", dependencies=[Depends(require_feature("face_attendance"))])
def face_templates(ctx: TenantContext = Depends(require_perm("attendance.face_kiosk")),
                   db: Session = Depends(get_db)):
    """Active members' decrypted embeddings for on-device kiosk matching (scoped strictly to this gym)."""
    return {"templates": svc.list_face_templates(db, ctx)}


@router.post("/face/enroll", status_code=201, dependencies=[Depends(require_feature("face_attendance"))])
def face_enroll(body: FaceEnrollIn, ctx: TenantContext = Depends(require_perm("attendance.face_enroll", write=True)),
                db: Session = Depends(get_db)):
    tpl = svc.enroll_face(db, ctx, body.member_id, body.embedding, model_version=body.model_version,
                          sample_count=body.sample_count, consent=body.consent)
    return {"member_id": str(tpl.member_id), "model_version": tpl.model_version,
            "sample_count": tpl.sample_count, "consent_at": tpl.consent_at}


@router.delete("/face/{member_id}", dependencies=[Depends(require_feature("face_attendance"))])
def face_delete(member_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("attendance.face_enroll", write=True)),
                db: Session = Depends(get_db)):
    svc.delete_face(db, ctx, member_id)
    return {"deleted": True}


@router.post("/face/check-in", dependencies=[Depends(require_feature("face_attendance"))])
def face_check_in(body: FaceCheckInIn, ctx: TenantContext = Depends(require_perm("attendance.face_kiosk", write=True)),
                  db: Session = Depends(get_db)):
    return svc.face_check_in(db, ctx, body.member_id, confidence=body.confidence)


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
