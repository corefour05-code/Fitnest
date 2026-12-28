"""Fitnest SaaS subscriptions (gym -> Fitnest). Entirely separate from member memberships."""
import re
import secrets
import uuid
from datetime import timedelta
from decimal import Decimal

from dateutil.relativedelta import relativedelta
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.errors import AppError, Conflict, NotFound
from app.core.security import hash_password, utcnow, verify_password
from app.integrations.payments.providers import ProviderEvent, get_provider
from app.models import (Gym, GymMember, GymSubscription, GymUser, PlatformSetting, SaasInvoice, SaasPlan,
                        StaffProfile, User)
from app.services.common import audit

DEFAULT_PLATFORM_SETTINGS = {
    "trial_enabled": True,
    "grace_period_days": 7,
    # What a gym can do when its Fitnest subscription is suspended/expired/cancelled:
    #   read_only   -> data stays visible, all modifications blocked (default)
    #   full_access -> no restriction (e.g. during a promotional period)
    "suspension_policy": "read_only",
    "support_email": "",
}


def get_platform_setting(db: Session, key: str):
    row = db.get(PlatformSetting, key)
    return row.value if row is not None else DEFAULT_PLATFORM_SETTINGS.get(key)


def set_platform_setting(db: Session, key: str, value) -> None:
    if key not in DEFAULT_PLATFORM_SETTINGS:
        raise AppError(f"Unknown setting '{key}'", code="unknown_setting")
    row = db.get(PlatformSetting, key)
    if row is None:
        db.add(PlatformSetting(key=key, value=value))
    else:
        row.value = value


def all_platform_settings(db: Session) -> dict:
    return {k: get_platform_setting(db, k) for k in DEFAULT_PLATFORM_SETTINGS}


def effective_saas_status(sub: GymSubscription, now=None) -> str:
    """Time-aware status; the scheduled lifecycle job persists the same transitions."""
    now = now or utcnow()
    st = sub.status
    if st == "trial":
        return "expired" if sub.trial_ends_at and sub.trial_ends_at < now else "trial"
    if st in ("active", "past_due"):
        if sub.current_period_end and sub.current_period_end < now:
            if sub.cancel_at_period_end:
                return "cancelled"
            if sub.grace_ends_at and sub.grace_ends_at >= now:
                return "past_due"
            return "suspended"
        return st
    return st  # suspended | cancelled | expired | incomplete


# ------------------------------------------------------------------ registration
def _slugify(db: Session, name: str) -> str:
    base = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:100] or "gym"
    slug = base
    while db.scalar(select(Gym.id).where(Gym.slug == slug)):
        slug = f"{base}-{secrets.token_hex(3)}"
    return slug


def register_gym(db: Session, data, *, ip: str) -> tuple[Gym, User, GymSubscription]:
    plan = db.scalar(select(SaasPlan).where(SaasPlan.code == data.plan_code, SaasPlan.is_active.is_(True),
                                            SaasPlan.is_public.is_(True)))
    if not plan:
        raise NotFound("Selected plan is not available")
    email = data.owner_email.lower()
    existing = db.scalar(select(User).where((User.email == email) | (User.phone == data.owner_phone)))
    if existing:
        # Attach the new gym only if the person proves they own the existing account.
        if not verify_password(data.password, existing.password_hash):
            raise Conflict("An account with this email or mobile number already exists. "
                           "Use your existing password to add a new gym.", code="account_exists")
        user = existing
    else:
        user = User(full_name=data.owner_name, email=email, phone=data.owner_phone,
                    password_hash=hash_password(data.password))
        db.add(user)
        db.flush()

    gym = Gym(name=data.gym_name, slug=_slugify(db, data.gym_name), owner_name=data.owner_name,
              email=(data.gym_email or email).lower(), phone=data.gym_phone or data.owner_phone,
              address=data.address, city=data.city, state=data.state, country=data.country or "India",
              postal_code=data.postal_code, tax_id=data.tax_id, timezone=data.timezone or "Asia/Kolkata",
              currency=plan.currency)
    db.add(gym)
    db.flush()
    db.add(GymUser(gym_id=gym.id, user_id=user.id, role="owner"))

    now = utcnow()
    if get_platform_setting(db, "trial_enabled") and plan.trial_days > 0:
        sub = GymSubscription(gym_id=gym.id, plan_id=plan.id, billing_cycle=data.billing_cycle, status="trial",
                              trial_ends_at=now + timedelta(days=plan.trial_days))
    else:
        # No trial: workspace exists but stays read-only until a verified payment activates it.
        sub = GymSubscription(gym_id=gym.id, plan_id=plan.id, billing_cycle=data.billing_cycle,
                              status="incomplete")
    db.add(sub)
    audit(db, action="gym.registered", entity_type="gym", entity_id=gym.id, gym_id=gym.id, actor_user_id=user.id,
          changes={"plan": plan.code, "status": sub.status}, ip=ip)
    db.commit()
    return gym, user, sub


