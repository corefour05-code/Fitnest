import Link from "next/link";
import { AlertCircle, CheckCircle2, Info, Loader2 } from "lucide-react";
import type { ComponentProps, ReactNode } from "react";

type Variant = "primary" | "dark" | "outline" | "outlineDark" | "ghost" | "danger";
type Size = "sm" | "md" | "lg";

const variants: Record<Variant, string> = {
  primary: "bg-lime text-ink hover:bg-lime-600",
  dark: "bg-ink text-white hover:bg-charcoal-600",
  outline: "border border-line bg-white text-ink hover:bg-paper",
  outlineDark: "border border-white/20 bg-transparent text-white hover:bg-white/5",
  ghost: "text-ink hover:bg-paper",
  danger: "bg-danger text-white hover:opacity-90",
};
const sizes: Record<Size, string> = { sm: "h-8 px-3 text-sm", md: "h-10 px-4 text-sm", lg: "h-12 px-6 text-[15px]" };

export function buttonClass(variant: Variant = "primary", size: Size = "md", extra = "") {
  return `inline-flex items-center justify-center gap-2 rounded font-semibold transition-colors disabled:cursor-not-allowed disabled:opacity-50 ${variants[variant]} ${sizes[size]} ${extra}`;
}

export function Button({ variant = "primary", size = "md", loading, className = "", children, ...p }:
  ComponentProps<"button"> & { variant?: Variant; size?: Size; loading?: boolean }) {
  return (
    <button {...p} disabled={p.disabled || loading} className={buttonClass(variant, size, className)}>
      {loading && <Loader2 className="h-4 w-4 animate-spin" aria-hidden />}
      {children}
    </button>
  );
}

export function LinkButton({ href, variant = "primary", size = "md", className = "", children }:
  { href: string; variant?: Variant; size?: Size; className?: string; children: ReactNode }) {
  return <Link href={href} className={buttonClass(variant, size, className)}>{children}</Link>;
}

const inputBase = "block w-full rounded border bg-white px-3 text-sm text-ink placeholder:text-muted/70 transition-colors focus:border-ink focus:outline-none focus:ring-0 disabled:bg-paper";

export function Field({ label, error, hint, children, htmlFor }: { label: string; error?: string; hint?: string; children: ReactNode; htmlFor: string }) {
  return (
    <div className="space-y-1.5">
      <label htmlFor={htmlFor} className="block text-sm font-medium text-ink">{label}</label>
      {children}
      {error ? (
        <p id={`${htmlFor}-error`} className="text-xs text-danger">{error}</p>
      ) : hint ? (
        <p className="text-xs text-muted">{hint}</p>
      ) : null}
    </div>
  );
}

export function Input({ invalid, className = "", ...p }: ComponentProps<"input"> & { invalid?: boolean }) {
  return <input {...p} aria-invalid={invalid || undefined} className={`${inputBase} h-10 ${invalid ? "border-danger" : "border-line"} ${className}`} />;
}

export function Select({ invalid, className = "", children, ...p }: ComponentProps<"select"> & { invalid?: boolean }) {
  return <select {...p} aria-invalid={invalid || undefined} className={`${inputBase} h-10 ${invalid ? "border-danger" : "border-line"} ${className}`}>{children}</select>;
}

export function Textarea({ invalid, className = "", ...p }: ComponentProps<"textarea"> & { invalid?: boolean }) {
  return <textarea {...p} aria-invalid={invalid || undefined} className={`${inputBase} py-2 ${invalid ? "border-danger" : "border-line"} ${className}`} />;
}

export function Alert({ tone = "info", children }: { tone?: "info" | "error" | "success"; children: ReactNode }) {
  const styles = {
    info: ["border-line bg-paper text-ink", Info],
    error: ["border-danger/30 bg-danger/5 text-danger", AlertCircle],
    success: ["border-success/30 bg-success/5 text-success", CheckCircle2],
  } as const;
  const [cls, Icon] = styles[tone];
  return (
    <div role={tone === "error" ? "alert" : "status"} className={`flex gap-2.5 rounded border px-3.5 py-3 text-sm ${cls}`}>
      <Icon className="mt-0.5 h-4 w-4 shrink-0" aria-hidden />
      <div>{children}</div>
    </div>
  );
}

const badgeTones: Record<string, string> = {
  active: "bg-success/10 text-success", trial: "bg-lime-50 text-ink ring-1 ring-lime-600/40",
  past_due: "bg-warning/10 text-warning", incomplete: "bg-warning/10 text-warning",
  suspended: "bg-danger/10 text-danger", expired: "bg-charcoal/5 text-muted", cancelled: "bg-charcoal/5 text-muted",
  paid: "bg-success/10 text-success", open: "bg-warning/10 text-warning", failed: "bg-danger/10 text-danger",
  resolved: "bg-success/10 text-success", in_progress: "bg-warning/10 text-warning",
};

export function Badge({ status, label }: { status: string; label?: string }) {
  return (
    <span className={`inline-flex items-center rounded px-2 py-0.5 text-xs font-medium capitalize ${badgeTones[status] ?? "bg-paper text-muted"}`}>
      {(label ?? status).replace(/_/g, " ")}
    </span>
  );
}

export function Spinner({ label = "Loading" }: { label?: string }) {
  return (
    <div className="flex items-center justify-center gap-2 py-16 text-sm text-muted" role="status">
      <Loader2 className="h-4 w-4 animate-spin" aria-hidden /> {label}
    </div>
  );
}

export function EmptyState({ title, body, action }: { title: string; body?: string; action?: ReactNode }) {
  return (
    <div className="rounded-md border border-dashed border-line px-6 py-12 text-center">
      <p className="text-sm font-semibold text-ink">{title}</p>
      {body && <p className="mx-auto mt-1 max-w-sm text-sm text-muted">{body}</p>}
      {action && <div className="mt-4">{action}</div>}
    </div>
  );
}
