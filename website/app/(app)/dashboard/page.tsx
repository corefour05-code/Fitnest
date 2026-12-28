"use client";

import { useCallback, useEffect, useState } from "react";
import { CheckCircle2, Circle, Smartphone } from "lucide-react";
import { AppHeader } from "@/components/app/AppHeader";
import { useSession } from "@/components/app/useSession";
import { Alert, Badge, Button, EmptyState, Field, Input, LinkButton, Spinner, Textarea } from "@/components/ui";
import { ApiError, api, selectWorkspace } from "@/lib/api";
import { config } from "@/lib/config";
import { formatDate, formatMoney } from "@/lib/format";
import type { SaasPlan } from "@/types/api";

interface Subscription {
  status: string; billing_cycle: string;
  plan: { code: string; name: string; price_monthly: string; price_annual: string; currency: string; features: string[] };
  trial_ends_at: string | null; current_period_end: string | null; grace_ends_at: string | null; cancel_at_period_end: boolean;
  usage: { members: number; max_members: number | null; staff: number; max_staff: number | null };
  feature_flags?: string[];
  all_features?: Record<string, string>;
  quotas?: Record<string, { used: number; limit: number | null; label: string }>;
  write_allowed: boolean;
  payment_gateway_configured?: boolean;
  simulated_payments_enabled?: boolean;
}
interface Invoice { invoice_no: string; amount: string; currency: string; status: string; billing_cycle: string; created_at: string; paid_at: string | null; failure_reason: string | null }
interface Onboarding { completed: boolean; steps: { key: string; label: string; done: boolean; optional?: boolean }[] }
interface Support { id: string; subject: string; status: string; admin_response: string | null; created_at: string }

/** Owner account area on the web: Fitnest subscription, billing, onboarding and support.
 *  Day-to-day gym operations happen in the mobile app. */
export default function OwnerAccountPage() {
  const me = useSession(["owner"]);
  const [sub, setSub] = useState<Subscription | null>(null);
  const [invoices, setInvoices] = useState<Invoice[]>([]);
  const [onboarding, setOnboarding] = useState<Onboarding | null>(null);
  const [support, setSupport] = useState<Support[]>([]);
  const [plans, setPlans] = useState<SaasPlan[]>([]);
  const [error, setError] = useState("");

  const load = useCallback(async () => {
    try {
      const [s, i, o, sp, p] = await Promise.all([
        api<Subscription>("/subscription"), api<Invoice[]>("/subscription/invoices"), api<Onboarding>("/gym/onboarding"),
        api<Support[]>("/subscription/support"), api<SaasPlan[]>("/public/plans", { auth: false }),
      ]);
      setSub(s); setInvoices(i); setOnboarding(o); setSupport(sp); setPlans(p);
    } catch (e) {
      setError((e as ApiError).message);
    }
  }, []);

  useEffect(() => { if (me) load(); }, [me, load]);

  if (!me) return <Spinner />;
  const ws = me.active_workspace!;
  const ownerWorkspaces = me.workspaces.filter((w) => w.role === "owner");

  return (
    <div className="min-h-screen bg-paper">
      <AppHeader context={ws.gym_name} name={me.user.full_name} />
      <main className="container space-y-6 py-8">
        <div className="flex flex-col justify-between gap-4 md:flex-row md:items-end">
          <div>
            <p className="eyebrow">Account</p>
            <h1 className="h-display mt-1 text-2xl">{ws.gym_name}</h1>
          </div>
          {ownerWorkspaces.length > 1 && (
            <select aria-label="Switch gym" className="h-9 rounded border border-line bg-white px-3 text-sm" value={ws.id}
              onChange={(e) => selectWorkspace(e.target.value).then(() => location.reload())}>
              {ownerWorkspaces.map((w) => <option key={w.id} value={w.id}>{w.gym_name}</option>)}
            </select>
          )}
        </div>

        {error && <Alert tone="error">{error}</Alert>}
        {!sub ? <Spinner /> : (
          <>
            {!sub.write_allowed && (
              <Alert tone="error">Your subscription is {sub.status.replace("_", " ")}. Your data is safe and visible, but changes are disabled until you renew.</Alert>
            )}
            <div className="grid gap-6 lg:grid-cols-[1.3fr_1fr]">
              <SubscriptionCard sub={sub} plans={plans} onChange={load} />
              <div className="space-y-6">
                <AppCard />
                {onboarding && <OnboardingCard data={onboarding} />}
              </div>
            </div>
            <InvoicesCard invoices={invoices} />
            <SupportCard items={support} onCreated={load} />
          </>
        )}
      </main>
    </div>
  );
}

