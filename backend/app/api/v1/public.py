"""Unauthenticated endpoints used by the public website."""
from typing import Literal

from fastapi import APIRouter, Depends, Request
from pydantic import model_validator
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.deps import client_ip
from app.core.rate_limit import limiter
from app.database.session import get_db
from app.models import ContactMessage, SaasPlan
from app.schemas.common import *  # noqa: F403
from app.services import saas_service

router = APIRouter(prefix="/public", tags=["public"])


class SaasPlanOut(ORM):
    code: str
    name: str
    description: str | None
    price_monthly: Decimal
    price_annual: Decimal
    currency: str
    trial_days: int
    max_members: int | None
    max_staff: int | None
    features: list
    feature_flags: list = []
    quotas: dict = {}


class RegisterGymIn(BaseModel):
    owner_name: Name
    owner_email: EmailStr
    owner_phone: Phone
    password: Password
    gym_name: str = Field(min_length=2, max_length=120)
    gym_email: EmailStr | None = None
    gym_phone: Phone | None = None
    address: str | None = Field(None, max_length=255)
    city: str = Field(min_length=1, max_length=80)
    state: str = Field(min_length=1, max_length=80)
    country: str = Field("India", max_length=80)
    postal_code: str | None = Field(None, max_length=20)
    tax_id: str | None = Field(None, max_length=40)
    timezone: str | None = Field(None, max_length=64)
    plan_code: str = Field(max_length=40)
    billing_cycle: Literal["monthly", "annual"] = "monthly"
    accept_terms: bool

    @model_validator(mode="after")
    def _terms(self):
        if not self.accept_terms:
            raise ValueError("You must accept the terms of service")
        return self


class RegisterGymOut(BaseModel):
    gym_id: uuid.UUID
    gym_name: str
    subscription_status: str
    trial_ends_at: datetime | None
    next_step: str


class ContactIn(BaseModel):
    full_name: Name
    email: EmailStr
    phone: Phone | None = None
    gym_name: str | None = Field(None, max_length=120)
    message: str = Field(min_length=10, max_length=5000)


@router.get("/config")
def public_config():
    s = get_settings()
    return {
        "app_name": s.app_name,
        "payment_gateway_configured": s.payment_provider != "none",
        "simulated_payments_enabled": s.allow_simulated_payments,
    }


@router.get("/plans", response_model=list[SaasPlanOut])
def plans(db: Session = Depends(get_db)):
    return db.scalars(select(SaasPlan).where(SaasPlan.is_active.is_(True), SaasPlan.is_public.is_(True))
                      .order_by(SaasPlan.sort_order, SaasPlan.price_monthly)).all()


@router.post("/register-gym", response_model=RegisterGymOut, status_code=201)
def register_gym(body: RegisterGymIn, request: Request, db: Session = Depends(get_db)):
    limiter.hit(f"register:{client_ip(request)}", 5, 3600)
    gym, _, sub = saas_service.register_gym(db, body, ip=client_ip(request))
    return RegisterGymOut(gym_id=gym.id, gym_name=gym.name, subscription_status=sub.status,
                          trial_ends_at=sub.trial_ends_at,
                          next_step="sign_in" if sub.status == "trial" else "complete_payment")


@router.post("/contact", status_code=201)
def contact(body: ContactIn, request: Request, db: Session = Depends(get_db)):
    limiter.hit(f"contact:{client_ip(request)}", 5, 3600)
    db.add(ContactMessage(full_name=body.full_name, email=body.email.lower(), phone=body.phone,
                          gym_name=body.gym_name, message=body.message))
    db.commit()
    return {"message": "Thanks — our team will get back to you shortly."}
