"""Plan feature switches and quotas, renewals/plan changes with payment, search, trainers and PT,
announcements to staff, and query counts per request."""
import json
from datetime import timedelta

import pytest
from sqlalchemy import event

from app.api.v1.assistant import sarvam_factory
from app.core.config import get_settings
from app.database.session import engine
from app.main import app
from app.models import Gym, GymMember
from app.services.common import gym_today
from conftest import login, make_member, make_plan, next_phone, register_gym


def _staff(client, owner, perms=None, name="Trainer Tom"):
    phone = next_phone("+9170")
    body = {"full_name": name, "phone": phone, "job_title": "Trainer"}
    if perms is not None:
        body["permissions"] = perms
    res = owner.post("/staff", body).json()
    return login(client, phone, res["temporary_password"]), res["staff"]


def _today(db, actor):
    gym = db.get(Gym, __import__("uuid").UUID(actor.me["active_workspace"]["gym_id"]))
    return gym_today(gym)


# ------------------------------------------------------------------ plan features
def test_basic_plan_locks_advanced_features_but_not_members_or_staff(client):
    owner, _ = register_gym(client, plan="basic")
    ws = owner.me["active_workspace"]
    assert ws["plan_code"] == "basic" and ws["features"] == []

    plan = make_plan(owner)
    for i in range(5):  # unlimited members and staff on every plan
        make_member(owner, plan_id=plan["id"], name=f"Member {i}")
    for i in range(4):
        _staff(client, owner, name=f"Staff {i}")

    for path in ("/workouts/plans", "/expenses", "/staff/payroll", "/reports/revenue", "/reports/profit",
                 "/reports/collections/export.csv"):
        r = owner.get(path)
        assert r.status_code == 403 and r.json()["error"]["code"] == "feature_not_in_plan", (path, r.text)
        assert r.json()["error"]["details"]["plan"] == "basic"
    assert owner.post("/assistant/chat", {"message": "hi"}).json()["error"]["code"] == "feature_not_in_plan"
    # Core features stay available
    for path in ("/reports/dashboard", "/reports/collections", "/reports/attendance", "/payments/outstanding",
                 "/members", "/enquiries", "/trainer/clients"):
        assert owner.get(path).status_code == 200, path
    sub = owner.get("/subscription").json()
    assert sub["usage"]["max_members"] is None and sub["usage"]["max_staff"] is None
    assert sub["quotas"]["ai_questions"]["limit"] == 0


def test_standard_plan_has_workouts_and_chat_but_not_payroll_or_voice(client):
    owner, _ = register_gym(client, plan="standard")
    assert owner.get("/workouts/plans").status_code == 200
    assert owner.get("/expenses").status_code == 200
    assert owner.get("/reports/revenue").status_code == 200
    assert owner.get("/staff/payroll").json()["error"]["code"] == "feature_not_in_plan"
    r = client.post("/api/v1/assistant/voice", headers=owner.h, files={"audio": ("q.m4a", b"\0" * 4000, "audio/mp4")})
    assert r.json()["error"]["code"] == "feature_not_in_plan"
    status = owner.get("/assistant/status").json()
    assert status["in_plan"] is True and status["voice"] is False and status["usage"]["limit"] == 300


def test_member_app_respects_plan(client):
    owner, _ = register_gym(client, plan="basic")
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"])
    member = login(client, m["member"]["phone"], m["temporary_password"])
    assert member.get("/me/member/home").json()["workout_plan"] is None
    assert member.get("/me/member/workout").json()["error"]["code"] == "feature_not_in_plan"
    assert member.get("/me/member/qr").json()["error"]["code"] == "feature_not_in_plan"
    assert member.post("/me/member/payments/online", {"amount": "10.00"}).json()["error"]["code"] \
        in ("feature_disabled", "validation_error")


