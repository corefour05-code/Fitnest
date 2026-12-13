"""CLI for operational tasks.

  python -m app.tasks.run daily                      # lifecycle + reminders
  python -m app.tasks.run seed                       # seed permission catalogue + default SaaS plans
  python -m app.tasks.run create-admin EMAIL NAME    # create a platform super-admin (prompts for password)
"""
import getpass
import sys

from sqlalchemy import select

from app.core.security import hash_password
from app.database.session import SessionLocal
from app.models import Permission, SaasPlan, User
from app.permissions.catalog import PERMISSIONS
from app.services.notification_service import run_daily_reminders
from app.services.saas_service import run_lifecycle

# Initial plans. Prices are placeholders for the platform team to edit in the super-admin UI —
# they are stored in the database, never hard-coded in the apps.
DEFAULT_PLANS = [
    dict(code="basic", name="Basic", description="For single-location gyms getting started.",
         price_monthly=999, price_annual=9990, trial_days=14, max_members=150, max_staff=3, sort_order=1,
         features=["Member management", "Membership plans", "Attendance", "Payments & receipts", "Member app"]),
    dict(code="standard", name="Standard", description="For growing gyms with a team.",
         price_monthly=1999, price_annual=19990, trial_days=14, max_members=600, max_staff=10, sort_order=2,
         features=["Everything in Basic", "Staff & permissions", "Enquiries & follow-ups", "Workout plans",
                   "Reports & CSV export"]),
    dict(code="premium", name="Premium", description="For high-volume gyms that need everything.",
         price_monthly=3999, price_annual=39990, trial_days=14, max_members=None, max_staff=None, sort_order=3,
         features=["Everything in Standard", "Payroll & expenses", "Priority support"]),
]


def seed(db) -> None:
    for code, (cat, desc) in PERMISSIONS.items():
        if not db.get(Permission, code):
            db.add(Permission(code=code, category=cat, description=desc))
    for p in DEFAULT_PLANS:
        if not db.scalar(select(SaasPlan).where(SaasPlan.code == p["code"])):
            db.add(SaasPlan(**p))
    db.commit()


def main(argv: list[str]) -> None:
    cmd = argv[1] if len(argv) > 1 else "help"
    db = SessionLocal()
    try:
        if cmd == "daily":
            print({"saas": run_lifecycle(db), "members": run_daily_reminders(db)})
        elif cmd == "seed":
            seed(db)
            print("seeded")
        elif cmd == "create-admin" and len(argv) >= 4:
            email, name = argv[2].lower(), " ".join(argv[3:])
            pw = getpass.getpass("Password: ")
            if len(pw) < 12:
                sys.exit("Use at least 12 characters for administrator passwords")
            user = db.scalar(select(User).where(User.email == email))
            if user:
                user.is_platform_admin = True
            else:
                db.add(User(email=email, full_name=name, password_hash=hash_password(pw), is_platform_admin=True))
            db.commit()
            print("admin ready")
        else:
            print(__doc__)
    finally:
        db.close()


if __name__ == "__main__":
    main(sys.argv)
