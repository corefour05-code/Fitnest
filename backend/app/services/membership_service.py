"""Members and memberships. Business rules live here, never in route handlers."""
import secrets
import uuid
from datetime import date, timedelta
from decimal import Decimal

from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import AppError, Conflict, Forbidden, NotFound
from app.core.security import hash_password, utcnow
from app.models import (GymMember, GymUser, MemberSubscription, MembershipPlan, Payment, Refund, User)
from app.repositories.base import get_scoped
from app.services.common import audit, gym_today, money, next_counter
from app.services.saas_service import enforce_member_limit

LIVE = ("active", "frozen")


# ------------------------------------------------------------------ status
def effective_status(sub: MemberSubscription, today: date) -> str:
    if sub.status in ("cancelled", "frozen"):
        return sub.status
    if sub.end_date < today:
        return "expired"
    return "active"


def refresh_member_status(db: Session, member: GymMember, today: date) -> None:
    subs = list(db.scalars(select(MemberSubscription).where(MemberSubscription.member_id == member.id,
                                                            MemberSubscription.gym_id == member.gym_id)
                           .order_by(MemberSubscription.end_date.desc())))
    if not subs:
        member.membership_status, member.membership_end_date = "none", None
        return
    by_state = {s.id: effective_status(s, today) for s in subs}
    # Precedence: currently running > frozen > queued future membership > latest other.
    current = (next((s for s in subs if by_state[s.id] == "active" and s.start_date <= today), None)
               or next((s for s in subs if by_state[s.id] == "frozen"), None)
               or next((s for s in subs if by_state[s.id] == "active"), None)
               or next((s for s in subs if by_state[s.id] != "cancelled"), None)
               or subs[0])
    member.membership_status = by_state[current.id]
    member.membership_end_date = current.end_date


# ------------------------------------------------------------------ financials
def financials(db: Session, sub_ids: list[uuid.UUID]) -> dict[uuid.UUID, tuple[Decimal, Decimal]]:
    """Returns {subscription_id: (amount_paid_net_of_refunds, refunds)}."""
    if not sub_ids:
        return {}
    paid = dict(db.execute(select(Payment.subscription_id, func.coalesce(func.sum(Payment.amount), 0))
                           .where(Payment.subscription_id.in_(sub_ids), Payment.status == "completed")
                           .group_by(Payment.subscription_id)).all())
    refunded = dict(db.execute(select(Payment.subscription_id, func.coalesce(func.sum(Refund.amount), 0))
                               .join(Payment, Payment.id == Refund.payment_id)
                               .where(Payment.subscription_id.in_(sub_ids), Payment.status == "completed")
                               .group_by(Payment.subscription_id)).all())
    return {sid: (money(paid.get(sid, 0)) - money(refunded.get(sid, 0)), money(refunded.get(sid, 0)))
            for sid in sub_ids}


def balance_due(sub: MemberSubscription, net_paid: Decimal) -> Decimal:
    if sub.status == "cancelled":
        return Decimal("0.00")
    return max(Decimal("0.00"), money(sub.price - sub.discount) - net_paid)


def subscription_out(db: Session, subs: list[MemberSubscription], today: date) -> list[dict]:
    fin = financials(db, [s.id for s in subs])
    out = []
    for s in subs:
        paid = fin.get(s.id, (Decimal("0"), Decimal("0")))[0]
        d = {c: getattr(s, c) for c in ("id", "member_id", "plan_id", "plan_name", "duration_days", "price",
                                         "discount", "start_date", "end_date", "status", "kind", "frozen_on",
                                         "freeze_reason", "total_frozen_days", "extended_days", "cancel_reason",
                                         "created_at")}
        d.update(effective_status=effective_status(s, today), amount_paid=paid, balance_due=balance_due(s, paid))
        out.append(d)
    return out


