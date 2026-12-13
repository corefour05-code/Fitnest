import type { Metadata } from "next";
import { ContactForm } from "./ContactForm";
import { config } from "@/lib/config";

export const metadata: Metadata = { title: "Contact" };

export default function ContactPage() {
  return (
    <section className="py-16 md:py-20">
      <div className="container grid gap-12 lg:grid-cols-[1fr_1.2fr]">
        <div>
          <p className="eyebrow">Contact</p>
          <h1 className="h-display mt-3 text-4xl">Talk to the {config.appName} team.</h1>
          <p className="mt-4 max-w-md text-muted">
            Questions about plans, migrating from another system, or setting up multiple locations — send us a message and we&apos;ll reply by email.
          </p>
          {config.supportEmail && (
            <p className="mt-6 text-sm">Existing customers can also email <a className="font-semibold underline underline-offset-4" href={`mailto:${config.supportEmail}`}>{config.supportEmail}</a>.</p>
          )}
        </div>
        <div className="card p-6 md:p-8"><ContactForm /></div>
      </div>
    </section>
  );
}
