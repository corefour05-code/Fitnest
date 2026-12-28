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

### Speed: the API and the database must be in the same region

Every database query is a round trip between Render and Neon. In the same region it takes about 1 ms;
across an ocean it takes 150–300 ms, and a screen that needs 5 queries then takes over a second.
Check both regions:
- Render → fitnest-api → **Settings** → Region.
- Neon → your project → **Settings** → Region.

If they differ, move the smaller one. A Render service can't change region: create a new web service
in the right region (New → Blueprint picks `region: singapore` from `render.yaml`), copy every environment
variable, deploy, then point the website's `NEXT_PUBLIC_API_URL`, `CORS_ORIGINS`, UptimeRobot and the app
build (`API_URL`) at the new URL, and delete the old service. A Neon project also can't change region:
create a new project in Singapore and restore a `pg_dump` into it.

### Push notifications (Firebase)

1. https://console.firebase.google.com → Add project (Analytics not needed).
2. Add app → Android → package name `com.fitnest.fitnest` → download `google-services.json` and put it in
   `mobile/android/app/` (it is git-ignored; the build applies the Google Services plugin only when the file exists).
3. Project settings → Service accounts → Generate new private key. In Render set `FCM_ENABLED=true` and
   `FCM_SERVICE_ACCOUNT_JSON` = the whole JSON file contents.
4. Build the app with `--dart-define=FCM_ENABLED=true`.

Without this, announcements still reach everyone in the in-app bell (it refreshes every 45 seconds and
whenever the app is opened), but phones don't get a notification while the app is closed.

### Store builds

Build with `--dart-define=API_URL=https://<api>` and publish through the Play Console and App Store
Connect. Then put the store URLs in the website's `NEXT_PUBLIC_ANDROID_APP_URL` and `NEXT_PUBLIC_IOS_APP_URL`.

## 6. AI assistant (Sarvam AI) — pilot

The key is used only on the server. Never put it in the app, the website or git.

1. Render → fitnest-api → Environment → add `SARVAM_API_KEY` = your key → Save (Render redeploys).
   Optional settings: `SARVAM_TTS_SPEAKER` (voice), `SARVAM_TTS_MODEL` (default `bulbul:v3`),
   `SARVAM_CHAT_MODEL` (default `sarvam-105b`), `ASSISTANT_DAILY_LIMIT` (default 200 questions per gym per day).
2. Check it: the owner app → Overview → **Ask AI**. If the key is missing, the screen says "Assistant not set up yet".
3. Choose a voice: run this locally with the key in `backend/.env`:
   `python -m app.tasks.run voice-samples ta-IN` (or `hi-IN`, `en-IN` …). It writes one MP3 per voice to
   `backend/voice_samples/`. Listen to them and set `SARVAM_TTS_SPEAKER` to the most natural one. To use a
   different voice for each language: `SARVAM_TTS_SPEAKERS={"ta-IN":"name","hi-IN":"name"}`.
4. What is sent to Sarvam: the question, the owner's recent chat turns, and the tool results needed to answer
   (member and staff names, dates and amounts, but not phone numbers or emails). Mention this in your privacy policy.

## Production checklist

- [ ] `ENVIRONMENT=production`, `DEBUG=false`, strong `JWT_SECRET`, `CRON_TOKEN` set
- [ ] `CORS_ORIGINS` lists only your website origins
- [ ] SaaS plan prices reviewed in `/admin` → Plans
- [ ] Terms and privacy pages written by legal counsel
- [ ] Neon backups / point-in-time restore configured
- [ ] Rate limiting: the built-in limiter is per process; with several API instances, add a shared store (e.g. Redis) or rate limiting at the edge
