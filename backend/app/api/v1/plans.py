import uuid

from fastapi import APIRouter, Depends
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, get_tenant, require_perm
from app.core.errors import Forbidden
from app.database.session import get_db
from app.models import MemberSubscription, MembershipPlan
from app.repositories.base import get_scoped, scoped
from app.schemas.gym import PlanIn, PlanOut, PlanUpdate
from app.services.common import audit

router = APIRouter(prefix="/membership-plans", tags=["membership plans"])


def _with_counts(db: Session, plans: list[MembershipPlan]) -> list[dict]:
    counts = dict(db.execute(select(MemberSubscription.plan_id, func.count())
                             .where(MemberSubscription.plan_id.in_([p.id for p in plans]),
                                    MemberSubscription.status.in_(("active", "frozen")))
                             .group_by(MemberSubscription.plan_id)).all()) if plans else {}
    return [{**PlanOut.model_validate(p).model_dump(), "active_subscriptions": counts.get(p.id, 0)} for p in plans]


@router.get("", response_model=list[PlanOut])
def list_plans(include_inactive: bool = False, ctx: TenantContext = Depends(get_tenant),
               db: Session = Depends(get_db)):
    # Members may view active plans (for renewal information) but never inactive ones.
    if ctx.role == "member":
        include_inactive = False
    stmt = scoped(MembershipPlan, ctx.gym_id).order_by(MembershipPlan.duration_days)
    if not include_inactive:
        stmt = stmt.where(MembershipPlan.is_active.is_(True))
    return _with_counts(db, list(db.scalars(stmt)))


@router.post("", response_model=PlanOut, status_code=201)
def create_plan(body: PlanIn, ctx: TenantContext = Depends(require_perm("plans.manage", write=True)),
                db: Session = Depends(get_db)):
    p = MembershipPlan(gym_id=ctx.gym_id, **body.model_dump())
    db.add(p)
    db.flush()
    audit(db, action="plan.created", entity_type="membership_plan", entity_id=p.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes=body.model_dump())
    db.commit()
    return _with_counts(db, [p])[0]


@router.patch("/{plan_id}", response_model=PlanOut)
def update_plan(plan_id: uuid.UUID, body: PlanUpdate,
                ctx: TenantContext = Depends(require_perm("plans.manage", write=True)), db: Session = Depends(get_db)):
    """Edits apply to future sales only: existing memberships keep their snapshotted terms."""
    p = get_scoped(db, MembershipPlan, plan_id, ctx.gym_id, label="Membership plan")
    changes = body.model_dump(exclude_unset=True)
    for k, v in changes.items():
        setattr(p, k, v)
    audit(db, action="plan.updated", entity_type="membership_plan", entity_id=p.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes=changes)
    db.commit()
    return _with_counts(db, [p])[0]


@router.get("/{plan_id}", response_model=PlanOut)
def get_plan(plan_id: uuid.UUID, ctx: TenantContext = Depends(get_tenant), db: Session = Depends(get_db)):
    p = get_scoped(db, MembershipPlan, plan_id, ctx.gym_id, label="Membership plan")
    if ctx.role == "member" and not p.is_active:
        raise Forbidden("Not available")
    return _with_counts(db, [p])[0]