# ------------------------------------------------------------------ member accounts
def _link_or_create_login(db: Session, ctx: TenantContext, *, full_name: str, phone: str, email: str | None,
                          role: str) -> tuple[GymUser, str | None, bool]:
    """Find an existing person by phone/email or create one with a one-time temporary password."""
    conds = [User.phone == phone] + ([User.email == email.lower()] if email else [])
    user = db.scalar(select(User).where(or_(*conds)))
    temp_password, linked = None, False
    if user:
        linked = True
    else:
        temp_password = secrets.token_urlsafe(9)
        user = User(full_name=full_name, phone=phone, email=email.lower() if email else None,
                    password_hash=hash_password(temp_password), must_change_password=True)
        db.add(user)
        db.flush()
    existing = db.scalar(select(GymUser).where(GymUser.gym_id == ctx.gym_id, GymUser.user_id == user.id,
                                               GymUser.role == role))
    if existing:
        if existing.status == "active" and role == "staff":
            raise Conflict("This person is already a staff member of this gym")
        existing.status = "active"
        return existing, temp_password, linked
    gu = GymUser(gym_id=ctx.gym_id, user_id=user.id, role=role)
    db.add(gu)
    db.flush()
    return gu, temp_password, linked


def _validate_trainer(db: Session, ctx: TenantContext, trainer_id: uuid.UUID | None) -> None:
    if trainer_id is None:
        return
    gu = db.get(GymUser, trainer_id)
    if not gu or gu.gym_id != ctx.gym_id or gu.role not in ("staff", "owner"):
        raise NotFound("Trainer not found")


def create_member(db: Session, ctx: TenantContext, data) -> dict:
    enforce_member_limit(db, ctx.gym_id)
    if db.scalar(select(GymMember.id).where(GymMember.gym_id == ctx.gym_id, GymMember.phone == data.phone)):
        raise Conflict("A member with this phone number already exists", code="duplicate_member")
    _validate_trainer(db, ctx, data.trainer_id)
    today = gym_today(ctx.gym)
    n = next_counter(db, ctx.gym_id, "member_code")
    member = GymMember(gym_id=ctx.gym_id, member_code=f"M{n:05d}", full_name=data.full_name, phone=data.phone,
                       email=data.email.lower() if data.email else None, gender=data.gender,
                       date_of_birth=data.date_of_birth, address=data.address,
                       emergency_contact_name=data.emergency_contact_name,
                       emergency_contact_phone=data.emergency_contact_phone, joined_on=data.joined_on or today,
                       notes=data.notes, trainer_id=data.trainer_id)
    temp_pw, linked = None, False
    if data.create_login:
        gu, temp_pw, linked = _link_or_create_login(db, ctx, full_name=data.full_name, phone=data.phone,
                                                    email=data.email, role="member")
        if db.scalar(select(GymMember.id).where(GymMember.gym_user_id == gu.id)):
            raise Conflict("This person already has a member profile in this gym", code="duplicate_member")
        member.gym_user_id = gu.id
    db.add(member)
    db.flush()
    audit(db, action="member.created", entity_type="member", entity_id=member.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"name": member.full_name, "phone": member.phone})

    sub_id = pay_id = None
    if data.plan_id:
        sub = _create_subscription(db, ctx, member, data.plan_id, data.start_date, data.discount, kind="new")
        sub_id = sub.id
        if data.initial_payment and data.initial_payment > 0:
            if not ctx.has("payments.record"):
                raise Forbidden("You do not have permission to record payments")
            from app.services.payment_service import record_payment_core
            pay = record_payment_core(db, ctx, member=member, sub=sub, amount=data.initial_payment,
                                      method=data.payment_method or "cash", reference=data.payment_reference, paid_at=None,
                                      notes="Payment at registration")
            pay_id = pay.id
    refresh_member_status(db, member, today)
    db.commit()
    from app.services.notification_service import notify_gym_user
    if member.gym_user_id:
        notify_gym_user(db, ctx.gym_id, member.gym_user_id, "membership",
                        f"Welcome to {ctx.gym.name}", "Your membership profile has been created.",
                        dedupe_key=f"welcome:{member.id}")
        db.commit()
    return {"member": member, "subscription_id": sub_id, "payment_id": pay_id, "temporary_password": temp_pw,
            "login_linked_existing_account": linked}


def update_member(db: Session, ctx: TenantContext, member_id: uuid.UUID, data) -> GymMember:
    m = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    changes = data.model_dump(exclude_unset=True)
    if "phone" in changes and changes["phone"] != m.phone:
        if db.scalar(select(GymMember.id).where(GymMember.gym_id == ctx.gym_id, GymMember.phone == changes["phone"],
                                                GymMember.id != m.id)):
            raise Conflict("Another member already uses this phone number", code="duplicate_member")
    if "trainer_id" in changes:
        _validate_trainer(db, ctx, changes["trainer_id"])
    if changes.get("email"):
        changes["email"] = changes["email"].lower()
    before = {k: getattr(m, k) for k in changes}
    for k, v in changes.items():
        setattr(m, k, v)
    audit(db, action="member.updated", entity_type="member", entity_id=m.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"before": before, "after": changes})
    db.commit()
    return m