def test_qr_and_face_attendance_plan_gating_and_permissions(client):
    # Standard: QR allowed, Face locked
    std_owner, _ = register_gym(client, plan="standard")
    std_plan = make_plan(std_owner)
    sm = make_member(std_owner, plan_id=std_plan["id"], payment="1000.00", name="QR Member")
    smember = login(client, sm["member"]["phone"], sm["temporary_password"])
    qr = smember.get("/me/member/qr")
    assert qr.status_code == 200, qr.text
    token = qr.json()["token"]
    ci = std_owner.post("/attendance/qr-check-in", {"token": token})
    assert ci.status_code == 201 and ci.json()["source"] == "qr"
    # Invalid / tampered QR rejected
    assert std_owner.post("/attendance/qr-check-in", {"token": token[:-4] + "0000"}).status_code == 400
    assert std_owner.get("/attendance/face/templates").json()["error"]["code"] == "feature_not_in_plan"

    # Premium: Face enrollment, staff permissions, kiosk matching & deletion (DPDP)
    owner, _ = register_gym(client, plan="premium")
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"], payment="1000.00", name="Face Member")
    mid = m["member"]["id"]
    staff_no_perm, _ = _staff(client, owner, perms=["attendance.view"], name="No Face Staff")
    staff_kiosk, _ = _staff(client, owner, perms=["attendance.face_kiosk", "attendance.face_enroll"], name="Kiosk Staff")
    vec = [0.01 * i for i in range(192)]

    # Without consent -> rejected
    assert owner.post("/attendance/face/enroll", {"member_id": mid, "embedding": vec, "consent": False}).status_code == 400
    # Without staff permission -> rejected
    assert staff_no_perm.get("/attendance/face/templates").status_code == 403
    assert staff_no_perm.post("/attendance/face/enroll", {"member_id": mid, "embedding": vec, "consent": True}).status_code == 403

    # Permitted staff can enroll & run kiosk
    enr = staff_kiosk.post("/attendance/face/enroll", {"member_id": mid, "embedding": vec, "sample_count": 3, "consent": True})
    assert enr.status_code == 201, enr.text
    assert owner.get(f"/members/{mid}").json()["face_enrolled"] is True
    tpls = staff_kiosk.get("/attendance/face/templates").json()["templates"]
    assert len(tpls) == 1 and tpls[0]["member_id"] == mid and len(tpls[0]["embedding"]) == 192
    fci = staff_kiosk.post("/attendance/face/check-in", {"member_id": mid, "confidence": 0.91})
    assert fci.status_code == 200 and fci.json()["status"] == "checked_in"
    # Repeat face scan hits cooldown gracefully (green already checked in)
    fci2 = staff_kiosk.post("/attendance/face/check-in", {"member_id": mid, "confidence": 0.92})
    assert fci2.status_code == 200 and fci2.json()["status"] == "already_checked_in"

    # Cross-gym isolation: another premium gym never sees this template
    other_owner, _ = register_gym(client, plan="premium", name="Other Gym")
    assert other_owner.get("/attendance/face/templates").json()["templates"] == []

    # Erase biometric data
    from conftest import API
    assert client.delete(f"{API}/attendance/face/{mid}", headers=staff_kiosk.h).status_code == 200
    assert owner.get(f"/members/{mid}").json()["face_enrolled"] is False


