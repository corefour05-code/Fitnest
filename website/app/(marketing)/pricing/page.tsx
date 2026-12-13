import type { Metadata } from "next";
import { PricingFallback } from "@/components/marketing/PricingFallback";
import { PricingTable } from "@/components/marketing/PricingTable";
import { Alert } from "@/components/ui";
import { apiBase } from "@/lib/config";
import type { SaasPlan } from "@/types/api";

export const metadata: Metadata = { title: "Pricing" };
export const revalidate = 300; // prices are managed by platform admins in the database

async function getPlans(): Promise<SaasPlan[] | null> {
  try {
    const res = await fetch(`${apiBase}/public/plans`, { next: { revalidate: 300 } });
    if (!res.ok) return null;
    return (await res.json()) as SaasPlan[];
  } catch {
    return null;
  }
}

export default async function PricingPage() {
  const plans = await getPlans();
  return (
    <section className="py-16 md:py-20">
      <div className="container">
        <div className="mx-auto max-w-2xl text-center">
          <p className="eyebrow">Pricing</p>
          <h1 className="h-display mt-3 text-4xl md:text-5xl">Plans that grow with your gym.</h1>
          <p className="mt-4 text-muted">Every plan includes the owner, staff and member apps. Prices exclude applicable taxes.</p>
        </div>
        <div className="mt-12">
          {plans === null ? (
            <PricingFallback />
          ) : plans.length === 0 ? (
            <div className="mx-auto max-w-lg"><Alert>Plans are being updated. Please contact us for pricing.</Alert></div>
          ) : (
            <PricingTable plans={plans} />
          )}
        </div>
      </div>
    </section>
  );
}
