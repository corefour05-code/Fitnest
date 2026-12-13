from datetime import date, timedelta

from conftest import make_member, make_plan, register_gym


def test_registration_with_partial_payment_and_balance(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="3000.00")
    m = make_member(owner, plan_id=plan["id"], payment="1000.00", discount="500.00")
    detail = owner.get(f"/members/{m['member']['id']}").json()
    sub = detail["memberships"][0]
    assert sub["amount_paid"] == "1000.00"
    assert sub["balance_due"] == "1500.00"  # 3000 - 500 discount - 1000 paid
    assert detail["member"]["membership_status"] == "active"
    assert detail["payments"][0]["receipt_no"] == "R000001"

    # Overpayment is rejected
    r = owner.post("/payments", {"member_id": m["member"]["id"], "subscription_id": sub["id"], "amount": "1600.00",
                                 "method": "cash"})
    assert r.status_code == 400 and r.json()["error"]["code"] == "overpayment"
    # Second partial payment
    r = owner.post("/payments", {"member_id": m["member"]["id"], "subscription_id": sub["id"], "amount": "1500.00",
                                 "method": "upi", "reference": "UPI123"})
    assert r.status_code == 201 and r.json()["receipt_no"] == "R000002"
    # Reference required for UPI
    r = owner.post("/payments", {"member_id": m["member"]["id"], "amount": "10.00", "method": "upi"})
    assert r.status_code == 422
    assert owner.get(f"/members/{m['member']['id']}").json()["memberships"][0]["balance_due"] == "0.00"
    assert owner.get("/payments/outstanding").json() == []


def test_refunds_and_reversals_are_auditable(client, db):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="2000.00")
    m = make_member(owner, plan_id=plan["id"], payment="2000.00")
    pid = m["payment_id"]
    assert owner.post(f"/payments/{pid}/refunds", {"amount": "2500.00", "method": "cash",
                                                   "reason": "too much"}).status_code == 400
    r = owner.post(f"/payments/{pid}/refunds", {"amount": "500.00", "method": "cash", "reason": "partial refund"})
    assert r.status_code == 201
    detail = owner.get(f"/members/{m['member']['id']}").json()
    assert detail["memberships"][0]["balance_due"] == "500.00"
    # A payment with refunds cannot be reversed wholesale
    assert owner.post(f"/payments/{pid}/reverse", {"reason": "oops"}).json()["error"]["code"] == "has_refunds"

    m2 = make_member(owner, plan_id=plan["id"], payment="100.00", name="Second")
    r = owner.post(f"/payments/{m2['payment_id']}/reverse", {"reason": "entered twice"})
    assert r.status_code == 200 and r.json()["status"] == "reversed"
    # Reversed payments still exist (never deleted) and no longer count toward the balance
    got = owner.get(f"/payments/{m2['payment_id']}").json()["payment"]
    assert got["status"] == "reversed" and got["reversal_reason"] == "entered twice"
    assert owner.get(f"/members/{m2['member']['id']}").json()["memberships"][0]["balance_due"] == "2000.00"

    from app.models import AuditLog
    actions = {a.action for a in db.query(AuditLog).all()}
    assert {"payment.recorded", "payment.refunded", "payment.reversed"} <= actions


def test_renewal_overlap_freeze_extend_cancel(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner, days=30)
    m = make_member(owner, plan_id=plan["id"])
    mid = m["member"]["id"]
    first = owner.get(f"/members/{mid}").json()["memberships"][0]

    # Renewal defaults to the day after the current end
    r = owner.post(f"/members/{mid}/memberships", {"plan_id": plan["id"]})
    assert r.status_code == 201
    renewal = r.json()
    assert renewal["kind"] == "renewal"
    assert date.fromisoformat(renewal["start_date"]) == date.fromisoformat(first["end_date"]) + timedelta(days=1)
    # Explicit overlapping start is rejected
    r = owner.post(f"/members/{mid}/memberships", {"plan_id": plan["id"], "start_date": first["start_date"]})
    assert r.status_code == 409 and r.json()["error"]["code"] == "overlapping_membership"

    # Freeze / unfreeze (same day -> 0 days shift)
    assert owner.post(f"/memberships/{first['id']}/freeze", {"reason": "travel"}).json()["status"] == "frozen"
    assert owner.get(f"/members/{mid}").json()["member"]["membership_status"] == "frozen"
    assert owner.post(f"/memberships/{first['id']}/freeze", {"reason": "again"}).status_code == 400
    assert owner.post(f"/memberships/{first['id']}/unfreeze").json()["status"] == "active"

    # Extending into the queued renewal is refused; cancelling the renewal then allows it
    assert owner.post(f"/memberships/{first['id']}/extend", {"days": 5, "reason": "gift"}).status_code == 409
    assert owner.post(f"/memberships/{renewal['id']}/cancel", {"reason": "changed mind"}).json()["status"] \
        == "cancelled"
    ext = owner.post(f"/memberships/{first['id']}/extend", {"days": 5, "reason": "gift"}).json()
    assert date.fromisoformat(ext["end_date"]) == date.fromisoformat(first["end_date"]) + timedelta(days=5)
    assert ext["extended_days"] == 5


def test_plan_edit_preserves_existing_terms(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="1500.00", days=30)
    m = make_member(owner, plan_id=plan["id"])
    owner.patch(f"/membership-plans/{plan['id']}", {"price": "1800.00", "duration_days": 45})
    sub = owner.get(f"/members/{m['member']['id']}").json()["memberships"][0]
    assert sub["price"] == "1500.00" and sub["duration_days"] == 30
    assert owner.get(f"/membership-plans/{plan['id']}").json()["price"] == "1800.00"


def test_duplicate_member_phone_rejected(client):
    owner, _ = register_gym(client)
    m = make_member(owner)
    r = owner.post("/members", {"full_name": "Dup", "phone": m["member"]["phone"]})
    assert r.status_code == 409 and r.json()["error"]["code"] == "duplicate_member"


def test_inactive_plan_cannot_be_sold(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    owner.patch(f"/membership-plans/{plan['id']}", {"is_active": False})
    m = make_member(owner)
    r = owner.post(f"/members/{m['member']['id']}/memberships", {"plan_id": plan["id"]})
    assert r.status_code == 400 and r.json()["error"]["code"] == "plan_inactive"


def test_member_search_and_filters(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    make_member(owner, plan_id=plan["id"], name="Karthik Active")
    make_member(owner, name="Nisha NoPlan")
    assert owner.get("/members", params={"q": "karthik"}).json()["total"] == 1
    assert owner.get("/members", params={"status": "active"}).json()["items"][0]["full_name"] == "Karthik Active"
    assert owner.get("/members", params={"status": "none"}).json()["items"][0]["full_name"] == "Nisha NoPlan"
    assert owner.get("/members", params={"expiring_within_days": 30}).json()["total"] == 1
