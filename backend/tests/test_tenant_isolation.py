"""Critical: a Gym A user must not read, edit or delete Gym B records by changing IDs or parameters."""
from conftest import make_member, make_plan, next_phone, register_gym


def _populate(owner):
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"], payment="500.00")
    member_id = m["member"]["id"]
    sub_id = m["subscription_id"]
    payment_id = m["payment_id"]
    att = owner.post("/attendance/check-in", {"member_id": member_id}).json()
    enq = owner.post("/enquiries", {"full_name": "Lead", "phone": "+916000000001"}).json()
    wp = owner.post("/workouts/plans", {"name": "Push", "exercises": [{"day_of_week": 1, "name": "Bench",
                                                                       "sets": 3, "reps": "10"}]}).json()
    exp = owner.post("/expenses", {"category": "rent", "amount": "1000.00", "expense_date": "2026-12-01",
                                   "payment_method": "cash"}).json()
    staff = owner.post("/staff", {"full_name": "Coach", "phone": next_phone("+9170"), "job_title": "Trainer"}).json()
    return dict(plan=plan["id"], member=member_id, sub=sub_id, payment=payment_id, att=att["id"], enq=enq["id"],
                workout=wp["id"], expense=exp["id"], staff=staff["staff"]["id"])


def test_cross_gym_access_is_blocked(client):
    a, _ = register_gym(client, name="Gym A")
    b, _ = register_gym(client, name="Gym B")
    ra = _populate(a)
    rb = _populate(b)

    # ---- reads by id -> 404 (indistinguishable from "does not exist")
    for path in (f"/members/{rb['member']}", f"/payments/{rb['payment']}", f"/attendance/{rb['att']}",
                 f"/enquiries/{rb['enq']}", f"/workouts/plans/{rb['workout']}", f"/membership-plans/{rb['plan']}",
                 f"/staff/{rb['staff']}"):
        r = a.get(path)
        assert r.status_code == 404, (path, r.status_code, r.text)

    # ---- writes by id -> 404, and nothing changes in Gym B
    writes = [
        ("patch", f"/members/{rb['member']}", {"full_name": "Hacked"}),
        ("post", f"/members/{rb['member']}/archive", None),
        ("post", f"/members/{rb['member']}/memberships", {"plan_id": ra["plan"]}),
        ("post", f"/memberships/{rb['sub']}/freeze", {"reason": "x hack"}),
        ("post", f"/memberships/{rb['sub']}/cancel", {"reason": "x hack"}),
        ("post", f"/memberships/{rb['sub']}/extend", {"days": 30, "reason": "x hack"}),
        ("post", f"/payments/{rb['payment']}/reverse", {"reason": "x hack"}),
        ("post", f"/payments/{rb['payment']}/refunds", {"amount": "10.00", "method": "cash", "reason": "x hack"}),
        ("post", "/payments", {"member_id": rb["member"], "amount": "10.00", "method": "cash"}),
        ("post", "/payments", {"member_id": ra["member"], "subscription_id": rb["sub"], "amount": "10.00",
                               "method": "cash"}),
        ("post", "/attendance/check-in", {"member_id": rb["member"]}),
        ("post", f"/attendance/{rb['att']}/check-out", None),
        ("post", f"/attendance/{rb['att']}/correct", {"void": True, "reason": "x hack"}),
        ("patch", f"/membership-plans/{rb['plan']}", {"price": "1.00"}),
        ("patch", f"/enquiries/{rb['enq']}", {"status": "not_interested"}),
        ("post", f"/enquiries/{ra['enq']}/convert", {"member_id": rb["member"]}),
        ("put", f"/workouts/plans/{rb['workout']}", {"name": "Hacked", "exercises": []}),
        ("post", "/workouts/assignments", {"member_id": rb["member"], "plan_id": ra["workout"]}),
        ("post", "/workouts/assignments", {"member_id": ra["member"], "plan_id": rb["workout"]}),
        ("post", f"/expenses/{rb['expense']}/void", {"reason": "x hack"}),
        ("patch", f"/staff/{rb['staff']}", {"employment_status": "exited"}),
        ("put", f"/staff/{rb['staff']}/permissions", {"permissions": []}),
        ("post", "/members", {"full_name": "X", "phone": "+915000000001", "plan_id": rb["plan"]}),
    ]
    for method, path, body in writes:
        r = getattr(a, method)(path, body) if body is not None else getattr(a, method)(path)
        assert r.status_code == 404, (method, path, r.status_code, r.text)

    # ---- Gym B data is untouched
    detail = b.get(f"/members/{rb['member']}").json()
    assert detail["member"]["full_name"] == "Asha Rao" and not detail["member"]["is_archived"]
    assert detail["memberships"][0]["status"] == "active"
    assert detail["payments"][0]["status"] == "completed"
    assert b.get(f"/staff/{rb['staff']}").json()["employment_status"] == "active"

    # ---- lists never leak other tenants' rows
    ids_a = {m["id"] for m in a.get("/members").json()["items"]}
    assert rb["member"] not in ids_a and ra["member"] in ids_a
    assert all(p["member_id"] != rb["member"] for p in a.get("/payments").json()["items"])
    assert all(x["member_id"] != rb["member"] for x in a.get("/attendance/day").json())
    assert all(e["id"] != rb["enq"] for e in a.get("/enquiries").json()["items"])
    dash_a = a.get("/reports/dashboard").json()
    assert dash_a["members"]["total"] == 1


def test_gym_id_in_payload_is_ignored(client):
    a, _ = register_gym(client, name="Gym A")
    b, _ = register_gym(client, name="Gym B")
    gym_b_id = b.me["active_workspace"]["gym_id"]
    r = a.post("/membership-plans", {"name": "Sneaky", "plan_type": "monthly", "duration_days": 30,
                                     "price": "10.00", "gym_id": gym_b_id})
    assert r.status_code == 201
    assert all(p["name"] != "Sneaky" for p in b.get("/membership-plans").json())
    assert any(p["name"] == "Sneaky" for p in a.get("/membership-plans").json())


def test_member_cannot_access_admin_apis(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"], payment="100.00")
    other = make_member(owner, plan_id=plan["id"], name="Other Member")
    from conftest import login
    member = login(client, m["member"]["phone"], m["temporary_password"])
    for path in ("/members", f"/members/{other['member']['id']}", "/payments", "/payments/outstanding",
                 "/attendance/day", "/reports/dashboard", "/reports/collections", "/staff", "/enquiries",
                 "/expenses", "/workouts/plans", "/subscription", "/admin/gyms", "/gym/team", "/gym/onboarding"):
        assert member.get(path).status_code == 403, path
    for path, body in (("/members", {"full_name": "X", "phone": "+915000000009"}),
                       ("/payments", {"member_id": m["member"]["id"], "amount": "1.00", "method": "cash"}),
                       ("/attendance/check-in", {"member_id": m["member"]["id"]}),
                       ("/announcements", {"title": "Hi there", "body": "Spam"}),
                       ("/membership-plans", {"name": "X", "plan_type": "monthly", "duration_days": 1,
                                              "price": "0"})):
        assert member.post(path, body).status_code == 403, path
    # Own data is available and contains only their records.
    home = member.get("/me/member/home").json()
    assert home["member"]["id"] == m["member"]["id"]
    assert home["pending_balance"] == "1400.00"
    pays = member.get("/me/member/payments").json()
    assert len(pays) == 1 and pays[0]["member_id"] == m["member"]["id"]