def test_permanent_gym_qr_and_smart_2h_attendance_session(client, db):
    from datetime import datetime, timezone
    from app.models import Attendance, GymMember
    from app.services import attendance_service as att_svc
    from app.core.deps import TenantContext
    from app.models import Gym, GymUser, User

    # Permanent gym QR (Standard+)
    owner, reg = register_gym(client, plan="standard", name="Iron Club")
    other_owner, _ = register_gym(client, plan="standard", name="Other Club")
    qr1 = owner.get("/gym/attendance-qr")
    qr2 = owner.get("/gym/attendance-qr")
    assert qr1.status_code == 200 and qr1.json()["permanent"] is True
    assert qr1.json()["token"] == qr2.json()["token"]  # permanent forever for this gym
    other_qr = other_owner.get("/gym/attendance-qr").json()["token"]

    plan = make_plan(owner, price="1000.00")
    m = make_member(owner, plan_id=plan["id"], payment="1000.00", name="Morning Member")
    member_actor = login(client, m["member"]["phone"], m["temporary_password"])

    # Wrong gym QR rejected
    assert member_actor.post("/me/member/qr-check-in", {"token": other_qr}).status_code == 400
    # Own gym QR opens session
    res = member_actor.post("/me/member/qr-check-in", {"token": qr1.json()["token"]})
    assert res.status_code == 200 and res.json()["status"] == "checked_in"

    # Smart 2-hour session lifecycle: 8:00 -> 8:10 -> 9:00 -> idle >2h auto-close at 9:00 -> 18:00 new session
    import uuid
    gid = uuid.UUID(reg["gym_id"])
    mid = uuid.UUID(m["member"]["id"])
    gym = db.get(Gym, gid)
    gu = db.query(GymUser).filter_by(gym_id=gid, role="owner").first()
    user = db.get(User, gu.user_id)
    mem = db.get(GymMember, mid)
    ctx = TenantContext(user=user, gym_user=gu, gym=gym, role="owner", features=frozenset(["face_attendance"]))
    # Clear the QR test visit so timeline is exact
    db.query(Attendance).filter_by(gym_id=gid, member_id=mid).delete()
    db.commit()

    t0 = datetime(2026, 12, 29, 2, 30, tzinfo=timezone.utc)   # 8:00 AM IST
    t1 = datetime(2026, 12, 29, 2, 40, tzinfo=timezone.utc)   # 8:10 AM IST
    t2 = datetime(2026, 12, 29, 3, 30, tzinfo=timezone.utc)   # 9:00 AM IST
    t3 = datetime(2026, 12, 29, 12, 30, tzinfo=timezone.utc)  # 6:00 PM IST

    r0 = att_svc.smart_session_check_in(db, ctx, mem, source="face", now=t0)
    assert r0["status"] == "checked_in" and r0["minutes_in"] == 0

    r1 = att_svc.smart_session_check_in(db, ctx, mem, source="face", now=t1)
    assert r1["status"] == "session_updated" and r1["minutes_in"] == 10
    assert r1["attendance_id"] == r0["attendance_id"]

    r2 = att_svc.smart_session_check_in(db, ctx, mem, source="face", now=t2)
    assert r2["status"] == "session_updated" and r2["minutes_in"] == 60
    assert r2["attendance_id"] == r0["attendance_id"]

    # Evening scan (>2 h after 9:00 AM): morning auto-closes at 9:00 AM and evening opens a fresh session
    r3 = att_svc.smart_session_check_in(db, ctx, mem, source="face", now=t3)
    assert r3["status"] == "checked_in" and r3["attendance_id"] != r0["attendance_id"]
    first = db.get(Attendance, uuid.UUID(r0["attendance_id"]))
    assert first.check_out_at == t2


