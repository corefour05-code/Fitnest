import Link from "next/link";
import { Logo } from "@/components/Logo";
import { config } from "@/lib/config";

export function SiteFooter() {
  return (
    <footer className="bg-ink text-white/70">
      <div className="container grid gap-10 py-14 md:grid-cols-[1.4fr_1fr_1fr_1fr]">
        <div className="space-y-3">
          <Logo tone="light" />
          <p className="max-w-xs text-sm leading-relaxed">
            Gym management software for owners, staff and members — memberships, payments, attendance and reports in one place.
          </p>
        </div>
        <FooterCol title="Product" links={[["/features", "Features"], ["/pricing", "Pricing"], ["/register", "Register your gym"]]} />
        <FooterCol title="Company" links={[["/about", "About"], ["/contact", "Contact"]]} />
        <FooterCol title="Legal" links={[["/terms", "Terms of service"], ["/privacy", "Privacy policy"]]} />
      </div>
      <div className="border-t border-white/10">
        <div className="container flex flex-col justify-between gap-2 py-5 text-xs md:flex-row">
          <span>© {new Date().getFullYear()} {config.appName}. All rights reserved.</span>
          {config.supportEmail && <a href={`mailto:${config.supportEmail}`} className="hover:text-white">{config.supportEmail}</a>}
        </div>
      </div>
    </footer>
  );
}

function FooterCol({ title, links }: { title: string; links: [string, string][] }) {
  return (
    <div>
      <p className="mb-3 text-xs font-semibold uppercase tracking-[0.14em] text-white/40">{title}</p>
      <ul className="space-y-2 text-sm">
        {links.map(([href, label]) => (
          <li key={href}><Link href={href} className="transition-colors hover:text-white">{label}</Link></li>
        ))}
      </ul>
    </div>
  );
}
