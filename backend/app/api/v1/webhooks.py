"""Payment gateway webhooks: signature-verified and idempotent."""
import logging

from fastapi import APIRouter, Depends, Request
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.security import utcnow
from app.database.session import get_db
from app.integrations.payments.providers import get_provider
from app.models import WebhookEvent
from app.services.payment_service import handle_member_payment_event
from app.services.saas_service import handle_saas_payment_event

log = logging.getLogger("fitnest.webhooks")
router = APIRouter(prefix="/webhooks", tags=["webhooks"])


@router.post("/payments/{provider_name}")
async def payment_webhook(provider_name: str, request: Request, db: Session = Depends(get_db)):
    provider = get_provider(provider_name)
    raw = await request.body()
    event = provider.parse_webhook(raw, {k.lower(): v for k, v in request.headers.items()})  # raises on bad sig

    existing = db.scalar(select(WebhookEvent).where(WebhookEvent.provider == provider.name,
                                                    WebhookEvent.event_id == event.event_id))
    if existing and existing.processed_at:
        return {"status": "duplicate"}
    if not existing:
        existing = WebhookEvent(provider=provider.name, event_id=event.event_id, event_type=event.kind,
                                payload=event.raw)
        try:
            with db.begin_nested():
                db.add(existing)
                db.flush()
        except IntegrityError:
            return {"status": "duplicate"}

    if event.kind != "ignored" and event.order_id:
        handled = handle_saas_payment_event(db, event) or handle_member_payment_event(db, event)
        if not handled:
            log.warning("webhook for unknown order %s", event.order_id)
    existing.processed_at = utcnow()
    db.commit()
    return {"status": "ok"}