def test_password_reset_permissions_and_detailed_reports(client):
    owner, _ = register_gym(client, plan="standard", name="Peak Fitness")
    staff_no, _ = _staff(client, owner, perms=["members.view"], name="Front Desk")
    staff_yes, staff_yes_info = _staff(client, owner, perms=["members.view", "members.reset_password"], name="Manager")
    plan = make_plan(owner, name="Gold Monthly", price="1500.00")
    m = make_member(owner, plan_id=plan["id"], payment="1500.00", name="Arun Kumar")
    mid = m["member"]["id"]

    # Staff without permission cannot reset member password
    assert staff_no.post(f"/members/{mid}/reset-password", {}).status_code == 403
    # Staff cannot reset another staff member's password (owner-only)
    assert staff_yes.post(f"/staff/{staff_yes_info['id']}/reset-password", {}).status_code == 403

    # Permitted staff can reset member password -> old member token revoked, new password works
    old_member = login(client, m["member"]["phone"], m["temporary_password"])
    r_mem = staff_yes.post(f"/members/{mid}/reset-password", {"new_password": "NewMember1"})
    assert r_mem.status_code == 200 and r_mem.json()["temporary_password"] == "NewMember1"
    assert old_member.get("/auth/me").status_code == 401
    assert login(client, m["member"]["phone"], "NewMember1").get("/auth/me").status_code == 200

    # Owner can reset staff password (auto-generated)
    r_st = owner.post(f"/staff/{staff_no.me['user']['id']}", {})  # ignored; use staff profile id
    st_list = owner.get("/staff").json()
    no_id = next(s["id"] for s in st_list if s["full_name"] == "Front Desk")
    rs = owner.post(f"/staff/{no_id}/reset-password", {})
    assert rs.status_code == 200 and len(rs.json()["temporary_password"]) >= 8
    assert staff_no.get("/auth/me").status_code == 401
    assert login(client, rs.json()["login"], rs.json()["temporary_password"]).get("/auth/me").status_code == 200

    # Detailed collection & attendance report rows
    owner.post("/attendance/check-in", {"member_id": mid})
    day = owner.get("/attendance/day").json()
    assert len(day) == 1 and "duration_minutes" in day[0] and day[0]["updated_at"] is not None

    coll_rep = owner.get("/reports/collections", params={"preset": "month"}).json()
    assert coll_rep["rows"][0]["member"] == "Arun Kumar"
    assert coll_rep["rows"][0]["plan"] == "Gold Monthly"
    assert coll_rep["rows"][0]["phone"] == m["member"]["phone"]
    assert "date" in coll_rep["rows"][0] and "time" in coll_rep["rows"][0]

    att_rep = owner.get("/reports/attendance", params={"preset": "month"}).json()
    assert att_rep["rows"][0]["member"] == "Arun Kumar"
    assert att_rep["rows"][0]["member_code"] == m["member"]["member_code"]
    assert "in_time" in att_rep["rows"][0] and "out_time" in att_rep["rows"][0]
    assert "duration_min" in att_rep["rows"][0] and att_rep["rows"][0]["status"] == "In gym"


class _Fake:
    def __init__(self, fail=False):
        self.fail = fail

    def chat(self, messages, tools=None, max_tokens=800):
        if self.fail:
            from app.integrations.ai.sarvam import AssistantUnavailable
            raise AssistantUnavailable("down")
        return {"role": "assistant", "content": "ok"}


def test_ai_question_quota_and_refund_on_failure(client, db, monkeypatch):
    owner, _ = register_gym(client, plan="standard")
    from app.models import SaasPlan
    std = db.query(SaasPlan).filter_by(code="standard").one()
    std.quotas = {"ai_questions": 2}
    db.commit()
    owner = login(client, owner.me["user"]["email"], "Passw0rd!x")  # fresh context with the new quota
    fake = _Fake()
    app.dependency_overrides[sarvam_factory] = lambda: (lambda: fake)
    try:
        fake.fail = True
        assert owner.post("/assistant/chat", {"message": "a"}).status_code == 502
        assert owner.get("/assistant/status").json()["usage"]["used"] == 0  # failed answers are not counted
        fake.fail = False
        assert owner.post("/assistant/chat", {"message": "a"}).status_code == 200
        assert owner.post("/assistant/chat", {"message": "b"}).status_code == 200
        r = owner.post("/assistant/chat", {"message": "c"})
        assert r.status_code == 429 and r.json()["error"]["code"] == "quota_exceeded"
        assert owner.get("/assistant/status").json()["usage"]["used"] == 2
    finally:
        app.dependency_overrides.pop(sarvam_factory, None)