def set_archived(db: Session, ctx: TenantContext, member_id: uuid.UUID, archived: bool) -> GymMember:
    m = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    m.is_archived = archived
    if m.gym_user_id:
        gu = db.get(GymUser, m.gym_user_id)
        gu.status = "disabled" if archived else "active"
    audit(db, action="member.archived" if archived else "member.restored", entity_type="member", entity_id=m.id,
          gym_id=ctx.gym_id, actor_user_id=ctx.user.id)
    db.commit()
    return m


# ------------------------------------------------------------------ subscriptions
def _create_subscription(db: Session, ctx: TenantContext, member: GymMember, plan_id: uuid.UUID,
                         start: date | None, discount: Decimal, *, kind: str,
                         previous_id: uuid.UUID | None = None) -> MemberSubscription:
    plan = get_scoped(db, MembershipPlan, plan_id, ctx.gym_id, label="Membership plan")
    if not plan.is_active:
        raise AppError("This membership plan is inactive", code="plan_inactive")
    if discount > plan.price:
        raise AppError("Discount cannot exceed the plan price", code="invalid_discount")
    today = gym_today(ctx.gym)
    live = list(db.scalars(select(MemberSubscription).where(
        MemberSubscription.member_id == member.id, MemberSubscription.gym_id == ctx.gym_id,
        MemberSubscription.status.in_(LIVE), MemberSubscription.end_date >= today)))
    latest_end = max((s.end_date for s in live), default=None)
    if start is None:
        start = latest_end + timedelta(days=1) if latest_end else today
    elif latest_end and start <= latest_end:
        raise Conflict(f"The member already has a membership until {latest_end.isoformat()}. "
                       "Start the new membership after that date.", code="overlapping_membership")
    if kind == "new" and live:
        kind = "renewal"
    elif kind == "new" and db.scalar(select(MemberSubscription.id).where(MemberSubscription.member_id == member.id)):
        kind = "renewal"
    sub = MemberSubscription(gym_id=ctx.gym_id, member_id=member.id, plan_id=plan.id, plan_name=plan.name,
                             duration_days=plan.duration_days, price=plan.price, discount=money(discount),
                             start_date=start, end_date=start + timedelta(days=plan.duration_days - 1),
                             status="active", kind=kind, previous_subscription_id=previous_id,
                             created_by=ctx.gym_user.id)
    db.add(sub)
    db.flush()
    audit(db, action=f"membership.{kind}", entity_type="member_subscription", entity_id=sub.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"member": member.id, "plan": plan.name, "price": plan.price,
                                              "discount": discount, "start": start, "end": sub.end_date})
    return sub


def add_subscription(db: Session, ctx: TenantContext, member_id: uuid.UUID, data) -> MemberSubscription:
    member = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    if member.is_archived:
        raise AppError("Restore the member before adding a membership", code="member_archived")
    sub = _create_subscription(db, ctx, member, data.plan_id, data.start_date, data.discount, kind="new")
    pay = _collect_with(db, ctx, member, sub, data, "Payment with renewal")
    refresh_member_status(db, member, gym_today(ctx.gym))
    db.commit()
    _notify_paid(db, ctx, member, pay)
    if member.gym_user_id:
        from app.services.notification_service import notify_gym_user
        notify_gym_user(db, ctx.gym_id, member.gym_user_id, "membership",
                        "Membership " + ("renewed" if sub.kind == "renewal" else "registered"),
                        f"{sub.plan_name}: {sub.start_date:%d %b %Y} to {sub.end_date:%d %b %Y}.",
                        dedupe_key=f"sub:{sub.id}")
        db.commit()
    return sub


def _collect_with(db: Session, ctx: TenantContext, member: GymMember, sub: MemberSubscription, data, note: str):
    """Records the optional payment sent together with a renewal or plan change (same transaction)."""
    amount = getattr(data, "payment_amount", None)
    if not amount or amount <= 0:
        return None
    if not ctx.has("payments.record"):
        raise Forbidden("You do not have permission to record payments")
    from app.services.payment_service import record_payment_core
    return record_payment_core(db, ctx, member=member, sub=sub, amount=amount, method=data.payment_method,
                               reference=data.payment_reference, paid_at=None, notes=note)


