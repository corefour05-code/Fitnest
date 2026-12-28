"""Member payments. Completed payments are immutable: corrections are reversals or refunds."""
import uuid
from datetime import datetime
from decimal import Decimal

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.deps import TenantContext
from app.core.errors import AppError, NotFound
from app.core.security import utcnow
from app.integrations.payments.providers import ProviderEvent, get_provider
from app.models import GymMember, MemberSubscription, Payment, PaymentTransaction, Refund
from app.repositories.base import get_scoped
from app.services.common import audit, money, next_counter
from app.services.membership_service import balance_due, financials


def refunded_amount(db: Session, payment_id: uuid.UUID) -> Decimal:
    return money(db.scalar(select(func.coalesce(func.sum(Refund.amount), 0)).where(Refund.payment_id == payment_id)))


def refunded_amounts(db: Session, payment_ids: list[uuid.UUID]) -> dict[uuid.UUID, Decimal]:
    """Refunded totals for many payments in a single query."""
    if not payment_ids:
        return {}
    rows = db.execute(select(Refund.payment_id, func.coalesce(func.sum(Refund.amount), 0))
                      .where(Refund.payment_id.in_(payment_ids)).group_by(Refund.payment_id)).all()
    return {pid: money(total) for pid, total in rows}


def _check_against_balance(db: Session, sub: MemberSubscription, amount: Decimal) -> None:
    if sub.status == "cancelled":
        raise AppError("Payments cannot be recorded against a cancelled membership", code="invalid_state")
    net_paid = financials(db, [sub.id])[sub.id][0]
    due = balance_due(sub, net_paid)
    if amount > due:
        raise AppError(f"Amount exceeds the outstanding balance of {due}", code="overpayment",
                       details={"balance_due": str(due)})


def record_payment_core(db: Session, ctx: TenantContext, *, member: GymMember, sub: MemberSubscription | None,
                        amount: Decimal, method: str, reference: str | None, paid_at: datetime | None,
                        notes: str | None, status: str = "completed") -> Payment:
    if sub is not None:
        _check_against_balance(db, sub, amount)
    n = next_counter(db, ctx.gym_id, "receipt")
    p = Payment(gym_id=ctx.gym_id, member_id=member.id, subscription_id=sub.id if sub else None,
                amount=money(amount), method=method, status=status, reference=reference,
                receipt_no=f"R{n:06d}", paid_at=paid_at or utcnow(), notes=notes, recorded_by=ctx.gym_user.id)
    db.add(p)
    db.flush()
    audit(db, action="payment.recorded", entity_type="payment", entity_id=p.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"amount": p.amount, "method": method, "member": member.id,
                                              "subscription": p.subscription_id, "receipt": p.receipt_no})
    return p


def record_payment(db: Session, ctx: TenantContext, data) -> Payment:
    member = get_scoped(db, GymMember, data.member_id, ctx.gym_id, label="Member")
    sub = None
    if data.subscription_id:
        sub = get_scoped(db, MemberSubscription, data.subscription_id, ctx.gym_id, label="Membership",
                         for_update=True)
        if sub.member_id != member.id:
            raise AppError("Membership does not belong to this member", code="mismatch")
    if data.paid_at and data.paid_at > utcnow():
        raise AppError("Payment date cannot be in the future", code="invalid_date")
    p = record_payment_core(db, ctx, member=member, sub=sub, amount=data.amount, method=data.method,
                            reference=data.reference, paid_at=data.paid_at, notes=data.notes)
    db.commit()
    _notify_payment(db, ctx.gym_id, member, p)
    return p


def _notify_payment(db: Session, gym_id, member: GymMember, p: Payment, commit: bool = True) -> None:
    if member.gym_user_id:
        from app.services.notification_service import notify_gym_user
        notify_gym_user(db, gym_id, member.gym_user_id, "payment", "Payment received",
                        f"{p.amount} received via {p.method.replace('_', ' ')}. Receipt {p.receipt_no}.",
                        data={"payment_id": str(p.id)}, dedupe_key=f"payment:{p.id}")
        if commit:
            db.commit()


def reverse_payment(db: Session, ctx: TenantContext, payment_id: uuid.UUID, reason: str) -> Payment:
    p = get_scoped(db, Payment, payment_id, ctx.gym_id, label="Payment", for_update=True)
    if p.status != "completed":
        raise AppError("Only completed payments can be reversed", code="invalid_state")
    if refunded_amount(db, p.id) > 0:
        raise AppError("This payment has refunds recorded; record further refunds instead of reversing",
                       code="has_refunds")
    p.status, p.reversed_at, p.reversed_by, p.reversal_reason = "reversed", utcnow(), ctx.gym_user.id, reason
    audit(db, action="payment.reversed", entity_type="payment", entity_id=p.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"reason": reason, "amount": p.amount})
    db.commit()
    return p


