"""SaaS subscription lifecycle, verified payment webhooks and super-admin authorisation."""
import hashlib
import hmac
import json
import uuid
from datetime import timedelta
from decimal import Decimal

import pytest
from sqlalchemy import select

from conftest import API, login, make_member, make_plan, register_gym
from app.core.security import hash_password, utcnow
from app.integrations.payments.providers import GatewayOrder, RazorpayProvider
from app.models import Gym, GymSubscription, User

WEBHOOK_SECRET = "whsec_test"


@pytest.fixture
def razorpay(monkeypatch):
    """Real Razorpay provider with signature verification; only the outbound order HTTP call is stubbed."""
    monkeypatch.setenv("PAYMENT_PROVIDER", "razorpay")
    monkeypatch.setenv("RAZORPAY_KEY_ID", "rzp_test_key")
    monkeypatch.setenv("RAZORPAY_KEY_SECRET", "secret")
    monkeypatch.setenv("RAZORPAY_WEBHOOK_SECRET", WEBHOOK_SECRET)
    from app.core.config import get_settings
    get_settings.cache_clear()
    counter = {"n": 0}

    def fake_create_order(self, *, amount, currency, receipt, notes):
        counter["n"] += 1
        return GatewayOrder("razorpay", f"order_{counter['n']}", amount, currency, {"order_id": f"order_{counter['n']}"})

    monkeypatch.setattr(RazorpayProvider, "create_order", fake_create_order)
    yield
    get_settings.cache_clear()


def send_webhook(client, order_id, amount, *, event="payment.captured", event_id="evt_1", secret=WEBHOOK_SECRET):
    body = json.dumps({"event": event, "payload": {"payment": {"entity": {
        "id": f"pay_{event_id}", "order_id": order_id, "amount": int(Decimal(amount) * 100), "status": "captured"}}}})
    sig = hmac.new(secret.encode(), body.encode(), hashlib.sha256).hexdigest()
    return client.post(f"{API}/webhooks/payments/razorpay", content=body,
                       headers={"X-Razorpay-Signature": sig, "X-Razorpay-Event-Id": event_id,
                                "Content-Type": "application/json"})


def _sub(db, gym_id):
    return db.scalar(select(GymSubscription).where(GymSubscription.gym_id == uuid.UUID(str(gym_id))))


def _expire_trial(db, gym_id):
    sub = _sub(db, gym_id)
    sub.trial_ends_at = utcnow() - timedelta(days=1)
    db.commit()


def test_trial_expiry_makes_workspace_read_only(client, db):
    owner, reg = register_gym(client)
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"])
    _expire_trial(db, reg["gym_id"])
    assert owner.get("/subscription").json()["status"] == "expired"
    # Reads still work; data is never deleted
    assert owner.get(f"/members/{m['member']['id']}").status_code == 200
    # Writes are blocked with a clear code
    r = owner.post("/members", {"full_name": "New", "phone": "+918888888888"})
    assert r.status_code == 402 and r.json()["error"]["code"] == "subscription_inactive"
    assert owner.get("/auth/me").json()["active_workspace"]["write_allowed"] is False
    # Lifecycle job persists the state
    client.post(f"{API}/tasks/daily", headers={"X-Cron-Token": "test-cron-token"})
    db.expire_all()
    assert _sub(db, reg["gym_id"]).status == "expired"


def test_checkout_without_gateway_is_not_faked(client):
    owner, _ = register_gym(client)
    r = owner.post("/subscription/checkout", {"plan_code": "standard", "billing_cycle": "monthly"})
    assert r.status_code == 503 and r.json()["error"]["code"] == "integration_not_configured"
    assert owner.get("/subscription").json()["status"] == "trial"


