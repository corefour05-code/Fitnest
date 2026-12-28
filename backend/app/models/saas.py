"""Fitnest's own SaaS subscription (gym -> Fitnest). Never mixed with member memberships/payments."""
import uuid
from datetime import datetime
from decimal import Decimal

from sqlalchemy import Boolean, ForeignKey, Integer, String, Text, UniqueConstraint, Uuid
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.models.base import Base, IdMixin, JSONType, Money, TimestampMixin, UTCDateTime

SAAS_STATUSES = ("trial", "active", "past_due", "suspended", "cancelled", "expired")


class SaasPlan(IdMixin, TimestampMixin, Base):
    __tablename__ = "saas_plans"

    code: Mapped[str] = mapped_column(String(40), unique=True)
    name: Mapped[str] = mapped_column(String(80))
    description: Mapped[str | None] = mapped_column(Text)
    price_monthly: Mapped[Decimal] = mapped_column(Money)
    price_annual: Mapped[Decimal] = mapped_column(Money)
    currency: Mapped[str] = mapped_column(String(3), default="INR")
    trial_days: Mapped[int] = mapped_column(Integer, default=0)
    max_members: Mapped[int | None] = mapped_column(Integer)  # None = unlimited
    max_staff: Mapped[int | None] = mapped_column(Integer)
    features: Mapped[list] = mapped_column(JSONType, default=list)  # marketing bullet points (display only)
    # What the plan unlocks (codes from app.core.entitlements.FEATURES) and monthly usage allowances.
    feature_flags: Mapped[list] = mapped_column(JSONType, default=list)
    quotas: Mapped[dict] = mapped_column(JSONType, default=dict)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    is_public: Mapped[bool] = mapped_column(Boolean, default=True)
    sort_order: Mapped[int] = mapped_column(Integer, default=0)


class GymSubscription(IdMixin, TimestampMixin, Base):
    """One row per gym: the gym's current Fitnest subscription state."""
    __tablename__ = "gym_subscriptions"

    gym_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gyms.id", ondelete="RESTRICT"), unique=True)
    plan_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("saas_plans.id"))
    billing_cycle: Mapped[str] = mapped_column(String(10), default="monthly")  # monthly | annual
    status: Mapped[str] = mapped_column(String(12), default="trial")
    trial_ends_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    current_period_start: Mapped[datetime | None] = mapped_column(UTCDateTime)
    current_period_end: Mapped[datetime | None] = mapped_column(UTCDateTime)
    grace_ends_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    cancel_at_period_end: Mapped[bool] = mapped_column(Boolean, default=False)
    cancelled_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    pending_plan_id: Mapped[uuid.UUID | None] = mapped_column(Uuid, ForeignKey("saas_plans.id"))
    pending_billing_cycle: Mapped[str | None] = mapped_column(String(10))

    plan: Mapped[SaasPlan] = relationship(foreign_keys=[plan_id])


class SaasInvoice(IdMixin, TimestampMixin, Base):
    __tablename__ = "saas_invoices"

    gym_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gyms.id", ondelete="RESTRICT"), index=True)
    plan_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("saas_plans.id"))
    invoice_no: Mapped[str] = mapped_column(String(30), unique=True)
    billing_cycle: Mapped[str] = mapped_column(String(10))
    amount: Mapped[Decimal] = mapped_column(Money)
    currency: Mapped[str] = mapped_column(String(3), default="INR")
    status: Mapped[str] = mapped_column(String(10), default="open")  # open | paid | failed | void
    provider: Mapped[str | None] = mapped_column(String(20))
    provider_order_id: Mapped[str | None] = mapped_column(String(100), unique=True)
    provider_payment_id: Mapped[str | None] = mapped_column(String(100))
    paid_at: Mapped[datetime | None] = mapped_column(UTCDateTime)
    failure_reason: Mapped[str | None] = mapped_column(String(255))


class PlatformSetting(Base):
    """Key/value platform configuration managed by super-admins."""
    __tablename__ = "platform_settings"

    key: Mapped[str] = mapped_column(String(60), primary_key=True)
    value: Mapped[dict | list | str | int | bool | None] = mapped_column(JSONType)


class WebhookEvent(IdMixin, TimestampMixin, Base):
    """Idempotency ledger: each provider event is processed at most once."""
    __tablename__ = "webhook_events"
    __table_args__ = (UniqueConstraint("provider", "event_id", name="provider_event"),)

    provider: Mapped[str] = mapped_column(String(20))
    event_id: Mapped[str] = mapped_column(String(150))
    event_type: Mapped[str] = mapped_column(String(80))
    payload: Mapped[dict] = mapped_column(JSONType)
    processed_at: Mapped[datetime | None] = mapped_column(UTCDateTime)


class UsageCounter(IdMixin, TimestampMixin, Base):
    """Metered usage per gym per calendar month (e.g. AI assistant questions)."""
    __tablename__ = "usage_counters"
    __table_args__ = (UniqueConstraint("gym_id", "metric", "period", name="usage_counter_unique"),)

    gym_id: Mapped[uuid.UUID] = mapped_column(Uuid, ForeignKey("gyms.id", ondelete="RESTRICT"), index=True)
    metric: Mapped[str] = mapped_column(String(40))
    period: Mapped[str] = mapped_column(String(7))  # YYYY-MM
    count: Mapped[int] = mapped_column(Integer, default=0)