# ------------------------------------------------------------------ limits
def plan_for_gym(db: Session, gym_id: uuid.UUID) -> SaasPlan | None:
    sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == gym_id))
    return db.get(SaasPlan, sub.plan_id) if sub else None


def enforce_member_limit(db: Session, gym_id: uuid.UUID) -> None:
    plan = plan_for_gym(db, gym_id)
    if plan and plan.max_members is not None:
        count = db.scalar(select(func.count()).select_from(GymMember)
                          .where(GymMember.gym_id == gym_id, GymMember.is_archived.is_(False)))
        if count >= plan.max_members:
            raise AppError(f"Your {plan.name} plan allows up to {plan.max_members} members. Upgrade to add more.",
                           code="plan_limit_reached")


def enforce_staff_limit(db: Session, gym_id: uuid.UUID) -> None:
    plan = plan_for_gym(db, gym_id)
    if plan and plan.max_staff is not None:
        count = db.scalar(select(func.count()).select_from(StaffProfile)
                          .where(StaffProfile.gym_id == gym_id, StaffProfile.employment_status != "exited"))
        if count >= plan.max_staff:
            raise AppError(f"Your {plan.name} plan allows up to {plan.max_staff} staff accounts.",
                           code="plan_limit_reached")


# ------------------------------------------------------------------ billing
def _price(plan: SaasPlan, cycle: str) -> Decimal:
    return plan.price_annual if cycle == "annual" else plan.price_monthly


def create_checkout(db: Session, gym: Gym, actor: User, plan_code: str, cycle: str) -> dict:
    plan = db.scalar(select(SaasPlan).where(SaasPlan.code == plan_code, SaasPlan.is_active.is_(True)))
    if not plan:
        raise NotFound("Plan not found")
    if plan.max_members is not None:
        count = db.scalar(select(func.count()).select_from(GymMember)
                          .where(GymMember.gym_id == gym.id, GymMember.is_archived.is_(False)))
        if count > plan.max_members:
            raise AppError("Your current member count exceeds this plan's limit", code="plan_limit_exceeded")
    amount = _price(plan, cycle)
    if amount <= 0:
        raise AppError("This plan cannot be purchased online", code="invalid_plan")
    provider = get_provider()  # raises IntegrationNotConfigured when awaiting credentials
    invoice_no = f"FN-{utcnow():%Y%m}-{secrets.token_hex(4).upper()}"
    order = provider.create_order(amount=amount, currency=plan.currency, receipt=invoice_no,
                                  notes={"kind": "saas", "gym": str(gym.id), "invoice": invoice_no,
                                         "customer": {"customer_id": str(gym.id), "customer_phone": gym.phone,
                                                      "customer_email": gym.email}})
    inv = SaasInvoice(gym_id=gym.id, plan_id=plan.id, invoice_no=invoice_no, billing_cycle=cycle, amount=amount,
                      currency=plan.currency, status="open", provider=provider.name,
                      provider_order_id=order.order_id)
    db.add(inv)
    audit(db, action="saas.checkout_created", entity_type="saas_invoice", entity_id=inv.invoice_no, gym_id=gym.id,
          actor_user_id=actor.id, changes={"plan": plan.code, "cycle": cycle, "amount": amount})
    db.commit()
    return {"invoice_no": invoice_no, "provider": provider.name, "checkout": order.checkout}


def simulate_paid_checkout(db: Session, gym: Gym, actor: User, plan_code: str, cycle: str) -> dict:
    """Simulated SaaS subscription payment for testing while no live gateway is connected.

    Refuses to run when a real PAYMENT_PROVIDER is configured (unless SIMULATED_PAYMENTS_ENABLED=true).
    """
    from app.core.config import get_settings
    if not get_settings().allow_simulated_payments:
        raise AppError("Simulated payments are disabled when a live payment gateway is active.",
                       code="simulation_disabled")
    plan = db.scalar(select(SaasPlan).where(SaasPlan.code == plan_code, SaasPlan.is_active.is_(True)))
    if not plan:
        raise NotFound("Plan not found")
    if plan.max_members is not None:
        count = db.scalar(select(func.count()).select_from(GymMember)
                          .where(GymMember.gym_id == gym.id, GymMember.is_archived.is_(False)))
        if count > plan.max_members:
            raise AppError("Your current member count exceeds this plan's limit", code="plan_limit_exceeded")
    amount = _price(plan, cycle)
    now = utcnow()
    invoice_no = f"SIM-{now:%Y%m}-{secrets.token_hex(4).upper()}"
    inv = SaasInvoice(
        gym_id=gym.id,
        plan_id=plan.id,
        invoice_no=invoice_no,
        billing_cycle=cycle,
        amount=amount,
        currency=plan.currency,
        status="paid",
        provider="simulation",
        provider_order_id=f"sim_order_{secrets.token_hex(8)}",
        provider_payment_id=f"sim_pay_{secrets.token_hex(8)}",
        paid_at=now,
    )
    db.add(inv)
    sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == gym.id).with_for_update())
    apply_paid_period(db, sub, plan, cycle)
    audit(db, action="saas.payment_simulated", entity_type="saas_invoice", entity_id=inv.invoice_no,
          gym_id=gym.id, actor_user_id=actor.id,
          changes={"plan": plan.code, "cycle": cycle, "amount": amount, "period_end": sub.current_period_end})
    db.commit()
    return {
        "invoice_no": invoice_no,
        "provider": "simulation",
        "status": "paid",
        "amount": amount,
        "currency": plan.currency,
        "plan_code": plan.code,
        "plan_name": plan.name,
        "billing_cycle": cycle,
        "current_period_end": sub.current_period_end,
        "simulated": True,
    }