def test_verified_webhook_activates_subscription(client, db, razorpay):
    owner, reg = register_gym(client)
    _expire_trial(db, reg["gym_id"])
    co = owner.post("/subscription/checkout", {"plan_code": "premium", "billing_cycle": "monthly"})
    assert co.status_code == 200, co.text
    order_id = co.json()["checkout"]["order_id"]
    assert owner.get("/subscription/invoices").json()[0]["status"] == "open"
    assert owner.get("/subscription").json()["status"] == "expired"  # nothing changes before verification

    # Forged signature is rejected
    assert send_webhook(client, order_id, "2499.00", secret="attacker").status_code == 400
    assert owner.get("/subscription").json()["status"] == "expired"
    # Wrong amount does not activate
    r = send_webhook(client, order_id, "1.00", event_id="evt_bad_amount")
    assert r.status_code == 200
    assert owner.get("/subscription/invoices").json()[0]["status"] == "failed"

    co = owner.post("/subscription/checkout", {"plan_code": "premium", "billing_cycle": "monthly"}).json()
    order_id = co["checkout"]["order_id"]
    assert send_webhook(client, order_id, "2499.00", event_id="evt_ok").json()["status"] == "ok"
    sub = owner.get("/subscription").json()
    assert sub["status"] == "active" and sub["plan"]["code"] == "premium"
    period_end = sub["current_period_end"]
    # Replayed event is idempotent: period is not extended twice
    assert send_webhook(client, order_id, "2499.00", event_id="evt_ok").json()["status"] == "duplicate"
    assert owner.get("/subscription").json()["current_period_end"] == period_end
    assert owner.post("/members", {"full_name": "Now allowed", "phone": "+918777777777"}).status_code == 201


def test_simulated_payment_activates_plan_only_without_live_gateway(client, db, razorpay=None):
    owner, reg = register_gym(client, plan="basic")
    _expire_trial(db, reg["gym_id"])
    assert owner.get("/subscription").json()["simulated_payments_enabled"] is True
    r = owner.post("/subscription/simulate-payment", {"plan_code": "premium", "billing_cycle": "annual"})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["simulated"] is True and body["status"] == "paid" and body["amount"] == "24999.00"
    sub = owner.get("/subscription").json()
    assert sub["status"] == "active" and sub["plan"]["code"] == "premium" and sub["write_allowed"] is True
    invs = owner.get("/subscription/invoices").json()
    assert invs[0]["provider"] == "simulation" and invs[0]["status"] == "paid"


def test_past_due_grace_then_suspension(client, db):
    owner, reg = register_gym(client)
    sub = _sub(db, reg["gym_id"])
    now = utcnow()
    sub.status, sub.current_period_end, sub.grace_ends_at = "active", now - timedelta(days=1), now + timedelta(days=6)
    db.commit()
    assert owner.get("/subscription").json()["status"] == "past_due"
    assert owner.post("/members", {"full_name": "Grace ok", "phone": "+918666666666"}).status_code == 201
    sub.grace_ends_at = now - timedelta(hours=1)
    db.commit()
    assert owner.get("/subscription").json()["status"] == "suspended"
    assert owner.post("/members", {"full_name": "Blocked", "phone": "+918555555555"}).status_code == 402


def test_member_online_payment_disabled(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="1500.00")
    m = make_member(owner, plan_id=plan["id"], payment="500.00")
    member = login(client, m["member"]["phone"], m["temporary_password"])
    co = member.post("/me/member/payments/online", {"subscription_id": m["subscription_id"]})
    assert co.status_code == 400 and co.json()["error"]["code"] == "feature_disabled"


