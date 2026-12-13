"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useState } from "react";
import { Menu, X } from "lucide-react";
import { Logo } from "@/components/Logo";
import { LinkButton } from "@/components/ui";

const nav = [
  { href: "/features", label: "Features" },
  { href: "/pricing", label: "Pricing" },
  { href: "/about", label: "About" },
  { href: "/contact", label: "Contact" },
];

export function SiteHeader() {
  const path = usePathname();
  const [open, setOpen] = useState(false);
  return (
    <header className="sticky top-0 z-40 border-b border-line bg-white/95 backdrop-blur">
      <div className="container flex h-16 items-center justify-between">
        <Link href="/" aria-label="Home"><Logo /></Link>
        <nav className="hidden items-center gap-8 md:flex" aria-label="Main">
          {nav.map((n) => (
            <Link key={n.href} href={n.href}
              className={`text-sm font-medium transition-colors ${path === n.href ? "text-ink" : "text-muted hover:text-ink"}`}>
              {n.label}
            </Link>
          ))}
        </nav>
        <div className="hidden items-center gap-2 md:flex">
          <LinkButton href="/login" variant="ghost">Sign in</LinkButton>
          <LinkButton href="/register" variant="dark">Register your gym</LinkButton>
        </div>
        <button className="md:hidden" onClick={() => setOpen(!open)} aria-expanded={open} aria-label="Toggle menu">
          {open ? <X className="h-5 w-5" /> : <Menu className="h-5 w-5" />}
        </button>
      </div>
      {open && (
        <div className="border-t border-line bg-white md:hidden">
          <nav className="container flex flex-col py-3" aria-label="Mobile">
            {nav.map((n) => (
              <Link key={n.href} href={n.href} onClick={() => setOpen(false)} className="py-2.5 text-sm font-medium">{n.label}</Link>
            ))}
            <div className="mt-2 grid grid-cols-2 gap-2 pb-2">
              <LinkButton href="/login" variant="outline">Sign in</LinkButton>
              <LinkButton href="/register" variant="dark">Register gym</LinkButton>
            </div>
          </nav>
        </div>
      )}
    </header>
  );
}
