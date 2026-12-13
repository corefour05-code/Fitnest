import type { Metadata } from "next";
import { Check } from "lucide-react";
import { features } from "@/components/marketing/content";
import { LinkButton } from "@/components/ui";

export const metadata: Metadata = { title: "Features" };

export default function FeaturesPage() {
  return (
    <>
      <section className="border-b border-line bg-paper py-16 md:py-20">
        <div className="container max-w-3xl">
          <p className="eyebrow">Features</p>
          <h1 className="h-display mt-3 text-4xl md:text-5xl">Every part of running a gym, in one system.</h1>
          <p className="mt-5 text-lg text-muted">
            From the first enquiry to the hundredth renewal — each module works on the same live data, with permissions you control.
          </p>
        </div>
      </section>
      <section className="py-16">
        <div className="container divide-y divide-line">
          {features.map(({ icon: Icon, title, summary, points }) => (
            <div key={title} className="grid gap-6 py-10 md:grid-cols-[280px_1fr] md:gap-12">
              <div>
                <div className="flex h-10 w-10 items-center justify-center rounded bg-ink"><Icon className="h-5 w-5 text-lime" /></div>
                <h2 className="mt-4 font-display text-xl font-semibold">{title}</h2>
              </div>
              <div>
                <p className="text-[15px] leading-relaxed text-ink/80">{summary}</p>
                <ul className="mt-5 grid gap-2.5 sm:grid-cols-2">
                  {points.map((p) => (
                    <li key={p} className="flex gap-2.5 text-sm text-muted"><Check className="mt-0.5 h-4 w-4 shrink-0 text-success" />{p}</li>
                  ))}
                </ul>
              </div>
            </div>
          ))}
        </div>
      </section>
      <section className="bg-ink py-14 text-white">
        <div className="container flex flex-col items-start justify-between gap-5 md:flex-row md:items-center">
          <h2 className="font-display text-2xl font-semibold">Ready to move your gym onto one platform?</h2>
          <LinkButton href="/register">Register your gym</LinkButton>
        </div>
      </section>
    </>
  );
}
