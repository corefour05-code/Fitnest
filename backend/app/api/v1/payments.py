import uuid
from datetime import date
from decimal import Decimal

from fastapi import APIRouter, Depends, Query
from sqlalchemy import select
from sqlalchemy.orm import Session, contains_eager

from app.core.deps import TenantContext, require_perm
from app.database.session import get_db
from app.models import GymMember, Payment, Refund
from app.repositories.base import get_scoped, paginate, scoped
from app.schemas.common import Page
from app.schemas.gym import OutstandingOut, PaymentIn, PaymentOut, ReasonIn, RefundIn, RefundOut
from app.services import payment_service as ps
from app.services.common import gym_day_bounds
from app.services.report_service import outstanding_rows

router = APIRouter(prefix="/payments", tags=["payments"])


def payment_out(db: Session, p: Payment, refunds: dict | None = None) -> dict:
    refunded = refunds.get(p.id, Decimal("0.00")) if refunds is not None else ps.refunded_amount(db, p.id)
    return {**PaymentOut.model_validate(p).model_dump(), "member_name": p.member.full_name,
            "member_code": p.member.member_code, "member_phone": p.member.phone, "refunded_amount": refunded}


@router.get("", response_model=Page[PaymentOut])
def list_payments(member_id: uuid.UUID | None = None, method: str | None = None, status: str | None = None,
                  start: date | None = None, end: date | None = None, q: str | None = Query(None, max_length=100),
                  page: int = 1, page_size: int = 25,
                  ctx: TenantContext = Depends(require_perm("payments.view")), db: Session = Depends(get_db)):
    # contains_eager: the member comes from the same query instead of one extra query per row
    stmt = (scoped(Payment, ctx.gym_id).join(GymMember, GymMember.id == Payment.member_id)
            .options(contains_eager(Payment.member)))
    if member_id:
        stmt = stmt.where(Payment.member_id == member_id)
    if method:
        stmt = stmt.where(Payment.method == method)
    if status:
        stmt = stmt.where(Payment.status == status)
    if start:
        stmt = stmt.where(Payment.paid_at >= gym_day_bounds(ctx.gym, start)[0])
    if end:
        stmt = stmt.where(Payment.paid_at < gym_day_bounds(ctx.gym, end)[1])
    if q:
        like = f"%{q.strip()}%"
        stmt = stmt.where(GymMember.full_name.ilike(like) | GymMember.phone.ilike(like)
                          | GymMember.member_code.ilike(like) | Payment.receipt_no.ilike(like)
                          | Payment.reference.ilike(like))
    res = paginate(db, stmt.order_by(Payment.paid_at.desc()), page, page_size)
    refunds = ps.refunded_amounts(db, [p.id for p in res["items"]])
    res["items"] = [payment_out(db, p, refunds) for p in res["items"]]
    return res


@router.post("", response_model=PaymentOut, status_code=201)
def record(body: PaymentIn, ctx: TenantContext = Depends(require_perm("payments.record", write=True)),
           db: Session = Depends(get_db)):
    return payment_out(db, ps.record_payment(db, ctx, body))


@router.get("/outstanding", response_model=list[OutstandingOut])
def outstanding(q: str | None = Query(None, max_length=100),
                ctx: TenantContext = Depends(require_perm("payments.view")), db: Session = Depends(get_db)):
    """Search by member name, phone or member ID."""
    return outstanding_rows(db, ctx, q)


@router.get("/{payment_id}")
def get_payment(payment_id: uuid.UUID, ctx: TenantContext = Depends(require_perm("payments.view")),
                db: Session = Depends(get_db)):
    """Payment with refunds — doubles as receipt data."""
    p = get_scoped(db, Payment, payment_id, ctx.gym_id, label="Payment")
    refunds = db.scalars(select(Refund).where(Refund.payment_id == p.id).order_by(Refund.refunded_at))
    return {"payment": payment_out(db, p), "refunds": [RefundOut.model_validate(r) for r in refunds],
            "receipt": {"gym_name": ctx.gym.name, "gym_address": ctx.gym.address, "gym_phone": ctx.gym.phone,
                        "tax_id": ctx.gym.tax_id, "currency": ctx.gym.currency,
                        "footer": (ctx.gym.settings or {}).get("receipt_footer"),
                        "member_code": p.member.member_code}}


@router.post("/{payment_id}/reverse", response_model=PaymentOut)
def reverse(payment_id: uuid.UUID, body: ReasonIn,
            ctx: TenantContext = Depends(require_perm("payments.refund", write=True)), db: Session = Depends(get_db)):
    """Marks an erroneous entry as reversed (kept for audit). Completed payments are never deleted."""
    return payment_out(db, ps.reverse_payment(db, ctx, payment_id, body.reason))


@router.post("/{payment_id}/refunds", response_model=RefundOut, status_code=201)
def refund(payment_id: uuid.UUID, body: RefundIn,
           ctx: TenantContext = Depends(require_perm("payments.refund", write=True)), db: Session = Depends(get_db)):
    return ps.refund_payment(db, ctx, payment_id, body)
