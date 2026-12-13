"""CLI for operational tasks.

  python -m app.tasks.run daily                      # lifecycle + reminders
  python -m app.tasks.run seed                       # seed permission catalogue + default SaaS plans
  python -m app.tasks.run create-admin EMAIL NAME    # create a platform super-admin (prompts for password)
  python -m app.tasks.run voice-samples [LANG] [SPEAKER ...]
        # needs SARVAM_API_KEY: writes one MP3 per voice to ./voice_samples so you can pick the most natural
        # voice, then set SARVAM_TTS_SPEAKER. LANG defaults to ta-IN; speakers default to all bulbul:v3 voices.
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


V3_SPEAKERS = ["shubh", "aditya", "ritu", "priya", "neha", "rahul", "pooja", "rohan", "simran", "kavya", "amit", "dev",
               "ishita", "shreya", "ratan", "varun", "manan", "sumit", "roopa", "kabir", "aayan", "ashutosh",
               "advait", "anand", "tanya", "tarun", "sunny", "mani", "gokul", "vijay", "shruti", "suhani", "mohit",
               "kavitha", "rehan", "soham", "rupali"]

SAMPLE_TEXT = {
    "ta-IN": "வணக்கம்! இன்று நம் ஜிம்மில் நாற்பத்தி இரண்டு பேர் வந்தார்கள். இன்றைய வசூல் பன்னிரண்டாயிரம் ரூபாய்.",
    "hi-IN": "नमस्ते! आज जिम में बयालीस लोग आए। आज का कलेक्शन बारह हज़ार रुपये है।",
    "te-IN": "నమస్కారం! ఈ రోజు జిమ్‌కి నలభై రెండు మంది వచ్చారు. ఈ రోజు వసూలు పన్నెండు వేల రూపాయలు.",
    "kn-IN": "ನಮಸ್ಕಾರ! ಇಂದು ಜಿಮ್‌ಗೆ ನಲವತ್ತೆರಡು ಜನ ಬಂದಿದ್ದಾರೆ. ಇಂದಿನ ಸಂಗ್ರಹ ಹನ್ನೆರಡು ಸಾವಿರ ರೂಪಾಯಿ.",
    "ml-IN": "നമസ്കാരം! ഇന്ന് ജിമ്മിൽ നാൽപ്പത്തിരണ്ട് പേർ വന്നു. ഇന്നത്തെ കളക്ഷൻ പന്ത്രണ്ടായിരം രൂപ.",
    "en-IN": "Hello! Forty two members checked in today, and today's collection is twelve thousand rupees.",
}


def voice_samples(argv: list[str]) -> None:
    from pathlib import Path

    from app.core.config import get_settings
    from app.integrations.ai.sarvam import SarvamClient

    lang = argv[2] if len(argv) > 2 else "ta-IN"
    speakers = argv[3:] or V3_SPEAKERS
    client = SarvamClient()
    out = Path("voice_samples")
    out.mkdir(exist_ok=True)
    text = SAMPLE_TEXT.get(lang, SAMPLE_TEXT["en-IN"])
    model = get_settings().sarvam_tts_model
    for sp in speakers:
        body = {"text": text, "language_code": lang, "model": model, "speaker": sp,
                "speech_sample_rate": 24000, "output_audio_codec": "mp3"}
        r = client.http.post("/text-to-speech", json=body)
        if r.status_code >= 400:
            print(f"{sp}: failed ({r.status_code}) {r.text[:160]}")
            continue
        import base64
        path = out / f"{lang}_{sp}.mp3"
        path.write_bytes(base64.b64decode(r.json()["audios"][0]))
        print(f"{sp}: {path}")
    print("Listen, pick one, then set SARVAM_TTS_SPEAKER=<name> (or SARVAM_TTS_SPEAKERS per language).")


def main(argv: list[str]) -> None:
    if len(argv) > 1 and argv[1] == "voice-samples":
        voice_samples(argv)
        return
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