def apply_paid_period(db: Session, sub: GymSubscription, plan: SaasPlan, cycle: str) -> None:
    now = utcnow()
    eff = effective_saas_status(sub, now)
    start = sub.current_period_end if (eff == "active" and sub.plan_id == plan.id and sub.current_period_end
                                       and sub.current_period_end > now) else now
    end = start + (relativedelta(years=1) if cycle == "annual" else relativedelta(months=1))
    sub.plan_id, sub.billing_cycle, sub.status = plan.id, cycle, "active"
    sub.current_period_start, sub.current_period_end = start, end
    sub.grace_ends_at = end + timedelta(days=int(get_platform_setting(db, "grace_period_days") or 0))
    sub.cancel_at_period_end, sub.cancelled_at, sub.trial_ends_at = False, None, None


def handle_saas_payment_event(db: Session, event: ProviderEvent) -> bool:
    """Returns True if the event referenced a SaaS invoice."""
    inv = db.scalar(select(SaasInvoice).where(SaasInvoice.provider_order_id == event.order_id).with_for_update())
    if not inv:
        return False
    if inv.status == "paid":
        return True  # already applied: idempotent
    if event.kind == "payment_captured":
        if event.amount is not None and Decimal(event.amount) != inv.amount:
            inv.status, inv.failure_reason = "failed", "Amount mismatch"
            audit(db, action="saas.amount_mismatch", entity_type="saas_invoice", entity_id=inv.invoice_no,
                  gym_id=inv.gym_id, changes={"expected": inv.amount, "received": event.amount})
            return True
        inv.status, inv.paid_at, inv.provider_payment_id = "paid", utcnow(), event.payment_id
        sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == inv.gym_id).with_for_update())
        apply_paid_period(db, sub, db.get(SaasPlan, inv.plan_id), inv.billing_cycle)
        audit(db, action="saas.payment_captured", entity_type="saas_invoice", entity_id=inv.invoice_no,
              gym_id=inv.gym_id, changes={"amount": inv.amount, "period_end": sub.current_period_end})
    elif event.kind == "payment_failed":
        inv.status, inv.failure_reason = "failed", (event.failure_reason or "Payment failed")[:255]
        audit(db, action="saas.payment_failed", entity_type="saas_invoice", entity_id=inv.invoice_no,
              gym_id=inv.gym_id)
    return True


def cancel_subscription(db: Session, gym: Gym, actor: User) -> GymSubscription:
    sub = db.scalar(select(GymSubscription).where(GymSubscription.gym_id == gym.id))
    if sub.status in ("trial", "incomplete"):
        sub.status, sub.cancelled_at = "cancelled", utcnow()
    elif sub.status in ("active", "past_due"):
        sub.cancel_at_period_end = True  # access continues until the paid period ends
    else:
        raise AppError("Subscription is not active", code="invalid_state")
    audit(db, action="saas.cancelled", entity_type="gym_subscription", entity_id=sub.id, gym_id=gym.id,
          actor_user_id=actor.id)
    db.commit()
    return sub


def run_lifecycle(db: Session) -> dict:
    """Persist time-based transitions. Never deletes gym data."""
    changed = 0
    for sub in db.scalars(select(GymSubscription).where(
            GymSubscription.status.in_(("trial", "active", "past_due")))):
        new = effective_saas_status(sub)
        if new != sub.status:
            audit(db, action="saas.status_changed", entity_type="gym_subscription", entity_id=sub.id,
                  gym_id=sub.gym_id, changes={"from": sub.status, "to": new})
            sub.status = new
            if new == "cancelled":
                sub.cancelled_at = utcnow()
            changed += 1
    db.commit()
    return {"subscriptions_updated": changed}