def refund_payment(db: Session, ctx: TenantContext, payment_id: uuid.UUID, data) -> Refund:
    p = get_scoped(db, Payment, payment_id, ctx.gym_id, label="Payment", for_update=True)
    if p.status != "completed":
        raise AppError("Refunds can only be recorded against completed payments", code="invalid_state")
    remaining = p.amount - refunded_amount(db, p.id)
    if data.amount > remaining:
        raise AppError(f"Refund exceeds the refundable amount of {remaining}", code="over_refund")
    r = Refund(gym_id=ctx.gym_id, payment_id=p.id, amount=money(data.amount), method=data.method,
               reason=data.reason, reference=data.reference, refunded_at=utcnow(), recorded_by=ctx.gym_user.id)
    db.add(r)
    db.flush()
    audit(db, action="payment.refunded", entity_type="refund", entity_id=r.id, gym_id=ctx.gym_id,
          actor_user_id=ctx.user.id, changes={"payment": p.id, "amount": r.amount, "reason": data.reason})
    db.commit()
    return r


# ------------------------------------------------------------------ online payments (gateway)
def create_online_order(db: Session, ctx: TenantContext, member: GymMember, sub_id: uuid.UUID,
                        amount: Decimal | None) -> dict:
    sub = get_scoped(db, MemberSubscription, sub_id, ctx.gym_id, label="Membership")
    if sub.member_id != member.id:
        raise NotFound("Membership not found")
    net_paid = financials(db, [sub.id])[sub.id][0]
    due = balance_due(sub, net_paid)
    amount = amount or due
    if amount <= 0 or amount > due:
        raise AppError("Nothing to pay or amount exceeds the balance", code="invalid_amount")
    provider = get_provider()  # raises IntegrationNotConfigured if awaiting credentials
    ref = f"MP-{uuid.uuid4().hex[:16]}"
    order = provider.create_order(amount=money(amount), currency=ctx.gym.currency, receipt=ref,
                                  notes={"kind": "member", "gym": str(ctx.gym_id), "customer": {
                                      "customer_id": str(member.id), "customer_phone": member.phone,
                                      "customer_email": member.email or ""}})
    txn = PaymentTransaction(gym_id=ctx.gym_id, member_id=member.id, subscription_id=sub.id,
                             provider=provider.name, provider_order_id=order.order_id, amount=money(amount),
                             currency=ctx.gym.currency)
    db.add(txn)
    db.commit()
    return {"transaction_id": str(txn.id), "provider": provider.name, "checkout": order.checkout}


def handle_member_payment_event(db: Session, event: ProviderEvent) -> bool:
    txn = db.scalar(select(PaymentTransaction).where(PaymentTransaction.provider_order_id == event.order_id)
                    .with_for_update())
    if not txn:
        return False
    if txn.status == "captured":
        return True  # idempotent
    if event.kind == "payment_captured":
        if event.amount is not None and money(event.amount) != txn.amount:
            txn.status, txn.failure_reason = "failed", "Amount mismatch"
            audit(db, action="payment.amount_mismatch", entity_type="payment_transaction", entity_id=txn.id,
                  gym_id=txn.gym_id, changes={"expected": txn.amount, "received": event.amount})
            return True
        n = next_counter(db, txn.gym_id, "receipt")
        p = Payment(gym_id=txn.gym_id, member_id=txn.member_id, subscription_id=txn.subscription_id,
                    amount=txn.amount, method="online", status="completed", reference=event.payment_id,
                    receipt_no=f"R{n:06d}", paid_at=utcnow(), notes=f"Online via {txn.provider}")
        db.add(p)
        db.flush()
        txn.status, txn.payment_id, txn.provider_payment_id = "captured", p.id, event.payment_id
        audit(db, action="payment.online_captured", entity_type="payment", entity_id=p.id, gym_id=txn.gym_id,
              changes={"amount": p.amount, "provider": txn.provider})
        member = db.get(GymMember, txn.member_id)
        db.flush()
        _notify_payment(db, txn.gym_id, member, p, commit=False)
    elif event.kind == "payment_failed":
        txn.status, txn.failure_reason = "failed", (event.failure_reason or "Payment failed")[:255]
    return True