def test_super_admin_authorization(client, db):
    owner, reg = register_gym(client)
    assert owner.get("/admin/gyms").status_code == 403
    db.add(User(email="admin@fitnest.test", full_name="Platform Admin", password_hash=hash_password("AdminPassw0rd"),
                is_platform_admin=True))
    db.commit()
    admin = login(client, "admin@fitnest.test", "AdminPassw0rd")
    assert admin.me["home"] == "admin"
    assert admin.get("/members").status_code == 403  # admins hold no gym workspace
    gyms = admin.get("/admin/gyms").json()
    assert gyms["total"] == 1 and gyms["items"][0]["subscription_status"] == "trial"

    # Configure pricing: public site reflects database values, not hard-coded ones
    plans = admin.get("/admin/plans").json()
    basic = next(p for p in plans if p["code"] == "basic")
    admin.patch(f"/admin/plans/{basic['id']}", {"price_monthly": "1299.00"})
    public = client.get(f"{API}/public/plans").json()
    assert next(p for p in public if p["code"] == "basic")["price_monthly"] == "1299.00"

    # Suspend gym: owner keeps read-only access, staff are locked out
    s = owner.post("/staff", {"full_name": "Coach", "phone": "+917111111111", "job_title": "Trainer"}).json()
    staff = login(client, "+917111111111", s["temporary_password"])
    assert admin.post(f"/admin/gyms/{reg['gym_id']}/status", {"status": "suspended",
                                                              "reason": "Fraud review"}).status_code == 200
    assert staff.get("/members").status_code == 403
    assert owner.get("/members").status_code == 200
    assert owner.post("/membership-plans", {"name": "X", "plan_type": "monthly", "duration_days": 30,
                                            "price": "10.00"}).status_code == 402
    # Trial extension is audited
    admin.post(f"/admin/gyms/{reg['gym_id']}/status", {"status": "active", "reason": "Cleared"})
    r = admin.post(f"/admin/gyms/{reg['gym_id']}/subscription", {"action": "extend_trial", "days": 10,
                                                                  "reason": "Sales request"})
    assert r.status_code == 200
    logs = admin.get("/admin/audit-logs", params={"action": "admin."}).json()["items"]
    assert {"admin.gym_status", "admin.subscription_extend_trial", "admin.plan_updated"} <= {x["action"] for x in logs}
    db.expire_all()
    assert db.get(Gym, uuid.UUID(reg["gym_id"])).status == "active"


def test_registration_validation_and_existing_account(client):
    r = client.post(f"{API}/public/register-gym", json={
        "owner_name": "A", "owner_email": "bad", "owner_phone": "12", "password": "short", "gym_name": "G",
        "city": "", "state": "", "plan_code": "basic", "accept_terms": False})
    assert r.status_code == 422
    fields = {f["field"] for f in r.json()["error"]["details"]["fields"]}
    assert {"owner_email", "owner_phone", "password"} <= fields
    register_gym(client, email="dup@example.com", phone="+919123456789")
    r = client.post(f"{API}/public/register-gym", json={
        "owner_name": "Someone", "owner_email": "dup@example.com", "owner_phone": "+919000011111",
        "password": "Different1x", "gym_name": "Second Gym", "city": "Pune", "state": "MH", "plan_code": "basic",
        "accept_terms": True})
    assert r.status_code == 409
    # The genuine owner can add a second gym with their own password
    _, reg2 = register_gym(client, name="Second Gym", email="dup@example.com", phone="+919123456789")
    person = login(client, "dup@example.com", "Passw0rd!x")
    assert person.me["home"] == "select_workspace" and len(person.me["workspaces"]) == 2


def test_plan_limits_enforced(client, db):
    owner, reg = register_gym(client, plan="basic")
    from app.models import SaasPlan
    basic = db.scalar(select(SaasPlan).where(SaasPlan.code == "basic"))
    basic.max_members, basic.max_staff = 1, 0
    db.commit()
    make_member(owner)
    r = owner.post("/members", {"full_name": "Over", "phone": "+918444444444"})
    assert r.status_code == 400 and r.json()["error"]["code"] == "plan_limit_reached"
    r = owner.post("/staff", {"full_name": "Over", "phone": "+917444444444", "job_title": "Trainer"})
    assert r.status_code == 400 and r.json()["error"]["code"] == "plan_limit_reached"
