"""The gym's own Fitnest subscription (owner only). Separate from member memberships."""
from typing import Literal

from fastapi import APIRouter, Depends
from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.deps import TenantContext, require_owner
from app.core.entitlements import FEATURES, usage_summary
from app.database.session import get_db
from app.models import GymMember, GymSubscription, SaasInvoice, SaasPlan, StaffProfile, SupportRequest
from app.schemas.gym import SupportRequestIn
from app.services import saas_service

router = APIRouter(prefix="/subscription", tags=["fitnest subscription"])


class CheckoutIn(BaseModel):
    plan_code: str
    billing_cycle: Literal["monthly", "annual"] = "monthly"


@router.get("")
def current(ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == ctx.gym_id))
    plan = db.get(SaasPlan, sub.plan_id)
    members = db.scalar(select(func.count()).select_from(GymMember).where(
        GymMember.gym_id == ctx.gym_id, GymMember.is_archived.is_(False)))
    staff = db.scalar(select(func.count()).select_from(StaffProfile).where(
        StaffProfile.gym_id == ctx.gym_id, StaffProfile.employment_status != "exited"))
    return {
        "status": saas_service.effective_saas_status(sub), "billing_cycle": sub.billing_cycle,
        "plan": {"code": plan.code, "name": plan.name, "price_monthly": plan.price_monthly,
                 "price_annual": plan.price_annual, "currency": plan.currency, "features": plan.features},
        "trial_ends_at": sub.trial_ends_at, "current_period_end": sub.current_period_end,
        "grace_ends_at": sub.grace_ends_at, "cancel_at_period_end": sub.cancel_at_period_end,
        "usage": {"members": members, "max_members": plan.max_members, "staff": staff, "max_staff": plan.max_staff},
        "feature_flags": sorted(plan.feature_flags or []),
        "all_features": FEATURES,
        "quotas": usage_summary(db, ctx),
        "write_allowed": ctx.write_allowed,
        "payment_gateway_configured": get_settings().payment_provider != "none",
        "simulated_payments_enabled": get_settings().allow_simulated_payments,
    }


@router.get("/invoices")
def invoices(ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    rows = db.scalars(select(SaasInvoice).where(SaasInvoice.gym_id == ctx.gym_id)
                      .order_by(SaasInvoice.created_at.desc()))
    return [{"invoice_no": i.invoice_no, "amount": i.amount, "currency": i.currency, "status": i.status,
             "provider": i.provider, "billing_cycle": i.billing_cycle, "created_at": i.created_at,
             "paid_at": i.paid_at, "failure_reason": i.failure_reason} for i in rows]


@router.post("/checkout")
def checkout(body: CheckoutIn, ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    """Allowed even while read-only, so a lapsed gym can always pay to restore access."""
    return saas_service.create_checkout(db, ctx.gym, ctx.user, body.plan_code, body.billing_cycle)


@router.post("/simulate-payment")
def simulate_payment(body: CheckoutIn, ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    """Demo/testing checkout while no live payment gateway is connected. Clearly logged as simulated."""
    return saas_service.simulate_paid_checkout(db, ctx.gym, ctx.user, body.plan_code, body.billing_cycle)


@router.post("/cancel")
def cancel(ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    sub = saas_service.cancel_subscription(db, ctx.gym, ctx.user)
    return {"status": saas_service.effective_saas_status(sub), "cancel_at_period_end": sub.cancel_at_period_end}


@router.post("/support", status_code=201)
def support(body: SupportRequestIn, ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    r = SupportRequest(gym_id=ctx.gym_id, created_by=ctx.user.id, subject=body.subject, message=body.message)
    db.add(r)
    db.commit()
    return {"id": r.id, "status": r.status}


@router.get("/support")
def my_support(ctx: TenantContext = Depends(require_owner()), db: Session = Depends(get_db)):
    rows = db.scalars(select(SupportRequest).where(SupportRequest.gym_id == ctx.gym_id)
                      .order_by(SupportRequest.created_at.desc()))
    return [{"id": r.id, "subject": r.subject, "message": r.message, "status": r.status,
             "admin_response": r.admin_response, "created_at": r.created_at} for r in rows]
