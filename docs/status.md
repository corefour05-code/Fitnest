# Project status

Last updated 2026-12-13.

## Verified

| Area | How it was verified |
|---|---|
| Backend API: auth, tenancy, members, memberships, payments, refunds/reversals, attendance, staff and permissions, payroll, enquiries, workouts, expenses, notifications, reports, SaaS lifecycle, super-admin, webhooks | `pytest`: 36 tests pass on SQLite, including the Gym A vs Gym B isolation test, forged/replayed/amount-mismatched webhook tests, and trial-expiry read-only mode |
| Migrations | `alembic upgrade`, `check` and `downgrade` on SQLite; offline SQL render for PostgreSQL (JSONB, 40 tables) |
| Website | `tsc --noEmit` clean, `next build` succeeds; served against the live API: pricing from the DB, registration created a trial gym, CSP and CORS behaviour checked; desktop and 390px screenshots reviewed |

## Written but not verified

- **Flutter app** (`mobile/`): the Flutter SDK was not available in the build environment, so the app
  has **not been compiled, analyzed, run or tested**. Expect small compile fixes on the first
  `flutter analyze`. Platform folders must be generated with `flutter create .` (see `docs/mobile.md`).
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
- AI assistant for owners (PILOT, not yet verified end to end): chat and voice through Sarvam AI. Built: 12 read-only, allow-listed tools scoped to the owner's own gym; `/api/v1/assistant/{status,chat,voice}`; the app's "Ask AI" screen with a mic. Tested only against a fake Sarvam client. Not yet tested with a real `SARVAM_API_KEY`, real speech, or the quality of Tamil and Hindi answers. See deployment.md section 6.
  There is no endpoint and no provider, and **it is not operational**.
- Shared rate-limit store: the limiter is per process, which is fine for a single instance.
- Legal pages: terms and privacy are placeholders and need legal counsel.
- Mobile: CSV export copies to the clipboard (no file save or share); gym settings and logo upload are web/API only.
