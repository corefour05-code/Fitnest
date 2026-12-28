"use client";

import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useEffect, useState } from "react";
import { Check } from "lucide-react";
import { AuthShell } from "@/components/app/AuthShell";
import { PricingTable } from "@/components/marketing/PricingTable";
import { Alert, Button, Field, Input, Spinner } from "@/components/ui";
import { ApiError, api, login } from "@/lib/api";
import { config } from "@/lib/config";
import { formatMoney } from "@/lib/format";
import type { SaasPlan } from "@/types/api";

const steps = ["Owner", "Gym", "Plan", "Review"] as const;

interface Form {
  owner_name: string; owner_email: string; owner_phone: string; password: string; confirm: string;
  gym_name: string; gym_email: string; gym_phone: string; address: string; city: string; state: string; country: string; postal_code: string; tax_id: string;
  plan_code: string; billing_cycle: "monthly" | "annual"; accept_terms: boolean;
}

const empty: Form = {
  owner_name: "", owner_email: "", owner_phone: "", password: "", confirm: "",
  gym_name: "", gym_email: "", gym_phone: "", address: "", city: "", state: "", country: "India", postal_code: "", tax_id: "",
  plan_code: "", billing_cycle: "monthly", accept_terms: false,
};

const OWNER_FIELDS = ["owner_name", "owner_email", "owner_phone", "password"];

