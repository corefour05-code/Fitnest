# Fitnest

Multi-tenant gym management SaaS: one Flutter app for owners, staff and members, a Next.js public
website with owner account and super-admin console, and a FastAPI + PostgreSQL backend.

The product name is configurable (`APP_NAME` on the backend, `NEXT_PUBLIC_APP_NAME` on the website,
`--dart-define=APP_NAME=` on mobile).

```
backend/   FastAPI, SQLAlchemy 2, Alembic, pytest            -> docs/backend.md, docs/database.md
website/   Next.js 15, React 19, TypeScript, Tailwind         -> docs/website.md
mobile/    Flutter, Riverpod, GoRouter, Dio                   -> docs/mobile.md
render.yaml  Render blueprint (API web service + daily cron)  -> docs/deployment.md
```

## Quick start (local)

```bash
# 1. API (SQLite is fine for local development)
cd backend
python -m venv .venv && . .venv/Scripts/activate      # Windows; use .venv/bin/activate elsewhere
pip install -r requirements-dev.txt
cp .env.example .env                                   # then set DATABASE_URL and JWT_SECRET
alembic upgrade head
python -m app.tasks.run seed                           # permissions + editable default SaaS plans
python -m app.tasks.run create-admin you@example.com "Your Name"   # prompts for a 12+ char password
uvicorn app.main:app --reload                          # http://localhost:8000/docs
pytest -q

# 2. Website
cd ../website && npm install && cp .env.example .env.local && npm run dev   # http://localhost:3000

# 3. Mobile (requires the Flutter SDK)
cd ../mobile && flutter create . --org com.yourcompany --project-name fitnest   # generates android/ios once
flutter pub get && flutter run --dart-define=API_URL=http://10.0.2.2:8000
```

Register a gym on the website (`/register`), then sign in to the mobile app with the owner's phone or
email. The backend decides the role; there is no role picker.

## Status

See [docs/status.md](docs/status.md) for exactly what is complete, what is verified, and what is
waiting on credentials or further work.
