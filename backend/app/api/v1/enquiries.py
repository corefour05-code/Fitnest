import uuid

from fastapi import APIRouter, Depends, Query
from pydantic import BaseModel
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, require_perm
from app.database.session import get_db
from app.models import Enquiry
from app.repositories.base import get_scoped, paginate, scoped
from app.schemas.common import Page
from app.schemas.gym import EnquiryIn, EnquiryOut, EnquiryUpdate, FollowupIn, FollowupOut
from app.services import enquiry_service as svc
from app.services.common import gym_today

router = APIRouter(prefix="/enquiries", tags=["enquiries"])
PERM = "enquiries.manage"


class ConvertIn(BaseModel):
    member_id: uuid.UUID


@router.get("", response_model=Page[EnquiryOut])
def list_enquiries(status: str | None = None, source: str | None = None, due_only: bool = False,
                   assigned_to_me: bool = False, q: str | None = Query(None, max_length=100),
                   page: int = 1, page_size: int = 25,
                   ctx: TenantContext = Depends(require_perm(PERM)), db: Session = Depends(get_db)):
    stmt = scoped(Enquiry, ctx.gym_id)
    if status:
        stmt = stmt.where(Enquiry.status == status)
    if source:
        stmt = stmt.where(Enquiry.source == source)
    if due_only:
        stmt = stmt.where(Enquiry.follow_up_date <= gym_today(ctx.gym),
                          Enquiry.status.in_(("new", "contacted", "follow_up")))
    if assigned_to_me:
        stmt = stmt.where(Enquiry.assigned_to == ctx.gym_user.id)
    if q:
        like = f"%{q.strip()}%"
        stmt = stmt.where(Enquiry.full_name.ilike(like) | Enquiry.phone.ilike(like))
    order = Enquiry.follow_up_date.asc() if due_only else Enquiry.created_at.desc()
    return paginate(db, stmt.order_by(order), page, page_size)


@router.post("", response_model=EnquiryOut, status_code=201)
def create(body: EnquiryIn, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
           db: Session = Depends(get_db)):
    return svc.create(db, ctx, body)


@router.get("/{enquiry_id}")
def get_one(enquiry_id: uuid.UUID, ctx: TenantContext = Depends(require_perm(PERM)), db: Session = Depends(get_db)):
    e = get_scoped(db, Enquiry, enquiry_id, ctx.gym_id, label="Enquiry")
    return {"enquiry": EnquiryOut.model_validate(e),
            "followups": [FollowupOut.model_validate(f) for f in svc.followups(db, ctx, enquiry_id)]}


@router.patch("/{enquiry_id}", response_model=EnquiryOut)
def update(enquiry_id: uuid.UUID, body: EnquiryUpdate, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
           db: Session = Depends(get_db)):
    return svc.update(db, ctx, enquiry_id, body)


@router.post("/{enquiry_id}/followups", response_model=FollowupOut, status_code=201)
def followup(enquiry_id: uuid.UUID, body: FollowupIn, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
             db: Session = Depends(get_db)):
    return svc.add_followup(db, ctx, enquiry_id, body)


@router.post("/{enquiry_id}/convert", response_model=EnquiryOut)
def convert(enquiry_id: uuid.UUID, body: ConvertIn, ctx: TenantContext = Depends(require_perm(PERM, write=True)),
            db: Session = Depends(get_db)):
    """Link the enquiry to the member record created for this person."""
    return svc.convert(db, ctx, enquiry_id, body.member_id)
