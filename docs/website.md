# Website (Next.js)

Public marketing site, gym registration, owner account page and super-admin console.

| Route | Purpose |
|---|---|
| `/` `/features` `/pricing` `/about` `/contact` | Marketing pages. Pricing is read from `GET /api/v1/public/plans` (ISR 5 min, client fallback). |
| `/register` | 4-step gym registration. Creates a trial (or an `incomplete` subscription if trials are disabled), never a paid one. |
| `/login` | Shared sign-in. Owners go to `/dashboard`, platform admins to `/admin`; staff and members are pointed to the mobile app. |
| `/dashboard` | Owner account: subscription and usage, checkout, invoices, onboarding checklist, support. |
| `/admin` | Super-admin: overview, gyms (suspend/reactivate, adjust subscription), SaaS plans, payments, support, settings, audit log. |
| `/terms` `/privacy` | **Placeholders.** Have legal counsel write these before launch. |

## Configuration

`website/.env.example`: `NEXT_PUBLIC_API_URL`, `NEXT_PUBLIC_APP_NAME`, app store links, support email.
`NEXT_PUBLIC_*` values are compiled into the build, so rebuild after changing them.

The API's `CORS_ORIGINS` must include the website origin.

## Security

- Content-Security-Policy and standard security headers are set in `next.config.ts`; `connect-src` is
  limited to the configured API origin.
- Tokens are kept in `sessionStorage` (cleared when the tab closes), and the access token refreshes automatically.
- No secrets are present in the website. All authorization happens on the API.

## Commands

```bash
npm install
npm run dev        # development
npm run build      # production build (type-checks)
npm start          # serve the production build
```

## Hosting

Any Next.js host works (Vercel, Netlify, Render web service). Set the environment variables, build with
`npm run build`, and start with `npm start`.
