import type { Metadata } from "next";
import { Alert } from "@/components/ui";

export const metadata: Metadata = { title: "Terms of service" };

export default function Page() {
  return (
    <section className="py-16">
      <div className="container max-w-3xl space-y-6">
        <h1 className="h-display text-4xl">Terms of service</h1>
        <Alert>
          This document must be drafted and approved by qualified legal counsel before commercial launch.
          Replace this page with the final text.
        </Alert>
      </div>
    </section>
  );
}
