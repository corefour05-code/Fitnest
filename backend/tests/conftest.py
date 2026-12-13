import os
import tempfile

# Configure before the app (and its engine) is imported.
_tmp = tempfile.mkdtemp(prefix="fitnest-test-")
os.environ["DATABASE_URL"] = os.environ.get("TEST_DATABASE_URL", f"sqlite:///{_tmp}/test.db")
os.environ["ENVIRONMENT"] = "test"
os.environ["CRON_TOKEN"] = "test-cron-token"
os.environ["JWT_SECRET"] = "test-secret-" + "x" * 40
os.environ["PAYMENT_PROVIDER"] = "none"

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app.core.rate_limit import limiter  # noqa: E402
from app.database.session import SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402
from app.models import Base  # noqa: E402
from app.tasks.run import seed  # noqa: E402

API = "/api/v1"


@pytest.fixture(autouse=True)
def fresh_db():
    Base.metadata.drop_all(engine)
    Base.metadata.create_all(engine)
    db = SessionLocal()
    seed(db)
    db.close()
    limiter.reset()
    from app.core.config import get_settings
    get_settings.cache_clear()
    yield


@pytest.fixture
def client():
    return TestClient(app)


@pytest.fixture
def db():
    s = SessionLocal()
    yield s
    s.close()


def auth(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}


class Actor:
    """A logged-in API user."""

    def __init__(self, client: TestClient, tokens: dict):
        self.client = client
        self.tokens = tokens

    @property
    def h(self):
        return auth(self.tokens["access_token"])

    @property
    def me(self):
        return self.tokens["me"]

    def get(self, path, **kw):
        return self.client.get(API + path, headers=self.h, **kw)

    def post(self, path, json=None, **kw):
        return self.client.post(API + path, json=json, headers=self.h, **kw)

    def patch(self, path, json=None):
        return self.client.patch(API + path, json=json, headers=self.h)

    def put(self, path, json=None):
        return self.client.put(API + path, json=json, headers=self.h)


def login(client, identifier, password) -> Actor:
    r = client.post(f"{API}/auth/login", json={"identifier": identifier, "password": password})
    assert r.status_code == 200, r.text
    return Actor(client, r.json())


_counter = {"n": 0}


def register_gym(client, name="Iron Temple", plan="standard", email=None, phone=None, password="Passw0rd!x"):
    _counter["n"] += 1
    n = _counter["n"]
    email = email or f"owner{n}@example.com"
    phone = phone or f"+91900000{n:04d}"
    r = client.post(f"{API}/public/register-gym", json={
        "owner_name": f"Owner {n}", "owner_email": email, "owner_phone": phone, "password": password,
        "gym_name": name, "city": "Chennai", "state": "Tamil Nadu", "address": "1 Main Road",
        "plan_code": plan, "billing_cycle": "monthly", "accept_terms": True})
    assert r.status_code == 201, r.text
    return login(client, email, password), r.json()


def make_plan(owner: Actor, name="Monthly", days=30, price="1500.00") -> dict:
    r = owner.post("/membership-plans", {"name": name, "plan_type": "monthly", "duration_days": days, "price": price})
    assert r.status_code == 201, r.text
    return r.json()


_phone = {"n": 0}


def next_phone(prefix="+9180") -> str:
    _phone["n"] += 1
    return f"{prefix}{_phone['n']:08d}"


def make_member(owner: Actor, plan_id=None, payment=None, name="Asha Rao", create_login=True, **extra) -> dict:
    body = {"full_name": name, "phone": next_phone(), "create_login": create_login, **extra}
    if plan_id:
        body["plan_id"] = plan_id
    if payment:
        body["initial_payment"], body["payment_method"] = payment, "cash"
    r = owner.post("/members", body)
    assert r.status_code == 201, r.text
    return r.json()