def test_admin_rejects_unknown_feature_codes(client, db):
    from app.core.security import hash_password
    from app.models import User
    db.add(User(email="root@example.com", full_name="Root", password_hash=hash_password("RootPassw0rd!"),
                is_platform_admin=True))
    db.commit()
    admin = login(client, "root@example.com", "RootPassw0rd!")
    plans = admin.get("/admin/plans").json()
    pid = next(p["id"] for p in (plans["items"] if isinstance(plans, dict) else plans) if p["code"] == "basic")
    assert admin.patch(f"/admin/plans/{pid}", {"feature_flags": ["teleport"]}).status_code == 422
    r = admin.patch(f"/admin/plans/{pid}", {"feature_flags": ["workouts"], "quotas": {"ai_questions": 5}})
    assert r.status_code == 200 and r.json()["feature_flags"] == ["workouts"]


# ------------------------------------------------------------------ renewals and plan changes
def test_renew_starts_after_current_plan_and_collects_payment(client, db):
    owner, _ = register_gym(client)
    monthly = make_plan(owner, name="Monthly", days=30, price="1000.00")
    quarterly = make_plan(owner, name="Quarterly", days=90, price="2700.00")
    today = _today(db, owner)
    start = today - timedelta(days=19)  # joined 19 days ago, like "Jan 1 -> Jan 20"
    m = make_member(owner, plan_id=monthly["id"], payment="1000.00", start_date=start.isoformat())
    mid = m["member"]["id"]
    current_end = start + timedelta(days=29)

    pv = owner.get(f"/members/{mid}/memberships/preview", params={"plan_id": quarterly["id"]}).json()
    assert pv["mode"] == "renew" and pv["start_date"] == (current_end + timedelta(days=1)).isoformat()
    assert pv["end_date"] == (current_end + timedelta(days=90)).isoformat()

    r = owner.post(f"/members/{mid}/memberships", {"plan_id": quarterly["id"], "payment_amount": "1500.00",
                                                   "payment_method": "cash"})
    assert r.status_code == 201, r.text
    new = r.json()
    assert new["start_date"] == pv["start_date"] and new["kind"] == "renewal"
    detail = owner.get(f"/members/{mid}").json()
    assert detail["balance_due"] == "1200.00"  # 2700 - 1500 paid now
    assert any(p["notes"] == "Payment with renewal" for p in detail["payments"])
    # The rest can be collected later from Outstanding
    out = owner.get("/payments/outstanding").json()
    assert [o["balance_due"] for o in out if o["member_id"] == mid] == ["1200.00"]

    bad = owner.post(f"/members/{mid}/memberships", {"plan_id": monthly["id"], "payment_amount": "100.00",
                                                     "payment_method": "upi"})
    assert bad.status_code == 422  # UPI needs a reference


def test_change_plan_now_suggests_credit_for_unused_days(client, db):
    owner, _ = register_gym(client)
    monthly = make_plan(owner, name="Monthly", days=30, price="3000.00")
    pt = owner.post("/membership-plans", {"name": "PT Monthly", "plan_type": "monthly", "duration_days": 30,
                                          "price": "6000.00", "is_personal_training": True}).json()
    assert pt["is_personal_training"] is True
    today = _today(db, owner)
    m = make_member(owner, plan_id=monthly["id"], payment="3000.00",
                    start_date=(today - timedelta(days=9)).isoformat())  # 9 of 30 days used; today moves to the new plan
    mid = m["member"]["id"]
    sub_id = m["subscription_id"]
    pv = owner.get(f"/members/{mid}/memberships/preview",
                   params={"plan_id": pt["id"], "change_from": sub_id}).json()
    assert pv["mode"] == "change" and pv["start_date"] == today.isoformat()
    assert pv["suggested_credit"] == "2100"  # 21 unused days of a fully paid 3000 plan
    assert pv["blocked_reason"] is None

    r = owner.post(f"/memberships/{sub_id}/change-plan", {"plan_id": pt["id"], "discount": "2100.00",
                                                          "payment_amount": "3900.00", "payment_method": "cash"})
    assert r.status_code in (200, 201), r.text
    detail = owner.get(f"/members/{mid}").json()
    assert detail["balance_due"] == "0.00" and detail["is_personal_training"] is True


