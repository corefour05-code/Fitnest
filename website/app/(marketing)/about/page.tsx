import type { Metadata } from "next";
import { config } from "@/lib/config";

export const metadata: Metadata = { title: "About" };

const principles = [
  ["Clarity over decoration", "Owners make decisions from their dashboards, so every number is labelled precisely — collections are never presented as profit."],
  ["Security by default", "Each gym's data is isolated and every request is checked against the person's role and permissions on the server."],
  ["Nothing silently disappears", "Payments are corrected through refunds and reversals with an audit trail. Lapsed subscriptions become read-only — data is never deleted."],
  ["One app, the right view", "Owners, staff and members use the same app. What they see is decided by who they are, not by a menu they pick."],
];

export default function AboutPage() {
  return (
    <>
      <section className="border-b border-line bg-paper py-16 md:py-20">
        <div className="container max-w-3xl">
          <p className="eyebrow">About</p>
          <h1 className="h-display mt-3 text-4xl md:text-5xl">Software for the people who keep gyms running.</h1>
          <p className="mt-5 text-lg leading-relaxed text-muted">
            {config.appName} is a cloud platform for independent gyms and fitness studios. It replaces registers,
            spreadsheets and scattered messages with one system for memberships, payments, attendance, staff and members.
          </p>
        </div>
      </section>
      <section className="py-16">
        <div className="container grid gap-12 lg:grid-cols-[1fr_1.4fr]">
          <div>
            <h2 className="h-display text-2xl">What we believe</h2>
            <p className="mt-3 text-muted">The principles behind how the product is designed and built.</p>
          </div>
          <dl className="grid gap-px overflow-hidden rounded-md border border-line bg-line sm:grid-cols-2">
            {principles.map(([t, d]) => (
              <div key={t} className="bg-white p-6">
                <dt className="font-semibold">{t}</dt>
                <dd className="mt-2 text-sm leading-relaxed text-muted">{d}</dd>
              </div>
            ))}
          </dl>
        </div>
      </section>
    </>
  );
}
