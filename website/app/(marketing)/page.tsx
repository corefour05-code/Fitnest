import Link from "next/link";
import { ArrowRight, Check, Smartphone, UserCog, Users } from "lucide-react";
import { features } from "@/components/marketing/content";
import { ProductPreview } from "@/components/marketing/ProductPreview";
import { LinkButton } from "@/components/ui";
import { config } from "@/lib/config";

export default function HomePage() {
  return (
    <>
      {/* Hero */}
      <section className="relative overflow-hidden bg-ink text-white">
        <div className="pointer-events-none absolute inset-0 opacity-[0.07]"
          style={{ backgroundImage: "linear-gradient(#fff 1px, transparent 1px), linear-gradient(90deg, #fff 1px, transparent 1px)", backgroundSize: "56px 56px" }} />
        <div className="container relative grid items-center gap-14 pb-24 pt-20 lg:grid-cols-[1fr_1.1fr] lg:pt-28 [&>*]:min-w-0">
          <div>
            <p className="mb-5 inline-flex items-center gap-2 rounded border border-white/15 px-2.5 py-1 text-xs font-medium text-white/70">
              <span className="h-1.5 w-1.5 rounded-full bg-lime" /> Gym management software
            </p>
            <h1 className="font-display text-4xl font-semibold leading-[1.05] tracking-tight md:text-[56px]">
              Run your gym with <span className="text-lime">discipline</span>, not spreadsheets.
            </h1>
            <p className="mt-6 max-w-lg text-[17px] leading-relaxed text-white/65">
              {config.appName} brings members, memberships, payments, attendance, staff and reports into one platform —
              with a single app that gives owners, staff and members exactly the view they need.
            </p>
            <div className="mt-9 flex flex-wrap gap-3">
              <LinkButton href="/register" size="lg">Register your gym <ArrowRight className="h-4 w-4" /></LinkButton>
              <LinkButton href="/features" size="lg" variant="outlineDark">Explore features</LinkButton>
            </div>
          </div>
          <ProductPreview />
        </div>
      </section>

      {/* One app, three roles */}
      <section className="border-b border-line py-20">
        <div className="container">
          <div className="max-w-2xl">
            <p className="eyebrow">One app. Three experiences.</p>
            <h2 className="h-display mt-3 text-3xl md:text-4xl">Everyone signs in the same way. Everyone sees what&apos;s theirs.</h2>
            <p className="mt-4 text-muted">
              There is no role picker. After sign-in, {config.appName} identifies whether the person is an owner, a staff
              member or a member and opens the right workspace — and people who belong to more than one gym can switch without signing out.
            </p>
          </div>
          <div className="mt-12 grid gap-px overflow-hidden rounded-md border border-line bg-line md:grid-cols-3">
            {[
              { icon: Smartphone, role: "Owners", body: "Business overview, collections, outstanding balances, renewals, staff, settings and reports." },
              { icon: UserCog, role: "Staff", body: "Only the modules the owner has granted — registration, check-ins, payments or enquiries." },
              { icon: Users, role: "Members", body: "Membership status and days remaining, visits, payments, workout plan and gym announcements." },
            ].map(({ icon: Icon, role, body }) => (
              <div key={role} className="bg-white p-7">
                <Icon className="h-5 w-5 text-ink" strokeWidth={1.75} />
                <h3 className="mt-4 font-display text-lg font-semibold">{role}</h3>
                <p className="mt-2 text-sm leading-relaxed text-muted">{body}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* Features */}
      <section className="bg-paper py-20">
        <div className="container">
          <div className="flex flex-col justify-between gap-4 md:flex-row md:items-end">
            <div className="max-w-xl">
              <p className="eyebrow">Everything a gym runs on</p>
              <h2 className="h-display mt-3 text-3xl md:text-4xl">Built around the daily work of a gym.</h2>
            </div>
            <Link href="/features" className="inline-flex items-center gap-1.5 text-sm font-semibold">All features <ArrowRight className="h-4 w-4" /></Link>
          </div>
          <div className="mt-12 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {features.slice(0, 6).map(({ icon: Icon, title, summary }) => (
              <div key={title} className="card p-6">
                <div className="flex h-9 w-9 items-center justify-center rounded bg-ink"><Icon className="h-4 w-4 text-lime" strokeWidth={2} /></div>
                <h3 className="mt-5 font-semibold">{title}</h3>
                <p className="mt-2 text-sm leading-relaxed text-muted">{summary}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* Benefits */}
      <section className="py-20">
        <div className="container grid gap-12 lg:grid-cols-2">
          <div>
            <p className="eyebrow">For gym owners</p>
            <h2 className="h-display mt-3 text-3xl md:text-4xl">Know where every rupee and every member stands.</h2>
            <p className="mt-4 max-w-lg text-muted">
              Collections, recognised revenue, refunds and outstanding balances are reported separately, so you always
              read the numbers correctly. Financial records are never silently deleted — corrections leave an audit trail.
            </p>
          </div>
          <ul className="grid gap-3 sm:grid-cols-2">
            {["Renewal reminders sent automatically", "Partial payments and balances tracked per membership", "Staff can only do what you allow",
              "Every change recorded in an audit log", "Data stays yours if a subscription lapses", "Works for one location or many gyms"].map((b) => (
              <li key={b} className="flex gap-3 rounded-md border border-line p-4 text-sm">
                <Check className="mt-0.5 h-4 w-4 shrink-0 text-success" /> {b}
              </li>
            ))}
          </ul>
        </div>
      </section>

      {/* CTA */}
      <section className="bg-ink py-16 text-white">
        <div className="container flex flex-col items-start justify-between gap-6 md:flex-row md:items-center">
          <div>
            <h2 className="font-display text-2xl font-semibold md:text-3xl">Set up your gym today.</h2>
            <p className="mt-2 text-white/60">Choose a plan, create your workspace and start adding members.</p>
          </div>
          <div className="flex flex-wrap gap-3">
            <LinkButton href="/pricing" variant="outlineDark">See pricing</LinkButton>
            <LinkButton href="/register">Register your gym</LinkButton>
          </div>
        </div>
      </section>
    </>
  );
}