function SubscriptionCard({ sub, plans, onChange }: { sub: Subscription; plans: SaasPlan[]; onChange: () => void }) {
  const [plan, setPlan] = useState(sub.plan.code);
  const [cycle, setCycle] = useState<"monthly" | "annual">(sub.billing_cycle === "annual" ? "annual" : "monthly");
  const [busy, setBusy] = useState(false);
  const [showSim, setShowSim] = useState(false);
  const [simMethod, setSimMethod] = useState<"upi" | "card" | "netbanking">("upi");
  const [msg, setMsg] = useState<{ tone: "error" | "success" | "info"; text: string } | null>(null);
  const chosen = plans.find((p) => p.code === plan);
  const amount = chosen ? (cycle === "annual" ? chosen.price_annual : chosen.price_monthly) : "0";
  const aiQuota = sub.quotas?.ai_questions;

  async function checkout() {
    if (sub.simulated_payments_enabled) {
      setMsg(null);
      setShowSim(true);
      return;
    }
    setBusy(true); setMsg(null);
    try {
      const res = await api<{ invoice_no: string; provider: string }>("/subscription/checkout", { method: "POST", json: { plan_code: plan, billing_cycle: cycle } });
      // The gateway's client SDK completes payment; activation happens only after the verified webhook.
      setMsg({ tone: "info", text: `Invoice ${res.invoice_no} created. Complete payment in the ${res.provider} checkout; your plan activates once the payment is confirmed.` });
      onChange();
    } catch (e) {
      setMsg({ tone: "error", text: (e as ApiError).message });
    } finally { setBusy(false); }
  }

  async function confirmSimulatedPayment() {
    setBusy(true); setMsg(null);
    try {
      const res = await api<{ invoice_no: string; plan_name: string; current_period_end: string }>("/subscription/simulate-payment", {
        method: "POST", json: { plan_code: plan, billing_cycle: cycle },
      });
      setShowSim(false);
      setMsg({ tone: "success", text: `Simulated payment complete (${res.invoice_no}). ${res.plan_name} is now active until ${formatDate(res.current_period_end)}.` });
      onChange();
    } catch (e) {
      setMsg({ tone: "error", text: (e as ApiError).message });
    } finally { setBusy(false); }
  }

  async function cancel() {
    if (!confirm("Cancel your subscription? You keep access until the end of the paid period. Your data is not deleted.")) return;
    setBusy(true);
    try { await api("/subscription/cancel", { method: "POST" }); onChange(); } catch (e) { setMsg({ tone: "error", text: (e as ApiError).message }); } finally { setBusy(false); }
  }

  const meter = (used: number, max: number | null) => (
    <div className="mt-1.5 h-1.5 rounded bg-paper">
      <div className={`h-full rounded ${max && used / max > 0.9 ? "bg-warning" : "bg-ink"}`} style={{ width: max ? `${Math.min(100, (used / max) * 100)}%` : "8%" }} />
    </div>
  );

  return (
    <section className="card p-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <p className="text-sm text-muted">Current plan</p>
          <p className="h-display mt-1 text-xl">{sub.plan.name}</p>
        </div>
        <Badge status={sub.status} />
      </div>
      <dl className="mt-5 grid grid-cols-2 gap-4 text-sm">
        {sub.status === "trial" && <Item k="Trial ends" v={formatDate(sub.trial_ends_at)} />}
        {sub.current_period_end && <Item k={sub.cancel_at_period_end ? "Access ends" : "Renews on"} v={formatDate(sub.current_period_end)} />}
        {sub.status === "past_due" && <Item k="Grace period ends" v={formatDate(sub.grace_ends_at)} />}
        <Item k="Billing" v={sub.billing_cycle === "annual" ? "Annual" : "Monthly"} />
      </dl>
      <div className="mt-5 grid gap-4 sm:grid-cols-2">
        <div><p className="tabular text-sm"><b>{sub.usage.members}</b> / {sub.usage.max_members ?? "Unlimited"} members</p>{meter(sub.usage.members, sub.usage.max_members)}</div>
        <div><p className="tabular text-sm"><b>{sub.usage.staff}</b> / {sub.usage.max_staff ?? "Unlimited"} staff</p>{meter(sub.usage.staff, sub.usage.max_staff)}</div>
      </div>
      {aiQuota && (
        <div className="mt-4">
          <p className="tabular text-sm"><b>{aiQuota.used}</b> / {aiQuota.limit === null ? "Unlimited" : aiQuota.limit} AI questions this month</p>
          {meter(aiQuota.used, aiQuota.limit)}
        </div>
      )}
      {sub.feature_flags && sub.feature_flags.length > 0 && (
        <div className="mt-5 flex flex-wrap gap-1.5">
          {sub.feature_flags.map((flag) => (
            <span key={flag} className="rounded bg-paper px-2 py-0.5 text-xs font-medium text-ink">
              {sub.all_features?.[flag] ?? flag}
            </span>
          ))}
        </div>
      )}

      <div className="mt-6 border-t border-line pt-5">
        <div className="flex flex-wrap items-center gap-2">
          <p className="text-sm font-semibold">{sub.status === "active" ? "Change plan or renew" : "Choose a plan and pay"}</p>
          {sub.simulated_payments_enabled && (
            <span className="rounded bg-lime px-2 py-0.5 text-[11px] font-semibold text-ink">Simulation mode</span>
          )}
        </div>
        <div className="mt-3 grid gap-3 sm:grid-cols-[1fr_auto_auto]">
          <select aria-label="Plan" value={plan} onChange={(e) => setPlan(e.target.value)} className="h-10 rounded border border-line bg-white px-3 text-sm">
            {plans.map((p) => <option key={p.code} value={p.code}>{p.name} — {formatMoney(cycle === "annual" ? p.price_annual : p.price_monthly, p.currency)}/{cycle === "annual" ? "yr" : "mo"}</option>)}
          </select>
          <select aria-label="Billing period" value={cycle} onChange={(e) => setCycle(e.target.value as "monthly" | "annual")} className="h-10 rounded border border-line bg-white px-3 text-sm">
            <option value="monthly">Monthly</option><option value="annual">Annual</option>
          </select>
          <Button variant="dark" loading={busy} onClick={checkout} disabled={!chosen}>
            {sub.simulated_payments_enabled ? "Simulate pay " : "Pay "}
            {chosen ? formatMoney(amount, chosen.currency) : ""}
          </Button>
        </div>
        <p className="mt-2 text-xs text-muted">
          {sub.simulated_payments_enabled
            ? "No live payment gateway is connected yet. Clicking above opens a demo checkout to test plan activation immediately."
            : "A new plan takes effect when payment is confirmed. Prices exclude 18% GST."}
        </p>
        {msg && <div className="mt-3"><Alert tone={msg.tone}>{msg.text}</Alert></div>}
        {["active", "trial", "past_due"].includes(sub.status) && !sub.cancel_at_period_end && (
          <button onClick={cancel} className="mt-4 text-sm font-medium text-danger hover:underline">Cancel subscription</button>
        )}
      </div>

      {showSim && chosen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-ink/50 p-4" role="dialog" aria-modal aria-labelledby="sim-title">
          <div className="w-full max-w-md rounded-md bg-white p-6 shadow-xl">
            <div className="flex items-center justify-between gap-2">
              <h3 id="sim-title" className="h-display text-lg">Demo Checkout</h3>
              <span className="rounded bg-lime px-2 py-0.5 text-[11px] font-semibold text-ink">No real charge</span>
            </div>
            <p className="mt-1 text-sm text-muted">Simulated subscription payment for testing while Razorpay/Cashfree is not connected.</p>
            <div className="mt-4 rounded border border-line bg-paper p-4 text-sm">
              <div className="flex justify-between"><span>Plan</span><span className="font-semibold">{chosen.name} ({cycle})</span></div>
              <div className="mt-2 flex justify-between"><span>Subtotal</span><span className="tabular">{formatMoney(amount, chosen.currency)}</span></div>
              <div className="mt-1 flex justify-between text-xs text-muted"><span>GST (18%, shown for reference)</span><span className="tabular">{formatMoney(String(Math.round(Number(amount) * 0.18)), chosen.currency)}</span></div>
              <div className="mt-3 flex justify-between border-t border-line pt-2 font-semibold"><span>Simulated charge</span><span className="tabular">{formatMoney(amount, chosen.currency)}</span></div>
            </div>
            <div className="mt-4">
              <p className="mb-2 text-xs font-semibold uppercase tracking-wider text-muted">Mock payment method</p>
              <div className="grid grid-cols-3 gap-2">
                {([["upi", "UPI"], ["card", "Card"], ["netbanking", "Bank"]] as const).map(([m, label]) => (
                  <button key={m} type="button" onClick={() => setSimMethod(m)}
                    className={`rounded border py-2 text-sm font-medium ${simMethod === m ? "border-ink bg-ink text-white" : "border-line bg-white hover:bg-paper"}`}>
                    {label}
                  </button>
                ))}
              </div>
            </div>
            <div className="mt-6 flex justify-end gap-2">
              <Button variant="ghost" onClick={() => setShowSim(false)}>Cancel</Button>
              <Button variant="dark" loading={busy} onClick={confirmSimulatedPayment}>Complete simulated payment</Button>
            </div>
          </div>
        </div>
      )}
    </section>
  );
}