def test_unpaid_member_suggested_credit_is_never_more_than_paid(client, db):
    owner, _ = register_gym(client)
    monthly = make_plan(owner, days=30, price="3000.00")
    other = make_plan(owner, name="Other", days=30, price="3000.00")
    m = make_member(owner, plan_id=monthly["id"], payment="500.00")
    pv = owner.get(f"/members/{m['member']['id']}/memberships/preview",
                   params={"plan_id": other["id"], "change_from": m["subscription_id"]}).json()
    assert pv["suggested_credit"] == "500" and pv["unpaid_on_current"] == "2500.00"


# ------------------------------------------------------------------ search
def test_search_outstanding_and_payments_by_name_phone_and_id(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="1000.00")
    a = make_member(owner, plan_id=plan["id"], payment="200.00", name="Karthik Raja")
    make_member(owner, plan_id=plan["id"], payment="300.00", name="Priya Devi")
    code, phone = a["member"]["member_code"], a["member"]["phone"]
    for q in ("karthik", phone[-6:], code):
        rows = owner.get("/payments/outstanding", params={"q": q}).json()
        assert [r["member_name"] for r in rows] == ["Karthik Raja"], q
        assert rows[0]["member_code"] == code
        pays = owner.get("/payments", params={"q": q}).json()["items"]
        assert [p["member_name"] for p in pays] == ["Karthik Raja"], q
        assert pays[0]["member_code"] == code and pays[0]["member_phone"] == phone


# ------------------------------------------------------------------ trainers and personal training
def test_trainer_sees_only_own_clients_and_sends_pt_workouts(client, db):
    owner, _ = register_gym(client, plan="standard")
    trainer, trainer_staff = _staff(client, owner, perms=[])  # no members.view at all
    other, _ = _staff(client, owner, perms=[], name="Other Trainer")
    trainer_gu = trainer.me["active_workspace"]["id"]
    general = make_plan(owner, name="Monthly", price="1000.00")
    pt = owner.post("/membership-plans", {"name": "PT", "plan_type": "monthly", "duration_days": 30,
                                          "price": "5000.00", "is_personal_training": True}).json()
    pt_member = make_member(owner, plan_id=pt["id"], name="Anu PT", trainer_id=trainer_gu)
    gen_member = make_member(owner, plan_id=general["id"], name="Bala General", trainer_id=trainer_gu)
    make_member(owner, plan_id=general["id"], name="Chitra Unassigned")

    assert client.get("/api/v1/auth/me", headers=trainer.h).json()["active_workspace"]["is_trainer"] is True
    clients = trainer.get("/trainer/clients").json()
    assert [(c["full_name"], c["is_pt"]) for c in clients] == [("Anu PT", True), ("Bala General", False)]
    assert trainer.get("/members").status_code == 403  # general member list still needs permission
    assert other.get("/trainer/clients").json() == []
    assert other.get(f"/trainer/clients/{pt_member['member']['id']}").status_code == 403

    r = trainer.post(f"/trainer/clients/{pt_member['member']['id']}/sessions",
                     {"title": "Leg day", "workout": "Squats 4x10\nLunges 3x12", "notes": "Warm up 10 min"})
    assert r.status_code == 201, r.text
    session = r.json()
    assert other.patch(f"/trainer/sessions/{session['id']}", {"title": "x y"}).status_code == 403

    member = login(client, pt_member["member"]["phone"], pt_member["temporary_password"])
    home = member.get("/me/member/home").json()
    assert home["pt_today"]["title"] == "Leg day" and home["trainer"]["name"] == "Trainer Tom"
    notes = member.get("/notifications").json()
    items = notes["items"] if isinstance(notes, dict) else notes
    assert any("Leg day" in n["title"] for n in items)
    fb = member.post(f"/me/member/pt-sessions/{session['id']}/feedback", {"status": "done", "feedback": "Tough!"})
    assert fb.status_code == 200 and fb.json()["status"] == "done"
    tnotes = trainer.get("/notifications").json()
    titems = tnotes["items"] if isinstance(tnotes, dict) else tnotes
    assert any("Anu PT" in n["title"] for n in titems)
    detail = trainer.get(f"/trainer/clients/{pt_member['member']['id']}").json()
    assert detail["is_pt"] is True and detail["sessions"][0]["member_feedback"] == "Tough!"
    assert owner.get("/members", params={"trainer_id": trainer_gu}).json()["total"] == 2
    assert owner.get(f"/members/{gen_member['member']['id']}").json()["trainer"]["name"] == "Trainer Tom"


