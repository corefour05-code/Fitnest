"""What each Fitnest plan unlocks (feature switches) and its monthly allowances (quotas).

Members and staff are never limited by plan. Plans differ by advanced features and by metered
usage that costs money to provide (AI). Enforcement is on the server; apps only hide what is locked.
"""
from datetime import datetime, timezone

from fastapi import Depends
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.deps import TenantContext, get_tenant
from app.core.errors import AppError, Forbidden

# code -> label shown in the apps ("Available on Standard")
FEATURES: dict[str, str] = {
    "workouts": "Workout plans and personal training",
    "expenses": "Expenses and profit",
    "advanced_reports": "Advanced reports and CSV export",
    "whatsapp_share": "Tap-to-WhatsApp reminders and receipts",
    "qr_attendance": "QR code check-in",
    "face_attendance": "Face recognition attendance kiosk",
    "payroll": "Payroll",
    "ai_assistant": "AI assistant (chat)",
    "ai_voice": "AI assistant (voice)",
}

QUOTAS: dict[str, str] = {
    "ai_questions": "AI assistant questions per month",
}

# Reports every plan gets; the rest need "advanced_reports" (and "expenses" for money-out reports).
BASIC_REPORTS = {"collections", "attendance"}
EXPENSE_REPORTS = {"expenses", "profit"}


class FeatureNotInPlan(Forbidden):
    code = "feature_not_in_plan"


class QuotaExceeded(AppError):
    status_code = 429
    code = "quota_exceeded"


def has_feature(ctx: TenantContext, feature: str) -> bool:
    return feature in ctx.features


def check_feature(ctx: TenantContext, feature: str) -> None:
    if not has_feature(ctx, feature):
        raise FeatureNotInPlan(f"{FEATURES.get(feature, feature)} is not included in your {ctx.plan_name or 'current'} "
                               "plan. Upgrade your Fitnest plan to use it.",
                               details={"feature": feature, "plan": ctx.plan_code})


def require_feature(feature: str):
    if feature not in FEATURES:
        raise ValueError(f"Unknown feature {feature}")

    def dep(ctx: TenantContext = Depends(get_tenant)) -> TenantContext:
        check_feature(ctx, feature)
        return ctx
    return dep


# ------------------------------------------------------------------ quotas
def current_period(now: datetime | None = None) -> str:
    return (now or datetime.now(timezone.utc)).strftime("%Y-%m")


def quota_limit(ctx: TenantContext, metric: str) -> int | None:
    """None = unlimited; 0 = not included."""
    v = (ctx.quotas or {}).get(metric)
    return None if v is None else int(v)


def usage(db: Session, gym_id, metric: str, period: str | None = None) -> int:
    from app.models import UsageCounter
    return db.scalar(select(UsageCounter.count).where(UsageCounter.gym_id == gym_id, UsageCounter.metric == metric,
                                                      UsageCounter.period == (period or current_period()))) or 0


def consume(db: Session, ctx: TenantContext, metric: str, amount: int = 1) -> None:
    """Atomically reserves `amount` units, or raises QuotaExceeded. Commits immediately so a reservation
    survives even if the caller's work fails later (call `release` to give it back)."""
    from app.models import UsageCounter
    limit = quota_limit(ctx, metric)
    period = current_period()
    cond = [UsageCounter.gym_id == ctx.gym_id, UsageCounter.metric == metric, UsageCounter.period == period]
    stmt = update(UsageCounter).where(*cond).values(count=UsageCounter.count + amount)
    if limit is not None:
        stmt = stmt.where(UsageCounter.count + amount <= limit)
    for _ in range(2):
        if db.execute(stmt.execution_options(synchronize_session=False)).rowcount:
            db.commit()
            return
        exists = db.scalar(select(UsageCounter.id).where(*cond))
        if exists:
            break  # row exists, so the conditional update failed because the limit is reached
        if limit is not None and amount > limit:
            break
        try:
            with db.begin_nested():
                db.add(UsageCounter(gym_id=ctx.gym_id, metric=metric, period=period, count=amount))
            db.commit()
            return
        except IntegrityError:
            continue  # created concurrently: retry the conditional update
    db.rollback()
    raise QuotaExceeded(f"This month's {QUOTAS.get(metric, metric)} allowance ({limit}) is used up. "
                        "It resets on the 1st, or upgrade your plan for more.",
                        details={"metric": metric, "limit": limit, "period": period})


def release(db: Session, ctx: TenantContext, metric: str, amount: int = 1) -> None:
    from app.models import UsageCounter
    db.execute(update(UsageCounter).where(UsageCounter.gym_id == ctx.gym_id, UsageCounter.metric == metric,
                                          UsageCounter.period == current_period(), UsageCounter.count >= amount)
               .values(count=UsageCounter.count - amount).execution_options(synchronize_session=False))
    db.commit()


def usage_summary(db: Session, ctx: TenantContext) -> dict:
    return {m: {"used": usage(db, ctx.gym_id, m), "limit": quota_limit(ctx, m), "label": QUOTAS[m]}
            for m in QUOTAS}
