# Backend (FastAPI)

## Layout

```
app/
  api/v1/          routers: auth, public, gym, plans, members (+ /memberships), payments, attendance,
                   staff, enquiries, workouts, expenses, notifications (+ /announcements), reports,
                   member_portal (/me/member), subscription, admin, webhooks, tasks
  core/            config (env only), security (Argon2id, JWT), deps (auth + tenant guards), errors, rate limit
  models/          SQLAlchemy 2 models (identity, saas, gym)
  schemas/         Pydantic request/response models
  services/        business logic (memberships, payments, attendance, staff, reports, SaaS lifecycle, ...)
  integrations/    payments (Razorpay, Cashfree), notifications (SMTP, FCM), storage (S3-compatible)
  permissions/     staff permission catalog
  tasks/run.py     CLI: daily | seed | create-admin
alembic/           migrations
tests/             pytest suite (incl. Gym A vs Gym B isolation)
```

## Security model

- **Identity**: one `users` row per person. Passwords hashed with Argon2id. Login by email or phone.
  Failed logins lock the account for 15 minutes after 5 attempts; login, OTP and reset endpoints are
  rate limited. Error messages never reveal whether an account exists.
- **Sessions**: short-lived JWT access token + opaque refresh token (stored hashed). Refresh tokens rotate
  on every use; reusing an old one revokes the whole session. Logout and "sign out everywhere" revoke server-side.
- **Tenancy**: the JWT carries only a session id. The active workspace (gym + role) is stored on the
  server-side session and changed only through `POST /auth/workspace`, which checks membership.
  No endpoint accepts `gym_id` or a role from the client; every query is scoped with the session's gym,
  and records from another gym return 404.
- **Authorization**: owners have every permission; staff have the explicit permissions the owner grants
  (`require_perm`); members only reach `/me/member/*`, which is pinned to their own record.
- **Plan features and quotas** (`app/core/entitlements.py`): each SaaS plan has `feature_flags`
  (workouts, expenses, advanced_reports, payroll, ai_assistant, ai_voice, online_payments) and `quotas`
  (`ai_questions` per month). Gated routers use `Depends(require_feature(...))`, which returns
  `403 feature_not_in_plan`. Quotas are counted in `usage_counters` with an atomic conditional UPDATE, so
  two requests at once cannot both take the last unit; a failed AI answer gives its unit back.
  The super-admin edits flags and quotas per plan; unknown names are rejected.
- **Trainers and PT**: `gym_members.trainer_id` assigns an owner or staff trainer (every plan). A
  membership plan marked `is_personal_training` makes the member a PT client. `/trainer/*` shows a trainer
  only their own clients, and lets them send dated workouts (`pt_sessions`, Standard and above). The member
  marks each one done or missed, with a note.
- **Subscription enforcement**: when a gym's Fitnest subscription is suspended/expired/cancelled, writes
  return `402 subscription_inactive` and data stays readable. Nothing is deleted.
- **Money**: `Numeric(12,2)`, serialized as strings. Payments are never deleted: corrections are
  reversals or refunds with a reason, and every change is written to the audit log.
- Errors use one envelope: `{"error": {"code", "message", "details"}}`. No stack traces leave the server.

## Environment

All configuration is in environment variables (see `backend/.env.example`). In production the app refuses
to start without a strong `JWT_SECRET`, a non-SQLite `DATABASE_URL`, and `DEBUG=false`.

## Scheduled work

`python -m app.tasks.run daily` (or `POST /api/v1/tasks/daily` with header `X-Cron-Token`) refreshes
membership statuses, sends expiry and balance reminders (deduplicated, safe to run more than once a day),
and advances the SaaS subscription lifecycle (trial end, grace period, suspension).

## Tests

```bash
pytest -q                                            # SQLite
TEST_DATABASE_URL=postgresql://... pytest -q         # against a disposable Postgres database
```

The suite includes `tests/test_tenant_isolation.py`: a user of Gym A cannot read or modify any Gym B
record, and a `gym_id` sent in a payload is ignored.

## API documentation

OpenAPI docs are served at `/docs` and `/openapi.json` when `ENVIRONMENT` is not `production`.