def test_basic_plan_trainers_can_be_assigned_but_pt_workouts_need_standard(client):
    owner, _ = register_gym(client, plan="basic")
    trainer, _ = _staff(client, owner, perms=[])
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"], trainer_id=trainer.me["active_workspace"]["id"])
    assert len(trainer.get("/trainer/clients").json()) == 1
    r = trainer.post(f"/trainer/clients/{m['member']['id']}/sessions", {"title": "Day 1", "workout": "Run"})
    assert r.json()["error"]["code"] == "feature_not_in_plan"


def test_trainer_must_belong_to_the_gym(client):
    owner_a, _ = register_gym(client, name="Gym A")
    owner_b, _ = register_gym(client, name="Gym B")
    trainer_b, _ = _staff(client, owner_b, perms=[])
    r = owner_a.post("/members", {"full_name": "X Y", "phone": next_phone(),
                                  "trainer_id": trainer_b.me["active_workspace"]["id"]})
    assert r.status_code == 404


# ------------------------------------------------------------------ announcements
def test_announcement_defaults_to_everyone(client):
    owner, _ = register_gym(client)
    staff, _ = _staff(client, owner, perms=[])
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"])
    member = login(client, m["member"]["phone"], m["temporary_password"])
    before_staff = staff.get("/notifications/unread-count").json()["count"]
    before_member = member.get("/notifications/unread-count").json()["count"]
    r = owner.post("/announcements", {"title": "Holiday", "body": "Closed on Monday"})
    assert r.status_code == 201 and r.json()["audience"] == "all"
    assert staff.get("/notifications/unread-count").json()["count"] == before_staff + 1
    assert member.get("/notifications/unread-count").json()["count"] == before_member + 1


class _FakePush:
    enabled = True

    def __init__(self):
        self.sent: list[list[str]] = []

    def send(self, tokens, title, body, data=None):
        return "sent" if tokens else "disabled"

    def send_many(self, tokens, title, body, data=None):
        self.sent.append(sorted(tokens))
        return {t for t in tokens if t.startswith("good")}, {t for t in tokens if t.startswith("dead")}