function Item({ k, v }: { k: string; v: string }) {
  return <div><dt className="text-muted">{k}</dt><dd className="tabular mt-0.5 font-medium">{v}</dd></div>;
}

function AppCard() {
  return (
    <section className="card flex gap-4 bg-ink p-6 text-white">
      <Smartphone className="h-5 w-5 shrink-0 text-lime" />
      <div>
        <p className="font-semibold">Manage your gym in the app</p>
        <p className="mt-1 text-sm text-white/60">Members, payments, attendance, staff and reports live in the {config.appName} app. Sign in with the same email or mobile number.</p>
        <div className="mt-4 flex gap-2">
          {config.androidAppUrl && <LinkButton href={config.androidAppUrl} size="sm">Android</LinkButton>}
          {config.iosAppUrl && <LinkButton href={config.iosAppUrl} size="sm">iOS</LinkButton>}
          {!config.androidAppUrl && !config.iosAppUrl && <span className="text-xs text-white/40">Store links will appear here once the app is published.</span>}
        </div>
      </div>
    </section>
  );
}

function OnboardingCard({ data }: { data: Onboarding }) {
  const done = data.steps.filter((s) => s.done).length;
  return (
    <section className="card p-6">
      <div className="flex items-center justify-between">
        <p className="font-semibold">Setup checklist</p>
        <span className="tabular text-sm text-muted">{done}/{data.steps.length}</span>
      </div>
      <ul className="mt-4 space-y-2.5">
        {data.steps.map((s) => (
          <li key={s.key} className="flex items-center gap-2.5 text-sm">
            {s.done ? <CheckCircle2 className="h-4 w-4 text-success" /> : <Circle className="h-4 w-4 text-line" />}
            <span className={s.done ? "text-muted line-through" : ""}>{s.label}</span>
            {s.optional && !s.done && <span className="text-xs text-muted">Optional</span>}
          </li>
        ))}
      </ul>
      <p className="mt-4 text-xs text-muted">Complete these steps in the mobile app.</p>
    </section>
  );
}

