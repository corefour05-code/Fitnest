from conftest import API, login, make_member, make_plan, next_phone, register_gym


def _staff(client, owner, perms=None):
    phone = next_phone("+9170")
    body = {"full_name": "Desk Staff", "phone": phone, "job_title": "Front desk", "monthly_salary": "15000.00"}
    if perms is not None:
        body["permissions"] = perms
    res = owner.post("/staff", body).json()
    return login(client, phone, res["temporary_password"]), res["staff"]


def test_attendance_rules(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"])
    nomem = make_member(owner, name="No Plan")
    r = owner.post("/attendance/check-in", {"member_id": m["member"]["id"]})
    assert r.status_code == 201
    att = r.json()
    assert owner.post("/attendance/check-in", {"member_id": m["member"]["id"]}).status_code == 409
    r = owner.post("/attendance/check-in", {"member_id": nomem["member"]["id"]})
    assert r.status_code == 400 and r.json()["error"]["code"] == "membership_inactive"
    assert owner.post("/attendance/check-in", {"member_id": nomem["member"]["id"],
                                               "override_inactive_membership": True}).status_code == 201
    out = owner.post(f"/attendance/{att['id']}/check-out").json()
    assert out["check_out_at"] is not None
    assert len(owner.get("/attendance/day").json()) == 2
    corr = owner.post(f"/attendance/{att['id']}/correct", {"void": True, "reason": "wrong member"}).json()
    assert corr["is_voided"] is True


def test_staff_permissions_enforced_by_backend(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    staff, profile = _staff(client, owner)  # default permissions
    # Allowed by default
    r = staff.post("/members", {"full_name": "Walk In", "phone": next_phone()})
    assert r.status_code == 201
    mid = r.json()["member"]["id"]
    # Not granted: selling memberships, payments, reports, owner-only areas, salary visibility
    assert staff.post("/members", {"full_name": "With Plan", "phone": next_phone(),
                                   "plan_id": plan["id"]}).status_code == 403
    assert staff.post("/payments", {"member_id": mid, "amount": "10.00", "method": "cash"}).status_code == 403
    assert staff.get("/payments").status_code == 403
    assert staff.get("/reports/dashboard").status_code == 403
    assert staff.post("/staff", {"full_name": "X", "phone": next_phone(), "job_title": "Trainer"}).status_code == 403
    assert staff.put(f"/staff/{profile['id']}/permissions", {"permissions": ["reports.view"]}).status_code == 403
    assert staff.get("/subscription").status_code == 403
    assert staff.patch("/gym", {"name": "Taken over"}).status_code == 403
    assert staff.get("/staff/me").json()["monthly_salary"] == "15000.00"

    # Owner grants payments; the change applies to the existing session immediately
    assert owner.put(f"/staff/{profile['id']}/permissions",
                     {"permissions": ["members.view", "payments.view", "payments.record"]}).status_code == 200
    assert staff.post("/payments", {"member_id": mid, "amount": "10.00", "method": "cash"}).status_code == 201
    # ...and revoked permissions stop working immediately too
    assert staff.post("/members", {"full_name": "Another", "phone": next_phone()}).status_code == 403
    assert owner.put(f"/staff/{profile['id']}/permissions", {"permissions": ["fake.perm"]}).status_code == 400

    # Exited staff lose access at once
    owner.patch(f"/staff/{profile['id']}", {"employment_status": "exited"})
    assert staff.get("/members").status_code == 403


def test_staff_attendance_leave_payroll(client):
    owner, _ = register_gym(client)
    staff, profile = _staff(client, owner)
    assert staff.post("/staff/me/clock/in").status_code == 200
    assert staff.post("/staff/me/clock/in").status_code == 409
    assert staff.post("/staff/me/clock/out").status_code == 200
    lv = staff.post("/staff/leaves", {"start_date": "2027-01-10", "end_date": "2027-01-11",
                                      "leave_type": "casual"}).json()
    assert lv["status"] == "pending"
    assert staff.post(f"/staff/leaves/{lv['id']}/decision", {"status": "approved"}).status_code == 403
    assert owner.post(f"/staff/leaves/{lv['id']}/decision", {"status": "approved"}).json()["status"] == "approved"
    pr = owner.post("/staff/payroll", {"staff_id": profile["id"], "period_month": "2026-11",
                                       "incentives": "2000.00", "deductions": "500.00"}).json()
    assert pr["net_amount"] == "16500.00"
    assert owner.post("/staff/payroll", {"staff_id": profile["id"], "period_month": "2026-11"}).status_code == 409
    assert owner.post(f"/staff/payroll/{pr['id']}/pay", {"payment_method": "bank_transfer"}).json()["status"] == "paid"
    assert len(staff.get("/staff/payroll").json()) == 1  # staff see only their own payslips


def test_enquiry_followup_and_conversion(client):
    owner, _ = register_gym(client)
    e = owner.post("/enquiries", {"full_name": "Prospect", "phone": next_phone(), "source": "website",
                                  "follow_up_date": "2026-01-01"}).json()
    assert e["status"] == "follow_up"
    assert owner.get("/enquiries", params={"due_only": True}).json()["total"] == 1
    f = owner.post(f"/enquiries/{e['id']}/followups", {"note": "Called, visiting Saturday",
                                                       "outcome_status": "contacted"})
    assert f.status_code == 201
    m = make_member(owner, name="Prospect")
    conv = owner.post(f"/enquiries/{e['id']}/convert", {"member_id": m["member"]["id"]}).json()
    assert conv["status"] == "converted"
    rep = owner.get("/reports/leads", params={"preset": "year"}).json()
    assert rep["summary"]["converted"] >= 0


def test_workout_assignment_visible_to_member(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"])
    wp = owner.post("/workouts/plans", {"name": "Beginner Full Body", "level": "beginner", "exercises": [
        {"day_of_week": 1, "name": "Squat", "sets": 3, "reps": "10"},
        {"day_of_week": 3, "name": "Row", "sets": 3, "reps": "12"}]}).json()
    assert owner.post("/workouts/assignments", {"member_id": m["member"]["id"], "plan_id": wp["id"],
                                                "trainer_notes": "Focus on form"}).status_code == 201
    member = login(client, m["member"]["phone"], m["temporary_password"])
    w = member.get("/me/member/workout").json()
    assert w["plan"]["name"] == "Beginner Full Body" and len(w["plan"]["exercises"]) == 2
    notes = member.get("/notifications").json()["items"]
    assert any(n["category"] == "workout" for n in notes)


def test_expenses_and_profit_overview(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="1000.00")
    make_member(owner, plan_id=plan["id"], payment="1000.00")
    from datetime import date
    today = date.today().isoformat()
    e = owner.post("/expenses", {"category": "utilities", "amount": "300.00", "expense_date": today,
                                 "payment_method": "upi"}).json()
    p = owner.get("/reports/profit", params={"preset": "month"}).json()["summary"]
    assert p["net_collections"] == "1000.00" and p["expenses"] == "300.00"
    assert p["net_cash_flow"] == "700.00"
    owner.post(f"/expenses/{e['id']}/void", {"reason": "duplicate"})
    assert owner.get("/reports/expenses", params={"preset": "month"}).json()["summary"]["total"] == "0.00"
    csv_text = client.get(f"{API}/reports/collections/export.csv", params={"preset": "month"}, headers=owner.h).text
    assert csv_text.splitlines()[0].startswith("receipt_no")


def test_dashboard_uses_real_data(client):
    owner, _ = register_gym(client)
    empty = owner.get("/reports/dashboard").json()
    assert empty["members"]["total"] == 0 and empty["collections"]["today"] == "0.00"
    plan = make_plan(owner, price="1200.00")
    m = make_member(owner, plan_id=plan["id"], payment="200.00")
    owner.post("/attendance/check-in", {"member_id": m["member"]["id"]})
    d = owner.get("/reports/dashboard", params={"preset": "today"}).json()
    assert d["members"] == {**d["members"], "total": 1, "active": 1, "new_registrations": 1}
    assert d["attendance"]["today"] == 1 and d["attendance"]["inside_now"] == 1
    assert d["collections"]["today"] == "200.00"
    assert d["outstanding"] == {"total": "1000.00", "count": 1}


def test_announcements_and_reminder_dedupe(client, db):
    owner, _ = register_gym(client)
    plan = make_plan(owner, days=3)  # ends in 2 days -> no reminder for 3/1/0, set days list
    owner.patch("/gym/settings", {"expiry_reminder_days": [2]})
    m = make_member(owner, plan_id=plan["id"], payment="100.00")
    member = login(client, m["member"]["phone"], m["temporary_password"])
    owner.post("/announcements", {"title": "Holiday hours", "body": "Closed on Sunday", "audience": "members"})
    assert any(n["title"] == "Holiday hours" for n in member.get("/notifications").json()["items"])

    r1 = client.post(f"{API}/tasks/daily", headers={"X-Cron-Token": "test-cron-token"}).json()
    r2 = client.post(f"{API}/tasks/daily", headers={"X-Cron-Token": "test-cron-token"}).json()
    assert r1["members"]["reminders_sent"] == 2  # expiry + pending balance
    assert r2["members"]["reminders_sent"] == 0  # no duplicates
    assert client.post(f"{API}/tasks/daily", headers={"X-Cron-Token": "wrong"}).status_code == 403
    assert member.get("/notifications/unread-count").json()["count"] >= 3


def test_assistant_tools_respect_permissions(client, db):
    import uuid as _uuid

    import pytest

    from app.core.deps import AuthContext, get_tenant
    from app.core.errors import Forbidden
    from app.core.security import decode_access_token
    from app.models import User, UserSession
    from app.services.assistant_tools import run_tool

    owner, _ = register_gym(client)
    plan = make_plan(owner, price="800.00")
    make_member(owner, plan_id=plan["id"], payment="800.00")
    staff, _ = _staff(client, owner)  # default permissions: no reports or payments

    def ctx_for(actor):
        session = db.get(UserSession, _uuid.UUID(decode_access_token(actor.tokens["access_token"])["sid"]))
        auth_ctx = AuthContext(user=db.get(User, session.user_id), session=session, workspace_id=session.workspace_id)
        return get_tenant(auth_ctx, db)

    assert run_tool(db, ctx_for(owner), "today_collection")["today_collections"] == "800.00"
    with pytest.raises(Forbidden):
        run_tool(db, ctx_for(staff), "pending_payments")