def test_announcement_pushes_after_saving_and_cleans_dead_devices(client, monkeypatch):
    import uuid as _uuid

    from sqlalchemy import select

    import app.services.notification_service as ns
    from app.database.session import SessionLocal
    from app.models import DeviceToken, Notification

    fake = _FakePush()
    monkeypatch.setattr(ns, "push_sender", lambda: fake)
    owner, _ = register_gym(client)
    staff, _ = _staff(client, owner, perms=[])
    plan = make_plan(owner)
    m1 = make_member(owner, plan_id=plan["id"], name="Has Phone")
    m2 = make_member(owner, plan_id=plan["id"], name="Old Phone")
    m3 = make_member(owner, plan_id=plan["id"], name="No App")
    a1 = login(client, m1["member"]["phone"], m1["temporary_password"])
    a2 = login(client, m2["member"]["phone"], m2["temporary_password"])
    login(client, m3["member"]["phone"], m3["temporary_password"])
    db = SessionLocal()
    db.add_all([DeviceToken(user_id=_uuid.UUID(a1.me["user"]["id"]), token="good-1", platform="android"),
                DeviceToken(user_id=_uuid.UUID(a2.me["user"]["id"]), token="dead-2", platform="android"),
                DeviceToken(user_id=_uuid.UUID(staff.me["user"]["id"]), token="good-staff", platform="android")])
    db.commit()

    r = owner.post("/announcements", {"title": "Holiday", "body": "Closed on Monday"})
    assert r.status_code == 201
    assert fake.sent == [["dead-2", "good-1", "good-staff"]]  # one batched send, not one per person

    db.expire_all()
    status = {n.recipient_id: n.push_status for n in db.scalars(
        select(Notification).where(Notification.dedupe_key == f"announcement:{r.json()['id']}"))}
    members = {x.full_name: x.gym_user_id for x in db.scalars(select(GymMember).where(
        GymMember.full_name.in_(["Has Phone", "Old Phone", "No App"])))}
    assert status[members["Has Phone"]] == "sent"
    assert status[members["Old Phone"]] == "failed"
    assert status[members["No App"]] == "not_sent"
    assert len(status) == 4  # three members + the staff member
    assert db.scalar(select(DeviceToken).where(DeviceToken.token == "dead-2")) is None  # uninstalled app removed
    assert db.scalar(select(DeviceToken).where(DeviceToken.token == "good-1")) is not None
    db.close()


# ------------------------------------------------------------------ speed: queries per request
@pytest.fixture
def query_counter():
    counts = {"n": 0}

    def _count(*_):
        counts["n"] += 1

    event.listen(engine, "before_cursor_execute", _count)
    yield counts
    event.remove(engine, "before_cursor_execute", _count)


def test_list_endpoints_use_a_fixed_number_of_queries(client, query_counter):
    owner, _ = register_gym(client)
    plan = make_plan(owner, price="1000.00")
    for i in range(12):
        make_member(owner, plan_id=plan["id"], payment="100.00", name=f"Member {i:02d}")
    for path in ("/payments", "/payments/outstanding", "/members"):
        query_counter["n"] = 0
        assert owner.get(path).status_code == 200
        assert query_counter["n"] <= 8, (path, query_counter["n"])  # not one query per row


# ------------------------------------------------------------------ password recovery without SMS/email
def test_set_password_command_recovers_a_forgotten_owner_password(client, monkeypatch):
    import getpass

    from app.database.session import SessionLocal
    from app.tasks import run as cli

    phone = next_phone("+9163")
    owner, _ = register_gym(client, phone=phone)
    typed = iter(["NewPass123", "NewPass123"])
    monkeypatch.setattr(getpass, "getpass", lambda *_: next(typed))
    db = SessionLocal()
    cli.set_password(db, phone)
    db.close()
    assert owner.get("/auth/me").status_code == 401  # old sessions signed out
    assert login(client, phone, "NewPass123").get("/auth/me").status_code == 200

    typed = iter(["short1", "short1"])
    db = SessionLocal()
    with pytest.raises(SystemExit):
        cli.set_password(db, phone)  # weak password refused, nothing changed
    db.close()
    assert login(client, phone, "NewPass123").get("/auth/me").status_code == 200


def test_login_accepts_indian_numbers_with_or_without_country_code(client):
    register_gym(client, phone="9812345670", password="Passw0rd!x")
    assert login(client, "+919812345670", "Passw0rd!x").get("/auth/me").status_code == 200
    register_gym(client, phone="+919812345671", password="Passw0rd!x")
    assert login(client, "9812345671", "Passw0rd!x").get("/auth/me").status_code == 200
