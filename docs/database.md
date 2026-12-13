# Database (Neon PostgreSQL)

## Connection strings

Neon provides two URLs. Use the **pooled** URL (host contains `-pooler`) for `DATABASE_URL` on the API
and the cron job. The **direct** URL can be used when running migrations by hand. Always keep
`sslmode=require`. Both are secrets: set them only as environment variables.

`postgres://` and `postgresql://` URLs are normalized to the psycopg2 driver automatically.

## Migrations

```bash
cd backend
alembic upgrade head            # apply
alembic check                   # confirms models and migrations agree
alembic revision --autogenerate -m "describe change"   # after changing models; review the file
```

The Docker image runs `alembic upgrade head` and `python -m app.tasks.run seed` before starting the API,
so a deploy applies pending migrations. Seeding is idempotent: it adds missing permissions and creates
the default SaaS plans only if none exist. Plan prices are placeholders; edit them in the admin console.

## Tenancy

Every gym-owned table has an indexed `gym_id`. Isolation is enforced in the application layer (all
queries are scoped by the session's gym). Row-level security is not enabled; it can be added later as
defence in depth.

## Data retention

Members are archived, not deleted. Payments, refunds, attendance corrections and expenses are never hard
deleted: they are reversed or voided with a reason and recorded in `audit_logs`.

## Backups

Neon provides point-in-time restore on paid plans. Configure the retention window that matches your
obligations before going live.
