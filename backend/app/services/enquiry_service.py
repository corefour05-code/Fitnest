import uuid

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import AppError, NotFound
from app.core.security import utcnow
from app.models import Enquiry, EnquiryFollowup, GymMember, GymUser, MembershipPlan
from app.repositories.base import get_scoped
from app.services.common import audit, gym_today


def _validate_refs(db: Session, ctx: TenantContext, plan_id, assignee_id) -> None:
    if plan_id:
        get_scoped(db, MembershipPlan, plan_id, ctx.gym_id, label="Membership plan")
    if assignee_id:
        gu = db.get(GymUser, assignee_id)
        if not gu or gu.gym_id != ctx.gym_id or gu.role not in ("owner", "staff"):
            raise NotFound("Assigned staff member not found")


def create(db: Session, ctx: TenantContext, data) -> Enquiry:
    _validate_refs(db, ctx, data.interested_plan_id, data.assigned_to)
    e = Enquiry(gym_id=ctx.gym_id, **data.model_dump(exclude={"enquiry_date"}),
                enquiry_date=data.enquiry_date or gym_today(ctx.gym))
    if e.email:
        e.email = e.email.lower()
    if e.follow_up_date:
        e.status = "follow_up"
    db.add(e)
    db.commit()
    return e


def update(db: Session, ctx: TenantContext, enquiry_id: uuid.UUID, data) -> Enquiry:
    e = get_scoped(db, Enquiry, enquiry_id, ctx.gym_id, label="Enquiry")
    if e.status == "converted":
        raise AppError("Converted enquiries cannot be edited", code="invalid_state")
    changes = data.model_dump(exclude_unset=True)
    _validate_refs(db, ctx, changes.get("interested_plan_id"), changes.get("assigned_to"))
    for k, v in changes.items():
        setattr(e, k, v)
    db.commit()
    return e


def add_followup(db: Session, ctx: TenantContext, enquiry_id: uuid.UUID, data) -> EnquiryFollowup:
    e = get_scoped(db, Enquiry, enquiry_id, ctx.gym_id, label="Enquiry")
    f = EnquiryFollowup(gym_id=ctx.gym_id, enquiry_id=e.id, note=data.note, outcome_status=data.outcome_status,
                        next_follow_up_date=data.next_follow_up_date, created_by=ctx.gym_user.id)
    db.add(f)
    if data.outcome_status and e.status != "converted":
        e.status = data.outcome_status
    if data.next_follow_up_date:
        e.follow_up_date = data.next_follow_up_date
        if e.status in ("new", "contacted"):
            e.status = "follow_up"
    db.commit()
    return f


def convert(db: Session, ctx: TenantContext, enquiry_id: uuid.UUID, member_id: uuid.UUID) -> Enquiry:
    e = get_scoped(db, Enquiry, enquiry_id, ctx.gym_id, label="Enquiry")
    member = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    if e.status == "converted":
        raise AppError("Enquiry already converted", code="invalid_state")
    e.status, e.converted_member_id, e.converted_at = "converted", member.id, utcnow()
    audit(db, action="enquiry.converted", entity_type="enquiry", entity_id=e.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"member": member.id})
    db.commit()
    return e


def followups(db: Session, ctx: TenantContext, enquiry_id: uuid.UUID) -> list[EnquiryFollowup]:
    e = get_scoped(db, Enquiry, enquiry_id, ctx.gym_id, label="Enquiry")
    return list(db.scalars(select(EnquiryFollowup).where(EnquiryFollowup.enquiry_id == e.id)
                           .order_by(EnquiryFollowup.created_at.desc())))
