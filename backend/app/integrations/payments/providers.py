"""Payment gateway provider abstraction.

Status: the integration code is complete but AWAITING CREDENTIALS. Without keys,
`get_provider()` raises IntegrationNotConfigured — Fitnest never simulates a successful payment.

Flow:
  1. Backend creates a gateway order (`create_order`) and stores it as pending.
  2. Client completes checkout with the provider SDK.
  3. Provider calls our webhook; we verify the signature (`parse_webhook`), dedupe by event id,
     and only then mark the payment/invoice as paid.
"""
import base64
import hashlib
import hmac
import json
from dataclasses import dataclass
from decimal import Decimal

import httpx

from app.core.config import get_settings
from app.core.errors import AppError, IntegrationNotConfigured


class InvalidSignature(AppError):
    status_code = 400
    code = "invalid_signature"


@dataclass
class GatewayOrder:
    provider: str
    order_id: str
    amount: Decimal
    currency: str
    checkout: dict  # data the client SDK needs (never contains secrets)


@dataclass
class ProviderEvent:
    provider: str
    event_id: str
    kind: str  # payment_captured | payment_failed | ignored
    order_id: str | None
    payment_id: str | None
    amount: Decimal | None
    failure_reason: str | None
    raw: dict


class PaymentProvider:
    name = "base"

    def create_order(self, *, amount: Decimal, currency: str, receipt: str, notes: dict) -> GatewayOrder:
        raise NotImplementedError

    def parse_webhook(self, raw_body: bytes, headers: dict[str, str]) -> ProviderEvent:
        raise NotImplementedError


class RazorpayProvider(PaymentProvider):
    name = "razorpay"
    base_url = "https://api.razorpay.com/v1"

    def __init__(self, key_id: str, key_secret: str, webhook_secret: str):
        self.key_id, self.key_secret, self.webhook_secret = key_id, key_secret, webhook_secret

    def create_order(self, *, amount, currency, receipt, notes) -> GatewayOrder:
        paise = int((amount * 100).quantize(Decimal("1")))
        resp = httpx.post(f"{self.base_url}/orders", auth=(self.key_id, self.key_secret), timeout=15,
                          json={"amount": paise, "currency": currency, "receipt": receipt[:40], "notes": notes})
        if resp.status_code >= 300:
            raise AppError("Payment gateway rejected the order", code="gateway_error")
        data = resp.json()
        return GatewayOrder(self.name, data["id"], amount, currency,
                            {"key_id": self.key_id, "order_id": data["id"], "amount": paise, "currency": currency})

    def parse_webhook(self, raw_body, headers) -> ProviderEvent:
        sig = headers.get("x-razorpay-signature", "")
        expected = hmac.new(self.webhook_secret.encode(), raw_body, hashlib.sha256).hexdigest()
        if not sig or not hmac.compare_digest(sig, expected):
            raise InvalidSignature("Webhook signature verification failed")
        body = json.loads(raw_body)
        event_id = headers.get("x-razorpay-event-id") or hashlib.sha256(raw_body).hexdigest()
        event = body.get("event", "")
        entity = (body.get("payload", {}).get("payment") or {}).get("entity") or {}
        kind = {"payment.captured": "payment_captured", "payment.failed": "payment_failed"}.get(event, "ignored")
        amount = Decimal(entity["amount"]) / 100 if "amount" in entity else None
        return ProviderEvent(self.name, event_id, kind, entity.get("order_id"), entity.get("id"), amount,
                             entity.get("error_description"), body)


class CashfreeProvider(PaymentProvider):
    name = "cashfree"
    base_url = "https://api.cashfree.com/pg"
    api_version = "2023-08-01"

    def __init__(self, app_id: str, secret_key: str):
        self.app_id, self.secret_key = app_id, secret_key

    def create_order(self, *, amount, currency, receipt, notes) -> GatewayOrder:
        customer = notes.get("customer", {})
        resp = httpx.post(f"{self.base_url}/orders", timeout=15,
                          headers={"x-client-id": self.app_id, "x-client-secret": self.secret_key,
                                   "x-api-version": self.api_version},
                          json={"order_id": receipt, "order_amount": float(amount), "order_currency": currency,
                                "customer_details": customer, "order_tags": {k: str(v) for k, v in notes.items()
                                                                            if k != "customer"}})
        if resp.status_code >= 300:
            raise AppError("Payment gateway rejected the order", code="gateway_error")
        data = resp.json()
        return GatewayOrder(self.name, data["order_id"], amount, currency,
                            {"order_id": data["order_id"], "payment_session_id": data.get("payment_session_id")})

    def parse_webhook(self, raw_body, headers) -> ProviderEvent:
        sig = headers.get("x-webhook-signature", "")
        ts = headers.get("x-webhook-timestamp", "")
        expected = base64.b64encode(hmac.new(self.secret_key.encode(), (ts + raw_body.decode()).encode(),
                                             hashlib.sha256).digest()).decode()
        if not sig or not hmac.compare_digest(sig, expected):
            raise InvalidSignature("Webhook signature verification failed")
        body = json.loads(raw_body)
        data = body.get("data", {})
        order = data.get("order", {})
        pay = data.get("payment", {})
        kind = {"PAYMENT_SUCCESS_WEBHOOK": "payment_captured",
                "PAYMENT_FAILED_WEBHOOK": "payment_failed"}.get(body.get("type", ""), "ignored")
        event_id = f"{order.get('order_id')}:{pay.get('cf_payment_id')}:{body.get('type')}"
        amount = Decimal(str(pay["payment_amount"])) if "payment_amount" in pay else None
        return ProviderEvent(self.name, event_id, kind, order.get("order_id"), str(pay.get("cf_payment_id")),
                             amount, pay.get("payment_message"), body)


def get_provider(name: str | None = None) -> PaymentProvider:
    s = get_settings()
    name = name or s.payment_provider
    if name == "razorpay" and s.razorpay_key_id and s.razorpay_key_secret and s.razorpay_webhook_secret:
        return RazorpayProvider(s.razorpay_key_id, s.razorpay_key_secret, s.razorpay_webhook_secret)
    if name == "cashfree" and s.cashfree_app_id and s.cashfree_secret_key:
        return CashfreeProvider(s.cashfree_app_id, s.cashfree_secret_key)
    raise IntegrationNotConfigured(
        "Online payments are not configured yet. Record cash/UPI/card payments manually, or ask the "
        "platform administrator to configure a payment gateway.")
