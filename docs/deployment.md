# Deployment

## 1. Database: Neon

Create a project and copy the **pooled** connection string. See `docs/database.md`.

## 2. API: Render

`render.yaml` defines:
- `fitnest-api`: Docker web service from `backend/` with health check `/health`. On start it runs migrations,
  seeds, then starts uvicorn on `$PORT`.
- `fitnest-daily`: cron job at 00:30 UTC running `python -m app.tasks.run daily`.

Steps:
1. Render → New → Blueprint → select the repository.
2. Set the `sync: false` variables on **both** services: `DATABASE_URL`, `JWT_SECRET` (the web service
   generates one, so copy the same value to the cron job), and `CORS_ORIGINS` (website origin(s)).
3. Deploy, then create the first platform admin from the Render shell:
   `python -m app.tasks.run create-admin you@yourdomain.com "Your Name"` (prompts for a password of at least 12 characters).
4. Optional integrations (each stays disabled until configured):

| Integration | Variables |
|---|---|
| Razorpay | `PAYMENT_PROVIDER=razorpay`, `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET`, `RAZORPAY_WEBHOOK_SECRET`; webhook URL `https://<api>/api/v1/webhooks/payments/razorpay` (events `payment.captured`, `payment.failed`) |
| Cashfree | `PAYMENT_PROVIDER=cashfree`, `CASHFREE_APP_ID`, `CASHFREE_SECRET_KEY`; webhook URL `https://<api>/api/v1/webhooks/payments/cashfree` |
| Email | `EMAIL_PROVIDER=smtp`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM` |
| Push | `FCM_ENABLED=true`, `FCM_SERVICE_ACCOUNT_JSON` |
| Uploads | `STORAGE_PROVIDER=s3`, `S3_BUCKET`, `S3_REGION`, `S3_ENDPOINT_URL` (R2/B2), `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` |

Uploads are never written to the container filesystem, because Render disks are ephemeral.

Payments are recorded as successful only after a signature-verified webhook arrives. Without a provider,
checkout returns `503 integration_not_configured`.

## 3. Website

Deploy `website/` to Vercel (or similar) with `NEXT_PUBLIC_API_URL=https://<api>` and
`NEXT_PUBLIC_APP_NAME`. Add the site origin to the API's `CORS_ORIGINS`.

## 4. Monitoring: UptimeRobot

Add an HTTP(s) monitor on `https://<api>/ping` every 5 minutes. `/ping` does not touch the database, so it
keeps a free Render instance awake while letting Neon auto-suspend (saving free compute hours).

`/health` also checks the database: it returns 200 `{"status":"ok","database":"ok"}`, or 503 if the database is
unreachable. Use it for a deeper check (for example a second monitor at a longer interval) once you are on
paid plans.

## 5. Mobile

Build with `--dart-define=API_URL=https://<api>` and publish through the Play Console and App Store
Connect. Then put the store URLs in the website's `NEXT_PUBLIC_ANDROID_APP_URL` and `NEXT_PUBLIC_IOS_APP_URL`.

## Production checklist

- [ ] `ENVIRONMENT=production`, `DEBUG=false`, strong `JWT_SECRET`, `CRON_TOKEN` set
- [ ] `CORS_ORIGINS` lists only your website origins
- [ ] SaaS plan prices reviewed in `/admin` → Plans
- [ ] Terms and privacy pages written by legal counsel
- [ ] Neon backups / point-in-time restore configured
- [ ] Rate limiting: the built-in limiter is per process; with several API instances, add a shared store (e.g. Redis) or rate limiting at the edge
