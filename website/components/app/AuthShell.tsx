import Link from "next/link";
import { Logo } from "@/components/Logo";

/** Split layout used by sign-in and registration: charcoal brand panel + light form area. */
export function AuthShell({ title, subtitle, children, aside }: { title: string; subtitle?: string; children: React.ReactNode; aside?: React.ReactNode }) {
  return (
    <div className="grid min-h-screen lg:grid-cols-[minmax(380px,0.8fr)_1.2fr]">
      <div className="relative hidden flex-col justify-between overflow-hidden bg-ink p-10 text-white lg:flex">
        <div className="pointer-events-none absolute inset-0 opacity-[0.06]"
          style={{ backgroundImage: "linear-gradient(#fff 1px, transparent 1px), linear-gradient(90deg, #fff 1px, transparent 1px)", backgroundSize: "48px 48px" }} />
        <Link href="/" className="relative"><Logo tone="light" /></Link>
        <div className="relative">{aside ?? <DefaultAside />}</div>
        <p className="relative text-xs text-white/40">Owners, staff and members sign in with the same account.</p>
      </div>
      <div className="flex flex-col">
        <div className="flex h-16 items-center px-6 lg:hidden"><Link href="/"><Logo /></Link></div>
        <div className="flex flex-1 items-start justify-center px-4 py-10 sm:px-6 lg:items-center">
          <div className="w-full max-w-[520px]">
            <h1 className="h-display text-[28px]">{title}</h1>
            {subtitle && <p className="mt-2 text-sm text-muted">{subtitle}</p>}
            <div className="mt-8">{children}</div>
          </div>
        </div>
      </div>
    </div>
  );
}

function DefaultAside() {
  return (
    <div className="max-w-sm">
      <p className="font-display text-3xl font-semibold leading-tight">Strength in the details.</p>
      <p className="mt-4 text-sm leading-relaxed text-white/60">
        Memberships, payments and attendance — accurate, secure and always up to date.
      </p>
    </div>
  );
}