def _notify_paid(db: Session, ctx: TenantContext, member: GymMember, pay) -> None:
    if pay is not None:
        from app.services.payment_service import _notify_payment
        _notify_payment(db, ctx.gym_id, member, pay)


def unused_credit(db: Session, sub: MemberSubscription, today: date) -> Decimal:
    """Fair credit for the unused days of a membership being replaced: the money actually paid for the
    days not yet used (never more than what was paid). Whole rupees, rounded down."""
    if sub.status == "cancelled":
        return Decimal("0")
    paid = financials(db, [sub.id])[sub.id][0]
    total_days = max((sub.end_date - sub.start_date).days + 1, 1)
    remaining = total_days if today < sub.start_date else max((sub.end_date - today).days + 1, 0)
    value = money(sub.price - sub.discount) * remaining / total_days
    return Decimal(int(min(paid, value)))


def preview_membership(db: Session, ctx: TenantContext, member_id: uuid.UUID, plan_id: uuid.UUID,
                       change_from: uuid.UUID | None = None) -> dict:
    """What a renewal (default) or an immediate plan change would do, before saving anything."""
    member = get_scoped(db, GymMember, member_id, ctx.gym_id, label="Member")
    plan = get_scoped(db, MembershipPlan, plan_id, ctx.gym_id, label="Plan")
    today = gym_today(ctx.gym)
    out = {"plan_name": plan.name, "price": plan.price, "duration_days": plan.duration_days,
           "is_personal_training": plan.is_personal_training, "mode": "change" if change_from else "renew",
           "blocked_reason": None}
    if change_from:
        old = get_scoped(db, MemberSubscription, change_from, ctx.gym_id, label="Membership")
        if old.member_id != member.id:
            raise AppError("Membership does not belong to this member", code="mismatch")
        paid = financials(db, [old.id])[old.id][0]
        start = today
        out.update(current_plan=old.plan_name, current_end_date=old.end_date,
                   suggested_credit=min(unused_credit(db, old, today), plan.price),
                   unpaid_on_current=balance_due(old, paid))
        other = db.scalar(select(MemberSubscription).where(
            MemberSubscription.member_id == member.id, MemberSubscription.gym_id == ctx.gym_id,
            MemberSubscription.status.in_(LIVE), MemberSubscription.end_date >= today,
            MemberSubscription.id != old.id).limit(1))
        if other:
            out["blocked_reason"] = (f"This member also has another membership ({other.plan_name}, "
                                     f"{other.start_date:%d %b} to {other.end_date:%d %b}). Cancel it first.")
    else:
        latest_end = db.scalar(select(func.max(MemberSubscription.end_date)).where(
            MemberSubscription.member_id == member.id, MemberSubscription.gym_id == ctx.gym_id,
            MemberSubscription.status.in_(LIVE), MemberSubscription.end_date >= today))
        start = latest_end + timedelta(days=1) if latest_end else today
        out["current_end_date"] = latest_end
    out.update(start_date=start, end_date=start + timedelta(days=plan.duration_days - 1))
    return out


def _get_sub(db, ctx, sub_id) -> tuple[MemberSubscription, GymMember]:
    sub = get_scoped(db, MemberSubscription, sub_id, ctx.gym_id, label="Membership", for_update=True)
    return sub, db.get(GymMember, sub.member_id)


def freeze(db: Session, ctx: TenantContext, sub_id: uuid.UUID, reason: str) -> MemberSubscription:
    sub, member = _get_sub(db, ctx, sub_id)
    today = gym_today(ctx.gym)
    if effective_status(sub, today) != "active":
        raise AppError("Only an active membership can be frozen", code="invalid_state")
    sub.status, sub.frozen_on, sub.freeze_reason = "frozen", today, reason
    audit(db, action="membership.frozen", entity_type="member_subscription", entity_id=sub.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"reason": reason})
    refresh_member_status(db, member, today)
    db.commit()
    return sub


