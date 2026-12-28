"use client";

import { useCallback, useEffect, useState } from "react";
import { AppHeader } from "@/components/app/AppHeader";
import { useSession } from "@/components/app/useSession";
import { Alert, Badge, Button, EmptyState, Field, Input, Spinner, Textarea } from "@/components/ui";
import { ApiError, api } from "@/lib/api";
import { config } from "@/lib/config";
import { formatDate, formatMoney, titleCase } from "@/lib/format";
import type { Paged } from "@/types/api";

const tabs = ["Overview", "Gyms", "Plans", "Payments", "Support", "Settings", "Audit log"] as const;
type Tab = (typeof tabs)[number];

export default function AdminPage() {
  const me = useSession(["admin"]);
  const [tab, setTab] = useState<Tab>("Overview");
  if (!me) return <Spinner />;
  return (
    <div className="min-h-screen bg-paper">
      <AppHeader context="Platform administration" name={me.user.full_name} />
      <div className="border-b border-line bg-white">
        <nav className="container flex gap-1 overflow-x-auto" aria-label="Admin sections">
          {tabs.map((t) => (
            <button key={t} onClick={() => setTab(t)}
              className={`whitespace-nowrap border-b-2 px-3 py-3 text-sm font-medium ${tab === t ? "border-ink text-ink" : "border-transparent text-muted hover:text-ink"}`}>
              {t}
            </button>
          ))}
        </nav>
      </div>
      <main className="container py-8">
        {tab === "Overview" && <Overview />}
        {tab === "Gyms" && <Gyms />}
        {tab === "Plans" && <Plans />}
        {tab === "Payments" && <Payments />}
        {tab === "Support" && <SupportTab />}
        {tab === "Settings" && <SettingsTab />}
        {tab === "Audit log" && <AuditLog />}
      </main>
    </div>
  );
}

function useLoad<T>(path: string) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState("");
  const reload = useCallback(() => {
    setError("");
    api<T>(path).then(setData).catch((e: ApiError) => setError(e.message));
  }, [path]);
  useEffect(reload, [reload]);
  return { data, error, reload };
}

function Loadable<T>({ state, children }: { state: { data: T | null; error: string }; children: (d: T) => React.ReactNode }) {
  if (state.error) return <Alert tone="error">{state.error}</Alert>;
  if (!state.data) return <Spinner />;
  return <>{children(state.data)}</>;
}

function Stat({ label, value }: { label: string; value: React.ReactNode }) {
  return (
    <div className="card p-5">
      <p className="text-sm text-muted">{label}</p>
      <p className="tabular mt-2 font-display text-2xl font-semibold">{value}</p>
    </div>
  );
}

function Table({ head, children }: { head: string[]; children: React.ReactNode }) {
  return (
    <div className="card overflow-x-auto">
      <table className="w-full text-sm">
        <thead className="bg-paper text-left text-xs uppercase tracking-wider text-muted">
          <tr>{head.map((h) => <th key={h} className="whitespace-nowrap px-4 py-2.5 font-medium">{h}</th>)}</tr>
        </thead>
        <tbody className="divide-y divide-line">{children}</tbody>
      </table>
    </div>
  );
}

// ---------------------------------------------------------------- overview
interface OverviewData {
  gyms: number; gyms_suspended: number; subscription_status: Record<string, number>;
  platform_revenue: { this_month: string; last_30_days: string; all_time: string };
  members_total: number; open_support_requests: number; new_contact_messages: number;
}

