"use client";

import { useEffect, useState } from "react";
import { PricingTable } from "./PricingTable";
import { Alert, Spinner } from "@/components/ui";
import { api } from "@/lib/api";
import type { SaasPlan } from "@/types/api";

/** Used when server-side pricing could not be fetched (e.g. API unreachable at build time). */
export function PricingFallback() {
  const [plans, setPlans] = useState<SaasPlan[] | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    api<SaasPlan[]>("/public/plans", { auth: false }).then(setPlans).catch(() => setFailed(true));
  }, []);
  if (failed) return <div className="mx-auto max-w-lg"><Alert tone="error">Pricing is temporarily unavailable. Please refresh in a moment.</Alert></div>;
  if (!plans) return <Spinner label="Loading plans" />;
  if (plans.length === 0) return <div className="mx-auto max-w-lg"><Alert>Plans are being updated. Please contact us for pricing.</Alert></div>;
  return <PricingTable plans={plans} />;
}