def unfreeze(db: Session, ctx: TenantContext, sub_id: uuid.UUID) -> MemberSubscription:
    sub, member = _get_sub(db, ctx, sub_id)
    if sub.status != "frozen":
        raise AppError("Membership is not frozen", code="invalid_state")
    today = gym_today(ctx.gym)
    days = max((today - sub.frozen_on).days, 0)
    # Shift this and any later queued memberships so they never overlap.
    later = list(db.scalars(select(MemberSubscription).where(
        MemberSubscription.member_id == sub.member_id, MemberSubscription.status == "active",
        MemberSubscription.start_date > sub.end_date)))
    sub.end_date += timedelta(days=days)
    for s in later:
        s.start_date += timedelta(days=days)
        s.end_date += timedelta(days=days)
    sub.total_frozen_days += days
    sub.status, sub.frozen_on = "active", None
    audit(db, action="membership.unfrozen", entity_type="member_subscription", entity_id=sub.id,
          gym_id=ctx.gym_id, actor_user_id=ctx.user.id, changes={"frozen_days": days, "new_end": sub.end_date})
    refresh_member_status(db, member, today)
    db.commit()
    return sub


def extend(db: Session, ctx: TenantContext, sub_id: uuid.UUID, days: int, reason: str) -> MemberSubscription:
    sub, member = _get_sub(db, ctx, sub_id)
    if sub.status == "cancelled":
        raise AppError("A cancelled membership cannot be extended", code="invalid_state")
    later = db.scalar(select(MemberSubscription.id).where(
        MemberSubscription.member_id == sub.member_id, MemberSubscription.status.in_(LIVE),
        MemberSubscription.start_date > sub.end_date, MemberSubscription.start_date <= sub.end_date
        + timedelta(days=days)))
    if later:
        raise Conflict("Extension would overlap the member's next membership", code="overlapping_membership")
    old_end = sub.end_date
    if sub.status == "expired":
        sub.status = "active"
    sub.end_date += timedelta(days=days)
    sub.extended_days += days
    audit(db, action="membership.extended", entity_type="member_subscription", entity_id=sub.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"days": days, "reason": reason, "from": old_end, "to": sub.end_date})
    refresh_member_status(db, member, gym_today(ctx.gym))
    db.commit()
    return sub


def cancel(db: Session, ctx: TenantContext, sub_id: uuid.UUID, reason: str, *, commit: bool = True):
    sub, member = _get_sub(db, ctx, sub_id)
    if sub.status == "cancelled":
        raise AppError("Membership is already cancelled", code="invalid_state")
    sub.status, sub.cancelled_at, sub.cancel_reason = "cancelled", utcnow(), reason
    audit(db, action="membership.cancelled", entity_type="member_subscription", entity_id=sub.id,
          gym_id=ctx.gym_id, actor_user_id=ctx.user.id, changes={"reason": reason})
    refresh_member_status(db, member, gym_today(ctx.gym))
    if commit:
        db.commit()
    return sub


def change_plan(db: Session, ctx: TenantContext, sub_id: uuid.UUID, data) -> MemberSubscription:
    """Ends the current membership and starts a new one today. Payments stay on the original record;
    credit for unused days (suggested by preview_membership) is applied via the discount field."""
    old = cancel(db, ctx, sub_id, data.reason, commit=False)
    db.flush()  # the session does not autoflush: write the cancellation before the overlap check sees it
    member = db.get(GymMember, old.member_id)
    new = _create_subscription(db, ctx, member, data.plan_id, data.start_date or gym_today(ctx.gym),
                               data.discount, kind="change", previous_id=old.id)
    pay = _collect_with(db, ctx, member, new, data, "Payment with plan change")
    refresh_member_status(db, member, gym_today(ctx.gym))
    db.commit()
    _notify_paid(db, ctx, member, pay)
    if member.gym_user_id:
        from app.services.notification_service import notify_gym_user
        notify_gym_user(db, ctx.gym_id, member.gym_user_id, "membership", "Plan changed",
                        f"{new.plan_name}: {new.start_date:%d %b %Y} to {new.end_date:%d %b %Y}.",
                        dedupe_key=f"sub:{new.id}")
        db.commit()
    return new


def refresh_all_statuses(db: Session, gym) -> int:
    today = gym_today(gym)
    n = 0
    for m in db.scalars(select(GymMember).where(GymMember.gym_id == gym.id, GymMember.membership_status.in_(
            ("active", "frozen")), GymMember.membership_end_date < today)):
        before = m.membership_status
        refresh_member_status(db, m, today)
        n += before != m.membership_status
    for s in db.scalars(select(MemberSubscription).where(MemberSubscription.gym_id == gym.id,
                                                         MemberSubscription.status == "active",
                                                         MemberSubscription.end_date < today)):
        s.status = "expired"
    return n
