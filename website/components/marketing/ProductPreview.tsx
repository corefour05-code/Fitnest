import { CalendarCheck, CreditCard, Home, LayoutGrid, Search, Users } from "lucide-react";

/**
 * Interface preview built from the real screen layouts. Values are illustrative sample data
 * (labelled as such) — not customer statistics.
 */
export function ProductPreview() {
  return (
    <figure className="relative min-w-0">
      <div className="overflow-hidden rounded-lg border border-white/10 bg-charcoal shadow-2xl">
        <div className="flex items-center gap-1.5 border-b border-white/10 px-4 py-3">
          <span className="h-2.5 w-2.5 rounded-full bg-white/15" /><span className="h-2.5 w-2.5 rounded-full bg-white/15" /><span className="h-2.5 w-2.5 rounded-full bg-white/15" />
        </div>
        <div className="grid grid-cols-[150px_1fr] bg-paper text-ink max-md:grid-cols-1">
          <aside className="space-y-1 border-r border-line bg-white p-3 text-xs max-md:hidden">
            {[[LayoutGrid, "Overview", true], [Users, "Members"], [CalendarCheck, "Attendance"], [CreditCard, "Payments"]].map(([Icon, label, active]) => {
              const I = Icon as typeof Users;
              return (
                <div key={label as string} className={`flex items-center gap-2 rounded px-2 py-1.5 ${active ? "bg-ink text-white" : "text-muted"}`}>
                  <I className="h-3.5 w-3.5" /> {label as string}
                </div>
              );
            })}
          </aside>
          <div className="min-w-0 space-y-3 p-4">
            <div className="flex items-center justify-between">
              <div>
                <p className="text-[10px] uppercase tracking-widest text-muted">Overview · This month</p>
                <p className="font-display text-sm font-semibold">Good morning</p>
              </div>
              <div className="flex h-7 w-40 items-center max-sm:hidden gap-1.5 rounded border border-line bg-white px-2 text-[11px] text-muted"><Search className="h-3 w-3" /> Search members</div>
            </div>
            <div className="grid grid-cols-4 gap-2 max-sm:grid-cols-2">
              {[["Active members", "248"], ["Today's check-ins", "61"], ["Collections", "₹1,84,500"], ["Outstanding", "₹22,300"]].map(([k, v]) => (
                <div key={k} className="rounded border border-line bg-white p-2.5">
                  <p className="text-[10px] text-muted">{k}</p>
                  <p className="tabular mt-1 font-display text-sm font-semibold">{v}</p>
                </div>
              ))}
            </div>
            <div className="grid grid-cols-[1.4fr_1fr] gap-2 max-sm:grid-cols-1 xl:mr-24">
              <div className="rounded border border-line bg-white p-3">
                <p className="mb-2 text-[10px] font-medium text-muted">Monthly collections</p>
                <div className="flex h-24 items-end gap-2">
                  {[42, 55, 48, 63, 70, 82].map((h, i) => (
                    <div key={i} className="flex-1 rounded-sm bg-ink" style={{ height: `${h}%`, opacity: i === 5 ? 1 : 0.18 + i * 0.1 }} />
                  ))}
                </div>
              </div>
              <div className="rounded border border-line bg-white p-3">
                <p className="mb-2 text-[10px] font-medium text-muted">Renewals due this week</p>
                {[["Priya S.", "Quarterly", "2d"], ["Arjun M.", "Monthly", "3d"], ["Fatima K.", "Annual", "5d"]].map(([n, p, d]) => (
                  <div key={n} className="flex items-center justify-between border-t border-line py-1.5 text-[11px] first:border-0">
                    <span className="whitespace-nowrap font-medium">{n}</span><span className="text-muted">{p}</span><span className="tabular rounded bg-lime-50 px-1.5 text-[10px] font-semibold">{d}</span>
                  </div>
                ))}
              </div>
            </div>
          </div>
        </div>
      </div>
      <div className="absolute -bottom-10 -right-6 w-36 overflow-hidden rounded-[22px] border-4 border-ink bg-white text-ink shadow-2xl max-xl:hidden">
        <div className="bg-ink px-3 pb-4 pt-5 text-white">
          <p className="text-[9px] text-white/60">My membership</p>
          <p className="font-display text-xs font-semibold">Quarterly</p>
          <div className="mt-3 h-1.5 rounded bg-white/15"><div className="h-full w-2/3 rounded bg-lime" /></div>
          <p className="tabular mt-1.5 text-[9px] text-white/60">58 days remaining</p>
        </div>
        <div className="space-y-1.5 p-3 text-[9px]">
          {["Visits this month · 14", "Workout · Push / Pull / Legs", "Balance · Paid"].map((t) => (
            <div key={t} className="rounded border border-line px-2 py-1.5">{t}</div>
          ))}
          <div className="flex justify-around pt-1 text-muted"><Home className="h-3 w-3 text-ink" /><CalendarCheck className="h-3 w-3" /><CreditCard className="h-3 w-3" /></div>
        </div>
      </div>
      <figcaption className="mt-12 text-center text-xs text-white/40">Interface preview with sample data</figcaption>
    </figure>
  );
}
