# Project status

Last updated 2026-12-22.

## Verified

| Area | How it was verified |
|---|---|
| Plan features and quotas, trainers and PT, renew/change plan with payment, outstanding and payment search | `pytest`: 62 tests pass, including Basic-plan locks, quota race and refund, renew queued after the current plan, change-plan credit, cross-gym trainer rejection, and query-count limits on the busiest lists |
| Flutter app | `flutter analyze` clean (no errors or warnings), `flutter test` 24 pass, release APK builds |
| Backend API: auth, tenancy, members, memberships, payments, refunds/reversals, attendance, staff and permissions, payroll, enquiries, workouts, expenses, notifications, reports, SaaS lifecycle, super-admin, webhooks | `pytest`: 36 tests pass on SQLite, including the Gym A vs Gym B isolation test, forged/replayed/amount-mismatched webhook tests, and trial-expiry read-only mode |
| Migrations | `alembic upgrade`, `check` and `downgrade` on SQLite; offline SQL render for PostgreSQL (JSONB, 40 tables) |
| Website | `tsc --noEmit` clean, `next build` succeeds; served against the live API: pricing from the DB, registration created a trial gym, CSP and CORS behaviour checked; desktop and 390px screenshots reviewed |

## Written but not verified

- New app screens (My clients, send workout, member PT card, renew/change sheet, payment search, plan locks):
  analyzed and unit-tested, but not yet clicked through on a phone against the live API.
- Migration `0002` (plan features, usage counters, PT sessions): tested on SQLite (upgrade, downgrade,
  upgrade). It runs on Neon at the next Render deploy.
- **PostgreSQL test run**: the suite supports `TEST_DATABASE_URL`, but it has only been run on SQLite.
  Run it once against a disposable Neon branch before launch.

## Awaiting credentials (integration code exists, disabled by default)

- Payment gateways (Razorpay, Cashfree): order creation and signature-verified webhooks. Nothing is
  marked paid without a verified webhook.
- Push notifications (FCM), backend and app.
- Email (SMTP) for password-reset codes and notices. In development, codes are written to the server log.
- Object storage (S3-compatible) for logos and expense attachments.

## Not implemented

- SMS provider for OTP/reminders (reset codes go by email only once SMTP is configured).
- Client-side checkout UI: the web owner page and the member app can't yet open a gateway checkout.
  This needs the provider's JS/Flutter SDK once credentials exist.
- Proration when an owner changes SaaS plan mid-period.
- GST: prices are charged as listed; no GST is added or shown on invoices yet.
- AI Lead Line (phone enquiries agent): discussed, not built.
- AI assistant for owners (PILOT, not yet verified end to end): chat and voice through Sarvam AI. Built: 12 read-only, allow-listed tools scoped to the owner's own gym; `/api/v1/assistant/{status,chat,voice}`; the app's "Ask AI" screen with a mic. Tested only against a fake Sarvam client. Not yet tested with a real `SARVAM_API_KEY`, real speech, or the quality of Tamil and Hindi answers. See deployment.md section 6.
- Shared rate-limit store: the limiter is per process, which is fine for a single instance.
- Legal pages: terms and privacy are placeholders and need legal counsel.
- Mobile: CSV export copies to the clipboard (no file save or share); gym settings and logo upload are web/API only.