function Overview() {
  const state = useLoad<OverviewData>("/admin/overview");
  return (
    <Loadable state={state}>
      {(d) => (
        <div className="space-y-6">
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <Stat label="Registered gyms" value={d.gyms} />
            <Stat label="Revenue this month" value={formatMoney(d.platform_revenue.this_month)} />
            <Stat label="Revenue, last 30 days" value={formatMoney(d.platform_revenue.last_30_days)} />
            <Stat label="Open support requests" value={d.open_support_requests} />
          </div>
          <div className="grid gap-4 lg:grid-cols-2">
            <div className="card p-5">
              <p className="font-semibold">Subscriptions by status</p>
              {Object.keys(d.subscription_status).length === 0 ? <p className="mt-3 text-sm text-muted">No subscriptions yet.</p> : (
                <ul className="mt-4 space-y-2.5">
                  {Object.entries(d.subscription_status).map(([k, v]) => {
                    const total = Object.values(d.subscription_status).reduce((a, b) => a + b, 0);
                    return (
                      <li key={k} className="grid grid-cols-[110px_1fr_40px] items-center gap-3 text-sm">
                        <Badge status={k} />
                        <div className="h-2 rounded bg-paper"><div className="h-full rounded bg-ink" style={{ width: `${(v / total) * 100}%` }} /></div>
                        <span className="tabular text-right">{v}</span>
                      </li>
                    );
                  })}
                </ul>
              )}
            </div>
            <div className="card grid grid-cols-2 gap-4 p-5 text-sm">
              <div><p className="text-muted">Suspended gyms</p><p className="tabular mt-1 text-xl font-semibold">{d.gyms_suspended}</p></div>
              <div><p className="text-muted">Members across gyms</p><p className="tabular mt-1 text-xl font-semibold">{d.members_total}</p></div>
              <div><p className="text-muted">New contact messages</p><p className="tabular mt-1 text-xl font-semibold">{d.new_contact_messages}</p></div>
              <div><p className="text-muted">All-time platform revenue</p><p className="tabular mt-1 text-xl font-semibold">{formatMoney(d.platform_revenue.all_time)}</p></div>
            </div>
          </div>
        </div>
      )}
    </Loadable>
  );
}

// ---------------------------------------------------------------- gyms
interface GymRow { id: string; name: string; owner_name: string; email: string; phone: string; city: string | null; status: string; created_at: string; plan: string | null; subscription_status: string | null; members: number }

function Gyms() {
  const [q, setQ] = useState("");
  const [query, setQuery] = useState("");
  const state = useLoad<Paged<GymRow>>(`/admin/gyms?page_size=50${query ? `&q=${encodeURIComponent(query)}` : ""}`);
  const [selected, setSelected] = useState<GymRow | null>(null);
  return (
    <div className="space-y-4">
      <form className="flex max-w-md gap-2" onSubmit={(e) => { e.preventDefault(); setQuery(q); }}>
        <Input placeholder="Search by name, email or city" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search gyms" />
        <Button type="submit" variant="outline">Search</Button>
      </form>
      <Loadable state={state}>
        {(d) => d.items.length === 0 ? <EmptyState title="No gyms found" /> : (
          <Table head={["Gym", "Owner", "City", "Plan", "Subscription", "Account", "Members", "Joined", ""]}>
            {d.items.map((g) => (
              <tr key={g.id} className="hover:bg-paper/60">
                <td className="px-4 py-3 font-medium">{g.name}</td>
                <td className="px-4 py-3"><div>{g.owner_name}</div><div className="text-xs text-muted">{g.email}</div></td>
                <td className="px-4 py-3 text-muted">{g.city ?? "—"}</td>
                <td className="px-4 py-3">{g.plan ?? "—"}</td>
                <td className="px-4 py-3">{g.subscription_status ? <Badge status={g.subscription_status} /> : "—"}</td>
                <td className="px-4 py-3"><Badge status={g.status} /></td>
                <td className="tabular px-4 py-3">{g.members}</td>
                <td className="px-4 py-3 text-muted">{formatDate(g.created_at)}</td>
                <td className="px-4 py-3 text-right"><Button size="sm" variant="outline" onClick={() => setSelected(g)}>Manage</Button></td>
              </tr>
            ))}
          </Table>
        )}
      </Loadable>
      {selected && <GymManager gym={selected} onClose={() => { setSelected(null); state.reload(); }} />}
    </div>
  );
}