function InvoicesCard({ invoices }: { invoices: Invoice[] }) {
  return (
    <section className="card">
      <div className="border-b border-line px-6 py-4"><p className="font-semibold">Billing history</p></div>
      {invoices.length === 0 ? <div className="p-6"><EmptyState title="No invoices yet" body="Invoices appear here when you purchase or renew a plan." /></div> : (
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead className="bg-paper text-left text-xs uppercase tracking-wider text-muted">
              <tr><th className="px-6 py-2.5 font-medium">Invoice</th><th className="px-6 py-2.5 font-medium">Date</th><th className="px-6 py-2.5 font-medium">Period</th><th className="px-6 py-2.5 text-right font-medium">Amount</th><th className="px-6 py-2.5 font-medium">Status</th></tr>
            </thead>
            <tbody className="divide-y divide-line">
              {invoices.map((i) => (
                <tr key={i.invoice_no}>
                  <td className="px-6 py-3 font-medium">{i.invoice_no}</td>
                  <td className="px-6 py-3 text-muted">{formatDate(i.created_at)}</td>
                  <td className="px-6 py-3 capitalize text-muted">{i.billing_cycle}</td>
                  <td className="tabular px-6 py-3 text-right">{formatMoney(i.amount, i.currency)}</td>
                  <td className="px-6 py-3"><Badge status={i.status} />{i.failure_reason && <span className="ml-2 text-xs text-muted">{i.failure_reason}</span>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function SupportCard({ items, onCreated }: { items: Support[]; onCreated: () => void }) {
  const [subject, setSubject] = useState("");
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState("");

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (subject.trim().length < 3 || message.trim().length < 5) return setErr("Add a subject and a short description.");
    setBusy(true); setErr("");
    try {
      await api("/subscription/support", { method: "POST", json: { subject, message } });
      setSubject(""); setMessage(""); onCreated();
    } catch (e) { setErr((e as ApiError).message); } finally { setBusy(false); }
  }

  return (
    <section className="card grid gap-6 p-6 lg:grid-cols-2">
      <form onSubmit={submit} className="space-y-3" noValidate>
        <p className="font-semibold">Contact support</p>
        {err && <Alert tone="error">{err}</Alert>}
        <Field label="Subject" htmlFor="s_subject"><Input id="s_subject" value={subject} onChange={(e) => setSubject(e.target.value)} /></Field>
        <Field label="Message" htmlFor="s_message"><Textarea id="s_message" rows={4} value={message} onChange={(e) => setMessage(e.target.value)} /></Field>
        <Button type="submit" variant="outline" loading={busy}>Send request</Button>
      </form>
      <div>
        <p className="font-semibold">Your requests</p>
        {items.length === 0 ? <p className="mt-3 text-sm text-muted">No support requests yet.</p> : (
          <ul className="mt-3 divide-y divide-line">
            {items.map((s) => (
              <li key={s.id} className="py-3 text-sm">
                <div className="flex items-center justify-between gap-3"><span className="font-medium">{s.subject}</span><Badge status={s.status} /></div>
                {s.admin_response && <p className="mt-1 text-muted">{s.admin_response}</p>}
              </li>
            ))}
          </ul>
        )}
      </div>
    </section>
  );
}