export function RegisterWizard() {
  const router = useRouter();
  const params = useSearchParams();
  const [step, setStep] = useState(0);
  const [form, setForm] = useState<Form>({ ...empty, plan_code: params.get("plan") ?? "", billing_cycle: params.get("cycle") === "annual" ? "annual" : "monthly" });
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [plans, setPlans] = useState<SaasPlan[] | null>(null);
  const [plansError, setPlansError] = useState(false);
  const [submitError, setSubmitError] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [done, setDone] = useState<{ status: string; trial_ends_at: string | null } | null>(null);

  useEffect(() => {
    api<SaasPlan[]>("/public/plans", { auth: false }).then(setPlans).catch(() => setPlansError(true));
  }, []);

  const set = (k: keyof Form) => (e: React.ChangeEvent<HTMLInputElement>) =>
    setForm({ ...form, [k]: e.target.type === "checkbox" ? e.target.checked : e.target.value });

  function validate(s: number): boolean {
    const e: Record<string, string> = {};
    const phoneOk = (v: string) => /^\+?[0-9]{7,15}$/.test(v.replace(/[\s\-()]/g, ""));
    if (s === 0) {
      if (!form.owner_name.trim()) e.owner_name = "Enter your full name";
      if (!/^\S+@\S+\.\S+$/.test(form.owner_email)) e.owner_email = "Enter a valid email address";
      if (!phoneOk(form.owner_phone)) e.owner_phone = "Enter a valid mobile number";
      if (form.password.length < 8 || !/[A-Za-z]/.test(form.password) || !/\d/.test(form.password)) e.password = "At least 8 characters with letters and numbers";
      if (form.confirm !== form.password) e.confirm = "Passwords do not match";
    }
    if (s === 1) {
      if (form.gym_name.trim().length < 2) e.gym_name = "Enter your gym's name";
      if (!form.city.trim()) e.city = "Enter the city";
      if (!form.state.trim()) e.state = "Enter the state";
      if (form.gym_email && !/^\S+@\S+\.\S+$/.test(form.gym_email)) e.gym_email = "Enter a valid email address";
      if (form.gym_phone && !phoneOk(form.gym_phone)) e.gym_phone = "Enter a valid phone number";
    }
    if (s === 2 && !form.plan_code) e.plan_code = "Choose a plan to continue";
    if (s === 3 && !form.accept_terms) e.accept_terms = "You must accept the terms to continue";
    setErrors(e);
    return Object.keys(e).length === 0;
  }

  const next = () => validate(step) && setStep(step + 1);

  async function submit() {
    if (!validate(3)) return;
    setSubmitting(true);
    setSubmitError("");
    try {
      const { confirm: _c, ...payload } = form;
      const body = Object.fromEntries(Object.entries(payload).map(([k, v]) => [k, v === "" ? null : v]));
      const res = await api<{ subscription_status: string; trial_ends_at: string | null }>("/public/register-gym", { method: "POST", json: body, auth: false });
      setDone({ status: res.subscription_status, trial_ends_at: res.trial_ends_at });
    } catch (err) {
      const e = err as ApiError;
      setErrors(e.fields);
      setSubmitError(e.message);
      if (Object.keys(e.fields).some((f) => OWNER_FIELDS.includes(f)) || e.code === "account_exists") setStep(0);
    } finally {
      setSubmitting(false);
    }
  }

  async function continueToAccount() {
    await login(form.owner_email, form.password);
    router.push("/dashboard");
  }

  const plan = plans?.find((p) => p.code === form.plan_code);

  if (done) {
    return (
      <AuthShell title="Your gym is ready" subtitle={form.gym_name}>
        <div className="space-y-5">
          {done.status === "trial" ? (
            <Alert tone="success">Your free trial is active{done.trial_ends_at ? ` until ${new Date(done.trial_ends_at).toLocaleDateString("en-IN", { day: "numeric", month: "long", year: "numeric" })}` : ""}. No payment has been taken.</Alert>
          ) : (
            <Alert>Your workspace has been created. Complete payment from your account page to activate it — until then it is read-only.</Alert>
          )}
          <ol className="space-y-3 text-sm">
            {["Download the mobile app and sign in with your email or mobile number", "Complete your gym profile and create membership plans", "Add staff accounts and start registering members"].map((t, i) => (
              <li key={t} className="flex gap-3"><span className="flex h-6 w-6 shrink-0 items-center justify-center rounded bg-ink text-xs font-semibold text-lime">{i + 1}</span>{t}</li>
            ))}
          </ol>
          <Button variant="dark" size="lg" className="w-full" onClick={continueToAccount}>Go to my account</Button>
        </div>
      </AuthShell>
    );
  }

  return (
    <AuthShell title="Register your gym" subtitle="Create your owner account and gym workspace.">
      <ol className="mb-8 flex items-center gap-2" aria-label="Progress">
        {steps.map((s, i) => (
          <li key={s} className="flex flex-1 items-center gap-2">
            <span className={`flex h-6 w-6 shrink-0 items-center justify-center rounded text-xs font-semibold ${i < step ? "bg-ink text-lime" : i === step ? "bg-lime text-ink" : "bg-paper text-muted"}`}>
              {i < step ? <Check className="h-3.5 w-3.5" /> : i + 1}
            </span>
            <span className={`text-xs font-medium max-sm:hidden ${i === step ? "text-ink" : "text-muted"}`}>{s}</span>
            {i < steps.length - 1 && <span className="h-px flex-1 bg-line" />}
          </li>
        ))}
      </ol>

      {submitError && <div className="mb-4"><Alert tone="error">{submitError}</Alert></div>}

      {step === 0 && (
        <div className="space-y-4">
          <Field label="Full name" htmlFor="owner_name" error={errors.owner_name}><Input id="owner_name" value={form.owner_name} onChange={set("owner_name")} invalid={!!errors.owner_name} autoComplete="name" /></Field>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Email" htmlFor="owner_email" error={errors.owner_email}><Input id="owner_email" type="email" value={form.owner_email} onChange={set("owner_email")} invalid={!!errors.owner_email} autoComplete="email" /></Field>
            <Field label="Mobile number" htmlFor="owner_phone" error={errors.owner_phone}><Input id="owner_phone" value={form.owner_phone} onChange={set("owner_phone")} invalid={!!errors.owner_phone} autoComplete="tel" placeholder="+91 98765 43210" /></Field>
          </div>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Password" htmlFor="password" error={errors.password} hint="At least 8 characters, letters and numbers"><Input id="password" type="password" value={form.password} onChange={set("password")} invalid={!!errors.password} autoComplete="new-password" /></Field>
            <Field label="Confirm password" htmlFor="confirm" error={errors.confirm}><Input id="confirm" type="password" value={form.confirm} onChange={set("confirm")} invalid={!!errors.confirm} autoComplete="new-password" /></Field>
          </div>
          <p className="text-xs text-muted">Already use {config.appName} at another gym? Use the same email and password to add a new gym to your account.</p>
        </div>
      )}

      {step === 1 && (
        <div className="space-y-4">
          <Field label="Gym name" htmlFor="gym_name" error={errors.gym_name}><Input id="gym_name" value={form.gym_name} onChange={set("gym_name")} invalid={!!errors.gym_name} autoComplete="organization" /></Field>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Gym email (optional)" htmlFor="gym_email" error={errors.gym_email} hint="Defaults to your email"><Input id="gym_email" type="email" value={form.gym_email} onChange={set("gym_email")} invalid={!!errors.gym_email} /></Field>
            <Field label="Gym phone (optional)" htmlFor="gym_phone" error={errors.gym_phone} hint="Defaults to your mobile"><Input id="gym_phone" value={form.gym_phone} onChange={set("gym_phone")} invalid={!!errors.gym_phone} /></Field>
          </div>
          <Field label="Address" htmlFor="address"><Input id="address" value={form.address} onChange={set("address")} autoComplete="street-address" /></Field>
          <div className="grid gap-4 sm:grid-cols-3">
            <Field label="City" htmlFor="city" error={errors.city}><Input id="city" value={form.city} onChange={set("city")} invalid={!!errors.city} /></Field>
            <Field label="State" htmlFor="state" error={errors.state}><Input id="state" value={form.state} onChange={set("state")} invalid={!!errors.state} /></Field>
            <Field label="Postal code" htmlFor="postal_code"><Input id="postal_code" value={form.postal_code} onChange={set("postal_code")} /></Field>
          </div>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Country" htmlFor="country"><Input id="country" value={form.country} onChange={set("country")} /></Field>
            <Field label="GSTIN / tax ID (optional)" htmlFor="tax_id"><Input id="tax_id" value={form.tax_id} onChange={set("tax_id")} /></Field>
          </div>
        </div>
      )}

      {step === 2 && (
        <div>
          {errors.plan_code && <div className="mb-4"><Alert tone="error">{errors.plan_code}</Alert></div>}
          {plansError ? <Alert tone="error">Plans could not be loaded. Please refresh the page.</Alert> : !plans ? <Spinner label="Loading plans" /> : (
            <PricingTable compact plans={plans} selectable={{ selected: form.plan_code, onSelect: (code, cycle) => setForm({ ...form, plan_code: code, billing_cycle: cycle }) }} />
          )}
        </div>
      )}

      {step === 3 && (
        <div className="space-y-5">
          <dl className="divide-y divide-line rounded-md border border-line text-sm">
            {[["Owner", `${form.owner_name} · ${form.owner_email}`], ["Gym", `${form.gym_name}, ${form.city}`],
              ["Plan", plan ? `${plan.name} · ${formatMoney(form.billing_cycle === "annual" ? plan.price_annual : plan.price_monthly, plan.currency)} / ${form.billing_cycle === "annual" ? "year" : "month"} (+ 18% GST)` : "—"],
              ["Today", plan && plan.trial_days > 0 ? `${plan.trial_days}-day free trial — no payment now (demo checkout on dashboard)` : "Simulated checkout available on dashboard"]].map(([k, v]) => (
              <div key={k} className="flex justify-between gap-4 px-4 py-3"><dt className="text-muted">{k}</dt><dd className="text-right font-medium">{v}</dd></div>
            ))}
          </dl>
          <label className="flex items-start gap-3 text-sm">
            <input type="checkbox" checked={form.accept_terms} onChange={set("accept_terms")} className="mt-0.5 h-4 w-4 accent-ink" />
            <span>I agree to the <Link href="/terms" className="underline underline-offset-4" target="_blank">terms of service</Link> and <Link href="/privacy" className="underline underline-offset-4" target="_blank">privacy policy</Link>.</span>
          </label>
          {errors.accept_terms && <p className="text-xs text-danger">{errors.accept_terms}</p>}
        </div>
      )}

      <div className="mt-8 flex justify-between gap-3">
        {step > 0 ? <Button variant="outline" onClick={() => setStep(step - 1)}>Back</Button> : <span />}
        {step < 3 ? <Button variant="dark" onClick={next}>Continue</Button> : <Button variant="dark" loading={submitting} onClick={submit}>Create gym workspace</Button>}
      </div>
    </AuthShell>
  );
}