function GymManager({ gym, onClose }: { gym: GymRow; onClose: () => void }) {
  const [reason, setReason] = useState("");
  const [days, setDays] = useState("14");
  const [msg, setMsg] = useState<{ tone: "error" | "success"; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  async function act(path: string, body: object, ok: string) {
    if (reason.trim().length < 2) return setMsg({ tone: "error", text: "Enter a reason — it is recorded in the audit log." });
    setBusy(true);
    try { await api(path, { method: "POST", json: { ...body, reason } }); setMsg({ tone: "success", text: ok }); }
    catch (e) { setMsg({ tone: "error", text: (e as ApiError).message }); } finally { setBusy(false); }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-ink/40 p-4" role="dialog" aria-modal aria-labelledby="gm-title">
      <div className="w-full max-w-lg rounded-md bg-white p-6 shadow-xl">
        <h2 id="gm-title" className="h-display text-lg">{gym.name}</h2>
        <p className="mt-1 text-sm text-muted">Account changes are audited. Gym data is never deleted from here.</p>
        <div className="mt-5 space-y-4">
          {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
          <Field label="Reason" htmlFor="gm-reason"><Input id="gm-reason" value={reason} onChange={(e) => setReason(e.target.value)} /></Field>
          <div className="flex flex-wrap gap-2">
            {gym.status === "active"
              ? <Button variant="danger" loading={busy} onClick={() => act(`/admin/gyms/${gym.id}/status`, { status: "suspended" }, "Gym suspended. Staff and members are locked out; the owner has read-only access.")}>Suspend gym</Button>
              : <Button variant="dark" loading={busy} onClick={() => act(`/admin/gyms/${gym.id}/status`, { status: "active" }, "Gym reactivated.")}>Reactivate gym</Button>}
          </div>
          <div className="flex items-end gap-2 border-t border-line pt-4">
            <Field label="Days" htmlFor="gm-days"><Input id="gm-days" type="number" min={1} max={366} value={days} onChange={(e) => setDays(e.target.value)} className="w-24" /></Field>
            <Button variant="outline" loading={busy} onClick={() => act(`/admin/gyms/${gym.id}/subscription`, { action: "extend_trial", days: Number(days) }, "Trial extended.")}>Extend trial</Button>
            <Button variant="outline" loading={busy} onClick={() => act(`/admin/gyms/${gym.id}/subscription`, { action: "grant_period", days: Number(days) }, "Complimentary period granted.")}>Grant period</Button>
          </div>
        </div>
        <div className="mt-6 flex justify-end"><Button variant="ghost" onClick={onClose}>Close</Button></div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- plans
const FEATURE_OPTIONS: { code: string; label: string }[] = [
  { code: "workouts", label: "Workouts & PT" },
  { code: "expenses", label: "Expenses & profit" },
  { code: "advanced_reports", label: "Advanced reports & CSV" },
  { code: "whatsapp_share", label: "Tap-to-WhatsApp share" },
  { code: "qr_attendance", label: "QR code check-in" },
  { code: "face_attendance", label: "Face recognition kiosk" },
  { code: "payroll", label: "Payroll" },
  { code: "ai_assistant", label: "AI assistant (chat)" },
  { code: "ai_voice", label: "AI assistant (voice)" },
];

interface PlanRow {
  id: string; code: string; name: string; description: string | null; price_monthly: string; price_annual: string;
  currency: string; trial_days: number; max_members: number | null; max_staff: number | null; features: string[];
  feature_flags?: string[]; quotas?: Record<string, number>; is_active: boolean; is_public: boolean; sort_order: number;
}

function Plans() {
  const state = useLoad<PlanRow[]>("/admin/plans");
  const [editing, setEditing] = useState<PlanRow | "new" | null>(null);
  return (
    <div className="space-y-4">
      <div className="flex items-center justify-between">
        <p className="text-sm text-muted">Prices, feature flags and AI quotas enforced in gyms and shown on the website come from here.</p>
        <Button variant="dark" onClick={() => setEditing("new")}>New plan</Button>
      </div>
      <Loadable state={state}>
        {(plans) => (
          <Table head={["Plan", "Monthly", "Annual", "Trial", "Features", "AI / mo", "Visibility", ""]}>
            {plans.map((p) => (
              <tr key={p.id}>
                <td className="px-4 py-3"><div className="font-medium">{p.name}</div><div className="text-xs text-muted">{p.code}</div></td>
                <td className="tabular px-4 py-3">{formatMoney(p.price_monthly, p.currency)}</td>
                <td className="tabular px-4 py-3">{formatMoney(p.price_annual, p.currency)}</td>
                <td className="px-4 py-3">{p.trial_days ? `${p.trial_days} days` : "None"}</td>
                <td className="px-4 py-3 text-xs text-muted">{(p.feature_flags ?? []).length || "Core only"}</td>
                <td className="tabular px-4 py-3 text-xs">{p.quotas?.ai_questions ?? 0}</td>
                <td className="px-4 py-3">{!p.is_active ? <Badge status="cancelled" label="Inactive" /> : p.is_public ? <Badge status="active" label="Public" /> : <Badge status="open" label="Hidden" />}</td>
                <td className="px-4 py-3 text-right"><Button size="sm" variant="outline" onClick={() => setEditing(p)}>Edit</Button></td>
              </tr>
            ))}
          </Table>
        )}
      </Loadable>
      {editing && <PlanEditor plan={editing === "new" ? null : editing} onClose={() => { setEditing(null); state.reload(); }} />}
    </div>
  );
}

function PlanEditor({ plan, onClose }: { plan: PlanRow | null; onClose: () => void }) {
  const [f, setF] = useState({
    code: plan?.code ?? "", name: plan?.name ?? "", description: plan?.description ?? "",
    price_monthly: plan?.price_monthly ?? "", price_annual: plan?.price_annual ?? "", trial_days: String(plan?.trial_days ?? 14),
    max_members: plan?.max_members?.toString() ?? "", max_staff: plan?.max_staff?.toString() ?? "",
    features: (plan?.features ?? []).join("\n"), ai_questions: String(plan?.quotas?.ai_questions ?? 0),
    is_active: plan?.is_active ?? true, is_public: plan?.is_public ?? true, sort_order: String(plan?.sort_order ?? 0),
  });
  const [flags, setFlags] = useState<string[]>(plan?.feature_flags ?? []);
  const [err, setErr] = useState("");
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) =>
    setF({ ...f, [k]: e.target.type === "checkbox" ? (e.target as HTMLInputElement).checked : e.target.value });
  const toggleFlag = (code: string) =>
    setFlags((prev) => (prev.includes(code) ? prev.filter((c) => c !== code) : [...prev, code]));

  async function save() {
    setBusy(true); setErr("");
    const body = {
      name: f.name, description: f.description || null, price_monthly: f.price_monthly, price_annual: f.price_annual,
      trial_days: Number(f.trial_days || 0), max_members: f.max_members ? Number(f.max_members) : null, max_staff: f.max_staff ? Number(f.max_staff) : null,
      features: f.features.split("\n").map((s) => s.trim()).filter(Boolean),
      feature_flags: flags,
      quotas: { ai_questions: Math.max(0, Number(f.ai_questions || 0)) },
      is_active: f.is_active, is_public: f.is_public, sort_order: Number(f.sort_order || 0),
    };
    try {
      if (plan) await api(`/admin/plans/${plan.id}`, { method: "PATCH", json: body });
      else await api("/admin/plans", { method: "POST", json: { ...body, code: f.code } });
      onClose();
    } catch (e) {
      const ae = e as ApiError;
      setErr(Object.keys(ae.fields).length ? Object.entries(ae.fields).map(([k, v]) => `${titleCase(k)}: ${v}`).join(" · ") : ae.message);
    } finally { setBusy(false); }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-ink/40 p-4" role="dialog" aria-modal aria-labelledby="pe-title">
      <div className="my-8 w-full max-w-2xl rounded-md bg-white p-6 shadow-xl">
        <h2 id="pe-title" className="h-display text-lg">{plan ? `Edit ${plan.name}` : "New plan"}</h2>
        <p className="mt-1 text-sm text-muted">Price changes apply to future invoices only. Feature flags apply immediately.</p>
        {err && <div className="mt-4"><Alert tone="error">{err}</Alert></div>}
        <div className="mt-5 grid gap-4 sm:grid-cols-2">
          {!plan && <Field label="Code" htmlFor="pe-code" hint="Lowercase, e.g. standard"><Input id="pe-code" value={f.code} onChange={set("code")} /></Field>}
          <Field label="Name" htmlFor="pe-name"><Input id="pe-name" value={f.name} onChange={set("name")} /></Field>
          <Field label="Monthly price" htmlFor="pe-pm"><Input id="pe-pm" inputMode="decimal" value={f.price_monthly} onChange={set("price_monthly")} /></Field>
          <Field label="Annual price" htmlFor="pe-pa"><Input id="pe-pa" inputMode="decimal" value={f.price_annual} onChange={set("price_annual")} /></Field>
          <Field label="Trial days" htmlFor="pe-td"><Input id="pe-td" type="number" min={0} value={f.trial_days} onChange={set("trial_days")} /></Field>
          <Field label="AI questions / month" htmlFor="pe-ai"><Input id="pe-ai" type="number" min={0} value={f.ai_questions} onChange={set("ai_questions")} /></Field>
          <Field label="Max members" htmlFor="pe-mm" hint="Empty = unlimited"><Input id="pe-mm" type="number" min={1} value={f.max_members} onChange={set("max_members")} /></Field>
          <Field label="Max staff" htmlFor="pe-ms" hint="Empty = unlimited"><Input id="pe-ms" type="number" min={0} value={f.max_staff} onChange={set("max_staff")} /></Field>
          <Field label="Sort order" htmlFor="pe-so"><Input id="pe-so" type="number" value={f.sort_order} onChange={set("sort_order")} /></Field>
        </div>
        <div className="mt-4 space-y-4">
          <div className="rounded border border-line bg-paper/50 p-3">
            <p className="mb-2 text-xs font-semibold uppercase tracking-wider text-muted">Unlocked features</p>
            <div className="grid gap-2 sm:grid-cols-2 md:grid-cols-3">
              {FEATURE_OPTIONS.map((opt) => (
                <label key={opt.code} className="flex items-center gap-2 text-sm">
                  <input type="checkbox" checked={flags.includes(opt.code)} onChange={() => toggleFlag(opt.code)} className="accent-ink" />
                  <span>{opt.label}</span>
                </label>
              ))}
            </div>
          </div>
          <Field label="Description" htmlFor="pe-desc"><Input id="pe-desc" value={f.description} onChange={set("description")} /></Field>
          <Field label="Marketing bullets (one per line)" htmlFor="pe-feat"><Textarea id="pe-feat" rows={5} value={f.features} onChange={set("features")} /></Field>
          <div className="flex gap-6 text-sm">
            <label className="flex items-center gap-2"><input type="checkbox" checked={f.is_active} onChange={set("is_active")} className="accent-ink" /> Active</label>
            <label className="flex items-center gap-2"><input type="checkbox" checked={f.is_public} onChange={set("is_public")} className="accent-ink" /> Shown on website</label>
          </div>
        </div>
        <div className="mt-6 flex justify-end gap-2">
          <Button variant="ghost" onClick={onClose}>Cancel</Button>
          <Button variant="dark" loading={busy} onClick={save}>Save plan</Button>
        </div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- payments
interface InvoiceRow { invoice_no: string; gym_name: string; amount: string; currency: string; status: string; provider: string | null; created_at: string; paid_at: string | null; failure_reason: string | null }

function Payments() {
  const [status, setStatus] = useState("");
  const state = useLoad<Paged<InvoiceRow>>(`/admin/payments?page_size=100${status ? `&status=${status}` : ""}`);
  return (
    <div className="space-y-4">
      <select aria-label="Filter by status" value={status} onChange={(e) => setStatus(e.target.value)} className="h-9 rounded border border-line bg-white px-3 text-sm">
        <option value="">All statuses</option><option value="paid">Paid</option><option value="open">Open</option><option value="failed">Failed</option>
      </select>
      <Loadable state={state}>
        {(d) => d.items.length === 0 ? <EmptyState title="No subscription payments yet" body="Invoices appear when gyms start a checkout." /> : (
          <Table head={["Invoice", "Gym", "Amount", "Gateway", "Status", "Created", "Paid"]}>
            {d.items.map((i) => (
              <tr key={i.invoice_no}>
                <td className="px-4 py-3 font-medium">{i.invoice_no}</td>
                <td className="px-4 py-3">{i.gym_name}</td>
                <td className="tabular px-4 py-3">{formatMoney(i.amount, i.currency)}</td>
                <td className="px-4 py-3 capitalize text-muted">{i.provider ?? "—"}</td>
                <td className="px-4 py-3"><Badge status={i.status} />{i.failure_reason && <div className="mt-1 text-xs text-muted">{i.failure_reason}</div>}</td>
                <td className="px-4 py-3 text-muted">{formatDate(i.created_at)}</td>
                <td className="px-4 py-3 text-muted">{formatDate(i.paid_at)}</td>
              </tr>
            ))}
          </Table>
        )}
      </Loadable>
    </div>
  );
}

// ---------------------------------------------------------------- support
interface SupportRow { id: string; gym_name: string | null; subject: string; message: string; status: string; admin_response: string | null; created_at: string }
interface ContactRow { id: string; full_name: string; email: string; phone: string | null; gym_name: string | null; message: string; created_at: string }

function SupportTab() {
  const requests = useLoad<SupportRow[]>("/admin/support");
  const contacts = useLoad<ContactRow[]>("/admin/contact-messages");
  return (
    <div className="grid gap-6 lg:grid-cols-2">
      <section className="space-y-3">
        <h2 className="font-semibold">Support requests</h2>
        <Loadable state={requests}>
          {(rows) => rows.length === 0 ? <EmptyState title="No support requests" /> : (
            <div className="space-y-3">{rows.map((r) => <SupportItem key={r.id} row={r} onSaved={requests.reload} />)}</div>
          )}
        </Loadable>
      </section>
      <section className="space-y-3">
        <h2 className="font-semibold">Website contact messages</h2>
        <Loadable state={contacts}>
          {(rows) => rows.length === 0 ? <EmptyState title="No messages" /> : (
            <div className="space-y-3">
              {rows.map((c) => (
                <div key={c.id} className="card p-4 text-sm">
                  <div className="flex justify-between gap-3"><span className="font-medium">{c.full_name}{c.gym_name ? ` · ${c.gym_name}` : ""}</span><span className="text-xs text-muted">{formatDate(c.created_at)}</span></div>
                  <p className="mt-0.5 text-xs text-muted">{c.email}{c.phone ? ` · ${c.phone}` : ""}</p>
                  <p className="mt-2 whitespace-pre-line">{c.message}</p>
                </div>
              ))}
            </div>
          )}
        </Loadable>
      </section>
    </div>
  );
}

function SupportItem({ row, onSaved }: { row: SupportRow; onSaved: () => void }) {
  const [response, setResponse] = useState(row.admin_response ?? "");
  const [status, setStatus] = useState(row.status);
  const [busy, setBusy] = useState(false);
  return (
    <div className="card p-4 text-sm">
      <div className="flex items-center justify-between gap-3"><span className="font-medium">{row.subject}</span><Badge status={row.status} /></div>
      <p className="mt-0.5 text-xs text-muted">{row.gym_name ?? "—"} · {formatDate(row.created_at)}</p>
      <p className="mt-2 whitespace-pre-line">{row.message}</p>
      <div className="mt-3 space-y-2">
        <Textarea rows={2} placeholder="Response to the gym" value={response} onChange={(e) => setResponse(e.target.value)} aria-label="Response" />
        <div className="flex gap-2">
          <select aria-label="Status" value={status} onChange={(e) => setStatus(e.target.value)} className="h-8 rounded border border-line bg-white px-2 text-sm">
            <option value="open">Open</option><option value="in_progress">In progress</option><option value="resolved">Resolved</option>
          </select>
          <Button size="sm" variant="dark" loading={busy} onClick={async () => {
            setBusy(true);
            try { await api(`/admin/support/${row.id}`, { method: "PATCH", json: { status, admin_response: response || null } }); onSaved(); } finally { setBusy(false); }
          }}>Save</Button>
        </div>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- settings
function SettingsTab() {
  const state = useLoad<Record<string, unknown>>("/admin/settings");
  const [msg, setMsg] = useState<{ tone: "error" | "success"; text: string } | null>(null);
  async function save(key: string, value: unknown) {
    try { await api(`/admin/settings/${key}`, { method: "PUT", json: { value } }); setMsg({ tone: "success", text: "Saved." }); state.reload(); }
    catch (e) { setMsg({ tone: "error", text: (e as ApiError).message }); }
  }
  return (
    <Loadable state={state}>
      {(s) => (
        <div className="max-w-2xl space-y-4">
          {msg && <Alert tone={msg.tone}>{msg.text}</Alert>}
          <div className="card divide-y divide-line">
            <SettingRow title="Free trials" body="Allow new gyms to start on a trial when the plan offers one.">
              <select aria-label="Free trials" value={String(s.trial_enabled)} onChange={(e) => save("trial_enabled", e.target.value === "true")} className="h-9 rounded border border-line bg-white px-3 text-sm">
                <option value="true">Enabled</option><option value="false">Disabled</option>
              </select>
            </SettingRow>
            <SettingRow title="Grace period" body="Days a gym keeps full access after a failed or missed renewal.">
              <Input aria-label="Grace period days" type="number" min={0} max={60} defaultValue={String(s.grace_period_days)} className="w-24" onBlur={(e) => save("grace_period_days", Number(e.target.value))} />
            </SettingRow>
            <SettingRow title="Suspension policy" body="What gyms can do when their subscription is suspended, expired or cancelled. Data is never deleted.">
              <select aria-label="Suspension policy" value={String(s.suspension_policy)} onChange={(e) => save("suspension_policy", e.target.value)} className="h-9 rounded border border-line bg-white px-3 text-sm">
                <option value="read_only">Read-only</option><option value="full_access">Full access</option>
              </select>
            </SettingRow>
            <SettingRow title="Support email" body={`Shown to gyms in ${config.appName} communications.`}>
              <Input aria-label="Support email" type="email" defaultValue={String(s.support_email ?? "")} className="w-56" onBlur={(e) => save("support_email", e.target.value)} />
            </SettingRow>
          </div>
        </div>
      )}
    </Loadable>
  );
}

function SettingRow({ title, body, children }: { title: string; body: string; children: React.ReactNode }) {
  return (
    <div className="flex flex-col justify-between gap-3 p-5 sm:flex-row sm:items-center">
      <div><p className="text-sm font-semibold">{title}</p><p className="mt-0.5 text-sm text-muted">{body}</p></div>
      <div className="shrink-0">{children}</div>
    </div>
  );
}

// ---------------------------------------------------------------- audit
interface AuditRow { id: string; gym_id: string | null; action: string; entity_type: string; entity_id: string | null; changes: Record<string, unknown>; ip_address: string | null; created_at: string }

function AuditLog() {
  const [action, setAction] = useState("");
  const [filter, setFilter] = useState("");
  const state = useLoad<Paged<AuditRow>>(`/admin/audit-logs?page_size=100${filter ? `&action=${encodeURIComponent(filter)}` : ""}`);
  return (
    <div className="space-y-4">
      <form className="flex max-w-md gap-2" onSubmit={(e) => { e.preventDefault(); setFilter(action); }}>
        <Input placeholder="Action prefix, e.g. payment. or admin." value={action} onChange={(e) => setAction(e.target.value)} aria-label="Filter by action" />
        <Button type="submit" variant="outline">Filter</Button>
      </form>
      <Loadable state={state}>
        {(d) => d.items.length === 0 ? <EmptyState title="No audit entries" /> : (
          <Table head={["When", "Action", "Entity", "Details", "IP"]}>
            {d.items.map((a) => (
              <tr key={a.id} className="align-top">
                <td className="whitespace-nowrap px-4 py-3 text-muted">{new Date(a.created_at).toLocaleString("en-IN")}</td>
                <td className="px-4 py-3 font-mono text-xs">{a.action}</td>
                <td className="px-4 py-3 text-xs text-muted">{a.entity_type}<br />{a.entity_id}</td>
                <td className="max-w-md px-4 py-3"><code className="block truncate text-xs text-muted" title={JSON.stringify(a.changes)}>{JSON.stringify(a.changes)}</code></td>
                <td className="px-4 py-3 text-xs text-muted">{a.ip_address ?? "—"}</td>
              </tr>
            ))}
          </Table>
        )}
      </Loadable>
    </div>
  );
}
