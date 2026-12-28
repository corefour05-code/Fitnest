"use client";

import { useState } from "react";
import { Check } from "lucide-react";
import { LinkButton } from "@/components/ui";
import { formatMoney } from "@/lib/format";
import type { SaasPlan } from "@/types/api";

export function PricingTable({ plans, selectable, compact }: { plans: SaasPlan[]; compact?: boolean; selectable?: { selected: string; onSelect: (code: string, cycle: "monthly" | "annual") => void } }) {
  const [cycle, setCycle] = useState<"monthly" | "annual">("monthly");
  const featured = plans.length >= 3 ? plans[Math.floor(plans.length / 2)].code : null;

  return (
    <div>
      <div className="mb-8 flex justify-center">
        <div className="inline-flex rounded border border-line p-1" role="radiogroup" aria-label="Billing period">
          {(["monthly", "annual"] as const).map((c) => (
            <button key={c} role="radio" aria-checked={cycle === c} onClick={() => setCycle(c)}
              className={`rounded px-4 py-1.5 text-sm font-medium capitalize ${cycle === c ? "bg-ink text-white" : "text-muted hover:text-ink"}`}>
              {c === "annual" ? "Annual" : "Monthly"}
            </button>
          ))}
        </div>
      </div>
      <div className={`grid gap-4 ${compact ? "" : plans.length >= 3 ? "md:grid-cols-2 lg:grid-cols-3" : "md:grid-cols-2"}`}>
        {plans.map((p) => {
          const price = cycle === "annual" ? p.price_annual : p.price_monthly;
          const isFeatured = p.code === featured;
          const isSelected = selectable?.selected === p.code;
          const monthlyEquivalent = Number(p.price_annual) / 12;
          const saving = Number(p.price_monthly) * 12 - Number(p.price_annual);
          return (
            <div key={p.code} className={`flex flex-col rounded-md border p-6 ${isSelected ? "border-ink ring-2 ring-ink" : isFeatured ? "border-ink" : "border-line"} bg-white`}>
              <div className="flex items-center justify-between">
                <h3 className="font-display text-lg font-semibold">{p.name}</h3>
                {isFeatured && <span className="rounded bg-lime px-2 py-0.5 text-[11px] font-semibold">Most chosen</span>}
              </div>
              {p.description && <p className="mt-1.5 min-h-[40px] text-sm text-muted">{p.description}</p>}
              <div className="mt-5">
                <span className="tabular font-display text-4xl font-semibold">{formatMoney(price, p.currency)}</span>
                <span className="ml-1 text-sm text-muted">/ {cycle === "annual" ? "year" : "month"}</span>
              </div>
              <p className="tabular mt-1 h-5 text-xs text-muted">
                {cycle === "annual" && saving > 0
                  ? `${formatMoney(monthlyEquivalent, p.currency)}/mo billed annually · save ${formatMoney(saving, p.currency)}`
                  : "Excl. 18% GST · Unlimited members & staff"}
              </p>
              <ul className="mt-5 space-y-2.5 border-t border-line pt-5 text-sm">
                {p.max_members !== null && (
                  <li className="flex gap-2.5"><Check className="mt-0.5 h-4 w-4 shrink-0 text-success" />Up to {p.max_members.toLocaleString("en-IN")} members</li>
                )}
                {p.max_staff !== null && (
                  <li className="flex gap-2.5"><Check className="mt-0.5 h-4 w-4 shrink-0 text-success" />{p.max_staff} staff accounts</li>
                )}
                {p.features.map((f) => <li key={f} className="flex gap-2.5"><Check className="mt-0.5 h-4 w-4 shrink-0 text-success" />{f}</li>)}
              </ul>
              <div className="mt-auto pt-6">
                {selectable ? (
                  <button type="button" onClick={() => selectable.onSelect(p.code, cycle)}
                    className={`h-10 w-full rounded text-sm font-semibold ${isSelected ? "bg-ink text-white" : "border border-line hover:bg-paper"}`}>
                    {isSelected ? "Selected" : `Choose ${p.name}`}
                  </button>
                ) : (
                  <LinkButton href={`/register?plan=${p.code}&cycle=${cycle}`} variant={isFeatured ? "dark" : "outline"} className="w-full">
                    {p.trial_days > 0 ? `Start ${p.trial_days}-day trial` : `Choose ${p.name}`}
                  </LinkButton>
                )}
                {p.trial_days > 0 && !selectable && <p className="mt-2 text-center text-xs text-muted">No charge during the trial</p>}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
}
