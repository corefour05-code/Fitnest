from conftest import API, auth, login, make_member, make_plan, register_gym


def test_register_and_owner_role_detection(client):
    owner, reg = register_gym(client)
    assert reg["subscription_status"] == "trial"
    assert owner.me["home"] == "owner"
    assert owner.me["active_workspace"]["role"] == "owner"
    assert "payments.record" in owner.me["active_workspace"]["permissions"]


def test_login_with_phone_and_generic_error(client):
    owner, _ = register_gym(client, phone="+919811112222")
    assert login(client, "+91 98111 12222", "Passw0rd!x").me["home"] == "owner"
    bad = client.post(f"{API}/auth/login", json={"identifier": owner.me["user"]["email"], "password": "nope"})
    missing = client.post(f"{API}/auth/login", json={"identifier": "ghost@example.com", "password": "nope"})
    # Same response whether or not the account exists.
    assert bad.status_code == missing.status_code == 401
    assert bad.json()["error"]["message"] == missing.json()["error"]["message"]


def test_role_submitted_by_client_is_ignored(client):
    register_gym(client, email="o@example.com")
    r = client.post(f"{API}/auth/login", json={"identifier": "o@example.com", "password": "Passw0rd!x",
                                               "role": "admin"})
    assert r.status_code == 200
    assert r.json()["me"]["home"] == "owner"
    assert r.json()["me"]["user"]["is_platform_admin"] is False


def test_lockout_after_failed_attempts(client):
    register_gym(client, email="lock@example.com")
    for _ in range(5):
        client.post(f"{API}/auth/login", json={"identifier": "lock@example.com", "password": "wrong"})
    r = client.post(f"{API}/auth/login", json={"identifier": "lock@example.com", "password": "Passw0rd!x"})
    assert r.status_code == 401 and r.json()["error"]["code"] == "account_locked"


def test_refresh_rotation_and_reuse_detection(client):
    owner, _ = register_gym(client)
    first = owner.tokens["refresh_token"]
    r1 = client.post(f"{API}/auth/refresh", json={"refresh_token": first})
    assert r1.status_code == 200
    second = r1.json()["refresh_token"]
    assert second != first
    # Replaying the consumed token revokes the session entirely.
    assert client.post(f"{API}/auth/refresh", json={"refresh_token": first}).status_code == 401
    assert client.post(f"{API}/auth/refresh", json={"refresh_token": second}).status_code == 401
    assert client.get(f"{API}/auth/me", headers=auth(r1.json()["access_token"])).status_code == 401


def test_logout_revokes_session(client):
    owner, _ = register_gym(client)
    assert owner.get("/auth/me").status_code == 200
    assert owner.post("/auth/logout").status_code == 200
    assert owner.get("/auth/me").status_code == 401
    assert client.post(f"{API}/auth/refresh", json={"refresh_token": owner.tokens["refresh_token"]}).status_code == 401


def test_password_reset_flow(client, monkeypatch):
    sent = {}
    import app.integrations.notifications.messaging as msg
    monkeypatch.setattr(msg, "deliver_password_reset_code", lambda user, code: sent.setdefault("code", code))
    register_gym(client, email="reset@example.com")
    assert client.post(f"{API}/auth/password/forgot", json={"identifier": "reset@example.com"}).status_code == 202
    # Unknown accounts get the identical response.
    assert client.post(f"{API}/auth/password/forgot", json={"identifier": "nobody@example.com"}).status_code == 202
    bad = client.post(f"{API}/auth/password/reset", json={"identifier": "reset@example.com", "code": "000000",
                                                          "new_password": "NewPassw0rd"})
    assert bad.status_code == 400
    ok = client.post(f"{API}/auth/password/reset", json={"identifier": "reset@example.com", "code": sent["code"],
                                                         "new_password": "NewPassw0rd"})
    assert ok.status_code == 200
    assert login(client, "reset@example.com", "NewPassw0rd").me["home"] == "owner"


def test_member_and_staff_role_detection(client):
    owner, _ = register_gym(client)
    plan = make_plan(owner)
    m = make_member(owner, plan_id=plan["id"])
    member = login(client, m["member"]["phone"], m["temporary_password"])
    assert member.me["home"] == "member"
    assert member.me["user"]["must_change_password"] is True
    s = owner.post("/staff", {"full_name": "Ravi", "phone": "+917000000001", "job_title": "Trainer"}).json()
    staff = login(client, "+917000000001", s["temporary_password"])
    assert staff.me["home"] == "staff"
    assert set(staff.me["active_workspace"]["permissions"]) >= {"members.view", "attendance.record"}


def test_multi_workspace_switching(client):
    owner_a, _ = register_gym(client, name="Gym A", email="multi@example.com", phone="+919999900000")
    owner_b, _ = register_gym(client, name="Gym B")
    plan_b = make_plan(owner_b)
    # The same person (same phone) is registered as a member of Gym B -> linked to the existing account.
    res = owner_b.post("/members", {"full_name": "Multi Person", "phone": "+919999900000",
                                    "plan_id": plan_b["id"]}).json()
    assert res["login_linked_existing_account"] is True and res["temporary_password"] is None

    person = login(client, "multi@example.com", "Passw0rd!x")
    assert person.me["home"] == "select_workspace"
    roles = {w["gym_name"]: w for w in person.me["workspaces"]}
    assert roles["Gym A"]["role"] == "owner" and roles["Gym B"]["role"] == "member"
    # Without a selected workspace, tenant APIs are refused.
    assert person.get("/members").status_code == 403

    r = person.post("/auth/workspace", {"workspace_id": roles["Gym B"]["id"]})
    assert r.status_code == 200 and r.json()["me"]["home"] == "member"
    person.tokens = r.json()
    assert person.get("/me/member/home").status_code == 200
    assert person.get("/members").status_code == 403  # member of B cannot administer B

    r = person.post("/auth/workspace", {"workspace_id": roles["Gym A"]["id"]})
    person.tokens = r.json()
    assert person.me["home"] == "owner"
    assert person.get("/members").status_code == 200

    # Cannot select a workspace that belongs to someone else.
    other_ws = owner_b.me["active_workspace"]["id"]
    assert person.post("/auth/workspace", {"workspace_id": other_ws}).status_code == 403


def test_ping_does_not_need_database(client):
    r = client.get("/ping")
    assert r.status_code == 200 and r.json() == {"status": "ok"}
    assert client.head("/ping").status_code == 200
